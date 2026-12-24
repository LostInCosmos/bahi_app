import '../../../core/utils/json.dart';

/// One row of `GET /invoices/extract` — a bill this SHOP has uploaded,
/// as opposed to one this DEVICE happens to be holding.
///
/// Until this existed the phone could only show bills captured on itself,
/// so a reinstall, a second phone, or signing in on a new handset showed
/// an empty capture screen however much history the shop had. One shop
/// had 214 uploads on the server and saw none of them.
///
/// Deliberately thin, exactly as the endpoint is: no result, no raw
/// response, no validation issues — those are ~1,827 of a row's ~2,005
/// bytes, and a page of fifty is drawn from thumbnails and a status.
/// `issueCount` is the one thing carried from them, because it is what
/// separates a bill that wants a person from one that is merely waiting
/// to be saved. The full result is fetched for the one bill that gets
/// opened (`getExtractionJob`).
class UploadSummary {
  final int jobId;
  final String status;
  final String sourceImage;
  final DateTime createdAt;

  /// Set once the bill has been saved as an invoice; null while it is
  /// still only an upload.
  final int? invoiceId;

  /// The folder the bill is filed in; null is Home. Set from the upload
  /// since DAS-151, and by a move or a save.
  final int? folderId;

  /// How many things validation flagged. 0 for a clean read, and for a
  /// bill that has not been read yet.
  final int issueCount;

  /// When the server intends to try again, while it is backing off.
  final DateTime? retryAt;

  /// Who the bill is from, and its number: the saved invoice's own values once
  /// saved, otherwise what was read. Null until a read has produced them, and
  /// on a server older than the fields. They label the card and feed search.
  final String? sellerName;
  final String? invoiceNo;

  /// `none` | `pending` | `done` — whether our team has to look at this bill
  /// (DAS-71). Null on a server that predates the field, in which case the
  /// card falls back to [issueCount] as it always did.
  final String? reviewState;

  /// Bumped when the admin rotates this bill's photo in place (DAS-72); 0 on
  /// a server that predates the field. See ExtractionMeta.imageRev.
  final int imageRev;

  /// The shop has unsaved corrections to this bill on the server (DAS-153);
  /// [issueCount] is then the corrections' count, not the read's. False on a
  /// server older than the field.
  final bool hasDraft;

  /// Why the read failed (`error_kind` on a list row, `error.kind` on a job), when it did. `subscription_expired`
  /// is a photo kept while the shop's service is locked (DAS-236): not a
  /// failure, so it is drawn calm, with no Retry. Null on older servers.
  final String? errorKind;

  /// A photo kept for renewal: failed on the server's side only because the
  /// shop is locked.
  bool get awaitingRenewal => status == 'failed' && errorKind == 'subscription_expired';

  const UploadSummary({
    required this.jobId,
    required this.status,
    required this.sourceImage,
    required this.createdAt,
    this.invoiceId,
    this.folderId,
    this.issueCount = 0,
    this.retryAt,
    this.sellerName,
    this.invoiceNo,
    this.reviewState,
    this.imageRev = 0,
    this.hasDraft = false,
    this.errorKind,
  });

  factory UploadSummary.fromJson(Map<String, dynamic> json) => UploadSummary(
        jobId: json.intReq('job_id'),
        status: json.strOr('status', 'queued'),
        sourceImage: json.strOr('source_image'),
        createdAt: DateTime.parse(json.strReq('created_at')).toLocal(),
        invoiceId: json.integer('invoice_id'),
        folderId: json.integer('folder_id'),
        // Absent on a server older than the field; absent means none, not
        // unknown, so the card reads "Not saved" exactly as it used to.
        issueCount: json.intOr('issue_count'),
        retryAt: json.utc('retry_at')?.toLocal(),
        sellerName: json.text('seller_name'),
        invoiceNo: json.text('invoice_no'),
        reviewState: json.str('review_state'),
        imageRev: json.intOr('image_rev'),
        hasDraft: json.boolOr('has_draft'),
        errorKind: _errorKindOf(json),
      );

  /// The list row carries the kind flat (`error_kind`, DAS-236); a job's own
  /// answer nests it (`error.kind`). Both are read, so a held photo is never
  /// drawn as a red failure with a Retry. Kept out of [UploadSummary.fromJson]
  /// so the schema-drift test, which only knows the list's flat field, stays honest.
  static String? _errorKindOf(Map<String, dynamic> json) => json.str('error_kind') ?? json.obj('error')?.str('kind');

  bool get isSaved => invoiceId != null;

  /// Our team still has to look at it. Anything other than `none` / `done` is
  /// read as pending: the safe reading, since it only withholds a shortcut.
  bool get isUnderReview => reviewState != null && reviewState != 'none' && reviewState != 'done';

  /// The same bill, filed somewhere else. A separate method rather than a
  /// general copyWith because the folder is NULLABLE — null means home — and
  /// a copyWith cannot tell "set it to null" from "leave it alone".
  UploadSummary withFolder(int? folder) => UploadSummary(
        jobId: jobId,
        status: status,
        sourceImage: sourceImage,
        createdAt: createdAt,
        invoiceId: invoiceId,
        folderId: folder,
        issueCount: issueCount,
        retryAt: retryAt,
        sellerName: sellerName,
        invoiceNo: invoiceNo,
        reviewState: reviewState,
        imageRev: imageRev,
        hasDraft: hasDraft,
        errorKind: errorKind,
      );
}

/// A page of them. Keyset, not an offset: uploads arrive while someone is
/// scrolling, and an offset would skip or repeat rows as the list shifts.
class UploadPage {
  final List<UploadSummary> uploads;

  /// Pass back as `beforeId` for the next page. Null means this is the last.
  final int? nextBeforeId;

  /// How many of the shop's bills are in each category, per folder
  /// (`root` for none) — over EVERY bill, not just this page. Sent with the
  /// first page only; null on later pages, and on a server that predates
  /// it, in which case the list tallies what it has loaded.
  final Map<String, Map<String, int>>? counts;

  const UploadPage({required this.uploads, this.nextBeforeId, this.counts});

  factory UploadPage.fromJson(Map<String, dynamic> json) => UploadPage(
        uploads: json.listOf('jobs', UploadSummary.fromJson),
        nextBeforeId: json.integer('next_before_id'),
        counts: json.obj('counts')?.map(
          (folder, byCategory) => MapEntry(
            folder,
            (byCategory as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as num).toInt())),
          ),
        ),
      );
}
