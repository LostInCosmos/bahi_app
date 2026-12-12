import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/dashboard/models/day_view.dart';
import 'package:gst_bill_app/features/dashboard/models/profit_items.dart';
import 'package:gst_bill_app/features/dashboard/presentation/day_screen.dart';
import 'package:gst_bill_app/features/dashboard/presentation/profit_screen.dart';

/// DAS-222: the Day page's profit tile and the medicine list behind it, as
/// the web's profitItems.test.js and ProfitScreen (bahi_dashboard e851a8a).

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json'});

final _today = DateTime(2026, 12, 13, 15);

Map<String, dynamic> _row(String name, {num qty = 1, num? rate, num? mrp, num? profit, String unit = 'pack'}) =>
    {'product_name': name, 'batch_no': 'B1', 'unit': unit, 'qty': qty, 'purchase_rate': rate, 'mrp': mrp, 'profit': profit};

class _Server {
  _Server({this.items, this.status = 200, this.profit = 1419, this.missing = 2});
  final List<Map<String, dynamic>>? items;
  int status;
  final num? profit;
  final int missing;
  final asked = <String>[];

  MockClient get client => MockClient((req) async {
        asked.add('${req.url.path}?${req.url.query}');
        switch (req.url.path) {
          case '/sales/summary':
            return _json({
              'days': [],
              'totals': {
                'sales_count': 1,
                'sales_total': 1000,
                'purchases_count': 0,
                'purchases_total': 0,
                if (profit != null) 'profit': profit,
                'profit_lines_missing': missing,
              }
            });
          case '/sales':
            return _json([
              {'id': 1, 'sale_no': 'S-1', 'sale_date': '2026-12-13T00:00:00', 'grand_total': 1000, 'edited': false}
            ]);
          case '/invoices':
            return _json(<Object>[]);
          case '/sales/day-items':
            if (status != 200) return _json({'detail': 'nope'}, status);
            final all = items ?? [];
            final q = req.url.queryParameters;
            final limit = int.parse(q['limit']!);
            final offset = int.parse(q['offset']!);
            return _json({
              'total': all.length,
              'limit': limit,
              'offset': offset,
              'items': all.skip(offset).take(limit).toList(),
            });
        }
        return _json({'detail': 'unexpected ${req.url.path}'}, 404);
      });
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _pump(WidgetTester tester, _Server server, Widget home) async {
  await tester.binding.setSurfaceSize(const Size(420, 1800));
  await http.runWithClient(() async {
    await tester.pumpWidget(MaterialApp(home: home));
    await _settle(tester);
  }, () => server.client);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'token': 't'});
    ApiClient.instance.token = 't';
    kDayProfitShown = true;
  });
  tearDown(() => kDayProfitShown = false);

  test('the switch is off unless a build turns it on', () {
    expect(const bool.fromEnvironment('DAY_PROFIT'), isFalse);
  });

  test('the profit tile is off unless a build turns it on', () {
    kDayProfitShown = false;
    final s = DaySummary.fromSummary({
      'totals': {'profit': 5, 'profit_lines_missing': 2}
    })!;
    expect(s.profit, isNull);
    expect(s.profitMissing, 0);
  });

  group('ProfitPage (the web profitItems.test.js)', () {
    final row = _row('DOLO 650 TAB', qty: 10, rate: 21, mrp: 33, profit: 120);
    test('reads a page', () {
      final p = ProfitPage.fromJson({'items': [row], 'total': 38, 'limit': 10, 'offset': 10})!;
      expect(p.total, 38);
      expect(p.limit, 10);
      expect(p.offset, 10);
      final r = p.items.single;
      expect([r.name, r.batchNo, r.loose, r.qty, r.purchaseRate, r.mrp, r.profit], ['DOLO 650 TAB', 'B1', false, 10, 21, 33, 120]);
    });
    test('keeps a missing rate, MRP or profit as null', () {
      final r = ProfitPage.fromJson({
        'items': [_row('X', mrp: 22)],
        'total': 1
      })!.items.single;
      expect(r.purchaseRate, isNull);
      expect(r.profit, isNull);
    });
    test('is null for an answer it cannot read', () {
      expect(ProfitPage.fromJson(null), isNull);
      expect(ProfitPage.fromJson(<String, dynamic>{}), isNull);
    });
    test('falls back to the item count when total is missing', () {
      expect(ProfitPage.fromJson({'items': [row]})!.total, 1);
    });
    test('counts 1-based pages', () {
      ProfitPage p(int total, int offset) => ProfitPage(items: const [], total: total, limit: 10, offset: offset);
      expect(p(38, 0).position, (1, 4));
      expect(p(38, 30).position, (4, 4));
      expect(p(0, 0).position, (1, 1));
    });
    test('row text: sold, rate, MRP and why a row has no margin', () {
      expect(const ProfitRow(name: 'a', qty: 10).soldText, '10');
      expect(const ProfitRow(name: 'a', qty: 5, loose: true).soldText, '5 loose');
      expect(const ProfitRow(name: 'a', qty: 2.5).soldText, '2.50');
      expect(const ProfitRow(name: 'a', qty: 1, purchaseRate: 21).rateText, '₹21.00');
      expect(const ProfitRow(name: 'a', qty: 1).rateText, '—');
      expect(const ProfitRow(name: 'a', qty: 1).mrpText, '—');
      expect(const ProfitRow(name: 'a', qty: 1, purchaseRate: 1, mrp: 2, profit: 5).missingReason, isNull);
      expect(const ProfitRow(name: 'a', qty: 1, mrp: 22).missingReason, 'No purchase rate');
      expect(const ProfitRow(name: 'a', qty: 1, purchaseRate: 10).missingReason, 'No MRP');
    });
    test('the margin the server sends is (MRP - rate) x qty over the counted rows', () {
      // The phone shows the server's figures; this is the check the Manager asked for.
      const rows = [
        (qty: 3, rate: 19.53, mrp: 31.5),
        (qty: 6, rate: 40.92, mrp: 66.0),
        (qty: 5, rate: 69.44, mrp: 112.0),
      ];
      final margin = rows.fold<double>(0, (a, r) => a + (r.mrp - r.rate) * r.qty);
      expect(margin.round(), 36 + 150 + 213);
    });
  });

  testWidgets('the Day tile: profit above the other tiles, the missing-rate line, opens the list', (tester) async {
    final server = _Server(items: [_row('AZEE 500 TAB', qty: 3, rate: 19.53, mrp: 31.5, profit: 35.91)]);
    await _pump(tester, server, DayScreen(date: '2026-12-13', now: _today));
    expect(find.text('Profit · margin at MRP, before discounts'), findsOneWidget);
    expect(find.text('₹1,419'), findsOneWidget);
    expect(find.text('Tap to see each medicine'), findsOneWidget);
    expect(find.text('2 items have no purchase rate and are not counted'), findsOneWidget);
    final profitY = tester.getTopLeft(find.byKey(const ValueKey('day-profit-tile'))).dy;
    final purchasesY = tester.getTopLeft(find.text('Purchases')).dy;
    expect(profitY, lessThan(purchasesY), reason: 'above the other tiles');
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('day-profit-tile')));
      await _settle(tester);
    }, () => server.client);
    expect(find.text('Profit · Today'), findsOneWidget);
    expect(find.text('AZEE 500 TAB'), findsOneWidget);
  });

  testWidgets('one missing item reads singular', (tester) async {
    await _pump(tester, _Server(missing: 1), DayScreen(date: '2026-12-13', now: _today));
    expect(find.text('1 item has no purchase rate and is not counted'), findsOneWidget);
  });

  testWidgets('no missing item: no warning line', (tester) async {
    await _pump(tester, _Server(missing: 0), DayScreen(date: '2026-12-13', now: _today));
    expect(find.byKey(const ValueKey('day-profit-tile')), findsOneWidget);
    expect(find.byKey(const ValueKey('day-profit-missing')), findsNothing);
  });

  testWidgets('the server sends no profit: no tile', (tester) async {
    await _pump(tester, _Server(profit: null), DayScreen(date: '2026-12-13', now: _today));
    expect(find.byKey(const ValueKey('day-profit-tile')), findsNothing);
  });

  testWidgets('no tile while the switch is off', (tester) async {
    kDayProfitShown = false;
    await _pump(tester, _Server(), DayScreen(date: '2026-12-13', now: _today));
    expect(find.byKey(const ValueKey('day-profit-tile')), findsNothing);
  });

  testWidgets('the list: total, rows, a row with no purchase rate, pager 1 of 2 and Next', (tester) async {
    final items = [
      for (var i = 0; i < 9; i++) _row('MED ${i + 1}', qty: 2, rate: 10, mrp: 20, profit: 20),
      _row('MONTEK LC TAB', qty: 3, mrp: 146.5),
      _row('ORS SACHET', qty: 3, mrp: 89),
      _row('PAN 40 TAB', qty: 5, rate: 33.79, mrp: 54.5, profit: 103.55),
    ];
    final server = _Server(items: items);
    await _pump(tester, server, ProfitScreen(date: '2026-12-13', now: _today));
    expect(find.text('Profit · Today'), findsOneWidget);
    expect(find.text('Margin at MRP, before discounts'), findsOneWidget);
    expect(find.text('₹1,419'), findsOneWidget);
    expect(find.text('2 items have no purchase rate and are not counted'), findsOneWidget);
    expect(find.text('Page 1 of 2 · 12 items'), findsOneWidget);
    expect(find.text('Sold 2'), findsWidgets);
    expect(find.text('Purchase ₹10.00'), findsWidgets);
    expect(find.text('MRP ₹20.00'), findsWidgets);
    expect(find.text('₹20'), findsWidgets, reason: 'whole rupees');
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('profit-prev'))).onPressed, isNull);
    expect(server.asked.any((a) => a == '/sales/day-items?date=2026-12-13&limit=10&offset=0'), isTrue);

    await http.runWithClient(() async {
      await tester.ensureVisible(find.byKey(const ValueKey('profit-next')));
      await tester.tap(find.byKey(const ValueKey('profit-next')));
      await _settle(tester);
    }, () => server.client);
    expect(server.asked.any((a) => a.endsWith('offset=10')), isTrue);
    expect(find.text('Page 2 of 2 · 12 items'), findsOneWidget);
    expect(find.text('MONTEK LC TAB'), findsNothing);
    expect(tester.widget<OutlinedButton>(find.byKey(const ValueKey('profit-next'))).onPressed, isNull);
  });

  testWidgets('a row with no purchase rate says so and shows a dash', (tester) async {
    await _pump(tester, _Server(items: [_row('MONTEK LC TAB', qty: 3, mrp: 146.5)]),
        ProfitScreen(date: '2026-12-13', now: _today));
    expect(find.text('No purchase rate'), findsOneWidget);
    expect(find.text('Purchase —'), findsOneWidget);
    expect(find.text('MRP ₹146.50'), findsOneWidget);
  });

  testWidgets('an empty day', (tester) async {
    await _pump(tester, _Server(items: []), ProfitScreen(date: '2026-12-13', now: _today));
    expect(find.text('Nothing was sold on this day.'), findsOneWidget);
  });

  testWidgets('an older server (404): "This list is not available yet."', (tester) async {
    await _pump(tester, _Server(status: 404), ProfitScreen(date: '2026-12-13', now: _today));
    expect(find.textContaining('This list is not available yet'), findsOneWidget);
  });

  testWidgets('an error shows a retry that asks again', (tester) async {
    final server = _Server(status: 500, items: [_row('A', qty: 1, rate: 1, mrp: 2, profit: 1)]);
    await _pump(tester, server, ProfitScreen(date: '2026-12-13', now: _today));
    expect(find.textContaining('Could not load this list'), findsOneWidget);
    server.status = 200;
    await http.runWithClient(() async {
      await tester.tap(find.text('Try again'));
      await _settle(tester);
    }, () => server.client);
    expect(find.text('A'), findsOneWidget);
  });
}
