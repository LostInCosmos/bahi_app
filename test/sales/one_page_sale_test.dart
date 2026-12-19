import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_review_screen.dart';

import 'details_sheet.dart';

/// DAS-232: the bill is one page. Lines on top, a bar with the total and
/// Complete sale; everything else is in the details sheet the bar opens.
List<CartEntry> _cart() => [
      CartEntry(productBatchId: 1, productName: 'Paracetamol 500mg', batchNo: 'B12', qty: 2, rate: 100, gstPct: 12),
      CartEntry(productBatchId: 2, productName: 'Cough Syrup 100ml', batchNo: 'C7', qty: 1, rate: 85, gstPct: 12),
    ];

void main() {
  setUp(() => ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s');
  tearDown(() => ApiClient.instance.token = null);

  Future<void> open(WidgetTester tester, {List<CartEntry>? cart, double scale = 1.0}) async {
    tester.view.physicalSize = const Size(390 * 2, 800 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
      home: Scaffold(body: SaleReviewScreen(cart: cart ?? _cart())),
    ));
  }

  testWidgets('the page holds the lines and the bar, none of the form', (tester) async {
    await open(tester);
    expect(find.textContaining('Paracetamol 500mg × 2'), findsOneWidget);
    expect(find.byKey(const ValueKey('bill-total')), findsOneWidget);
    expect(find.text('₹285.00'), findsWidgets);
    expect(find.text('2 items · Cash · No customer'), findsOneWidget);
    for (final gone in ['Discount on whole sale', 'Paid by', 'Sale date', 'Prescribed by (optional)']) {
      expect(find.text(gone), findsNothing, reason: '$gone is in the sheet');
    }
    expect(find.text('Complete sale'), findsOneWidget);
  });

  testWidgets('the bar tells what the sheet holds: how it was paid, who, what was taken off', (tester) async {
    await open(tester);
    await openDetails(tester);
    await tester.tap(find.text('Online'));
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Discount on whole sale'), '5');
    await tester.enterText(find.widgetWithText(TextField, 'Buyer name (optional)'), 'Ravi');
    await tester.pump();
    await doneDetails(tester);
    expect(find.text('2 items · Online · Ravi · ₹5.00 off'), findsOneWidget);
  });

  testWidgets('what was typed in the sheet is still there when it is opened again', (tester) async {
    await open(tester);
    await openDetails(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Prescribed by (optional)'), 'Gupta');
    await doneDetails(tester);
    await openDetails(tester);
    expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Prescribed by (optional)')).controller!.text, 'Gupta');
  });

  testWidgets('a discount that cannot be applied: the bar says so and Complete is off', (tester) async {
    await open(tester);
    await openDetails(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Discount on whole sale'), '999');
    await tester.pump();
    await doneDetails(tester);
    expect(find.text('Fix the discount on the whole sale'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Complete sale')).onPressed, isNull);
  });

  testWidgets('an empty bill: Complete is off', (tester) async {
    await open(tester, cart: []);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Complete sale')).onPressed, isNull);
    expect(find.text('0 items · Cash · No customer'), findsOneWidget);
  });

  testWidgets('at 1.5x text the bar stacks: total, then Complete sale full width', (tester) async {
    await open(tester, scale: 1.5);
    final total = tester.getTopLeft(find.byKey(const ValueKey('bill-total')));
    final button = tester.getRect(find.widgetWithText(FilledButton, 'Complete sale'));
    expect(button.top, greaterThan(total.dy));
    expect(button.width, greaterThan(300), reason: 'full width, not squeezed beside the total');
    // and the sheet opens and scrolls to its last field
    await openDetails(tester);
    await tester.ensureVisible(find.byKey(const ValueKey('bill-details-done')));
    expect(find.byKey(const ValueKey('bill-details-done')), findsOneWidget);
  });

  testWidgets('with the keyboard up the field being typed in stays above it', (tester) async {
    await open(tester);
    await openDetails(tester);
    // 300 logical px of keyboard
    tester.view.viewInsets = const FakeViewPadding(bottom: 600);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    final doctor = find.widgetWithText(TextField, 'Prescribed by (optional)');
    await tester.ensureVisible(doctor);
    await tester.tap(doctor);
    await tester.pumpAndSettle();
    final bottom = tester.getBottomLeft(doctor).dy;
    const keyboardTop = (800 * 2 - 600) / 2;
    expect(bottom, lessThanOrEqualTo(keyboardTop), reason: 'the keyboard must not cover the field');
  });
}
