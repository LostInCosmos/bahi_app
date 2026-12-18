import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/utils/format.dart';
import 'package:gst_bill_app/features/inventory/presentation/inventory_screen.dart';
import 'package:gst_bill_app/features/inventory/presentation/product_detail_screen.dart';

/// DAS-231: a medicine added by hand with its batch and expiry, another batch
/// of it, a name or a batch number that already exists.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

class _Server {
  final created = <Map<String, dynamic>>[];
  final batches = <Map<String, dynamic>>[];
  final stock = <Map<String, dynamic>>[];
  bool nameClash = false;
  bool batchClash = false;

  MockClient get client => MockClient((req) async {
        final path = req.url.path;
        if (path == '/inventory/products' && req.method == 'GET') {
          return _json([
            {'id': 1, 'name': 'Paracetamol 650 Tab', 'quantity_on_hand': 12, 'mrp': 100},
          ]);
        }
        if (path == '/inventory/products' && req.method == 'POST') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (nameClash) {
            return _json({'detail': 'Already exists', 'error': 'product_exists', 'product_id': 1, 'product_name': 'Paracetamol 650 Tab'}, 409);
          }
          created.add(body);
          return _json({
            'id': 9,
            'name': body['name'],
            'quantity_on_hand': body['quantity'],
            'batch_id': 42,
            'batch_no': body['batch_no'] ?? 'MANUAL-1',
            'expiry_date': body['expiry_date'],
            'mrp': body['mrp'],
          });
        }
        if (path == '/inventory/products/9/batches' || path == '/inventory/products/1/batches') {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          if (batchClash) {
            return _json({'detail': {'error': 'batch_exists', 'batch_id': 42, 'batch_no': body['batch_no']}}, 409);
          }
          batches.add(body);
          return _json({'batch_id': 43, 'batch_no': body['batch_no'], 'expiry_date': body['expiry_date'], 'mrp': body['mrp'] ?? 85, 'gst_pct': 12, 'quantity_on_hand': body['quantity']}, 201);
        }
        if (path.endsWith('/batches/42/add-stock')) {
          stock.add(jsonDecode(req.body) as Map<String, dynamic>);
          return _json({'batch_id': 42, 'batch_no': 'B2291', 'quantity_on_hand': 5, 'mrp': 85, 'gst_pct': 12});
        }
        if (path == '/inventory/products/1') {
          return _json({
            'id': 1,
            'name': 'Paracetamol 650 Tab',
            'total_quantity': 12,
            'batches': [
              {'id': 7, 'batch_no': 'B12', 'expiry_date': '2027-03-01', 'quantity_on_hand': 12, 'mrp': 100, 'gst_pct': 12, 'is_expired': false},
            ],
          });
        }
        return http.Response('no', 404);
      });
}

void main() {
  setUp(() => ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s');
  tearDown(() => ApiClient.instance.token = null);

  Future<void> inventory(WidgetTester tester, _Server s, Future<void> Function() body, {double scale = 1.0}) => http.runWithClient(() async {
        tester.view.physicalSize = const Size(390 * 2, 1800 * 2);
        tester.view.devicePixelRatio = 2;
        addTearDown(tester.view.reset);
        final key = GlobalKey<InventoryScreenState>();
        await tester.pumpWidget(MaterialApp(
          builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: w!),
          home: Scaffold(body: InventoryScreen(key: key)),
        ));
        await key.currentState!.refresh();
        await tester.pumpAndSettle();
        await body();
      }, () => s.client);

  Future<void> fillMedicine(WidgetTester tester) async {
    await tester.enterText(find.byKey(const ValueKey('new-product-name')), 'KALMEGH');
    await tester.enterText(find.byKey(const ValueKey('new-product-mrp')), '85');
    await tester.enterText(find.byKey(const ValueKey('new-product-gst')), '12');
    await tester.enterText(find.byKey(const ValueKey('new-product-batch')), 'B2291');
    await tester.enterText(find.byKey(const ValueKey('new-product-rate')), '60');
    await tester.tap(find.byKey(const ValueKey('date-expiry')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('new-product-unit')));
    await tester.tap(find.byKey(const ValueKey('new-product-unit')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('strip').last);
    await tester.pumpAndSettle();
  }

  testWidgets('Add medicine: batch, expiry and buying rate are sent; the sheet offers another batch, another medicine, Done', (tester) async {
    final s = _Server();
    await inventory(tester, s, () async {
      await tester.tap(find.byKey(const ValueKey('inventory-add-medicine')));
      await tester.pumpAndSettle();
      await fillMedicine(tester);
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      final sent = s.created.single;
      expect(sent['name'], 'KALMEGH');
      expect(sent['batch_no'], 'B2291');
      expect(sent['purchase_rate'], 60);
      expect(sent['quantity'], 0, reason: 'zero is fine');
      final d = DateTime.now();
      expect(sent['expiry_date'], isoDate(DateTime(d.year + 1, d.month, d.day)), reason: 'the picker started a year ahead');
      expect(find.textContaining('Saved KALMEGH: batch B2291'), findsOneWidget);
      expect(find.byKey(const ValueKey('medicine-another-batch')), findsOneWidget);
      expect(find.byKey(const ValueKey('medicine-another')), findsOneWidget);
      expect(find.byKey(const ValueKey('medicine-done')), findsOneWidget);

      // Another batch of it.
      await tester.tap(find.byKey(const ValueKey('medicine-another-batch')));
      await tester.pumpAndSettle();
      expect(find.text('Add batch · KALMEGH'), findsOneWidget);
      await tester.enterText(find.byKey(const ValueKey('batch-no')), 'B2305');
      await tester.enterText(find.byKey(const ValueKey('batch-qty')), '10');
      await tester.tap(find.widgetWithText(FilledButton, 'Save batch'));
      await tester.pumpAndSettle();
      expect(s.batches.single['batch_no'], 'B2305');
      expect(s.batches.single['quantity'], 10);
      expect(find.textContaining('Saved KALMEGH: batch B2305'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('medicine-done')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('medicine-done')), findsNothing);
    });
  });

  testWidgets('a name that exists is not created twice: the form offers to add a batch to it', (tester) async {
    final s = _Server()..nameClash = true;
    await inventory(tester, s, () async {
      await tester.tap(find.byKey(const ValueKey('inventory-add-medicine')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('new-product-name')), 'PARACETAMOL 650');
      await tester.enterText(find.byKey(const ValueKey('new-product-mrp')), '100');
      await tester.enterText(find.byKey(const ValueKey('new-product-gst')), '12');
      await tester.ensureVisible(find.byKey(const ValueKey('new-product-unit')));
      await tester.tap(find.byKey(const ValueKey('new-product-unit')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('tablet').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(find.text('Paracetamol 650 Tab is already in your stock.'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('new-product-add-batch')));
      await tester.pumpAndSettle();
      expect(find.text('Add batch · Paracetamol 650 Tab'), findsOneWidget);
      expect(tester.widget<TextField>(find.byKey(const ValueKey('batch-mrp'))).controller!.text, '100', reason: 'starts as the latest batch');
    });
  });

  testWidgets('a batch number the medicine has: say so, Add stock asks the quantity, Use a different number goes back', (tester) async {
    final s = _Server()..batchClash = true;
    await http.runWithClient(() async {
      tester.view.physicalSize = const Size(390 * 2, 1800 * 2);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: ProductDetailScreen(productId: 1)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('add-batch')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('batch-no')), 'B2291');
      await tester.enterText(find.byKey(const ValueKey('batch-qty')), '0');
      await tester.tap(find.widgetWithText(FilledButton, 'Save batch'));
      await tester.pumpAndSettle();
      expect(find.textContaining('already has batch B2291'), findsOneWidget);
      expect(find.byKey(const ValueKey('batch-different')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('batch-different')));
      await tester.pumpAndSettle();
      expect(find.textContaining('already has batch'), findsNothing);

      // Again, and this time add stock to that batch.
      await tester.tap(find.widgetWithText(FilledButton, 'Save batch'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('batch-add-stock')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('add-stock-qty')), '5');
      await tester.tap(find.widgetWithText(FilledButton, 'Add stock'));
      await tester.pumpAndSettle();
      expect(s.stock.single, {'quantity': 5});
      expect(find.byKey(const ValueKey('add-stock-qty')), findsNothing);
    }, () => s.client);
  });

  testWidgets('at 1.5x text Batch no. and Expiry stack, one under the other', (tester) async {
    final s = _Server();
    await inventory(tester, s, () async {
      await tester.tap(find.byKey(const ValueKey('inventory-add-medicine')));
      await tester.pumpAndSettle();
      final batch = tester.getTopLeft(find.byKey(const ValueKey('new-product-batch')));
      final expiry = tester.getTopLeft(find.byKey(const ValueKey('date-expiry')));
      expect(expiry.dx, batch.dx, reason: 'same left edge: stacked');
      expect(expiry.dy, greaterThan(batch.dy));
    }, scale: 1.5);
  });

  testWidgets('at normal text they sit side by side', (tester) async {
    final s = _Server();
    await inventory(tester, s, () async {
      await tester.tap(find.byKey(const ValueKey('inventory-add-medicine')));
      await tester.pumpAndSettle();
      final batch = tester.getTopLeft(find.byKey(const ValueKey('new-product-batch')));
      final expiry = tester.getTopLeft(find.byKey(const ValueKey('date-expiry')));
      expect(expiry.dy, batch.dy);
      expect(expiry.dx, greaterThan(batch.dx));
    });
  });
}
