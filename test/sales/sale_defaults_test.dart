import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/inventory/models/product.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/presentation/sales_screen.dart';

/// DAS-229: "Save price and discount for next time" in the batch card.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

Map<String, dynamic> _batch(int id, {double? mrp}) => {
      'id': id,
      'batch_no': 'B$id',
      'expiry_date': '2027-03-01',
      'quantity_on_hand': 40,
      'mrp': mrp,
      'gst_pct': 12,
      'is_expired': false,
    };

class _Shop {
  _Shop({this.batches = const [], this.savedMrp, this.savedDiscount, this.masterMrp});
  final List<Map<String, dynamic>> batches;
  final double? savedMrp;
  final Map<String, dynamic>? savedDiscount;
  final double? masterMrp;
  final calls = <String>[];
  final bodies = <Map<String, dynamic>>[];

  http.Client get client => MockClient((req) async {
        if (req.url.path == '/inventory/products/1') {
          return _json({
            'id': 1,
            'name': 'Paracetamol 500mg',
            'total_quantity': 40,
            'batches': batches,
            'saved_mrp': savedMrp,
            'saved_discount': savedDiscount,
            'master_mrp': masterMrp,
          });
        }
        if (req.url.path == '/inventory/products/1/sale-defaults') {
          calls.add(req.method);
          if (req.method == 'PUT') bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
          return req.method == 'DELETE' ? http.Response('', 204) : _json({'saved_mrp': null, 'saved_discount': null});
        }
        return http.Response('no', 404);
      });
}

void main() {
  CartEntry? added;
  var shopNo = 0;

  setUp(() {
    added = null;
    SharedPreferences.setMockInitialValues({});
    // Another shop each test: the catalog holds details per session.
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":${++shopNo}}')).replaceAll('=', '')}.s';
  });
  tearDown(() => ApiClient.instance.token = null);

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1600 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final product = ProductSummary.fromJson({'id': 1, 'name': 'Paracetamol 500mg', 'quantity_on_hand': 40});
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: BatchPickerSheet(product: product, onAdd: (e) => added = e)),
    ));
    await tester.pumpAndSettle();
  }

  bool ticked(WidgetTester tester) => tester.widget<CheckboxListTile>(find.byKey(const ValueKey('remember-10'))).value!;

  testWidgets("the batch's own MRP wins over a remembered one; a remembered discount prefills; the tick is on", (tester) async {
    final shop = _Shop(batches: [_batch(10, mrp: 100)], savedMrp: 80, savedDiscount: {'type': 'percentage', 'value': 5}, masterMrp: 90);
    await http.runWithClient(() async {
      await open(tester);
      expect(find.widgetWithText(TextField, '100.00'), findsOneWidget);
      expect(find.widgetWithText(TextField, '5'), findsOneWidget);
      expect(ticked(tester), isTrue);
    }, () => shop.client);
  });

  testWidgets('a batch with no MRP starts from the remembered price', (tester) async {
    final shop = _Shop(batches: [_batch(10)], savedMrp: 80, masterMrp: 90);
    await http.runWithClient(() async {
      await open(tester);
      expect(find.widgetWithText(TextField, '80.00'), findsOneWidget);
      expect(ticked(tester), isTrue);
    }, () => shop.client);
  });

  testWidgets('the master list MRP is only a hint: the price stays empty, the tick is off', (tester) async {
    final shop = _Shop(batches: [_batch(10)], masterMrp: 90);
    await http.runWithClient(() async {
      await open(tester);
      expect(find.textContaining('Master list MRP ₹90.00'), findsOneWidget);
      expect(tester.widget<TextField>(find.widgetWithText(TextField, 'Price (incl. GST)')).controller!.text, isEmpty);
      expect(ticked(tester), isFalse);
    }, () => shop.client);
  });

  testWidgets('ticked: Add sends the price and discount to be remembered', (tester) async {
    final shop = _Shop(batches: [_batch(10, mrp: 100)]);
    await http.runWithClient(() async {
      await open(tester);
      await tester.enterText(find.widgetWithText(TextField, 'Discount on this item'), '10');
      await tester.tap(find.byKey(const ValueKey('remember-10')));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(added, isNotNull, reason: 'the line is added');
      expect(shop.calls, ['PUT']);
      expect(shop.bodies.single['mrp'], 100.0);
      expect(shop.bodies.single['discount'], {'type': 'percentage', 'value': 10.0});
    }, () => shop.client);
  });

  testWidgets('not ticked and nothing remembered: nothing is sent', (tester) async {
    final shop = _Shop(batches: [_batch(10, mrp: 100)]);
    await http.runWithClient(() async {
      await open(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(added, isNotNull);
      expect(shop.calls, isEmpty);
    }, () => shop.client);
  });

  testWidgets('unticking a remembered value and pressing Add forgets it', (tester) async {
    final shop = _Shop(batches: [_batch(10, mrp: 100)], savedDiscount: {'type': 'amount', 'value': 7});
    await http.runWithClient(() async {
      await open(tester);
      expect(ticked(tester), isTrue);
      await tester.tap(find.byKey(const ValueKey('remember-10')));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(shop.calls, ['DELETE']);
    }, () => shop.client);
  });

  testWidgets('a refused save leaves the line added and says the price was not saved', (tester) async {
    final shop = _Shop(batches: [_batch(10, mrp: 100)]);
    await http.runWithClient(() async {
      await open(tester);
      await tester.tap(find.byKey(const ValueKey('remember-10')));
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Add'));
      await tester.pumpAndSettle();
      expect(added, isNotNull);
    }, () => MockClient((req) async {
          if (req.url.path.endsWith('sale-defaults')) return _json({'detail': 'x'}, 500);
          return shop.client.get(req.url);
        }));
  });
}
