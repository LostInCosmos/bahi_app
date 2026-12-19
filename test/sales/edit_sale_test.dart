import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/config/sale_edit.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_receipt_screen.dart';
import 'details_sheet.dart';

/// DAS-214: Edit sale. PUT /sales/{id} replaces the bill, so the app sends
/// the whole of it, each line with its batch and its discount in rupees, and
/// no date unless the shopkeeper picked one.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _sale({bool edited = false}) => {
      'id': 7,
      'sale_no': 'S-0142',
      'sale_date': '2026-12-02',
      'buyer_name': 'Ramesh',
      'buyer_phone': '9876543210',
      'payment_mode': 'online',
      'subtotal': 100,
      'total_cgst': 6,
      'total_sgst': 6,
      'grand_total': edited ? 190 : 112,
      'discount': {'type': 'amount', 'value': 5},
      'edited': edited,
      'edit_count': edited ? 1 : 0,
      'last_edited_at': edited ? '2026-12-03T10:00:00Z' : null,
      'original_grand_total': edited ? 112 : null,
      'line_items': [
        {
          'product_name': 'Pan 40',
          'product_batch_id': 31,
          'qty': 2,
          'rate': 50,
          'gst_pct': 12,
          'cgst_amount': 6,
          'sgst_amount': 6,
          'line_amount': 100,
          'discount': {'type': 'amount', 'value': 3},
          'discount_amount': 3,
        },
      ],
    };

class _Server {
  _Server({this.putStatus = 200, this.putBody});
  final int putStatus;
  final Object? putBody;
  Map<String, dynamic>? put;
  String? putKey;
  var edited = false;

  MockClient get client => MockClient((req) async {
        if (req.method == 'PUT' && req.url.path == '/sales/7') {
          put = jsonDecode(req.body) as Map<String, dynamic>;
          putKey = req.headers['Idempotency-Key'];
          if (putStatus == 200) edited = true;
          return _json(
              putBody ??
                  {
                    'sale_id': 7,
                    'sale_no': 'S-0142',
                    'grand_total': 190,
                    'total_discount': 8,
                    'oversold': [
                      {'product_batch_id': 31, 'product_name': 'Pan 40', 'requested': 2, 'available': 1, 'short_by': 1},
                    ],
                    'edited': true,
                    'edit_count': 1,
                  },
              putStatus);
        }
        if (req.url.path == '/sales/7') return _json(_sale(edited: edited));
        if (req.url.path == '/account') return _json({});
        return _json({'detail': 'unexpected ${req.url.path}'}, 404);
      });
}

Future<void> _open(WidgetTester tester, _Server server) async {
  await tester.binding.setSurfaceSize(const Size(800, 4000));
  await http.runWithClient(() async {
    await tester.pumpWidget(const MaterialApp(home: SaleReceiptScreen(saleId: 7)));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }, () => server.client);
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'token': 't'});
    ApiClient.instance.token = 't';
    kSaleEditEnabled = true;
  });
  tearDown(() => kSaleEditEnabled = const bool.fromEnvironment('SALE_EDIT'));

  test('the edit switch is off unless a build turns it on', () {
    expect(const bool.fromEnvironment('SALE_EDIT'), isFalse);
  });

  test('a line and a sale read their batch, rupee discount and edit marks', () {
    final s = SaleDetail.fromJson(_sale(edited: true));
    expect(s.lineItems.single.productBatchId, 31);
    expect(s.lineItems.single.toCartEntry()!.discount!.value, 3);
    expect(s.discount!.kind.wire, 'amount');
    expect(s.edited, isTrue);
    expect(s.originalGrandTotal, 112);
    expect(s.lastEditedAt, isNotNull);
    final old = SaleDetail.fromJson({..._sale(), 'edited': null, 'discount': null, 'edit_count': null});
    expect(old.edited, isFalse);
    expect(old.discount, isNull);
  });

  testWidgets('the Edit button is not there while the switch is off', (tester) async {
    kSaleEditEnabled = false;
    final server = _Server();
    await _open(tester, server);
    expect(find.text('Edit sale'), findsNothing);
  });

  testWidgets('Save changes sends the whole bill: batch, rupee discounts, no date', (tester) async {
    final server = _Server();
    await _open(tester, server);
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('receipt-edit')));
      await tester.pumpAndSettle();
    }, () => server.client);
    expect(find.text('Edit sale S-0142'), findsOneWidget);
    expect(find.textContaining('Ramesh'), findsOneWidget, reason: 'the bar names the buyer');
    expect(find.text('Save changes'), findsOneWidget);

    await http.runWithClient(() async {
      await tester.tap(find.text('Save changes'));
      await _settle(tester);
      await _settle(tester); // the receipt loads the sale again
    }, () => server.client);

    final body = server.put!;
    expect(body.containsKey('sale_date'), isFalse, reason: 'leaving the date out keeps it');
    expect(body['buyer_name'], 'Ramesh');
    expect(body['buyer_phone'], '9876543210');
    expect(body['payment_mode'], 'online');
    expect(body['discount'], {'type': 'amount', 'value': 5});
    final line = (body['line_items'] as List).single as Map;
    expect(line['product_batch_id'], 31);
    expect(line['qty'], 2);
    expect(line['discount'], {'type': 'amount', 'value': 3});
    expect(server.putKey, isNotNull);

    // Back on the receipt: marked as edited, with the old total.
    expect(find.text('Bill updated. Pan 40 went beyond stock; stock is now 0.'), findsOneWidget);
    expect(find.byKey(const ValueKey('receipt-edited')), findsOneWidget);
    expect(find.text('Was ₹112.00 before the edit'), findsOneWidget);
  });

  testWidgets('a date the server refuses shows under the date row and nothing is saved', (tester) async {
    final server = _Server(putStatus: 422, putBody: {
      'detail': {'error': 'date_outside_month', 'field': 'sale_date', 'message': 'A bill can only move within its own month.'}
    });
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('receipt-edit')));
    await tester.pumpAndSettle();
    await http.runWithClient(() async {
      await tester.tap(find.text('Save changes'));
      await _settle(tester);
    }, () => server.client);
    expect(find.text('A bill can only move within its own month.'), findsOneWidget);
    expect(find.text('Edit sale S-0142'), findsOneWidget, reason: 'still on the form, what was typed kept');
  });

  testWidgets('back asks "Discard changes?" only once something changed', (tester) async {
    final server = _Server();
    await _open(tester, server);
    Future<void> openForm() async {
      await http.runWithClient(() async {
        await tester.tap(find.byKey(const ValueKey('receipt-edit')));
        await tester.pumpAndSettle();
      }, () => server.client);
    }

    // Untouched: back leaves at once.
    await openForm();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsNothing);
    expect(find.text('Edit sale'), findsOneWidget, reason: 'back on the receipt');

    // Changed: back asks. Keep editing stays, Discard leaves, nothing saved.
    await openForm();
    await openDetails(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Ramesh'), 'Suresh');
    await tester.pump();
    await doneDetails(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Discard changes?'), findsOneWidget);
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Edit sale S-0142'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Edit sale S-0142'), findsNothing);
    expect(server.put, isNull);
  });
}
