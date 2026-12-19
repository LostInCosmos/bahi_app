import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// DAS-232: customer, discount, paid by, date, doctor and GSTIN live in the
/// bill's details sheet, opened from the bar; Done closes it.
Future<void> openDetails(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('bill-details')));
  await tester.pumpAndSettle();
}

Future<void> doneDetails(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const ValueKey('bill-details-done')));
  await tester.tap(find.byKey(const ValueKey('bill-details-done')));
  await tester.pumpAndSettle();
}
