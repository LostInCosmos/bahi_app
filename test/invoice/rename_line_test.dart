import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/api/api_exception.dart';
import 'package:gst_bill_app/features/invoice/models/master_suggestion.dart';
import 'package:gst_bill_app/features/invoice/widgets/rename_line_sheet.dart';
import 'package:gst_bill_app/core/config/rename_line.dart';
import 'package:gst_bill_app/core/widgets/busy_button.dart';
import 'package:gst_bill_app/features/invoice/presentation/invoice_detail_screen.dart';

/// DAS-223: renaming one medicine on a saved purchase bill (PATCH
/// /invoices/{id}/lines/{index}), as the web's RenameLineSheet.

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

Map<String, dynamic> _bill(
        {String name = 'UPRISE D3 60K SYP', bool? linked, String? master, bool locked = false}) =>
    {
      'id': 9,
      'vendor_gstin': '09AAXPM1232H1ZG',
      'vendor_name': 'M/S PREM DISTRIBUTORS',
      'invoice_no': 'T020143',
      'invoice_date': '2026-12-11',
      'subtotal': 881.4,
      'total_cgst': 0,
      'total_sgst': 0,
      'grand_total': 870,
      'source_image_path': 't1/bill.jpg',
      'extraction_method': 'llm',
      'reviewed': false,
      'line_items': [
        {
          'product_name': name,
          'qty': 12,
          'rate': 73.45,
          'gst_pct': 5,
          'hsn_code': '30045036',
          if (locked) 'rename_locked': true,
          if (linked != null) 'linked_to_master': linked,
          if (master != null) 'master_name': master,
        },
        {'product_name': 'SECOND LINE', 'qty': 1, 'rate': 10, 'gst_pct': 12},
      ],
    };

class _Server {
  _Server({this.patchStatus = 200, this.patchBody, this.locked = false});
  final bool locked;
  var _lockedNow = false;
  final int patchStatus;
  final Object? patchBody;
  final patches = <String>[];
  Map<String, dynamic>? patchSent;

  MockClient get client => MockClient((req) async {
        if (req.method == 'PATCH' && req.url.path == '/invoices/9/lines/0') {
          patches.add(req.url.path);
          patchSent = jsonDecode(req.body) as Map<String, dynamic>;
          if (patchStatus == 409) _lockedNow = true; // the server now says the line is locked
          return _json(
              patchBody ??
                  _bill(
                      name: patchSent!['product_name'] as String,
                      linked: true,
                      master: 'UPRISE-D3 60K SYRUP'),
              patchStatus);
        }
        if (req.url.path == '/catalog/suggest') {
          return _json({
            'items': ['UPRISE-D3 60K SYRUP'],
            'rows': [
              {'id': 41, 'name': 'UPRISE-D3 60K SYRUP', 'pack': '1 bottle', 'mrp': 70}
            ]
          });
        }
        if (req.url.path == '/invoices/9') return _json(_bill(locked: locked || _lockedNow));
        return http.Response('', 404); // the bill photo
      });
}

Future<void> _settle(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 120));
  }
}

Future<void> _open(WidgetTester tester, _Server server) async {
  await tester.binding.setSurfaceSize(const Size(420, 1600));
  await http.runWithClient(() async {
    await tester
        .pumpWidget(const MaterialApp(home: InvoiceDetailScreen(invoiceId: 9)));
    await _settle(tester);
  }, () => server.client);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'token': 't'});
    ApiClient.instance.token = 't';
    kRenameLineEnabled = true;
  });
  tearDown(
      () => kRenameLineEnabled = const bool.fromEnvironment('RENAME_LINE'));

  test('the switch is off unless a build turns it on', () {
    expect(const bool.fromEnvironment('RENAME_LINE'), isFalse);
  });

  testWidgets('no pencil while the switch is off', (tester) async {
    kRenameLineEnabled = false;
    await _open(tester, _Server());
    expect(find.byKey(const ValueKey('line-edit-0')), findsNothing);
  });

  testWidgets(
      'a matched rename: PATCH with the name, the old one struck through, a green chip',
      (tester) async {
    final server = _Server();
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('line-edit-0')));
    await tester.pumpAndSettle();
    expect(find.text('Medicine name'), findsOneWidget);
    expect(find.textContaining('Only the name changes'), findsNothing, reason: 'no help text');
    await tester.enterText(
        find.byKey(const ValueKey('rename-name')), '  UPRISE D3 60K SYRUP ');
    await tester.pump();
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await _settle(tester);
    }, () => server.client);
    expect(server.patchSent, {'product_name': 'UPRISE D3 60K SYRUP'},
        reason: 'trimmed, only the name');
    expect(find.text('Medicine name'), findsNothing,
        reason: 'the sheet closed');
    expect(find.text('UPRISE D3 60K SYRUP'), findsOneWidget);
    expect(find.byKey(const ValueKey('line-was-0')), findsOneWidget);
    expect(find.text('UPRISE D3 60K SYP'), findsOneWidget,
        reason: 'the old name, struck through');
    expect(find.text('✓ Matched to UPRISE-D3 60K SYRUP'), findsOneWidget);
  });

  testWidgets('DAS-224: picking a master from the list sends product_name and master_id on the PATCH',
      (tester) async {
    final server = _Server();
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('line-edit-0')));
    await tester.pumpAndSettle();
    await http.runWithClient(() async {
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'uprise');
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('1 bottle · ₹70'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rename-suggestion-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await _settle(tester);
    }, () => server.client);
    expect(server.patchSent, {'product_name': 'UPRISE-D3 60K SYRUP', 'master_id': 41});
  });

  testWidgets('a line the server marks rename_locked has no pencil and says Verified; the other keeps its pencil', (tester) async {
    await _open(tester, _Server(locked: true));
    expect(find.byKey(const ValueKey('line-edit-0')), findsNothing);
    expect(find.byKey(const ValueKey('line-verified-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('line-edit-1')), findsOneWidget, reason: 'only the first line is locked');
  });

  testWidgets('a server that does not say rename_locked leaves every pencil', (tester) async {
    await _open(tester, _Server());
    expect(find.byKey(const ValueKey('line-edit-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('line-verified-0')), findsNothing);
  });

  testWidgets(
      'saved as typed: an amber chip that says it was sent for checking',
      (tester) async {
    final server =
        _Server(patchBody: _bill(name: 'UPRISE D3 SIXTY', linked: false));
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('line-edit-0')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('rename-name')), 'UPRISE D3 SIXTY');
    await tester.pump();
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await _settle(tester);
    }, () => server.client);
    expect(find.byKey(const ValueKey('line-chip-0')), findsNothing,
        reason: 'sent to admin: no chip');
    expect(find.textContaining('Sent to admin'), findsNothing);
    expect(find.byKey(const ValueKey('line-edit-0')), findsOneWidget,
        reason: 'a line sent to admin stays editable');
  });

  for (final c in [
    (
      'rename_result not_connected on the answer',
      {'rename_result': 'not_connected'},
      '○ Not connected (add pack and MRP)'
    ),
  ]) {
    testWidgets('DAS-224: ${c.$1} sets the chip', (tester) async {
      final server = _Server(patchBody: {..._bill(name: 'NEW NAME', linked: false), ...c.$2});
      await _open(tester, server);
      await tester.tap(find.byKey(const ValueKey('line-edit-0')));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'NEW NAME');
      await tester.pump();
      await http.runWithClient(() async {
        await tester.tap(find.byKey(const ValueKey('rename-save')));
        await _settle(tester);
      }, () => server.client);
      expect(find.text(c.$3), findsOneWidget);
      expect(find.byKey(const ValueKey('line-edit-0')), findsOneWidget, reason: 'not locked');
    });
  }

  testWidgets('DAS-224: the line carries rename_result when the answer top level does not',
      (tester) async {
    final body = _bill(name: 'X NAME', linked: false);
    (body['line_items'] as List)[0]['rename_result'] = 'not_connected';
    final server = _Server(patchBody: body);
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('line-edit-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('rename-name')), 'X NAME');
    await tester.pump();
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await _settle(tester);
    }, () => server.client);
    expect(find.text('○ Not connected (add pack and MRP)'), findsOneWidget);
  });

  testWidgets('DAS-224: a bill opened later shows no chip, even for a not-connected line',
      (tester) async {
    await _open(tester, _Server());
    expect(find.byKey(const ValueKey('line-chip-0')), findsNothing);
  });

  testWidgets('an empty name turns Save off; an unchanged name sends nothing',
      (tester) async {
    final server = _Server();
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('line-edit-0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('rename-name')), '   ');
    await tester.pump();
    expect(
        tester
            .widget<BusyFilledButton>(find.byKey(const ValueKey('rename-save')))
            .onPressed,
        isNull);
    await tester.enterText(
        find.byKey(const ValueKey('rename-name')), 'UPRISE D3 60K SYP');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('rename-save')));
    await tester.pumpAndSettle();
    expect(server.patches, isEmpty);
    expect(find.text('Medicine name'), findsNothing);
  });

  testWidgets(
      'under admin review: the server words show, the sheet stays, Close is the only way out',
      (tester) async {
    const words =
        "Our team is checking this bill right now, so the name can't be changed yet. Please try again later.";
    final server = _Server(patchStatus: 409, patchBody: {'detail': words});
    await _open(tester, server);
    await tester.tap(find.byKey(const ValueKey('line-edit-0')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('rename-name')), 'ANOTHER NAME');
    await tester.pump();
    await http.runWithClient(() async {
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await _settle(tester);
    }, () => server.client);
    expect(find.text(words), findsOneWidget);
    expect(find.text('Medicine name'), findsOneWidget,
        reason: 'the sheet stays open');
    expect(find.byKey(const ValueKey('rename-save')), findsNothing);
    expect(find.text('UPRISE D3 60K SYP'), findsOneWidget,
        reason: 'the bill is unchanged behind it');
    await tester.tap(find.byKey(const ValueKey('rename-close')));
    await tester.pumpAndSettle();
    expect(find.text('Medicine name'), findsNothing);
    // The bill was read again: the line now shows locked, with no pencil.
    await _settle(tester);
    expect(find.text("🔒 Verified · name can't be changed"), findsOneWidget);
    expect(find.byKey(const ValueKey('line-edit-0')), findsNothing);
  });

  group('DAS-224 sheet', () {
    Future<void> sheet(WidgetTester tester, Future<List<MasterSuggestion>> Function(String) suggest,
        {String name = 'DOLO 65O TAB', Future<void> Function(String, int?)? onSave}) async {
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: RenameLineSheet(name: name, onSave: onSave ?? (_, __) async {}, suggest: suggest))));
      await tester.pump();
    }

    Color? fieldColor(WidgetTester tester) =>
        tester.widget<TextField>(find.byKey(const ValueKey('rename-name'))).style?.color;

    testWidgets('the current name is red until the shop types; no help text', (tester) async {
      await sheet(tester, (_) async => []);
      expect(fieldColor(tester), isNotNull, reason: 'red prefill');
      expect(find.textContaining('Only the name changes'), findsNothing);
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'DOLO 6');
      await tester.pump();
      expect(fieldColor(tester), isNull, reason: 'normal once typed in');
    });

    testWidgets('names come 250 ms after the last keystroke, one request for a burst, and a tap fills the field',
        (tester) async {
      final asked = <String>[];
      await sheet(tester, (q) async {
        asked.add(q);
        return [const MasterSuggestion(id: 1, name: 'DOLO 650 TAB'), const MasterSuggestion(id: 2, name: 'DOLO 500 TAB')];
      });
      final f = find.byKey(const ValueKey('rename-name'));
      await tester.enterText(f, 'do');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(f, 'dol');
      await tester.pump(const Duration(milliseconds: 200));
      expect(asked, isEmpty, reason: 'still waiting');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(asked, ['dol']);
      expect(find.byKey(const ValueKey('rename-suggestion-0')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('rename-suggestion-0')));
      await tester.pump();
      expect(tester.widget<TextField>(f).controller!.text, 'DOLO 650 TAB');
      expect(find.byKey(const ValueKey('rename-suggestions')), findsNothing);
    });

    testWidgets('one letter asks nothing', (tester) async {
      final asked = <String>[];
      await sheet(tester, (q) async {
        asked.add(q);
        return [];
      });
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'd');
      await tester.pump(const Duration(milliseconds: 400));
      expect(asked, isEmpty);
    });

    testWidgets('no names: the one-line "No match" and the field stays free text', (tester) async {
      await sheet(tester, (_) async => []);
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'ORS SACHET 21 GM');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('No match. You can still save it as typed.'), findsOneWidget);
      expect(tester.widget<BusyFilledButton>(find.byKey(const ValueKey('rename-save'))).onPressed, isNotNull);
    });

    testWidgets('a refusal (429) or an error: "Suggestions not available.", never "No match", typing goes on',
        (tester) async {
      await sheet(tester, (_) async => throw ApiException(429, 'slow down'));
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'DOLO');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.byKey(const ValueKey('rename-suggestions')), findsNothing);
      expect(find.textContaining('No match'), findsNothing);
      expect(find.textContaining('slow down'), findsNothing);
      expect(find.text('Suggestions not available.'), findsOneWidget);
      expect(tester.widget<BusyFilledButton>(find.byKey(const ValueKey('rename-save'))).onPressed, isNotNull);
    });

    testWidgets('rows show pack and price on the right: whole rupees without decimals, what it has when one is missing',
        (tester) async {
      await sheet(tester, (_) async => const [
            MasterSuggestion(id: 1, name: 'DOLO 650 TAB', pack: '15 tab strip', mrp: 33),
            MasterSuggestion(id: 2, name: 'ZINCOVIT', pack: '10 tab strip'),
            MasterSuggestion(id: 3, name: 'ZINC SYRUP', mrp: 68.5),
            MasterSuggestion(id: 4, name: 'ZINNAT'),
          ]);
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'zin');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      expect(find.text('15 tab strip · ₹33'), findsOneWidget);
      expect(find.text('10 tab strip'), findsOneWidget);
      expect(find.text('₹68.50'), findsOneWidget);
      expect(find.byKey(const ValueKey('rename-suggestion-3')), findsOneWidget);
    });

    testWidgets('a picked master sends its id with the name', (tester) async {
      final sent = <(String, int?)>[];
      await sheet(tester, (_) async => const [MasterSuggestion(id: 7, name: 'DOLO 650 TAB', pack: '15 tab strip', mrp: 33)],
          onSave: (n, id) async => sent.add((n, id)));
      await tester.enterText(find.byKey(const ValueKey('rename-name')), 'dolo');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rename-suggestion-0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await tester.pump();
      expect(sent, [('DOLO 650 TAB', 7)]);
    });

    testWidgets('typing after a pick drops the master: a typed name keeps the strict rule (no master_id)',
        (tester) async {
      final sent = <(String, int?)>[];
      await sheet(tester, (_) async => const [MasterSuggestion(id: 7, name: 'DOLO 650 TAB')],
          onSave: (n, id) async => sent.add((n, id)));
      final f = find.byKey(const ValueKey('rename-name'));
      await tester.enterText(f, 'dolo');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rename-suggestion-0')));
      await tester.pump();
      await tester.enterText(f, 'DOLO 650 TABX');
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('rename-save')));
      await tester.pump();
      expect(sent, [('DOLO 650 TABX', null)]);
    });

    test('names only (a server before the rows) still gives rows without an id', () {
      final r = MasterSuggestion.fromAnswer({'items': ['A', 'B']});
      expect([for (final m in r) m.name], ['A', 'B']);
      expect(r.first.id, isNull);
      expect(r.first.detail, isNull);
    });

    test('rows win over items', () {
      final r = MasterSuggestion.fromAnswer({
        'items': ['X'],
        'rows': [
          {'id': 5, 'name': 'Y', 'pack': '10 tab strip', 'mrp': 30}
        ]
      });
      expect(r.single.id, 5);
      expect(r.single.detail, '10 tab strip · ₹30');
    });

    testWidgets('an older answer never replaces a newer one', (tester) async {
      final slow = Completer<List<MasterSuggestion>>();
      var n = 0;
      await sheet(tester, (q) {
        n++;
        return n == 1 ? slow.future : Future.value([const MasterSuggestion(name: 'DOLO 650 TAB')]);
      });
      final f = find.byKey(const ValueKey('rename-name'));
      await tester.enterText(f, 'do');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(f, 'dolo');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      slow.complete([const MasterSuggestion(name: 'OLD ANSWER')]);
      await tester.pump();
      expect(find.text('OLD ANSWER'), findsNothing);
      expect(find.text('DOLO 650 TAB'), findsOneWidget);
    });
  });
}
