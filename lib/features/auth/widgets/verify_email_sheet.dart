import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/api/api_client.dart';
import '../data/account_email_api.dart';
import '../data/service_status.dart';

/// The one sheet that verifies the shop's email with a 6-digit code (DAS-233).
/// Opened from Home's Verify email button, from Account (verify or change) and
/// as the optional step after signup ([signup]: a Skip for now link). Resolves
/// to true when a code was accepted. Nothing in the app waits on it.
Future<bool> showVerifyEmailSheet(
  BuildContext context, {
  String initialEmail = '',
  String? currentEmail,
  bool signup = false,
}) async {
  final done = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (_) => VerifyEmailSheet(initialEmail: initialEmail, currentEmail: currentEmail, signup: signup),
  );
  return done ?? false;
}

enum _Step { email, code, done }

bool looksLikeEmail(String s) => RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(s.trim());

class VerifyEmailSheet extends StatefulWidget {
  final String initialEmail;

  /// The verified address a change replaces; null when there is none.
  final String? currentEmail;
  final bool signup;
  const VerifyEmailSheet({super.key, this.initialEmail = '', this.currentEmail, this.signup = false});

  @override
  State<VerifyEmailSheet> createState() => _VerifyEmailSheetState();
}

class _VerifyEmailSheetState extends State<VerifyEmailSheet> {
  late final _email = TextEditingController(text: widget.initialEmail);
  final _code = TextEditingController();
  final _codeFocus = FocusNode();
  _Step _step = _Step.email;
  bool _busy = false;
  String? _message;

  /// The code boxes turn red: wrong, expired or locked.
  bool _bad = false;

  /// What the main button does in the code step besides Verify.
  bool _needsNewCode = false;
  bool _retryVerify = false;
  bool _refused = false;

  /// A send limit: nothing more to try now, only Close.
  bool _limited = false;
  int _resendLeft = 0;

  /// The code mail is saved and waiting for the sender (DAS-235); true until
  /// the server says it went out.
  bool _queued = false;
  Timer? _tick;
  Timer? _closer;
  String _sentTo = '';

  /// Codes sent in this sheet. An address another shop holds gets a 200 and
  /// no code, so a second send that still ends "expired" is shown as the
  /// generic refusal, which reveals nothing (the same rule as the web).
  int _sends = 0;

  @override
  void dispose() {
    _tick?.cancel();
    _closer?.cancel();
    _email.dispose();
    _code.dispose();
    _codeFocus.dispose();
    super.dispose();
  }

  Map<String, dynamic> _info(ApiException e) {
    final d = e.detail;
    if (d is Map<String, dynamic>) return d;
    return e.body ?? const {};
  }

  String? _kind(ApiException e) => e.errorCode ?? _info(e)['error'] as String?;

  static const _refusal = 'We could not use this email. Try a different one.';
  static const _network = 'Could not reach the server. Check your connection and try again.';

  void _startResendClock(int seconds) {
    _tick?.cancel();
    setState(() => _resendLeft = seconds);
    if (seconds <= 0) return;
    _tick = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return t.cancel();
      setState(() => _resendLeft = _resendLeft > 0 ? _resendLeft - 1 : 0);
      if (_resendLeft == 0) {
        t.cancel();
        _checkMail();
      }
    });
  }

  /// Once, when the resend wait ends: did the queued mail go out? A mail that
  /// was dropped (stale, or the daily limit) is told as it is, with no retry.
  Future<void> _checkMail() async {
    if (_step != _Step.code || !_queued) return;
    final sends = _sends;
    final MailStatus m;
    try {
      m = await ApiClient.instance.emailMailStatus();
    } catch (_) {
      return;
    }
    if (!mounted || sends != _sends || _step != _Step.code) return;
    if (m.sent) setState(() => _queued = false);
    if (m.failed) _mailFailed(m.message);
  }

  /// After a 410: once, ask whether the mail was dropped (stale, or the daily
  /// limit); if so the shop hears that instead of "not valid any more".
  Future<void> _checkMailAfterExpiry() async {
    final sends = _sends;
    final MailStatus m;
    try {
      m = await ApiClient.instance.emailMailStatus();
    } catch (_) {
      return;
    }
    if (!mounted || sends != _sends || _step != _Step.code) return;
    if (m.failed) _mailFailed(m.message);
  }

  void _mailFailed(String? message) {
    _tick?.cancel();
    setState(() {
      _resendLeft = 0;
      _queued = false;
      _limited = true;
      _bad = false;
      _needsNewCode = false;
      _retryVerify = false;
      _message = message ?? kMailFailedMessage;
    });
  }

  Future<void> _send() async {
    final email = _email.text.trim();
    if (!looksLikeEmail(email) || _busy) return;
    setState(() {
      _busy = true;
      _message = null;
      _bad = false;
    });
    try {
      final sent = await ApiClient.instance.sendEmailCode(email);
      if (!mounted) return;
      _code.clear();
      setState(() {
        _step = _Step.code;
        _sentTo = email;
        _sends++;
        _queued = sent.queued;
        _needsNewCode = false;
        _retryVerify = false;
        _refused = false;
        _limited = false;
        _busy = false;
      });
      _startResendClock(sent.resendAfter);
      _codeFocus.requestFocus();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        if (e is ApiException) {
          final kind = _kind(e);
          if (e.statusCode == 429 || kind == 'too_many') {
            final secs = (_info(e)['retry_after'] as num?)?.toInt();
            final mins = secs == null ? null : (secs / 60).ceil().clamp(1, 1 << 20);
            _message = mins == null ? 'Too many codes requested. Try again later.' : 'Too many codes requested. Try again in ${mins == 1 ? '1 minute' : '$mins minutes'}.';
            _limited = true;
          } else if (e.statusCode == 422 || kind == 'bad_email') {
            _message = 'Enter a full email, like name@shop.com.';
          } else if (kind == 'mail_limit_reached') {
            _message = e.message.isEmpty ? kMailFailedMessage : e.message;
            _limited = true;
          } else if (e.statusCode == 503) {
            _message = 'We could not send the email right now. Try again in a little while.';
          } else {
            _message = e.message;
          }
        } else {
          _message = _network;
        }
      });
    }
  }

  Future<void> _verify() async {
    if (_busy || _code.text.length != 6) return;
    setState(() {
      _busy = true;
      _message = null;
      _bad = false;
      _retryVerify = false;
    });
    try {
      await ApiClient.instance.verifyEmailCode(_sentTo, _code.text);
      if (!mounted) return;
      _tick?.cancel();
      setState(() {
        _step = _Step.done;
        _busy = false;
      });
      // At signup the shop taps Done; from Home or Account it closes itself.
      if (!widget.signup) {
        _closer = Timer(const Duration(milliseconds: 1500), () {
          if (mounted) Navigator.of(context).pop(true);
        });
      }
    } catch (e) {
      if (!mounted) return;
      var expired = false;
      setState(() {
        _busy = false;
        if (e is ApiException) {
          final kind = _kind(e);
          final left = (_info(e)['tries_left'] as num?)?.toInt();
          if (e.statusCode == 409 || kind == 'email_in_use') {
            _refused = true;
            _bad = true;
            _message = _refusal;
          } else if (e.statusCode == 410 || kind == 'code_expired') {
            _bad = true;
            expired = true;
            if (_sends >= 2) {
              _refused = true;
              _message = _refusal;
            } else {
              _needsNewCode = true;
              _message = 'That code is not valid any more. Check your inbox, the email we sent may say what to do, or send a new code.';
            }
          } else if (e.statusCode == 429 || kind == 'too_many_tries') {
            _bad = true;
            _refused = true;
            _message = _refusal;
          } else if (e.statusCode == 422 || kind == 'wrong_code') {
            _bad = true;
            _message = left == null ? 'That code is not right.' : 'That code is not right. $left ${left == 1 ? 'try' : 'tries'} left.';
          } else if (e.statusCode == 503) {
            // email_unavailable (the server's store is down): same words as a failed send; the code is kept to retry.
            _message = 'We could not send the email right now. Try again in a little while.';
            _retryVerify = true;
          } else {
            _message = e.message;
            _retryVerify = true;
          }
        } else {
          _message = 'Could not reach the server. Your code is still here.';
          _retryVerify = true;
        }
      });
      if (expired) await _checkMailAfterExpiry();
    }
  }

  void _changeEmail() {
    _tick?.cancel();
    _sends = 0;
    setState(() {
      _step = _Step.email;
      _message = null;
      _bad = false;
      _refused = false;
      _needsNewCode = false;
      _retryVerify = false;
      _limited = false;
    });
  }

  void _onCodeChanged(String v) {
    if (_bad || _message != null) {
      setState(() {
        _bad = false;
        _message = null;
        _needsNewCode = false;
      });
    } else {
      setState(() {});
    }
    if (v.length == 6) unawaited(_verify());
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final title = switch (_step) {
      _Step.done => 'Email verified',
      _Step.code => 'Enter the code',
      _Step.email => widget.currentEmail != null ? 'Change verified email' : 'Verify your email',
    };
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    // The text scrolls; the main button is pinned under it, so it is never
    // pushed behind the keyboard (large text, a small phone).
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              key: const Key('verify-email-sheet'),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [
                    Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
                    if (_step != _Step.done) IconButton(tooltip: 'Close', onPressed: () => Navigator.of(context).pop(false), icon: const Icon(Icons.close)),
                  ]),
                  const SizedBox(height: 8),
                  if (_step == _Step.done) ...[
                    const Center(child: Icon(Icons.verified, size: 56, color: Color(0xFF5BC27A))),
                    const SizedBox(height: 8),
                    Text('$_sentTo is verified.', textAlign: TextAlign.center),
                  ] else if (_step == _Step.email) ..._emailStep(cs) else ..._codeStep(cs),
                  if (_message != null)
                    Container(
                      key: const Key('verify-message'),
                      margin: const EdgeInsets.only(top: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(8)),
                      child: Text(_message!, style: TextStyle(color: cs.onErrorContainer, fontSize: 13)),
                    ),
                  const SizedBox(height: 12),
                ],
              ),
            ),
          ),
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 4), child: _primary()),
          if (widget.signup && _step != _Step.done)
            Center(child: TextButton(key: const Key('verify-skip'), onPressed: () => Navigator.of(context).pop(false), child: const Text('Skip for now'))),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  List<Widget> _emailStep(ColorScheme cs) {
    final text = _email.text.trim();
    final invalid = text.contains('@') && !looksLikeEmail(text);
    return [
      if (widget.currentEmail != null)
        Padding(padding: const EdgeInsets.only(bottom: 8), child: Text('Current: ${widget.currentEmail} (stays verified until the new one is confirmed).')),
      Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text('We will send a 6-digit code to this address.${widget.signup ? ' You can do this later from Home or Account.' : ''}'),
      ),
      TextField(
        key: const Key('verify-email-field'),
        controller: _email,
        autofocus: true,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        textInputAction: TextInputAction.send,
        onChanged: (_) => setState(() {
          _message = null;
          _limited = false;
        }),
        onSubmitted: (_) => _send(),
        decoration: InputDecoration(
          labelText: widget.currentEmail != null ? 'New email' : 'Email',
          hintText: 'name@shop.com',
          border: const OutlineInputBorder(),
          errorText: invalid ? 'Enter a full email, like name@shop.com.' : null,
        ),
      ),
    ];
  }

  List<Widget> _codeStep(ColorScheme cs) {
    final digits = _code.text;
    return [
      Text(_queued ? 'We are sending your 6-digit code to $_sentTo.' : 'We sent a 6-digit code to $_sentTo.'),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(key: const Key('verify-change-email'), onPressed: _changeEmail, child: const Text('Change email')),
      ),
      Stack(children: [
        Row(children: [
          for (var i = 0; i < 6; i++)
            Expanded(
              child: Container(
                margin: EdgeInsets.only(right: i < 5 ? 6 : 0),
                padding: const EdgeInsets.symmetric(vertical: 10),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _bad ? cs.error : (i == digits.length ? cs.primary : cs.outline), width: 1.5),
                ),
                child: FittedBox(child: Text(i < digits.length ? digits[i] : '', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700))),
              ),
            ),
        ]),
        // One real field under the boxes, so paste and the keyboard's
        // "code from message" suggestion work.
        Positioned.fill(
          child: Opacity(
            opacity: 0,
            child: TextField(
              key: const Key('verify-code-field'),
              controller: _code,
              focusNode: _codeFocus,
              autofocus: true,
              keyboardType: TextInputType.number,
              autofillHints: const [AutofillHints.oneTimeCode],
              inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
              enableInteractiveSelection: false,
              showCursor: false,
              onChanged: _onCodeChanged,
            ),
          ),
        ),
      ]),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Row(children: [
          TextButton(
            key: const Key('verify-resend'),
            onPressed: _resendLeft == 0 && !_busy && !_limited ? _send : null,
            child: Text(_resendLeft > 0 ? 'Resend in ${_resendLeft ~/ 60}:${(_resendLeft % 60).toString().padLeft(2, '0')}' : 'Resend code'),
          ),
        ]),
      ),
    ];
  }

  Widget _primary() {
    String label;
    VoidCallback? onTap;
    if (_step == _Step.done) {
      label = 'Done';
      onTap = () => Navigator.of(context).pop(true);
    } else if (_limited) {
      label = 'Close';
      onTap = () => Navigator.of(context).pop(false);
    } else if (_step == _Step.email) {
      label = _busy ? 'Sending…' : 'Send code';
      onTap = looksLikeEmail(_email.text) && !_busy ? _send : null;
    } else if (_refused) {
      label = 'Use a different email';
      onTap = _changeEmail;
    } else if (_needsNewCode) {
      label = _busy ? 'Sending…' : 'Send a new code';
      onTap = _busy ? null : _send;
    } else if (_retryVerify) {
      label = _busy ? 'Verifying…' : 'Try again';
      onTap = _busy || _code.text.length != 6 ? null : _verify;
    } else {
      label = _busy ? 'Verifying…' : 'Verify';
      onTap = _busy || _code.text.length != 6 ? null : _verify;
    }
    return FilledButton(
      key: const Key('verify-primary'),
      onPressed: onTap,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        if (_busy) const Padding(padding: EdgeInsets.only(right: 8), child: SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))),
        Flexible(child: Text(label)),
      ]),
    );
  }
}

/// Home's filled Verify email button (DAS-233): shown only while the shop has
/// no verified email, gone the moment a code is accepted. Home only, nothing
/// blocks on it.
class VerifyEmailButton extends StatelessWidget {
  const VerifyEmailButton({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([ContactEmailStatus.instance, ServiceStatus.instance]),
      builder: (context, _) {
        final status = ContactEmailStatus.instance;
        if (status.verified != false) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            FilledButton.icon(
              key: const Key('verify-email-button'),
              onPressed: () => showVerifyEmailSheet(context, initialEmail: status.suggestion),
              icon: const Icon(Icons.mail_outline),
              label: const Text('Verify email'),
            ),
            // Compact under a service banner (DAS-236): one line less, so Start billing stays in view.
            if (ServiceStatus.instance.bannerKind == null)
              Padding(
                padding: const EdgeInsets.only(top: 4, left: 4),
                child: Text('Optional. Takes a minute.', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ),
          ]),
        );
      },
    );
  }
}
