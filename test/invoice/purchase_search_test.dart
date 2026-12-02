import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/invoice/models/invoice.dart';
import 'package:gst_bill_app/features/invoice/models/purchase_search.dart';
import 'package:gst_bill_app/features/invoice/presentation/purchases_screen.dart';

/// The Purchases tab's text search and total (ported from the web's
/// PurchasesScreen.jsx): the supplier's name matches anywhere in it, the
/// invoice number by contains; a search looks in every folder; a card shows
/// how many bills and what they add up to.

InvoiceSummary _bill(int id, String vendor, String no, double total, {int? folderId}) => InvoiceSummary(
      id: id,
      vendorGstin: '09AAGCP8428E1Z7',
      vendorName: vendor,
      invoiceNo: no,
      invoiceDate: '2026-10-01',
      grandTotal: total,
      reviewed: true,
      extractionMethod: 'llm',
      folderId: folderId,
    );

Map<String, dynamic> _json(InvoiceSummary i) => {
      'id': i.id,
      'vendor_gstin': i.vendorGstin,
      'vendor_name': i.vendorName,
      'invoice_no': i.invoiceNo,
      'invoice_date': i.invoiceDate,
      'grand_total': i.grandTotal,
      'reviewed': true,
      'extraction_method': 'llm',
      'folder_id': i.folderId,
    };

void main() {
  final bills = [
    _bill(1, 'Aryan Medicose', 'A-101', 100.10),
    _bill(2, 'Garg Distributors', 'G/2026/0418', 200.20),
    _bill(3, 'Garg Distributors', 'G/2026/0419', 300.30, folderId: 7),
  ];

  group('the rule', () {
    test("a supplier's name matches anywhere in it; an empty search matches all", () {
      expect(searchPurchases(bills, 'Medicose').map((b) => b.id), [1]);
      expect(searchPurchases(bills, '  GARG ').map((b) => b.id), [2, 3]);
      expect(searchPurchases(bills, '').length, 3);
      expect(searchPurchases(bills, 'nothing'), isEmpty);
    });

    test('the invoice number matches by what it contains', () {
      expect(searchPurchases(bills, '0419').map((b) => b.id), [3]);
      expect(searchPurchases(bills, 'a-1').map((b) => b.id), [1]);
    });
  });

  group('the total', () {
    test('nothing to total for no bills', () => expect(PurchaseTotal.of([]), isNull));

    test('one supplier: its name, the count and the sum in paise', () {
      final t = PurchaseTotal.of(bills.skip(1).toList())!;
      expect((t.vendor, t.count, t.paise), ('Garg Distributors', 2, 50050));
      expect(t.rupeesTotal, 500.5);
    });

    test('several suppliers: no name', () {
      final t = PurchaseTotal.of(bills)!;
      expect((t.vendor, t.count), (null, 3));
    });

    test('summed in paise, so long lists do not drift', () {
      final many = [for (var i = 0; i < 1000; i++) _bill(i, 'A', 'n$i', 0.1)];
      expect(PurchaseTotal.of(many)!.paise, 10000);
    });
  });

  group('the screen', () {
    late List<Uri> lists;
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      FlutterSecureStorage.setMockInitialValues({'token': 't'});
      ApiClient.instance.token = 't';
      lists = [];
    });

    // Home lists only the unfiled bill; every folder's bills come back
    // when no folder filter is sent.
    MockClient server() => MockClient((req) async {
          final path = req.url.path;
          if (path == '/folders') return http.Response('[]', 200, headers: {'content-type': 'application/json'});
          if (path == '/invoices') {
            lists.add(req.url);
            final all = req.url.queryParameters.containsKey('unfiled') ? [bills[0]] : bills;
            return http.Response(jsonEncode(all.map(_json).toList()), 200, headers: {'content-type': 'application/json'});
          }
          return http.Response('not found', 404);
        });

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    testWidgets('typing fetches every folder once, filters on the phone and totals; clearing goes back', (tester) async {
      await http.runWithClient(() async {
        final key = GlobalKey<PurchasesScreenState>();
        await tester.binding.setSurfaceSize(const Size(800, 3000));
        await tester.pumpWidget(MaterialApp(home: Scaffold(body: PurchasesScreen(key: key))));
        unawaited(key.currentState!.refresh());
        await settle(tester);
        expect(lists.length, 1);
        expect(lists.last.queryParameters['unfiled'], 'true');
        expect(find.byKey(const ValueKey('purchases-total')), findsNothing, reason: 'no card unless searching');

        final box = find.widgetWithText(TextField, 'Search supplier name or invoice number');
        await tester.enterText(box, 'g');
        await settle(tester);
        expect(lists.length, 2, reason: 'the search starts: every folder is asked for');
        expect(lists.last.queryParameters.containsKey('unfiled'), isFalse);
        expect(lists.last.queryParameters.containsKey('folder_id'), isFalse);
        expect(find.text('Garg Distributors · 2 bills'), findsOneWidget);
        expect(find.text('Aryan Medicose'), findsNothing);

        await tester.enterText(box, 'garg');
        await settle(tester);
        expect(lists.length, 2, reason: 'a longer query filters on the phone, no request');

        await tester.enterText(box, 'zzz');
        await settle(tester);
        expect(find.text('No bills match'), findsOneWidget);
        expect(find.byKey(const ValueKey('purchases-total')), findsNothing);

        await tester.enterText(box, 'a');
        await settle(tester);
        expect(find.text('3 bills'), findsOneWidget, reason: 'several suppliers: no name');

        await tester.enterText(box, '');
        await settle(tester);
        expect(lists.last.queryParameters['unfiled'], 'true', reason: 'cleared: back to the folder listing');
      }, () => server());
    });
  });
}
