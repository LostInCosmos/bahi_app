import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/api/idempotency.dart';
import 'package:gst_bill_app/features/inventory/data/product_catalog.dart';
import 'package:gst_bill_app/features/sales/presentation/sales_screen.dart';

/// DAS-225: the sale's Idempotency-Key belongs to the cart, so a lost answer,
/// Back and Complete sale again cannot save the sale twice.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

const _detail = {
  'id': 1,
  'name': 'Paracetamol 500mg',
  'total_quantity': 40,
  'batches': [
    {'id': 10, 'batch_no': 'PARA-1', 'expiry_date': '2027-03-01', 'quantity_on_hand': 40, 'mrp': 100, 'gst_pct': 12, 'is_expired': false},
  ],
};

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';
  });
  tearDown(() => ApiClient.instance.token = null);

  test('a cart key keeps its value across edits only while a send is unanswered', () {
    final key = IdempotencyKey(keptAcrossEdits: true);
    final first = key.keyFor('one item');
    expect(key.keyFor('two items'), first);
    key.answered();
    expect(key.keyFor('two items'), isNot(first));
    final plain = IdempotencyKey();
    expect(plain.keyFor('one item'), isNot(plain.keyFor('two items')));
  });

  testWidgets('switching bills and back, or an edited bill, is the same key; another bill has its own', (tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1400 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final keys = <String?>[];
    var answer = 'lost';

    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pumpAndSettle();
    }

    Future<void> add() async {
      await tap(find.byKey(const ValueKey('bill-add-item')));
      await tap(find.descendant(
          of: find.widgetWithText(Card, 'Paracetamol 500mg'), matching: find.byIcon(Icons.add_circle_outline)));
      await tap(find.widgetWithText(FilledButton, 'Add'));
    }

    Future<void> complete() => tap(find.text('Complete sale'));

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesScreen())));
      await ProductCatalog.instance.refresh();
      await tester.pumpAndSettle();

      await add();
      await complete();
      await tap(find.byKey(const ValueKey('new-bill')));
      await tap(find.text('Bill 1'));
      await complete();
      expect(keys[1], keys[0], reason: 'the other tab was shown, the sale did not change');

      await add();
      answer = 'reused';
      await complete();
      expect(keys[2], keys[0], reason: 'an edited bill still asks under the unanswered key');
      expect(find.text('This sale may already be saved. Check Sales history before saving again.'), findsOneWidget);

      answer = 'lost';
      await complete();
      expect(keys[3], isNot(keys[0]), reason: 'the server answered, so this is a new attempt');

      await tap(find.byKey(const ValueKey('new-bill')));
      await add();
      await complete();
      expect(keys[4], isNot(keys[3]), reason: 'another bill never reuses a stored key');
    }, () => MockClient((req) async {
          final path = req.url.path;
          if (path == '/inventory/products') {
            return _json([
              {'id': 1, 'name': 'Paracetamol 500mg', 'quantity_on_hand': 40, 'mrp': 100},
            ]);
          }
          if (path == '/inventory/products/1') return _json(_detail);
          if (path != '/sales' || req.method != 'POST') return http.Response('no', 404);
          keys.add(req.headers['Idempotency-Key']);
          if (answer == 'lost') throw http.ClientException('Connection reset by peer', req.url);
          return _json({
            'detail': {'error': 'key_reused', 'message': 'x'}
          }, 422);
        }));
  });
}
