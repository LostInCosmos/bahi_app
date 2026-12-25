import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/inventory/data/product_catalog.dart';
import 'package:gst_bill_app/features/sales/models/open_bills.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_receipt_screen.dart';
import 'package:gst_bill_app/features/sales/presentation/sales_screen.dart';
import 'package:gst_bill_app/features/sales/widgets/all_bills_card.dart';

/// DAS-229: Sell opens straight into a bill, and several bills can stay open.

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

class _Shop {
  final sent = <Map<String, dynamic>>[];
  final keys = <String?>[];
  int nextSale = 1;

  /// Holds the answer to a save until completed.
  Completer<void>? hold;
  int status = 200;
  http.Client get client => MockClient((req) async {
        final path = req.url.path;
        if (path == '/inventory/products') {
          return _json([
            {'id': 1, 'name': 'Paracetamol 500mg', 'quantity_on_hand': 40, 'mrp': 100},
          ]);
        }
        if (path == '/inventory/products/1') return _json(_detail);
        if (path == '/sales' && req.method == 'POST') {
          sent.add(jsonDecode(req.body) as Map<String, dynamic>);
          keys.add(req.headers['Idempotency-Key']);
          await hold?.future;
          if (status == 502) return http.Response('<html>bad gateway</html>', 502);
          if (status != 200) return _json({'detail': 'no'}, status);
          return _json({'sale_id': nextSale++, 'oversold': []});
        }
        return http.Response('no', 404);
      });
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiClient.instance.token = 'h.${base64Url.encode(utf8.encode('{"tenant_id":1}')).replaceAll('=', '')}.s';
  });
  tearDown(() => ApiClient.instance.token = null);

  Future<void> open(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390 * 2, 1600 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: Scaffold(key: UniqueKey(), body: const SalesScreen())));
    await ProductCatalog.instance.refresh();
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder f) async {
    await tester.tap(f);
    await tester.pumpAndSettle();
  }

  Future<void> addItem(WidgetTester tester) async {
    await tap(tester, find.byKey(const ValueKey('bill-add-item')));
    await tap(tester, find.descendant(of: find.widgetWithText(Card, 'Paracetamol 500mg'), matching: find.byIcon(Icons.add_circle_outline)));
    await tap(tester, find.widgetWithText(FilledButton, 'Add'));
  }

  testWidgets('Sell opens straight into an empty bill with Add item on top; New bill is off', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      await open(tester);
      expect(find.byKey(const ValueKey('bill-add-item')), findsOneWidget);
      expect(find.text('No items yet'), findsOneWidget);
      expect(find.byKey(const ValueKey('sale-search')), findsNothing, reason: 'the search is in the card, not the page');
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('new-bill'))).onPressed, isNull);
    }, () => shop.client);
  });

  testWidgets('two bills: each keeps its own lines, and an emptied extra bill disappears', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      await open(tester);
      await addItem(tester);
      expect(find.textContaining('Paracetamol 500mg × '), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('new-bill')));
      expect(find.text('Bill 2'), findsOneWidget);
      expect(find.text('No items yet'), findsOneWidget, reason: 'Bill 2 starts empty');
      await tap(tester, find.text('Bill 1'));
      expect(find.textContaining('Paracetamol 500mg × '), findsOneWidget);
      expect(find.text('Bill 2'), findsNothing, reason: 'left empty, it is gone');
    }, () => shop.client);
  });

  testWidgets('open bills are still there after the screen is rebuilt (the app closing)', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      await open(tester);
      await addItem(tester);
      await tap(tester, find.byKey(const ValueKey('new-bill')));
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      expect(find.text('Bill 1'), findsOneWidget);
      expect(find.text('Bill 2'), findsOneWidget);
      await tap(tester, find.text('Bill 1'));
      expect(find.textContaining('Paracetamol 500mg × '), findsOneWidget);
    }, () => shop.client);
  });

  testWidgets('saving one bill leaves the other, with its own key and no duplicate', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      await open(tester);
      await addItem(tester);
      await tap(tester, find.byKey(const ValueKey('new-bill')));
      await addItem(tester);
      await tap(tester, find.text('Complete sale'));
      expect(shop.sent.length, 1);
      // The receipt opens as the web's does; its line names the bill still open.
      expect(find.byType(SaleReceiptScreen), findsOneWidget);
      expect(find.textContaining('Bill 2 saved. Bill 1 is still open.'), findsOneWidget);
      Navigator.of(tester.element(find.byType(SaleReceiptScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(SaleReceiptScreen), findsNothing, reason: 'back from the receipt is the bills');
      expect(find.text('Bill 2'), findsNothing, reason: 'the saved bill left the tabs');
      expect(find.textContaining('Paracetamol 500mg × '), findsOneWidget, reason: 'Bill 1 is untouched');
      tester.state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger)).removeCurrentSnackBar();
      await tester.pumpAndSettle();
      await tap(tester, find.text('Complete sale'));
      expect(shop.sent.length, 2);
      expect(shop.keys[0], isNot(shop.keys[1]));
    }, () => shop.client);
  });

  // DAS-246: on the web the bill showing when the answer came was removed, not
  // the one that was saved.
  for (final (name, status, other) in [
    ('to another open bill', 200, 'Bill 1'),
    ('to a new bill, filled meanwhile', 200, 'new'),
    ('to another open bill, and the save fails', 500, 'Bill 1'),
  ]) {
    testWidgets('switching tabs while a bill saves, $name', (tester) async {
      final shop = _Shop()
        ..hold = Completer<void>()
        ..status = status;
      await http.runWithClient(() async {
        await open(tester);
        await addItem(tester);
        await tap(tester, find.byKey(const ValueKey('new-bill')));
        await addItem(tester);
        await tester.tap(find.text('Complete sale'));
        await tester.pump();
        expect(find.text('Saving…'), findsOneWidget);
        if (other == 'new') {
          await tester.tap(find.byKey(const ValueKey('new-bill')));
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.byKey(const ValueKey('bill-add-item')));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.descendant(
              of: find.widgetWithText(Card, 'Paracetamol 500mg'), matching: find.byIcon(Icons.add_circle_outline)));
          await tester.pump(const Duration(seconds: 1));
          await tester.pump(const Duration(seconds: 1));
          await tester.tap(find.widgetWithText(FilledButton, 'Add'));
          await tester.pump(const Duration(seconds: 1));
        } else {
          await tester.tap(find.text(other));
          await tester.pump(const Duration(seconds: 1));
        }
        shop.hold!.complete();
        await tester.pumpAndSettle();
      }, () => shop.client);

      expect(shop.sent, hasLength(1));
      final left = await OpenBills.load(1, prefs: await SharedPreferences.getInstance());
      expect([for (final b in left.bills) b.lines.length], other == 'new' || status != 200 ? [1, 1] : [1],
          reason: 'only the saved bill leaves, kept lines and all');
      expect([for (final b in left.bills) b.label], status != 200 ? ['Bill 1', 'Bill 2'] : isNot(contains('Bill 2')));
    });
  }

  group('signing out while a bill saves', () {
    /// Two bills for Meena, the second one saving, signed out before [status]
    /// comes back; then what the phone keeps.
    Future<OpenBills> run(WidgetTester tester, _Shop shop) async {
      final signedIn = ApiClient.instance.token;
      await http.runWithClient(() async {
        final store = await OpenBills.load(1, prefs: await SharedPreferences.getInstance());
        for (var i = 0; i < 2; i++) {
          if (i > 0) store.add();
          store.current.lines
              .add(cartEntryFromJson({'batch': 10, 'name': 'Paracetamol 500mg', 'qty': 1, 'rate': 100, 'gst': 12}));
          store.current.details['label'] = 'Meena';
          store.edited();
        }
        await open(tester);
        await tester.tap(find.text('Complete sale'));
        await tester.pump();
        expect(shop.sent, hasLength(1));
        await OpenBills.clearCustomersOnDevice(1); // as signOut does
        await tester.pumpWidget(const SizedBox());
        ApiClient.instance.token = null;
        shop.hold!.complete();
        await tester.pump(const Duration(seconds: 1));
      }, () => shop.client);
      ApiClient.instance.token = signedIn;
      return OpenBills.load(1, prefs: await SharedPreferences.getInstance());
    }

    testWidgets('saved: it cannot be billed again, and no customer comes back', (tester) async {
      final kept = await run(tester, _Shop()..hold = Completer<void>());
      expect([for (final b in kept.bills) b.number], [1]);
      expect(kept.bills.single.details['label'], isNull);
    });

    testWidgets('refused: it is kept, free to be sent again', (tester) async {
      final kept = await run(
          tester,
          _Shop()
            ..hold = Completer<void>()
            ..status = 422);
      expect([for (final b in kept.bills) b.number], [1, 2]);
      expect(kept.bills.last.sentAt, isNull);
      expect(kept.bills.last.key.fingerprint, isNull);
      expect([for (final b in kept.bills) b.details['label']], [null, null]);
    });

    testWidgets('no server answer: it keeps its key, so sending again cannot bill twice', (tester) async {
      final shop = _Shop()
        ..hold = Completer<void>()
        ..status = 502;
      final kept = await run(tester, shop);
      expect(kept.bills.last.key.value, shop.keys.single);
      expect(kept.bills.last.sentAt, isNotNull);
    });
  });

  testWidgets('a bill whose send got no answer says so: safe inside a day, check Sales after', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      for (final (age, text) in [
        (const Duration(hours: 2), 'press Complete sale again'),
        (const Duration(hours: 30), 'Check Sales to see if it is there'),
      ]) {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final store = await OpenBills.load(1, prefs: prefs);
        final b = store.current;
        b.lines.add(cartEntryFromJson({'batch': 10, 'name': 'Paracetamol 500mg', 'qty': 1, 'rate': 100, 'gst': 12}));
        store.markSent(b, DateTime.now().subtract(age));
        await open(tester);
        expect(find.byKey(const ValueKey('unsure-send-note')), findsOneWidget);
        expect(find.textContaining(text), findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      }
    }, () => shop.client);
  });

  testWidgets('with many bills the tabs gain All bills, and the card searches by customer', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      final prefs = await SharedPreferences.getInstance();
      final store = await OpenBills.load(1, prefs: prefs);
      for (var i = 0; i < 5; i++) {
        store.current.lines.add(cartEntryFromJson({'batch': 10, 'name': 'Paracetamol 500mg', 'qty': 1, 'rate': 100, 'gst': 12}));
        store.current.details['label'] = i == 2 ? 'Meena' : '';
        store.edited();
        store.add();
      }
      await open(tester);
      expect(find.byKey(const ValueKey('all-bills')), findsOneWidget);
      await tap(tester, find.byKey(const ValueKey('all-bills')));
      expect(find.text('All bills · 6'), findsWidgets, reason: 'the button and the card title');
      await tester.enterText(find.byKey(const ValueKey('all-bills-search')), 'meen');
      await tester.pumpAndSettle();
      final card = find.byType(AllBillsCard);
      expect(find.descendant(of: card, matching: find.text('Meena')), findsOneWidget);
      expect(find.descendant(of: card, matching: find.text('Bill 1')), findsNothing);
    }, () => shop.client);
  });

  testWidgets('at ten bills New bill is off and says why', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      final prefs = await SharedPreferences.getInstance();
      final store = await OpenBills.load(1, prefs: prefs);
      for (var i = 0; i < OpenBills.maxBills; i++) {
        store.current.lines.add(cartEntryFromJson({'batch': 10, 'name': 'Paracetamol 500mg', 'qty': 1, 'rate': 100, 'gst': 12}));
        store.edited();
        store.add();
      }
      await open(tester);
      expect(tester.widget<IconButton>(find.byKey(const ValueKey('new-bill'))).onPressed, isNull);
      expect(find.text('10 bills open (the most)'), findsOneWidget);
      // One short line, not a list: the other nine bills are counted; a tap names them.
      expect(find.text('Also in 9 other bills'), findsOneWidget);
      await tap(tester, find.text('Also in 9 other bills'));
      expect(find.text('Paracetamol 500mg is also in'), findsOneWidget);
      expect(find.text('Bill 3'), findsWidgets);
    }, () => shop.client);
  });

  testWidgets('one or two other bills are named inline, a bill with two lines of the batch counts once', (tester) async {
    final shop = _Shop();
    await http.runWithClient(() async {
      final prefs = await SharedPreferences.getInstance();
      final store = await OpenBills.load(1, prefs: prefs);
      Map<String, dynamic> line(num qty) => {'batch': 10, 'name': 'Paracetamol 500mg', 'qty': qty, 'rate': 100, 'gst': 12};
      store.current.lines.add(cartEntryFromJson(line(1)));
      store.edited();
      store.add();
      store.current.lines.add(cartEntryFromJson(line(3)));
      store.current.lines.add(cartEntryFromJson(line(1)));
      store.edited();
      store.select(store.bills.first.id);
      await open(tester);
      expect(find.text('Also in Bill 2 (4)'), findsOneWidget, reason: 'Bill 2 once, with both its lines added up');
    }, () => shop.client);
  });
}
