import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/sales/presentation/sales_history_screen.dart';

/// DAS-194 B: the search field on Sales history.

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json'});

Map<String, dynamic> _sale(int id, String buyer) => {
      'id': id,
      'sale_no': 'S-000$id',
      'sale_date': '2026-12-10',
      'buyer_name': buyer,
      'grand_total': 100,
    };

void main() {
  setUp(() => ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s');
  tearDown(() => ApiClient.instance.token = null);

  testWidgets('typing asks once after a pause; one letter asks nothing; clear goes back to the list', (tester) async {
    final qs = <String?>[];
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SalesHistoryScreen(loadOnOpen: true))));
      await tester.pumpAndSettle();
      expect(find.textContaining('Ramesh'), findsOneWidget);
      expect(find.textContaining('Meena'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('sales-search')), 'r');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(qs.length, 1, reason: 'one letter is no search: no new request');

      await tester.enterText(find.byKey(const ValueKey('sales-search')), 'ram');
      await tester.enterText(find.byKey(const ValueKey('sales-search')), 'rames');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(qs.last, 'rames', reason: 'one request after typing stopped');
      expect(qs.length, 2);
      expect(find.textContaining('Meena'), findsNothing);
      expect(find.byKey(const ValueKey('sales-found-line')), findsOneWidget);
      expect(find.text('1 bill found for “rames”, across all dates'), findsOneWidget);

      await tester.enterText(find.byKey(const ValueKey('sales-search')), 'zzzz');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('No bills match “zzzz”, across all dates.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('sales-search-clear')));
      await tester.pumpAndSettle();
      expect(qs.last, isNull);
      expect(find.textContaining('Meena'), findsOneWidget);
    }, () => MockClient((req) async {
          if (req.url.path != '/sales') return http.Response('no', 404);
          final q = req.url.queryParameters['q'];
          qs.add(q);
          if (q == null) return _json([_sale(1, 'Ramesh'), _sale(2, 'Meena')]);
          return _json([if ('ramesh'.contains(q)) _sale(1, 'Ramesh')]);
        }));
  });
}
