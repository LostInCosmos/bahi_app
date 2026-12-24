import 'dart:typed_data';
import '../../../core/utils/json.dart';

import '../../../core/utils/offset_2d.dart';
import '../../../core/disk/pending_photo_store.dart';
import '../../invoice/models/invoice.dart';
import '../../../core/api/idempotency.dart';

/// Where one bill is in the capture flow. A clean extraction (0 issues)
/// saves itself, server-side, with no tap (DAS-79) — such a bill goes
/// straight to [saved] and never surfaces as [pendingConfirm] on this phone
/// at all. [pendingConfirm] is reached only when that save was attempted and
/// failed (a duplicate invoice number, a FEFO surprise) — the one case left
/// where a clean bill still needs a human tap.
/// `needsCrop` is a photo picked from the device that nobody has chosen
/// corners for yet. Distinct from `preparing` because it must NOT be
/// uploaded on its own: multi-select puts a whole stack in this state
/// and each waits for a human, so the resume pass skips them.
enum BatchItemStatus {
  needsCrop,
  preparing,
  ready,
  processing,
  pendingConfirm,
  saved,
  needsReview,
  failed
}

/// One captured, cropped photo that has not been uploaded yet. A bill spanning
/// several photos ("+ Add another page") has several of these.
///
/// The photo itself is on disk in [PendingPhotoStore] under [photoId], not in
/// memory — so it survives a logout, kill or app update, and fifty queued
/// photos don't all sit in RAM at once. [memoryBytes] is only used if that
/// disk write failed, in which case the page can't outlive this session.
class BatchItemPage {
  final String? photoId;
  final Uint8List? memoryBytes;
  final String filename;
  final List<Offset2D> corners;
  final int rotationDegrees;

  BatchItemPage({
    required this.photoId,
    required this.memoryBytes,
    required this.filename,
    required this.corners,
    required this.rotationDegrees,
  });

  /// The raw photo, or null if its file is gone (e.g. app data was cleared).
  Future<Uint8List?> loadBytes() async {
    final inMemory = memoryBytes;
    if (inMemory != null) return inMemory;
    final id = photoId;
    return id == null ? null : PendingPhotoStore.read(id);
  }

  Map<String, dynamic> toJson() => {
        'photoId': photoId,
        'filename': filename,
        'corners': corners.map((c) => [c.x, c.y]).toList(),
        'rotation': rotationDegrees,
      };

  static BatchItemPage? fromJson(Map<String, dynamic> json) {
    final photoId = json.str('photoId');
    if (photoId == null) return null;
    return BatchItemPage(
      photoId: photoId,
      memoryBytes: null,
      filename: json.strOr('filename', 'bill.jpg'),
      corners: (json['corners'] as List<dynamic>)
          .map((c) =>
              Offset2D((c[0] as num).toDouble(), (c[1] as num).toDouble()))
          .toList(),
      rotationDegrees: json.intOr('rotation', 0),
    );
  }
}

class BatchItem {
  final String label;

  /// Photos still waiting to be uploaded — emptied once every page has been
  /// accepted by the server, since [sourceImages] is all that's needed after.
  List<BatchItemPage> pages;

  /// Every page's uploaded/cropped server path, in order. Populated once
  /// preparing finishes (length 1 for an ordinary single-photo bill).
  List<String> sourceImages = [];

  BatchItemStatus status = BatchItemStatus.preparing;

  /// Set when extraction is submitted and cleared at a terminal state —
  /// persisted so a restart resumes polling the SAME job instead of paying
  /// for a second one.
  int? jobId;

  /// Never cleared once set: this item's extraction row for as long as it
  /// exists, so a retry reuses it (ApiClient.retryExtraction) instead of
  /// creating a new row each time.
  int? lastJobId;

  /// This bill's submission, however many times it is retried before the
  /// server answers (a lost answer must not make a second bill). Not
  /// persisted: a retry after a restart is a new attempt.
  IdempotencyKey? uploadKey;

  ExtractionResult? result;
  String? errorMessage;
  int? savedInvoiceId;

  /// The folder this bill is in; null is home. Set from wherever the bill was
  /// captured, changed by "Move to…", and sent with the save so the saved
  /// bill lands in the same place. Batches saved before folders existed have no
  /// key for it and load as home.
  int? folderId;

  /// The bill extracted fine and it was the SAVE that failed. Retrying then
  /// means saving again — not re-running extraction, which costs an LLM call
  /// and produces the same result that just failed to save. Not persisted:
  /// after a restart such an item falls back to a fresh extraction, which is
  /// slower but still correct.
  bool failedAtSave = false;

  /// When the server first said it was actually working on this bill, as
  /// opposed to leaving it queued. The per-attempt timeout runs from here,
  /// so a bill sitting behind a hundred others is never called failed for
  /// waiting its turn. Not persisted: a restart re-learns it from the server.
  DateTime? processingSince;

  /// Set while the server is retrying a failed read. The bill is not stuck:
  /// the server tries again at [retryAt], so the card says so instead of an
  /// indefinite spinner or, worse, a failure. Not persisted — a restart
  /// resumes polling the job and picks the retry state up from the server.
  int retryAttempt = 0;
  int retryMax = 3;
  DateTime? retryAt;
  bool get isRetrying => retryAt != null;

  /// Whether this needsReview/pendingConfirm episode has already asked the
  /// server once since our team might have resolved it — flagged bills by
  /// correcting them, pendingConfirm ones by an admin retrying extraction
  /// and the fresh read saving cleanly this time (DAS-76, extended by
  /// DAS-79) — a card asks once when it is actually built (see
  /// BatchItemCard), reopening the New bills tab asks for every such card
  /// at once, on top of whatever the live status loop is separately
  /// watching for. Reset to false wherever [status] is
  /// (re-)assigned needsReview or pendingConfirm, so a bill landing there
  /// again later gets its own fresh check. Not persisted: a restart always
  /// checks once.
  bool recheckedThisReview = false;

  /// A multi-page bill the shopkeeper is still photographing, or left before
  /// sending (DAS-131). Its pages are on disk and the bill is in the batch
  /// from its first page, so a kill mid-bill loses nothing; it goes to the
  /// server only when they send it. Kept with status `needsCrop`, the other
  /// "waiting for the shopkeeper" state, so it is never uploaded on its own.
  bool draft = false;

  /// The revision of the shop's corrections to this bill on the server
  /// (DAS-153: `BillDraft`), as this phone last wrote it; null when it wrote
  /// none. [result] then holds the corrected bill, not the read.
  int? correctionRev;

  /// Corrections in [result] that the server has not got yet (offline when
  /// the form was left). The card holds the bill — it does not hand over to
  /// the shop's list, which would show the read — until they are sent.
  bool correctionUnsent = false;

  /// The server's draft for a bill opened from the shop's list (DAS-153),
  /// fetched with its read. Not persisted: such a bill has no card to keep.
  BillDraft? serverDraft;

  /// The server kept this photo because the shop's service is locked
  /// (DAS-236): calm "Waiting for renewal", no Retry. The shop's list takes
  /// the bill over, so a card like this goes at the next list answer.
  bool awaitingRenewal = false;

  /// The bill failed: nothing is in flight for it any more. Clears the retry
  /// state too — a bill still carrying [retryAt] is counted under Working
  /// whatever its status says, so a read that failed straight after a server
  /// retry stayed in Working, without its ✕.
  void markFailed(String message, {bool atSave = false, bool awaitingRenewal = false}) {
    status = BatchItemStatus.failed;
    errorMessage = message;
    failedAtSave = atSave;
    this.awaitingRenewal = awaitingRenewal;
    jobId = null;
    processingSince = null;
    retryAt = null;
  }

  /// Sitting out the server's backoff, so asking about it now would only be
  /// told "retrying" again. [sweepMargin] is how late the server's own
  /// reconciler may be in re-queueing it, since it is not picked up at
  /// `retryAt` but on the next sweep after that.
  bool isBackingOff(Duration sweepMargin) {
    final at = retryAt;
    return at != null && DateTime.now().toUtc().isBefore(at.add(sweepMargin));
  }

  BatchItem({required this.label, required this.pages});

  bool get isUploaded => sourceImages.isNotEmpty;

  /// The words on a card an older version of this app gave up on while the
  /// server was still working — see [failedByTimeout]. This version never
  /// gives up on a bill itself, but those cards are still stored on phones.
  static const timedOutMessage =
      'This bill is taking longer than expected — please try again.';

  /// What to do with this bill when the screen starts and finds it saved from
  /// last session.
  StartupAction get startupAction {
    // Waiting for the shopkeeper: corners not chosen (picked from the
    // gallery), or a multi-page bill not sent yet. Uploading it on its own
    // would send a photo nobody cropped, or a bill missing its last page.
    if (status == BatchItemStatus.needsCrop) return StartupAction.none;
    if (!isUploaded) return StartupAction.uploadAgain;
    // "ready" means a job was never submitted last session — start it.
    if (status == BatchItemStatus.ready) return StartupAction.process;
    // "processing" with a job means one WAS submitted and may already be done
    // server-side — resume polling it rather than paying for another.
    if (status == BatchItemStatus.processing && jobId != null) {
      return StartupAction.resumeJob;
    }
    // The phone gave up on it last session, usually while the server was still
    // reading — and the server will have finished by now. Ask it, rather than
    // leave a red card over a bill that is done.
    if (failedByTimeout) return StartupAction.askServer;
    return StartupAction.none;
  }

  /// Failed only because this phone stopped waiting. The server may well have
  /// finished: it ran the whole read-and-retry cycle (up to four model calls,
  /// queued behind a cap on the provider) while the card had already said
  /// "failed". Trying again should look at that job first, not read the bill
  /// all over again and spend four more calls.
  bool get failedByTimeout =>
      status == BatchItemStatus.failed &&
      errorMessage == timedOutMessage &&
      lastJobId != null;

  /// The server has finished with this bill — read (flagged or not) or saved —
  /// so the shop's list shows it, and this phone's card is only a copy that
  /// can go stale (DAS-62). The phone keeps its own card only while the server
  /// cannot show the bill: not uploaded, being read, or failed.
  bool get isFinishedOnServer =>
      (lastJobId ?? jobId) != null &&
      (status == BatchItemStatus.pendingConfirm ||
          status == BatchItemStatus.needsReview ||
          status == BatchItemStatus.saved ||
          (status == BatchItemStatus.failed && awaitingRenewal));

  /// Whether the card offers its ↻ button.
  ///
  /// Not while its photos are being uploaded or it is being read, and not
  /// while bills are being chosen. A bill that FAILED always offers it, even
  /// when the failure was the upload itself and nothing is on the server: the
  /// button used to need an uploaded photo, so three bills that timed out
  /// uploading showed a failure badge and no way to try again short of
  /// guessing that the card could be tapped.
  bool canReprocess({required bool choosing}) {
    if (choosing) return false;
    if (status == BatchItemStatus.preparing || status == BatchItemStatus.processing) {
      return false;
    }
    // A flagged bill is with our team (DAS-71); reading it again would replace
    // the result they are checking.
    if (status == BatchItemStatus.needsReview) return false;
    // Kept for renewal: a second read would only be refused (DAS-236).
    if (awaitingRenewal) return false;
    return isUploaded || status == BatchItemStatus.failed;
  }

  /// Whether anything about this item is worth keeping across a restart.
  bool get isPersistable => isUploaded || pages.any((p) => p.photoId != null);

  Map<String, dynamic> toJson() => {
        'label': label,
        'sourceImages': sourceImages,
        // Not-yet-uploaded pages; restored ones are uploaded again on start.
        'pages': pages
            .where((p) => p.photoId != null)
            .map((p) => p.toJson())
            .toList(),
        // Extraction runs server-side, independent of this app, so a kill
        // mid-extraction loses nothing — "processing" only rewinds to "ready"
        // (forcing a resubmit) in the narrow window where a job was about to
        // be submitted but jobId isn't set yet.
        'status': (status == BatchItemStatus.processing && jobId == null
                ? BatchItemStatus.ready
                : status)
            .name,
        'jobId': jobId,
        'lastJobId': lastJobId,
        'result': result?.toJson(),
        // The photo's revision after a rotation (DAS-72), which the result's
        // own JSON does not carry (DAS-150).
        if ((result?.meta.imageRev ?? 0) > 0) 'imageRev': result!.meta.imageRev,
        'errorMessage': errorMessage,
        if (awaitingRenewal) 'awaitingRenewal': true,
        'savedInvoiceId': savedInvoiceId,
        'folderId': folderId,
        if (draft) 'draft': true,
        if (correctionRev != null) 'correctionRev': correctionRev,
        if (correctionUnsent) 'correctionUnsent': true,
      };

  /// Everything [toJson] writes, as one value that compares equal exactly
  /// when the stored bill would be written the same — so the status loop can
  /// tell an idle round from a real change without encoding the batch
  /// (DAS-92). The read compares by identity: it is always replaced, never
  /// edited in place. Keep in step with [toJson].
  Object get persistedState => (
        label,
        sourceImages.join('\n'),
        Object.hashAll(pages),
        status,
        jobId,
        lastJobId,
        result,
        errorMessage,
        savedInvoiceId,
        folderId,
        draft,
        correctionRev,
        correctionUnsent,
      );

  static BatchItem? fromJson(Map<String, dynamic> json) {
    final sourceImages = json.strList('sourceImages');
    final pages = <BatchItemPage>[];
    for (final p in json['pages'] as List<dynamic>? ?? []) {
      final page = BatchItemPage.fromJson(p as Map<String, dynamic>);
      if (page != null) pages.add(page);
    }
    if (sourceImages.isEmpty && pages.isEmpty) return null;

    final item = BatchItem(
        label: json.strOr('label', 'Photo'),
        pages: sourceImages.isEmpty ? pages : []);
    item.sourceImages = sourceImages;
    // A bill that never finished uploading comes back as "preparing",
    // whatever it was when saved — including a failed upload, which is
    // simply tried again.
    //
    // Except one still waiting to be cropped: that must come back as
    // `needsCrop`, or the resume pass would upload a stack of uncropped
    // photos the shopkeeper never looked at.
    item.status = sourceImages.isEmpty
        ? (json['status'] == BatchItemStatus.needsCrop.name
            ? BatchItemStatus.needsCrop
            : BatchItemStatus.preparing)
        : BatchItemStatus.values.firstWhere((v) => v.name == json['status'],
            orElse: () => BatchItemStatus.ready);
    item.jobId = json.integer('jobId');
    // Batches saved before lastJobId existed have no key for it — jobId is
    // the same value for any item whose first submission was still running.
    item.lastJobId = json.integer('lastJobId') ?? item.jobId;
    item.errorMessage = json.str('errorMessage');
    item.awaitingRenewal = json.boolOr('awaitingRenewal');
    item.savedInvoiceId = json.integer('savedInvoiceId');
    item.folderId = json.integer('folderId');
    item.draft = json.boolOr('draft');
    item.correctionRev = json.integer('correctionRev');
    item.correctionUnsent = json.boolOr('correctionUnsent');
    final resultJson = json.obj('result');
    if (resultJson != null) {
      item.result = ExtractionResult.fromJson(resultJson)..meta.imageRev = json.intOr('imageRev');
    }
    return item;
  }
}

/// What a bill restored at startup needs, decided in one place.
enum StartupAction { uploadAgain, process, resumeJob, askServer, none }

/// Every bill's [BatchItem.persistedState], in order: equal to an earlier one
/// (by `listEquals`) exactly when the stored batch would be written the same.
List<Object> batchState(Iterable<BatchItem> items) => [for (final item in items) item.persistedState];
