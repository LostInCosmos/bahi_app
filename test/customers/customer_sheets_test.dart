import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/customers/models/customer.dart';
import 'package:gst_bill_app/features/customers/widgets/customer_form_sheet.dart';
import 'package:gst_bill_app/features/customers/widgets/customer_picker_sheet.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// The customer sheets with the keyboard up, at normal and large text, and a
/// customer made with a phone another customer already has (DAS-232 parity).
http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _row(int id, String name, String phone) => {
      'id': id,
      'name': name,
      'phone': phone,
      'created_at': '2026-11-01T00:00:00Z',
      'sale_count': 2,
      'last_sale_date': '2026-12-01',
      'total_spent': 250.5,
    };

void main() {
  setUp(() => ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s');
  tearDown(() => ApiClient.instance.token = null);

  // A small phone: 360 x 640 dp, with 270 dp of keyboard.
  Future<void> phone(WidgetTester tester, {double scale = 1.0, bool keyboard = true}) async {
    tester.view.physicalSize = const Size(360 * 2, 640 * 2);
    tester.view.devicePixelRatio = 2;
    if (keyboard) tester.view.viewInsets = const FakeViewPadding(bottom: 540);
    addTearDown(tester.view.reset);
    addTearDown(tester.view.resetViewInsets);
    // ignore: unused_local_variable
    final _ = scale;
  }

  Future<void> show(WidgetTester tester, Widget sheet, {double scale = 1.0, void Function(Object?)? onResult}) async {
    await tester.pumpWidget(MaterialApp(
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                final r = await showModalBottomSheet<Object>(context: context, isScrollControlled: true, builder: (_) => sheet);
                onResult?.call(r);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  for (final scale in [1.0, 1.5]) {
    testWidgets('picker with the keyboard up at ${scale}x text: its list ends above the keyboard, nothing overflows', (tester) async {
      await phone(tester);
      await http.runWithClient(() async {
        await show(tester, const CustomerPickerSheet(), scale: scale);
        await tester.tap(find.byKey(const ValueKey('customer-search')));
        await tester.pumpAndSettle();
        const keyboardTop = (640 * 2 - 540) / 2;
        final sheet = tester.getRect(find.byType(CustomerPickerSheet));
        expect(sheet.bottom, lessThanOrEqualTo(640.0));
        final newBtn = tester.getRect(find.byKey(const ValueKey('customer-new')));
        expect(newBtn.bottom, lessThanOrEqualTo(keyboardTop), reason: 'New customer is above the keyboard');
        expect(tester.getRect(find.byType(ListView)).bottom, lessThanOrEqualTo(keyboardTop), reason: 'the list is not under the keyboard');
        expect(tester.takeException(), isNull);
      }, () => MockClient((req) async => _json([_row(1, 'Asha', '9876543210')])));
    });

    testWidgets('New customer with the keyboard up at ${scale}x text: Save can be reached', (tester) async {
      await phone(tester);
      await show(tester, const CustomerFormSheet(), scale: scale);
      await tester.tap(find.byKey(const ValueKey('customer-phone')));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Save'));
      await tester.pumpAndSettle();
      const keyboardTop = (640 * 2 - 540) / 2;
      expect(tester.getRect(find.text('Save')).bottom, lessThanOrEqualTo(keyboardTop));
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('a phone another customer already has: the shop is told and that customer is used', (tester) async {
    await phone(tester, keyboard: false);
    Object? result;
    await http.runWithClient(() async {
      await show(tester, const CustomerFormSheet(), onResult: (r) => result = r);
      await tester.enterText(find.byKey(const ValueKey('customer-name')), 'Rahul');
      await tester.enterText(find.byKey(const ValueKey('customer-phone')), '9876543210');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }, () => MockClient((req) async => _json(_row(1, 'Asha', '9876543210'), 201)));
    expect(find.text('That number already belongs to Asha. Using them.'), findsOneWidget);
    expect((result as Customer).name, 'Asha');
  });

  testWidgets('a new phone says nothing extra', (tester) async {
    await phone(tester, keyboard: false);
    await http.runWithClient(() async {
      await show(tester, const CustomerFormSheet());
      await tester.enterText(find.byKey(const ValueKey('customer-name')), 'Rahul');
      await tester.enterText(find.byKey(const ValueKey('customer-phone')), '9876500000');
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
    }, () => MockClient((req) async => _json(_row(2, 'Rahul', '9876500000'), 201)));
    expect(find.textContaining('already belongs'), findsNothing);
  });
}
