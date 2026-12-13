import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/folders/models/folder.dart';
import 'package:gst_bill_app/features/folders/widgets/folder_widgets.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/models/sale_totals.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_review_screen.dart';

/// DAS-225: with the phone's text made larger, a discounted cart line and the
/// folder tiles were cut off.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';
  });

  Widget app(double scale, Widget home) => MaterialApp(
        builder: (c, child) =>
            MediaQuery(data: MediaQuery.of(c).copyWith(textScaler: TextScaler.linear(scale)), child: child!),
        home: home,
      );

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(400, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
  }

  for (final scale in [1.0, 1.15, 1.3, 2.0]) {
    testWidgets('a discounted cart line shows everything at ${scale}x', (tester) async {
      phone(tester);
      await http.runWithClient(() async {
        await tester.pumpWidget(app(
            scale,
            SaleReviewScreen(cart: [
              CartEntry(
                  productBatchId: 1,
                  productName: 'Paracetamol',
                  batchNo: 'B1',
                  qty: 2,
                  rate: 100,
                  gstPct: 12,
                  discount: const Discount(DiscountKind.percentage, 10))
            ])));
        await tester.pumpAndSettle();
        final line = find.byType(ListTile).first;
        final card = tester.getRect(line);
        for (final text in ['₹200.00', '₹180.00', '10% off']) {
          final found = find.descendant(of: line, matching: find.text(text));
          expect(found, findsOneWidget, reason: text);
          expect(tester.getRect(found).bottom, lessThanOrEqualTo(card.bottom), reason: text);
        }
        // Beside the name at normal text, under the batch when larger.
        final below = tester.getRect(find.descendant(of: line, matching: find.text('₹180.00'))).top >=
            tester.getRect(find.descendant(of: line, matching: find.textContaining('B1'))).bottom;
        expect(below, scale > 1);
      }, () => MockClient((req) async => http.Response('[]', 200)));
    });

    testWidgets('a folder tile fits its name and count at ${scale}x', (tester) async {
      phone(tester);
      await tester.pumpWidget(app(
          scale,
          Scaffold(
              body: CustomScrollView(slivers: [
            folderTileGrid(
                folders: const [Folder(id: 1, parentId: null, name: 'October', billCount: 2)],
                onOpen: (_) {},
                onMenu: (_) {})
          ]))));
      expect(tester.takeException(), isNull);
      if (scale == 1.0) expect(tester.getSize(find.byType(FolderTile)).height, 56);
    });
  }
}
