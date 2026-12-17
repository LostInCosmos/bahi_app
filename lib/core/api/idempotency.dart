import 'dart:math';

/// One write the shopkeeper asked for, however many times it has to be sent.
///
/// Its value goes up as the `Idempotency-Key` header; the server replays its
/// first answer for the same shop, route and key, so a write whose answer was
/// lost (a timeout, a dropped connection) can be sent again without being
/// done twice — a second sale, a second bill, a second voice job.
///
/// The key is kept across such a loss, and across any reply that is not the
/// server's own: a gateway's error page (502, 504, 524), a cut-off body, a
/// 409 still `in_progress`. Once the server has answered with a JSON object,
/// [answered] gives the next send a new key: a refusal is never replayed at a
/// corrected request, and the same request sent again on purpose is a new write. A changed request (a different [fingerprint])
/// gets a new key by itself, so an edit after a lost answer is never
/// refused as `key_reused`.
class IdempotencyKey {
  /// With [keptAcrossEdits] the key stays through a change of content while a
  /// send is unanswered: the sale cart's key (DAS-225). If the first send was
  /// saved, the server then refuses the edited one (`422 key_reused`) instead
  /// of saving a second sale; if it never arrived, the edited one saves.
  IdempotencyKey({this.keptAcrossEdits = false});

  /// A key read back from the phone's storage (an open bill kept across an app
  /// restart, DAS-229): the same value and request as when it was saved.
  IdempotencyKey.restore(
      {required String value,
      String? fingerprint,
      this.keptAcrossEdits = false})
      : _value = value,
        _fingerprint = fingerprint;

  final bool keptAcrossEdits;
  String _value = _fresh();
  String? _fingerprint;

  /// For saving an open bill; [keyFor] is what a send uses.
  String get value => _value;
  String? get fingerprint => _fingerprint;

  /// The key for a request whose content is [fingerprint] (the JSON body,
  /// or what identifies an upload, with its path): the same while the content
  /// is the same.
  String keyFor(String fingerprint) {
    if (fingerprint != _fingerprint) {
      if (!keptAcrossEdits || _fingerprint == null) _value = _fresh();
      _fingerprint = fingerprint;
    }
    return _value;
  }

  /// The server answered the attempt under the current key; the next send is
  /// a new attempt.
  void answered() {
    _value = _fresh();
    _fingerprint = null;
  }

  static final _random = Random.secure();
  static String _fresh() => List.generate(
      16, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
