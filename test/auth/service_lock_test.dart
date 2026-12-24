import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/auth/data/account_email_api.dart';
import 'package:gst_bill_app/features/auth/data/auth_api.dart';
import 'package:gst_bill_app/features/auth/data/service_status.dart';
import 'package:gst_bill_app/features/auth/models/account.dart';
import 'package:gst_bill_app/features/auth/widgets/service_banner.dart';
import 'package:gst_bill_app/features/auth/widgets/verify_email_sheet.dart';

/// The shop's service ending or locked (DAS-236): what the phone reads, the
/// banner, the refused-call sheet, and that none of it signs the shop out.

final _token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';

Map<String, dynamic> _account(Map<String, dynamic>? service) => {
      'tenant_name': 'Sharma',
      'email': 'asha@example.com',
      'business_type': 'medical',
      if (service != null) 'service': service,
    };

http.Response _json(Object body, [int status = 200]) => http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

const _ending = {'state': 'ending_soon', 'ends_at': '2026-12-28T10:00:00Z', 'days_left': 5, 'banner': true, 'message': 'x', 'contact': 'sales@dastavez.co.in'};
const _locked = {'state': 'locked', 'ends_at': null, 'days_left': null, 'banner': true, 'message': 'Subscription expired.', 'contact': 'sales@dastavez.co.in'};

Future<void> _show(WidgetTester tester, Widget child, {double scale = 1}) async {
  tester.view.physicalSize = const Size(360 * 2, 640 * 2);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
    home: Scaffold(body: ListView(padding: const EdgeInsets.all(12), children: [child, const SizedBox(height: 300)])),
  ));
  await tester.pump();
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    ApiClient.instance.token = _token;
    ServiceStatus.instance.reset();
    ContactEmailStatus.instance.reset();
  });
  tearDown(() => ApiClient.instance.token = null);

  group('what the phone reads', () {
    test('the service object, and a server without one reads as active', () {
      final a = AccountInfo.fromJson(_account(_ending));
      expect(a.service!.state, 'ending_soon');
      expect(a.service!.daysLeft, 5);
      expect(a.service!.banner, isTrue);
      expect(a.service!.endsAt, DateTime.utc(2026, 12, 28, 10));
      expect(a.service!.contact, 'sales@dastavez.co.in');
      expect(AccountInfo.fromJson(_account(null)).service, isNull);
    });

    test('banner kinds: none for active or a far end date, soon from 7 days, lock when locked', () {
      final s = ServiceStatus.instance;
      s.setFrom(AccountInfo.fromJson(_account({'state': 'active', 'contact': 'sales@dastavez.co.in'})));
      expect(s.bannerKind, isNull);
      s.setFrom(AccountInfo.fromJson(_account({..._ending, 'banner': false, 'days_left': 20})));
      expect(s.bannerKind, isNull);
      s.setFrom(AccountInfo.fromJson(_account(_ending)));
      expect(s.bannerKind, 'soon');
      s.setFrom(AccountInfo.fromJson(_account(_locked)));
      expect(s.bannerKind, 'lock');
      s.setFrom(AccountInfo.fromJson(_account(null)));
      expect(s.bannerKind, isNull);
    });

    test("another shop's token never sees the last shop's lock", () {
      ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account(_locked)));
      expect(ServiceStatus.instance.bannerKind, 'lock');
      ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":2}')).replaceAll('=', '')}.s';
      expect(ServiceStatus.instance.bannerKind, isNull);
    });

    test('the account read and the login answer both feed it', () async {
      final client = MockClient((req) async {
        if (req.url.path == '/account') return _json(_account(_ending));
        if (req.url.path == '/auth/login') return _json({'access_token': _token, 'account': _account(_locked)});
        return http.Response('no', 404);
      });
      await http.runWithClient(() async {
        await ApiClient.instance.getAccount();
        expect(ServiceStatus.instance.bannerKind, 'soon');
        await ApiClient.instance.login(email: 'a@b.com', password: 'x');
        expect(ServiceStatus.instance.bannerKind, 'lock');
      }, () => client);
    });
  });

  group('a refused paid call (402 service_locked)', () {
    test('tells the app the message, is not a sign-out, and the error still reaches the caller', () async {
      final client = MockClient((req) async => _json({'detail': {'error': 'service_locked', 'message': 'Subscription expired. Please renew by contacting sales at sales@dastavez.co.in.', 'contact': 'sales@dastavez.co.in'}}, 402));
      String? said;
      var signedOut = false;
      ApiClient.instance.onServiceLocked = (m) => said = m;
      ApiClient.instance.onSessionEnded = () => signedOut = true;
      addTearDown(() {
        ApiClient.instance.onServiceLocked = null;
        ApiClient.instance.onSessionEnded = null;
      });
      await http.runWithClient(() async {
        await expectLater(ApiClient.instance.postJson('/invoices/extract/7/retry', {}), throwsA(isA<ApiException>().having((e) => e.statusCode, 'status', 402)));
      }, () => client);
      expect(said, 'Subscription expired. Please renew by contacting sales at sales@dastavez.co.in.');
      expect(signedOut, isFalse);
      expect(ApiClient.instance.token, _token);
    });

    test('a 402 with another error code does not mark the shop locked', () async {
      final client = MockClient((req) async => _json({'detail': {'error': 'payment_required_elsewhere'}}, 402));
      var called = false;
      ApiClient.instance.onServiceLocked = (_) => called = true;
      addTearDown(() => ApiClient.instance.onServiceLocked = null);
      await http.runWithClient(() async {
        await expectLater(ApiClient.instance.postJson('/x', {}), throwsA(isA<ApiException>()));
      }, () => client);
      expect(called, isFalse);
    });

    test('lockedByRefusal turns the banner on at once', () {
      ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account({'state': 'active', 'contact': 'sales@dastavez.co.in'})));
      ServiceStatus.instance.lockedByRefusal();
      expect(ServiceStatus.instance.bannerKind, 'lock');
    });

    testWidgets('the sheet shows the server\'s sentence with Email sales and OK', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (c) => Scaffold(body: Center(child: FilledButton(onPressed: () => showServiceLockedSheet(c, 'Subscription expired. Please renew by contacting sales at sales@dastavez.co.in.'), child: const Text('go'))))),
      ));
      await tester.tap(find.text('go'));
      await tester.pumpAndSettle();
      expect(find.text('Subscription expired'), findsOneWidget);
      expect(find.byKey(const Key('service-locked-message')), findsOneWidget);
      expect(find.text('Email sales'), findsOneWidget);
      await tester.tap(find.byKey(const Key('service-sheet-ok')));
      await tester.pumpAndSettle();
      expect(find.text('Subscription expired'), findsNothing);
    });
  });

  group('the banner', () {
    for (final scale in [1.0, 1.5]) {
      testWidgets('ending soon: date, contact, Email sales, with Verify email below and no Optional line (${scale}x)', (tester) async {
        ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account(_ending)));
        ContactEmailStatus.instance.setFrom(AccountInfo.fromJson(_account(null)));
        await _show(tester, const Column(children: [ServiceBanner(), VerifyEmailButton()]), scale: scale);
        expect(find.textContaining('Your service ends on 28 December.'), findsOneWidget);
        expect(find.textContaining('sales@dastavez.co.in to renew'), findsOneWidget);
        expect(find.byKey(const Key('email-sales')), findsOneWidget);
        expect(find.byKey(const Key('verify-email-button')), findsOneWidget);
        expect(find.text('Optional. Takes a minute.'), findsNothing);
        // The banner is above the button.
        expect(tester.getTopLeft(find.byKey(const Key('service-banner'))).dy, lessThan(tester.getTopLeft(find.byKey(const Key('verify-email-button'))).dy));
      });

      testWidgets('locked: the contract words, and Verify email stays below it (${scale}x)', (tester) async {
        ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account(_locked)));
        ContactEmailStatus.instance.setFrom(AccountInfo.fromJson(_account(null)));
        await _show(tester, const Column(children: [ServiceBanner(), VerifyEmailButton()]), scale: scale);
        expect(find.textContaining('Subscription expired. Please renew by contacting sales at sales@dastavez.co.in.'), findsOneWidget);
        expect(find.byKey(const Key('verify-email-button')), findsOneWidget);
      });
    }

    testWidgets('verified shop: the banner alone, no Verify email button', (tester) async {
      ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account(_locked)));
      ContactEmailStatus.instance.setFrom(AccountInfo.fromJson({..._account(null), 'contact_email': 'asha@example.com', 'contact_email_verified_at': '2026-12-19T10:00:00Z'}));
      await _show(tester, const Column(children: [ServiceBanner(), VerifyEmailButton()]));
      expect(find.byKey(const Key('service-banner')), findsOneWidget);
      expect(find.byKey(const Key('verify-email-button')), findsNothing);
    });

    testWidgets('no banner for an active shop, so Verify email keeps its Optional line', (tester) async {
      ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account(null)));
      ContactEmailStatus.instance.setFrom(AccountInfo.fromJson(_account(null)));
      await _show(tester, const Column(children: [ServiceBanner(), VerifyEmailButton()]));
      expect(find.byKey(const Key('service-banner')), findsNothing);
      expect(find.text('Optional. Takes a minute.'), findsOneWidget);
    });

    testWidgets('"ends today" and Capture\'s note about photos while locked', (tester) async {
      ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account({..._ending, 'days_left': 0})));
      await _show(tester, const ServiceBanner(captureNote: true));
      expect(find.textContaining('Your service ends today.'), findsOneWidget);
      expect(find.byKey(const Key('service-capture-note')), findsNothing, reason: 'the note is for a locked shop');
      ServiceStatus.instance.setFrom(AccountInfo.fromJson(_account(_locked)));
      await tester.pump();
      expect(find.byKey(const Key('service-capture-note')), findsOneWidget);
    });
  });
}
