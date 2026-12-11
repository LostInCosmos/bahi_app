import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/utils/pager.dart';
import 'package:gst_bill_app/features/sales/presentation/sales_history_screen.dart';

/// DAS-219: the sales list loads 50 rows, then the next 50 from the last
/// row's date and id as it is scrolled; the whole list is never asked for.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

/// [total] sales, newest first: id total..1, one per day going back.
List<Map<String, dynamic>> _rows(int total, {int? beforeId, int limit = 50}) {
  final out = <Map<String, dynamic>>[];
  for (var id = beforeId == null ? total : beforeId - 1;
      id >= 1 && out.length < limit;
      id--) {
    out.add({
      'id': id,
      'sale_no': 'S-${id.toString().padLeft(4, '0')}',
      'sale_date': '2026-12-01T10:00:00',
      'buyer_name': null,
      'grand_total': 10,
    });
  }
  return out;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'token': 't'});
    ApiClient.instance.token = 't';
  });

  test('Pager: a short page is the last', () async {
    final asked = <int?>[];
    final p = Pager<int>((last, limit) async {
      asked.add(last);
      final start = last ?? 0;
      return [for (var i = start + 1; i <= start + limit && i <= 5; i++) i];
    }, pageSize: 2);
    expect(await p.reload(), isTrue);
    expect(p.items, [1, 2]);
    expect(p.hasMore, isTrue);
    await p.more();
    await p.more();
    expect(p.items, [1, 2, 3, 4, 5]);
    expect(p.hasMore, isFalse, reason: 'the last page held fewer than asked');
    expect(await p.more(), isFalse);
    expect(asked, [null, 2, 4]);
  });

  test('Pager: a reload overtaken by a newer one applies nothing', () async {
    final slow = Completer<List<int>>();
    var call = 0;
    final p = Pager<int>(
        (last, limit) => ++call == 1 ? slow.future : Future.value([9]),
        pageSize: 5);
    final first = p.reload();
    expect(await p.reload(), isTrue);
    slow.complete([1, 2, 3]);
    expect(await first, isFalse);
    expect(p.items, [9]);
  });

  test('Pager: a failed next page keeps the rows and can be retried', () async {
    var fail = true;
    final p = Pager<int>((last, limit) async {
      if (last != null && fail) throw Exception('offline');
      return last == null ? [1, 2] : [3];
    }, pageSize: 2);
    await p.reload();
    await p.more();
    expect(p.items, [1, 2]);
    expect(p.moreError, isNotNull);
    expect(p.hasMore, isTrue);
    fail = false;
    await p.more();
    expect(p.items, [1, 2, 3]);
    expect(p.moreError, isNull);
  });

  testWidgets(
      'sales history asks 50, then the next page from the last row, and stops at the end',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(500, 900));
    final asked = <Map<String, String>>[];
    final client = MockClient((req) async {
      if (req.url.path == '/sales') {
        asked.add(req.url.queryParameters);
        final before = req.url.queryParameters['before_id'];
        return _json(
            _rows(60, beforeId: before == null ? null : int.parse(before)));
      }
      return _json({'detail': 'unexpected ${req.url.path}'}, 404);
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(
          home: Scaffold(body: SalesHistoryScreen(loadOnOpen: true))));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump();
      expect(asked.single['limit'], '50');
      expect(asked.single.containsKey('before_id'), isFalse);
      expect(find.text('S-0060 — '), findsNothing);
      expect(find.textContaining('S-0060'), findsOneWidget);

      // Scroll to the end: the second page is asked from row 11 (the 50th).
      await tester.fling(find.byType(ListView), const Offset(0, -20000), 8000);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
      await tester.fling(find.byType(ListView), const Offset(0, -20000), 8000);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pumpAndSettle();
    }, () => client);

    expect(asked.length, 2,
        reason:
            'a second page was asked for, and no third (10 rows is the last)');
    expect(asked[1]['limit'], '50');
    expect(asked[1]['before_id'], '11');
    expect(asked[1]['before_date'], '2026-12-01T10:00:00');
    expect(find.textContaining('S-0001'), findsOneWidget,
        reason: 'the last row of the second page is there');
  });
}
