import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/app/theme/app_theme.dart';
import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/auth/presentation/login_screen.dart';
import 'package:gst_bill_app/features/folders/models/folder.dart';
import 'package:gst_bill_app/features/folders/widgets/folder_widgets.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_review_screen.dart';

/// DAS-225: controls a finger can hit (48 px) and a password link that can be
/// read on the dark theme, which is the one the app runs in.
void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';
  });

  Future<void> check(WidgetTester tester, Widget home, List<AccessibilityGuideline> guidelines,
      {double height = 800}) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = Size(720, height * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await http.runWithClient(() async {
      await tester.pumpWidget(MaterialApp(theme: buildAppTheme(brightness: Brightness.dark), home: home));
      await tester.pumpAndSettle();
      for (final g in guidelines) {
        await expectLater(tester, meetsGuideline(g));
      }
    }, () => MockClient((req) async => http.Response('[]', 200, headers: {'content-type': 'application/json'})));
    semantics.dispose();
  }

  testWidgets('login: the Log in / Sign up switch and the password link', (tester) async {
    await check(tester, const LoginScreen(), [androidTapTargetGuideline, textContrastGuideline]);
  });

  testWidgets('login: the Terms and Privacy links under the form', (tester) async {
    await check(tester, const LoginScreen(), [textContrastGuideline], height: 1600);
  });

  testWidgets('sale review: the discount and Cash / Online switches', (tester) async {
    await check(
        tester,
        SaleReviewScreen(cart: [
          CartEntry(productBatchId: 1, productName: 'Paracetamol', batchNo: 'B1', qty: 2, rate: 100, gstPct: 12)
        ]),
        [androidTapTargetGuideline], height: 1600);
  });

  testWidgets('a folder tile: its menu button', (tester) async {
    await check(
        tester,
        Scaffold(
            body: CustomScrollView(slivers: [
          folderTileGrid(
              folders: const [Folder(id: 1, parentId: null, name: 'October', billCount: 2)],
              onOpen: (_) {},
              onMenu: (_) {})
        ])),
        [androidTapTargetGuideline]);
  });
}
