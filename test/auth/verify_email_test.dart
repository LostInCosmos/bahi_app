import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/auth/data/account_email_api.dart';
import 'package:gst_bill_app/features/auth/models/account.dart';
import 'package:gst_bill_app/features/auth/presentation/account_screen.dart';
import 'package:gst_bill_app/features/auth/widgets/verify_email_sheet.dart';

/// DAS-233: the shop verifies its email with a one-time code. A fake server
/// stands in for the routes: nothing is ever mailed.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

final _token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';

/// What the fake server does to the next verify call.
class _Fake {
  http.Response Function(Map<String, dynamic> body)? verify;
  http.Response Function(Map<String, dynamic> body)? send;
  http.Response Function()? mail;
  int mailCalls = 0;
  bool offline = false;
  final sent = <String>[];
  final verified = <String>[];

  MockClient client() => MockClient((req) async {
        if (offline) throw http.ClientException('no network');
        final body = req.body.isEmpty ? <String, dynamic>{} : jsonDecode(req.body) as Map<String, dynamic>;
        switch (req.url.path) {
          case '/account/email/code':
            sent.add(body['email'] as String);
            return send?.call(body) ?? _json({'sent': true, 'queued': true, 'expires_in': 600, 'resend_after': 60});
          case '/account/email/verify':
            verified.add(body['code'] as String);
            return verify?.call(body) ?? _json({'email': body['email'], 'verified_at': '2026-12-19T10:00:00Z'});
          case '/account/email/mail':
            mailCalls++;
            return mail?.call() ?? _json({'status': 'sent', 'message': null});
          case '/account':
            return _json({'tenant_name': 'Sharma', 'email': 'asha@example.com', 'business_type': 'medical'});
        }
        return http.Response('no', 404);
      });
}

Future<void> _open(WidgetTester tester, _Fake fake, {String initial = 'asha@example.com', String? current, bool signup = false, double scale = 1, double keyboard = 0}) async {
  tester.view.physicalSize = const Size(360 * 2, 640 * 2);
  tester.view.devicePixelRatio = 2;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 2);
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
    home: Builder(
      builder: (c) => Scaffold(
        body: Center(
          child: FilledButton(
            onPressed: () => showVerifyEmailSheet(c, initialEmail: initial, currentEmail: current, signup: signup),
            child: const Text('open'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
}

Future<void> _sendCode(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('verify-primary')));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _type(WidgetTester tester, String digits) async {
  await tester.enterText(find.byKey(const Key('verify-code-field')), digits);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiClient.instance.token = _token;
    ContactEmailStatus.instance.reset();
  });
  tearDown(() => ApiClient.instance.token = null);

  testWidgets('email prefilled, code sent, 6 digits auto-submit, success closes and the status flips', (tester) async {
    final fake = _Fake();
    await http.runWithClient(() async {
      await _open(tester, fake);
      expect(find.widgetWithText(TextField, 'asha@example.com'), findsOneWidget);
      expect(find.text('Verify your email'), findsOneWidget);
      await _sendCode(tester);
      expect(fake.sent, ['asha@example.com']);
      expect(find.text('Enter the code'), findsOneWidget);
      expect(find.text('Resend in 1:00'), findsOneWidget);
      await _type(tester, '482913'); // no Verify tap: it auto-submits
      expect(fake.verified, ['482913']);
      expect(find.text('Email verified'), findsOneWidget);
      expect(ContactEmailStatus.instance.verified, isTrue);
      expect(ContactEmailStatus.instance.email, 'asha@example.com');
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
      expect(find.text('Email verified'), findsNothing);
    }, fake.client);
  });

  testWidgets('a bad address is caught before sending and Send code stays off', (tester) async {
    final fake = _Fake();
    await http.runWithClient(() async {
      await _open(tester, fake, initial: 'asha@');
      expect(find.text('Enter a full email, like name@shop.com.'), findsOneWidget);
      expect(tester.widget<FilledButton>(find.byKey(const Key('verify-primary'))).onPressed, isNull);
      expect(fake.sent, isEmpty);
    }, fake.client);
  });

  testWidgets('wrong code shows the tries left and boxes clear their message on the next digit', (tester) async {
    final fake = _Fake()..verify = (_) => _json({'detail': {'error': 'wrong_code', 'tries_left': 3}}, 422);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await _type(tester, '111111');
      expect(find.text('That code is not right. 3 tries left.'), findsOneWidget);
      await _type(tester, '11111');
      expect(find.byKey(const Key('verify-message')), findsNothing);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('a first expiry says so and offers a new code; a second send that still expires shows the generic refusal', (tester) async {
    final fake = _Fake()..verify = (_) => _json({'detail': {'error': 'code_expired'}}, 410);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await _type(tester, '123456');
      expect(find.text('That code is not valid any more. Check your inbox, the email we sent may say what to do, or send a new code.'), findsOneWidget);
      expect(find.text('Send a new code'), findsOneWidget);
      await tester.tap(find.byKey(const Key('verify-primary')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(fake.sent.length, 2);
      await _type(tester, '654321');
      expect(find.text('We could not use this email. Try a different one.'), findsOneWidget);
      expect(find.text('Use a different email'), findsOneWidget);
      expect(find.textContaining('expired'), findsNothing);
      await tester.tap(find.text('Use a different email'));
      await tester.pump();
      expect(find.text('Verify your email'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('the 5-try lock shows the generic refusal, whatever the reason', (tester) async {
    final fake = _Fake()..verify = (_) => _json({'detail': {'error': 'too_many_tries', 'retry_after': 600}}, 429);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await _type(tester, '123456');
      expect(find.text('We could not use this email. Try a different one.'), findsOneWidget);
      expect(find.text('Use a different email'), findsOneWidget);
      expect(find.textContaining('wrong tries'), findsNothing);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('email in use (409 at verify) shows the generic refusal and goes back to the email step', (tester) async {
    final fake = _Fake()..verify = (_) => _json({'detail': {'error': 'email_in_use'}}, 409);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await _type(tester, '123456');
      expect(find.text('We could not use this email. Try a different one.'), findsOneWidget);
      expect(find.textContaining('another shop'), findsNothing);
      await tester.tap(find.text('Use a different email'));
      await tester.pump();
      expect(find.text('Verify your email'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'asha@example.com'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('email_unavailable (503) on send and on verify shows the could-not-send copy and lets the shop retry', (tester) async {
    const copy = 'We could not send the email right now. Try again in a little while.';
    final fake = _Fake()..send = (_) => _json({'detail': {'error': 'email_unavailable'}}, 503);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      expect(find.text(copy), findsOneWidget);
      expect(find.text('Verify your email'), findsOneWidget);
      // Back up: the send works, the verify answers 503.
      fake.send = null;
      fake.verify = (_) => _json({'detail': {'error': 'email_unavailable'}}, 503);
      await _sendCode(tester);
      await _type(tester, '123456');
      expect(find.text(copy), findsOneWidget);
      expect(find.byKey(const Key('verify-code-field')), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('a queued code is "being sent" until the resend wait ends, then one check says it went out', (tester) async {
    final fake = _Fake();
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      expect(find.text('We are sending your 6-digit code to asha@example.com.'), findsOneWidget);
      expect(fake.mailCalls, 0);
      await tester.pump(const Duration(seconds: 61));
      expect(fake.mailCalls, 1);
      expect(find.text('We sent a 6-digit code to asha@example.com.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 120));
      expect(fake.mailCalls, 1);
    }, fake.client);
  });

  testWidgets('a dropped mail (asked once when the wait ends) shows the try-tomorrow line and only Close', (tester) async {
    final fake = _Fake()..mail = (() => _json({'status': 'failed', 'message': 'We could not send the email. Try again tomorrow.'}));
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await tester.pump(const Duration(seconds: 61));
      expect(find.text('We could not send the email. Try again tomorrow.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Close'), findsOneWidget);
      expect(find.text('Resend code'), findsOneWidget);
      expect(tester.widget<TextButton>(find.byKey(const Key('verify-resend'))).onPressed, isNull);
      await tester.pump(const Duration(seconds: 120));
      expect(fake.mailCalls, 1);
    }, fake.client);
  });

  testWidgets('a still-queued mail at the end of the wait changes nothing and lets the shop resend', (tester) async {
    final fake = _Fake()..mail = (() => _json({'status': 'queued', 'message': null}));
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await tester.pump(const Duration(seconds: 61));
      expect(find.text('We are sending your 6-digit code to asha@example.com.'), findsOneWidget);
      expect(tester.widget<TextButton>(find.byKey(const Key('verify-resend'))).onPressed, isNotNull);
    }, fake.client);
  });

  testWidgets('mail_limit_reached on send shows the server line, Close only, no retry', (tester) async {
    final fake = _Fake()
      ..send = (_) => _json({'detail': {'error': 'mail_limit_reached', 'message': 'We could not send the email. Try again tomorrow.'}}, 503);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      expect(find.text('We could not send the email. Try again tomorrow.'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Close'), findsOneWidget);
      expect(find.text('Send code'), findsNothing);
      expect(fake.sent.length, 1);
    }, fake.client);
  });

  testWidgets('a 410 at verify asks once whether the mail was dropped; if so, try tomorrow replaces "not valid any more"', (tester) async {
    final fake = _Fake()
      ..verify = ((_) => _json({'detail': {'error': 'code_expired'}}, 410))
      ..mail = (() => _json({'status': 'failed', 'message': 'We could not send the email. Try again tomorrow.'}));
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await _type(tester, '123456');
      expect(fake.mailCalls, 1);
      expect(find.text('We could not send the email. Try again tomorrow.'), findsOneWidget);
      expect(find.textContaining('not valid any more'), findsNothing);
      expect(find.widgetWithText(FilledButton, 'Close'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('a 410 with a mail that did go out keeps the expired wording and offers a new code', (tester) async {
    final fake = _Fake()..verify = ((_) => _json({'detail': {'error': 'code_expired'}}, 410));
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      await _type(tester, '123456');
      expect(fake.mailCalls, 1);
      expect(find.textContaining('not valid any more'), findsOneWidget);
      expect(find.text('Send a new code'), findsOneWidget);
      await tester.pump(const Duration(seconds: 61));
    }, fake.client);
  });

  testWidgets('hourly limit on send says when to retry and only offers Close', (tester) async {
    final fake = _Fake()..send = (_) => _json({'detail': {'error': 'too_many', 'retry_after': 3120}}, 429);
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      expect(find.text('Too many codes requested. Try again in 52 minutes.'), findsOneWidget);
      expect(find.text('Close'), findsWidgets);
      expect(find.widgetWithText(FilledButton, 'Close'), findsOneWidget);
    }, fake.client);
  });

  testWidgets('network errors keep the typed email and the typed code', (tester) async {
    final fake = _Fake()..offline = true;
    await http.runWithClient(() async {
      await _open(tester, fake);
      await _sendCode(tester);
      expect(find.text('Could not reach the server. Check your connection and try again.'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'asha@example.com'), findsOneWidget);
      fake.offline = false;
      await _sendCode(tester);
      fake.offline = true;
      await _type(tester, '482913');
      expect(find.text('Could not reach the server. Your code is still here.'), findsOneWidget);
      expect(find.text('Try again'), findsOneWidget);
      fake.offline = false;
      await tester.tap(find.text('Try again'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Email verified'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 1600));
      await tester.pumpAndSettle();
    }, fake.client);
  });

  testWidgets('signup shows Skip for now, which closes without verifying', (tester) async {
    final fake = _Fake();
    await http.runWithClient(() async {
      await _open(tester, fake, signup: true);
      expect(find.textContaining('later from Home or Account'), findsOneWidget);
      await tester.tap(find.byKey(const Key('verify-skip')));
      await tester.pumpAndSettle();
      expect(find.text('Verify your email'), findsNothing);
      expect(fake.sent, isEmpty);
    }, fake.client);
  });

  testWidgets('at signup, success waits for Done (no auto-close)', (tester) async {
    final fake = _Fake();
    await http.runWithClient(() async {
      await _open(tester, fake, signup: true);
      await _sendCode(tester);
      await _type(tester, '482913');
      await tester.pump(const Duration(seconds: 3));
      expect(find.text('Email verified'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Email verified'), findsNothing);
    }, fake.client);
  });

  testWidgets('change email: shows the current one and an empty New email field', (tester) async {
    final fake = _Fake();
    await http.runWithClient(() async {
      await _open(tester, fake, initial: '', current: 'asha@example.com');
      expect(find.text('Change verified email'), findsOneWidget);
      expect(find.textContaining('Current: asha@example.com'), findsOneWidget);
      expect(find.text('New email'), findsOneWidget);
    }, fake.client);
  });

  for (final scale in [1.0, 1.5]) {
    testWidgets('keyboard up at ${scale}x text: the code step and its button stay above the keyboard', (tester) async {
      final fake = _Fake();
      await http.runWithClient(() async {
        await _open(tester, fake, scale: scale, keyboard: 270);
        expect(tester.getBottomLeft(find.byKey(const Key('verify-primary'))).dy, lessThanOrEqualTo(640.0 - 270 + 0.5)); // email step
        await _sendCode(tester);
        await _type(tester, '48');
        expect(tester.takeException(), isNull);
        const kbTop = 640.0 - 270;
        expect(tester.getBottomLeft(find.byKey(const Key('verify-primary'))).dy, lessThanOrEqualTo(kbTop + 0.5));
        expect(tester.getTopLeft(find.byKey(const Key('verify-code-field'))).dy, greaterThanOrEqualTo(0));
        await tester.pump(const Duration(seconds: 61));
      }, fake.client);
    });
  }

  testWidgets('Home button shows only while the account says unverified, and goes the moment a code is accepted', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: VerifyEmailButton())));
    expect(find.byKey(const Key('verify-email-button')), findsNothing); // account not read yet
    ContactEmailStatus.instance.setFrom(AccountInfo(tenantName: 'S', email: 'asha@example.com', businessType: 'medical'));
    await tester.pump();
    expect(find.byKey(const Key('verify-email-button')), findsOneWidget);
    expect(find.text('Optional. Takes a minute.'), findsOneWidget);
    ContactEmailStatus.instance.setVerified('asha@example.com', DateTime.utc(2026, 12, 19));
    await tester.pump();
    expect(find.byKey(const Key('verify-email-button')), findsNothing);
    // Another shop signing in sees nothing until its own account is read.
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":2}')).replaceAll('=', '')}.s';
    ContactEmailStatus.instance.setFrom(AccountInfo(tenantName: 'S', email: 'x@y.in', businessType: 'medical'));
    await tester.pump();
    expect(find.byKey(const Key('verify-email-button')), findsOneWidget);
  });

  test('the account reads the contact email and its date; a server without them reads as unverified', () {
    final on = AccountInfo.fromJson({'tenant_name': 'S', 'email': 'a@b.in', 'contact_email': 'c@d.in', 'contact_email_verified_at': '2026-12-19T10:00:00Z'});
    expect(on.contactEmail, 'c@d.in');
    expect(on.contactEmailVerified, isTrue);
    final off = AccountInfo.fromJson({'tenant_name': 'S', 'email': 'a@b.in'});
    expect(off.contactEmailVerified, isFalse);
  });

  testWidgets('Account row: Verify email while not verified; the address, date and Change once verified', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1600 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    var verified = false;
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('verify-email-account')), findsOneWidget);
      expect(find.byKey(const Key('change-email')), findsNothing);
      verified = true;
      ContactEmailStatus.instance.setVerified('asha@example.com', DateTime.utc(2026, 12, 19, 10));
      await tester.pump();
      expect(find.byKey(const Key('verify-email-account')), findsNothing);
      expect(find.text('Verified on 19 Dec 2026'), findsOneWidget);
      expect(find.byKey(const Key('change-email')), findsOneWidget);
    }, () => MockClient((req) async => _json({
          'tenant_name': 'Sharma',
          'email': 'asha@example.com',
          'business_type': 'medical',
          if (verified) 'contact_email': 'asha@example.com',
        })));
  });
}
