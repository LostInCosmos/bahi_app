import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/dashboard/models/day_view.dart';
import 'package:gst_bill_app/features/dashboard/presentation/day_screen.dart';

/// DAS-222: the Day page, as the web's DayScreen.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

final _today = DateTime(2026, 12, 11, 15);

Map<String, dynamic> _sale(int id, String no, num total,
        {String? buyer, bool edited = false}) =>
    {
      'id': id,
      'sale_no': no,
      'sale_date': '2026-12-11T00:00:00',
      'buyer_name': buyer,
      'grand_total': total,
      'edited': edited,
    };

Map<String, dynamic> _bill(
        int id, String vendor, String no, num total, bool reviewed) =>
    {
      'id': id,
      'vendor_gstin': '09AAAAA0000A1Z5',
      'vendor_name': vendor,
      'invoice_no': no,
      'invoice_date': '2026-12-11T00:00:00',
      'grand_total': total,
      'reviewed': reviewed,
      'extraction_method': 'ai',
    };

class _Server {
  _Server({this.summary = true, this.profit});
  final bool summary;
  final num? profit;
  final asked = <String>[];

  MockClient get client => MockClient((req) async {
        asked.add('${req.url.path}?${req.url.query}');
        final day = req.url.queryParameters['start_date'];
        final today = day == '2026-12-11';
        switch (req.url.path) {
          case '/sales':
            return _json(today
                ? [
                    _sale(3, 'S-0103', 1260.75,
                        buyer: 'Sunita Devi', edited: true),
                    _sale(2, 'S-0102', 88),
                    _sale(1, 'S-0101', 412.5, buyer: 'Ramesh Gupta')
                  ]
                : [_sale(9, 'S-0090', 500)]);
          case '/invoices':
            return _json(today
                ? [
                    _bill(5, 'K.B. PHARMA', 'KB-1', 415, false),
                    _bill(4, 'NEELKANTH', 'N-9', 8920.4, true)
                  ]
                : <Object>[]);
          case '/sales/summary':
            if (!summary) return _json({'detail': 'Not Found'}, 404);
            return _json({
              'days': [],
              'totals': today
                  ? {
                      'sales_count': 3,
                      'sales_total': 1761.25,
                      'discount': 20,
                      'gst': 90.5,
                      'cash_total': 1000,
                      'online_total': 761.25,
                      'purchases_count': 2,
                      'purchases_total': 9335.4,
                      if (profit != null) 'profit': profit,
                    }
                  : {
                      'sales_count': 1,
                      'sales_total': 500,
                      'purchases_count': 0,
                      'purchases_total': 0
                    }
            });
        }
        return _json({'detail': 'unexpected ${req.url.path}'}, 404);
      });
}

Future<void> _settle(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _open(WidgetTester tester, _Server server,
    {String date = '2026-12-11'}) async {
  await tester.binding.setSurfaceSize(const Size(420, 1400));
  await http.runWithClient(() async {
    await tester
        .pumpWidget(MaterialApp(home: DayScreen(date: date, now: _today)));
    await _settle(tester);
  }, () => server.client);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'token': 't'});
    ApiClient.instance.token = 't';
  });

  group('day view logic (as the web dayView.js)', () {
    test('days move and a later day cannot be opened', () {
      expect(addDays('2026-12-31', 1), '2027-01-01');
      expect(addDays('2026-03-01', -1), '2026-02-28');
      expect(isOpenableDay('2026-12-11', _today), isTrue);
      expect(isOpenableDay('2026-12-12', _today), isFalse);
      expect(isOpenableDay('nonsense', _today), isFalse);
      expect(isOpenableDay(null, _today), isFalse);
    });

    test('titles', () {
      expect(dayTitle('2026-12-11', _today), 'Today');
      expect(dayTitle('2026-12-10', _today), 'Yesterday');
      expect(dayTitle('2026-12-04', _today), 'Fri, 4 Dec');
      expect(dayTitle('2025-12-04', _today), 'Thu, 4 Dec 2025');
    });

    test('the week strip is three either side', () {
      expect(weekStrip('2026-12-11'), [
        '2026-12-08',
        '2026-12-09',
        '2026-12-10',
        '2026-12-11',
        '2026-12-12',
        '2026-12-13',
        '2026-12-14'
      ]);
    });

    test('a swipe needs 60 px, under 700 ms, mostly horizontal', () {
      expect(swipeDirection(-80, 10, 200), SwipeDirection.next);
      expect(swipeDirection(80, 10, 200), SwipeDirection.previous);
      expect(swipeDirection(-59, 0, 200), isNull);
      expect(swipeDirection(-80, 0, 800), isNull);
      expect(swipeDirection(-80, 60, 200), isNull,
          reason: 'mostly vertical is a scroll');
    });

    test('the change on the day before, and the cash share', () {
      expect(salesChange(150, 100), (pct: 50, direction: Change.up));
      expect(salesChange(50, 100), (pct: 50, direction: Change.down));
      expect(salesChange(100, 100), (pct: 0, direction: Change.same));
      expect(salesChange(100, 0), isNull);
      expect(salesChange(100, null), isNull);
      expect(cashShare(1000, 761.25), 57);
      expect(cashShare(0, 0), isNull);
    });

    test(
        'the server figures, with zeros for what is missing, and profit only when a number',
        () {
      final s = DaySummary.fromSummary({
        'totals': {'sales_count': 2, 'sales_total': 100}
      })!;
      expect(s.averageBill, 50);
      expect(s.purchasesTotal, 0);
      expect(s.profit, isNull);
      expect(s.fromServer, isTrue);
      expect(
          DaySummary.fromSummary({
            'totals': {'profit': 12.5}
          })!
              .profit,
          isNull,
          reason: 'the tile is held back until signed off');
      kDayProfitShown = true;
      addTearDown(() => kDayProfitShown = false);
      expect(
          DaySummary.fromSummary({
            'totals': {'profit': 12.5}
          })!
              .profit,
          12.5);
      expect(DaySummary.fromSummary({'days': []}), isNull);
      expect(DaySummary.fromSummary('x'), isNull);
    });
  });

  testWidgets(
      'the day shows the server totals, both lists, and a note against the day before',
      (tester) async {
    final server = _Server();
    await _open(tester, server);
    expect(find.text('Today'), findsOneWidget);
    expect(find.byKey(const ValueKey('day-sales-total')), findsOneWidget);
    expect(find.text('₹1,761'), findsOneWidget);
    expect(find.textContaining('3 bills · average ₹587'), findsOneWidget);
    expect(find.text('Cash ₹1,000'), findsOneWidget);
    expect(find.text('Online ₹761'), findsOneWidget);
    expect(find.text('Purchases'), findsOneWidget);
    expect(find.text('Discount given'), findsOneWidget);
    expect(find.text('GST collected'), findsOneWidget);
    expect(find.text('Profit'), findsNothing,
        reason: 'the server sent no profit');
    expect(find.text('S-0101 — Ramesh Gupta'), findsOneWidget);
    expect(find.text('Edited'), findsOneWidget);
    // The day before (₹500) was prefetched: today is 252% more.
    expect(find.byKey(const ValueKey('day-delta')), findsOneWidget);
    expect(
        find.textContaining('▲ 252% more than the day before'), findsOneWidget);
    expect(server.asked.where((a) => a.startsWith('/invoices')).first,
        isNot(contains('date_basis')),
        reason: 'purchase bills by the date on the bill');
  });

  testWidgets('the profit the server sends is not shown while the tile is held back',
      (tester) async {
    await _open(tester, _Server(profit: 321.5));
    expect(find.text('Profit'), findsNothing);
  });

  testWidgets('a profit tile appears only when the server sends a number (once signed off)',
      (tester) async {
    kDayProfitShown = true;
    addTearDown(() => kDayProfitShown = false);
    await _open(tester, _Server(profit: 321.5));
    // The tile is the web's (DAS-222 profit): the margin at MRP, opening the list.
    expect(find.text('Profit · margin at MRP, before discounts'), findsOneWidget);
    expect(find.text('₹322'), findsOneWidget);
  });

  testWidgets(
      'a server without the summary: the lists are added up, no cash/online, discount or GST',
      (tester) async {
    await _open(tester, _Server(summary: false));
    expect(find.text('₹1,761'), findsOneWidget);
    expect(find.textContaining('3 bills · average ₹587'), findsOneWidget);
    expect(find.text('Discount given'), findsNothing);
    expect(find.text('GST collected'), findsNothing);
    expect(find.textContaining('Cash ₹'), findsNothing);
    expect(find.text('₹9,335'), findsOneWidget,
        reason: 'the two purchase bills, added up');
  });

  testWidgets(
      'the Purchase bills tab lists the bills; tomorrow cannot be reached',
      (tester) async {
    await _open(tester, _Server());
    await tester.tap(find.byKey(const ValueKey('day-tab-purchases')));
    await tester.pump();
    expect(find.text('K.B. PHARMA — KB-1'), findsOneWidget);
    expect(find.text('Not reviewed'), findsOneWidget);
    expect(find.text('Reviewed'), findsOneWidget);
    final next =
        tester.widget<IconButton>(find.byKey(const ValueKey('day-next')));
    expect(next.onPressed, isNull);
    final tomorrow = tester
        .widget<InkWell>(find.byKey(const ValueKey('day-chip-2026-12-12')));
    expect(tomorrow.onTap, isNull);
  });

  testWidgets(
      'the arrow and a swipe go to the day before; a short drag does not',
      (tester) async {
    final server = _Server();
    await _open(tester, server);
    await http.runWithClient(() async {
      // A short drag: nothing.
      await tester.drag(
          find.byKey(const ValueKey('day-list')), const Offset(40, 0));
      await _settle(tester);
      expect(find.text('Today'), findsOneWidget);
      // A swipe right: the day before.
      await tester.fling(
          find.byKey(const ValueKey('day-list')), const Offset(200, 0), 1500);
      await _settle(tester);
    }, () => server.client);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('S-0090'), findsOneWidget);
    expect(find.text('No purchase bills dated this day'), findsNothing,
        reason: 'still on the Sales tab');

    // The chip for today goes forward again.
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('day-next')));
      await _settle(tester);
    }, () => server.client);
    expect(find.text('Today'), findsOneWidget);
  });
}
