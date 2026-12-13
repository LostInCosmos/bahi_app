import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/inventory/data/product_catalog.dart';
import 'package:gst_bill_app/features/inventory/presentation/inventory_screen.dart';

/// DAS-225: the line under a medicine was one cut-off string, and on a phone
/// the expiry was what fell off. Its parts now move to further lines, whole.
void main() {
  setUp(() {
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';
  });

  testWidgets('a narrow row shows Net, MRP and the expiry in full, each part unsplit', (tester) async {
    tester.view.physicalSize = const Size(480, 900); // the test font is far wider than the phone's
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await http.runWithClient(() async {
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: InventoryScreen())));
      await ProductCatalog.instance.refresh();
      await tester.pumpAndSettle();

      for (final part in ['Net ₹1112.50  ·', 'MRP ₹1450.75  ·', 'Exp 2027-03-31']) {
        final paragraph = tester.renderObject<RenderParagraph>(find.text(part));
        expect(paragraph.didExceedMaxLines, isFalse, reason: part);
        final lines = paragraph
            .getBoxesForSelection(TextSelection(baseOffset: 0, extentOffset: part.length))
            .map((b) => b.top.round())
            .toSet();
        expect(lines, hasLength(1), reason: '$part split over lines');
      }
    },
        () => MockClient((req) async => req.url.path == '/inventory/products'
            ? http.Response(
                jsonEncode([
                  {
                    'id': 1,
                    'name': 'Amoxicillin and Potassium Clavulanate Oral Suspension',
                    'quantity_on_hand': 12,
                    'net_rate': 1112.5,
                    'mrp': 1450.75,
                    'expiry_date': '2027-03-31',
                  },
                ]),
                200,
                headers: {'content-type': 'application/json; charset=utf-8'})
            : http.Response('not found', 404)));
  });
}
