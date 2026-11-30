import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/features/invoice/models/invoice.dart';
import 'package:gst_bill_app/features/invoice/presentation/review_screen.dart';

/// DAS-207: opening a copy of a saved bill hands the server's "already saved"
/// issue (with the saved bill's id) to the caller's Already saved dialog.
Map<String, dynamic> _result(List<Map<String, dynamic>> issues) => {
      'invoice': {
        'seller_name': 'ACME',
        'seller_gstin': '09AAGCP8428E1Z7',
        'invoice_no': 'A-9',
        'invoice_date': '2026-08-01',
        'line_items': [],
        'totals': {'grand_total': 0},
      },
      'extraction_meta': {'source_image': '8/9.jpg', 'method': 'llm'},
      'issues': issues,
    };

Future<List<(String, int?)>> _open(
    WidgetTester tester, List<Map<String, dynamic>> issues,
    {bool withCallback = true}) async {
  final calls = <(String, int?)>[];
  final result = ExtractionResult.fromJson(_result(issues));
  await tester.binding.setSurfaceSize(const Size(800, 4000));
  await tester.pumpWidget(MaterialApp(
    home: Builder(
      builder: (context) => TextButton(
        onPressed: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => ReviewScreen(
            result: result,
            onDuplicate: withCallback ? (m, id) => calls.add((m, id)) : null,
          ),
        )),
        child: const Text('open'),
      ),
    ),
  ));
  await tester.tap(find.text('open'));
  for (var i = 0; i < 12; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
  return calls;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const dup = {
    'field': 'invoice_no',
    'severity': 'error',
    'message': 'Bill L006251 of 28 Nov 2026 is already saved.',
    'existing_invoice_id': 77,
  };

  testWidgets(
      'an already-saved issue with an id leaves the screen and hands it to the caller',
      (tester) async {
    final calls = await _open(tester, [dup]);
    expect(calls, [('Bill L006251 of 28 Nov 2026 is already saved.', 77)]);
    expect(find.text('Save invoice'), findsNothing);
  });

  testWidgets('an older stored issue with the sentence only hands over a null id (Discard, no View)', (tester) async {
    final calls = await _open(tester, [
      {...dup}..remove('existing_invoice_id'),
    ]);
    expect(calls, [('Bill L006251 of 28 Nov 2026 is already saved.', null)]);
  });

  testWidgets('another invoice_no error does not leave the screen', (tester) async {
    final calls = await _open(tester, [
      {...dup, 'message': 'Invoice number is missing.'}..remove('existing_invoice_id'),
    ]);
    expect(calls, isEmpty);
    expect(find.text('Save invoice'), findsOneWidget);
  });

  testWidgets('with no caller callback the screen stays', (tester) async {
    final calls = await _open(tester, [dup], withCallback: false);
    expect(calls, isEmpty);
    expect(find.text('Save invoice'), findsOneWidget);
  });
}
