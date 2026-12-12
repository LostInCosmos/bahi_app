import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/utils/format.dart';
import 'package:gst_bill_app/features/dashboard/models/dashboard_stats.dart';
import 'package:gst_bill_app/features/dashboard/presentation/dashboard_screen.dart';
import 'package:gst_bill_app/features/home/presentation/home_tabs.dart';

/// DAS-219: the Home figures from GET /sales/summary, not from every sale and
/// bill of the month.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

String _day(int offset) => isoDate(DateTime.now().add(Duration(days: offset)))!;

class _Host implements HomeTabHost {
  @override
  void select(String id, {Object? payload}) {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.token = 't';
  });

  test(
      'the summary rows become today, the month, the 14 bars and the purchases',
      () {
    final today = DateTime(2026, 12, 11);
    final f = figuresFromSummary({
      'days': [
        {
          'date': '2026-11-30',
          'sales_count': 9,
          'sales_total': 900,
          'purchases_count': 1,
          'purchases_total': 50
        },
        {
          'date': '2026-12-02',
          'sales_count': 2,
          'sales_total': 300,
          'purchases_count': 1,
          'purchases_total': 1000
        },
        {
          'date': '2026-12-10',
          'sales_count': 1,
          'sales_total': 120,
          'purchases_count': 0,
          'purchases_total': 0
        },
        {
          'date': '2026-12-11',
          'sales_count': 3,
          'sales_total': 600,
          'purchases_count': 2,
          'purchases_total': 200
        },
      ],
      'totals': {},
    }, today)!;
    expect(f.sales.todayTotal, 600);
    expect(f.sales.todayCount, 3);
    expect(f.sales.averageBill, 200);
    expect(f.sales.monthTotal, 1020,
        reason: 'December only: 300 + 120 + 600, not the 30 November row');
    expect(f.sales.monthCount, 6);
    expect(f.purchases.total, 1200);
    expect(f.purchases.count, 3);
    expect(f.trend.length, kTrendDays);
    expect(f.trend.last, const TrendDay('2026-12-11', 600, isToday: true));
    expect(f.trend[kTrendDays - 2], const TrendDay('2026-12-10', 120));
    expect(f.trend.first.total, 0,
        reason: 'a day missing from the answer had nothing');
  });

  test('a day with nothing, and an answer we cannot read', () {
    final f = figuresFromSummary({'days': []}, DateTime(2026, 12, 11))!;
    expect(f.sales.todayTotal, 0);
    expect(f.sales.averageBill, isNull);
    expect(figuresFromSummary({'oops': 1}, DateTime(2026, 12, 11)), isNull);
    expect(figuresFromSummary(null, DateTime(2026, 12, 11)), isNull);
  });

  testWidgets(
      'Home asks for the summary and does not download the sales or bills lists',
      (tester) async {
    final asked = <String>[];
    final client = MockClient((req) async {
      asked.add(req.url.path);
      switch (req.url.path) {
        case '/sales/summary':
          return _json({
            'days': [
              {
                'date': _day(0),
                'sales_count': 2,
                'sales_total': 400,
                'purchases_count': 1,
                'purchases_total': 250
              },
            ],
            'totals': {},
          });
        case '/account':
          return _json({
            'tenant_name': 'Om Medicals',
            'email': 'om@example.com',
            'business_type': 'pharmacy'
          });
        case '/inventory/products':
          return _json([]);
      }
      return http.Response('not found', 404);
    });
    await http.runWithClient(() async {
      final key = GlobalKey<DashboardScreenState>();
      await tester.binding.setSurfaceSize(const Size(400, 2400));
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(body: DashboardScreen(key: key, host: _Host()))));
      await key.currentState!.refresh();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
    }, () => client);
    expect(find.text('₹400'), findsWidgets);
    expect(find.text('₹250'), findsOneWidget,
        reason: 'purchases this month, from the summary');
    expect(asked, contains('/sales/summary'));
    expect(asked, isNot(contains('/sales')),
        reason: 'the whole sales list is not downloaded');
    expect(asked, isNot(contains('/invoices')));
  });
}
