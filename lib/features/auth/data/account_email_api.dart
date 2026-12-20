import 'package:flutter/foundation.dart';

import '../../../core/api/api_client.dart';
import '../../../core/utils/json.dart';
import '../models/account.dart';

/// What the server answered to "send a code" (DAS-233).
class EmailCodeSent {
  final int expiresIn;
  final int resendAfter;

  /// The server saved the mail and a separate sender sends it (DAS-235), so
  /// the shop is told the code is "being sent", not sent.
  final bool queued;
  const EmailCodeSent({this.expiresIn = 600, this.resendAfter = 60, this.queued = false});
}

/// Where the last code mail is: none, queued, sent or failed (dropped as
/// stale, or the daily limit, or refused). [message] is the shop-facing line
/// for a failed one (DAS-235).
class MailStatus {
  final String status;
  final String? message;
  const MailStatus(this.status, [this.message]);
  bool get failed => status == 'failed';
  bool get sent => status == 'sent';
}

const kMailFailedMessage = 'We could not send the email. Try again tomorrow.';

/// The shop's contact email, as far as this phone has heard it from the
/// server, tied to the token it was read with so a different shop signing in
/// never sees the last one's answer. Home shows its Verify email button from
/// this, and flips it off the moment a code is accepted.
class ContactEmailStatus extends ChangeNotifier {
  ContactEmailStatus._();
  static final ContactEmailStatus instance = ContactEmailStatus._();

  String? _token;
  bool? _verified;
  String? _email;
  String _loginEmail = '';
  DateTime? _at;

  /// When the verified email was verified, for the Account row.
  DateTime? get verifiedAt => verified == true ? _at : null;

  /// The address the sheet starts with: the shop's contact email if it has
  /// one, else the one it signs in with.
  String get suggestion => _email ?? _loginEmail;

  /// Null until the account has been read for the signed-in shop.
  bool? get verified => _token != null && _token == ApiClient.instance.token ? _verified : null;
  String? get email => verified == null ? null : _email;

  void setFrom(AccountInfo account) {
    _loginEmail = account.email;
    _set(account.contactEmailVerified, account.contactEmail, account.contactEmailVerifiedAt);
  }

  void setVerified(String email, DateTime at) => _set(true, email, at);

  void _set(bool verified, String? email, DateTime? at) {
    _at = at;
    _token = ApiClient.instance.token;
    _verified = verified;
    _email = email;
    notifyListeners();
  }

  @visibleForTesting
  void reset() {
    _token = null;
    _verified = null;
    _email = null;
    notifyListeners();
  }
}

extension AccountEmailApi on ApiClient {
  /// Asks the server to mail a 6-digit code to [email]. It answers the same
  /// whether or not the address is free (DAS-233), so this never says "taken".
  Future<EmailCodeSent> sendEmailCode(String email) async {
    final body = ApiClient.jsonObject(await postJson('/account/email/code', {'email': email}));
    return EmailCodeSent(expiresIn: body.intOr('expires_in', 600), resendAfter: body.intOr('resend_after', 60), queued: body.boolOr('queued'));
  }

  /// Asked once when the resend wait ends and once after a 410, never on a loop.
  Future<MailStatus> emailMailStatus() async {
    final body = ApiClient.jsonObject(await get('/account/email/mail'));
    return MailStatus(body.str('status') ?? 'none', body.str('message'));
  }

  /// Checks the code; on success the email is saved as verified.
  Future<void> verifyEmailCode(String email, String code) async {
    final body = ApiClient.jsonObject(await postJson('/account/email/verify', {'email': email, 'code': code}));
    ContactEmailStatus.instance.setVerified(body.str('email') ?? email, body.utcLenient('verified_at') ?? DateTime.now().toUtc());
  }
}
