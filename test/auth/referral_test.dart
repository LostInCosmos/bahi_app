import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/navigation/app_routes.dart';
import 'package:gst_bill_app/features/auth/presentation/account_screen.dart';
import 'package:gst_bill_app/features/auth/presentation/login_screen.dart';
import 'package:gst_bill_app/features/auth/widgets/referral_card.dart';

/// DAS-230: the referral code asked at signup (never blocks it) and the shop's
/// own code on Account, with Copy and Share on WhatsApp.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

final _token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';

Map<String, dynamic> _account({String? code}) => {
      'tenant_name': 'Sharma Medical Store',
      'email': 's@example.com',
      'business_type': 'medical',
      if (code != null) 'referral_code': code,
    };

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  tearDown(() => ApiClient.instance.token = null);

  void tallPhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(390 * 2, 1800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
  }

  Future<void> signup(WidgetTester tester, {String code = ''}) async {
    await tester.pumpWidget(MaterialApp(
      home: const LoginScreen(),
      routes: {AppRoutes.home: (_) => const Scaffold(body: Text('HOME'))},
    ));
    await tester.tap(find.text('Sign up'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Shop / tenant name'), 'Sharma Medical Store');
    await tester.enterText(find.widgetWithText(TextField, 'Email'), 's@example.com');
    await tester.enterText(find.widgetWithText(TextField, 'Password'), 'secret123');
    if (code.isNotEmpty) await tester.enterText(find.byKey(const ValueKey('referral-code')), code);
    await tester.ensureVisible(find.byKey(const ValueKey('accept-terms')));
    await tester.tap(find.byKey(const ValueKey('accept-terms')));
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Create account'));
    await tester.tap(find.widgetWithText(FilledButton, 'Create account'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    // A new shop is offered the optional email step (DAS-233): skip it.
    if (find.byKey(const Key('verify-skip')).evaluate().isNotEmpty) await tester.tap(find.byKey(const Key('verify-skip')));
    await tester.pumpAndSettle();
  }

  Future<Map<String, dynamic>> runSignup(WidgetTester tester, String code, Map<String, dynamic> answer) async {
    tallPhone(tester);
    late Map<String, dynamic> sent;
    await http.runWithClient(() => signup(tester, code: code), () => MockClient((req) async {
          sent = jsonDecode(req.body) as Map<String, dynamic>;
          return _json({'access_token': _token, 'account': _account(code: 'K4PD-7M2'), ...answer});
        }));
    return sent;
  }

  testWidgets('a typed code is sent as typed, the server cleans it', (tester) async {
    final sent = await runSignup(tester, 'ramesh 4k7', {'referral': 'applied'});
    expect(sent['referral_code'], 'ramesh 4k7');
    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('Code not found, you can continue without it'), findsNothing);
  });

  testWidgets('no code typed: nothing sent, signup works', (tester) async {
    final sent = await runSignup(tester, '', {'referral': null});
    expect(sent.containsKey('referral_code'), isFalse);
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('a wrong code: signup still works and says so on the next screen', (tester) async {
    await runSignup(tester, 'WRONG', {'referral': 'not_found'});
    expect(find.text('HOME'), findsOneWidget);
    expect(find.text('Code not found, you can continue without it'), findsOneWidget);
  });

  testWidgets('an older server sends no referral fields: nothing breaks', (tester) async {
    tallPhone(tester);
    await http.runWithClient(() => signup(tester, code: 'ABC'), () => MockClient((req) async {
          return _json({'access_token': _token, 'account': _account()});
        }));
    expect(find.text('HOME'), findsOneWidget);
  });

  testWidgets('Account shows the shop\'s code above Shop details, Copy puts it on the clipboard', (tester) async {
    tallPhone(tester);
    ApiClient.instance.token = _token;
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('referral-own-code')), findsOneWidget);
      expect(find.text('K4PD-7M2'), findsOneWidget);
      expect(find.text('Share on WhatsApp'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Your referral code')).dy,
          lessThan(tester.getTopLeft(find.text('Shop details')).dy));
      await tester.tap(find.byKey(const ValueKey('referral-copy')));
      await tester.pumpAndSettle();
    }, () => MockClient((req) async => _json(_account(code: 'K4PD-7M2'))));
    expect(copied, 'K4PD-7M2');
  });

  testWidgets('no code from an older server: no card', (tester) async {
    tallPhone(tester);
    ApiClient.instance.token = _token;
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: AccountScreen()));
      await tester.pumpAndSettle();
      expect(find.text('Your referral code'), findsNothing);
      expect(find.text('Shop details'), findsOneWidget);
    }, () => MockClient((req) async => _json(_account())));
  });

  test('the share text carries the code and no link', () {
    final t = referralShareText('K4PD-7M2');
    expect(t, contains('K4PD-7M2'));
    expect(t.contains('http'), isFalse);
  });
}
