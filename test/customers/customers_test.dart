import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/config/customers.dart';
import 'package:gst_bill_app/features/customers/data/customer_api.dart';
import 'package:gst_bill_app/features/customers/models/customer.dart';
import 'package:gst_bill_app/features/customers/presentation/customer_detail_screen.dart';
import 'package:gst_bill_app/features/customers/presentation/customers_screen.dart';
import 'package:gst_bill_app/features/sales/data/sale_api.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_receipt_screen.dart';
import 'package:gst_bill_app/features/sales/presentation/sale_review_screen.dart';
import '../sales/details_sheet.dart';

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status,
        headers: {'content-type': 'application/json'});

Map<String, dynamic> _row(int id, String? name, String? phone,
        {int sales = 2}) =>
    {
      'id': id,
      'name': name,
      'phone': phone,
      'created_at': '2026-11-01T00:00:00Z',
      'sale_count': sales,
      'last_sale_date': '2026-12-01',
      'total_spent': 250.5,
    };

Map<String, dynamic> _rx(int id, {List<String> images = const ['6/a.jpg']}) => {
      'id': id,
      'customer_id': 1,
      'images': images,
      'description': 'twice a day',
      'doctor_name': 'Dr. Mehta',
      'rx_date': '2026-11-20',
      'created_at': '2026-11-20T10:00:00Z',
    };

Future<void> _settle(WidgetTester tester) async {
  await tester
      .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({'token': 't'});
    ApiClient.instance.token = 't';
  });
  tearDown(() => kCustomersEnabled = false);

  test('the customers switch is off unless a build turns it on', () {
    expect(const bool.fromEnvironment('CUSTOMERS'), isFalse);
  });

  group('models', () {
    test('a customer reads its row, with and without a name', () {
      final c = Customer.fromJson(_row(1, 'Asha', '9876543210'));
      expect((c.label, c.saleCount, c.totalSpent, c.lastSaleDate),
          ('Asha', 2, 250.5, '2026-12-01'));
      expect(
          Customer.fromJson(_row(2, null, '9876543210')).label, '9876543210');
      expect(Customer.fromJson(_row(3, '', null, sales: 0)).label, 'Customer');
    });

    test('a prescription labels itself by date and doctor, once', () {
      final rx = Prescription.fromJson(_rx(5));
      expect(rx.label, '2026-11-20 · Dr Mehta');
      expect(const Prescription(id: 1, customerId: 1).label, 'Prescription');
    });

    test('cleanPhone keeps 6 to 15 digits and folds an Indian prefix to ten',
        () {
      expect(cleanPhone('98765 43210'), '9876543210');
      expect(cleanPhone('+91 98765-43210'), '9876543210');
      expect(cleanPhone('09876543210'), '9876543210');
      expect(cleanPhone('+971 50 123 4567'), '971501234567');
      expect(cleanPhone('00971501234567'), '971501234567');
      expect(cleanPhone('123456'), '123456');
      expect(cleanPhone('12345'), isNull);
      expect(cleanPhone('1234567890123456'), isNull);
      expect(cleanPhone(''), isNull);
      // A coded customer's code passes as it is (the form pre-fills it), and is not a phone.
      expect(cleanPhone('0001'), '0001');
      expect(cleanPhone(' 00123 '), '00123');
      expect(cleanPhone('000'), isNull);
      expect(cleanPhone('1234'), isNull);
      expect(isShopCode('0001'), isTrue);
      expect(isShopCode('9876543210'), isFalse);
      final coded =
          Customer.fromJson({'id': 3, 'name': 'Asha', 'phone': '0002'});
      expect((coded.phoneIsCode, coded.phoneLine), (true, 'Code 0002'));
      expect(Customer.fromJson(_row(1, 'Asha', '9876543210')).phoneLine,
          '9876543210');
    });
  });

  group('requests', () {
    test('the next page is asked from the last row by name and id', () async {
      final seen = <Uri>[];
      await http.runWithClient(() async {
        await ApiClient.instance.listCustomers(
            q: ' as ', after: Customer.fromJson(_row(9, 'Asha', null)));
      },
          () => MockClient((req) async {
                seen.add(req.url);
                return _json([]);
              }));
      expect(seen.single.path, '/customers');
      expect(seen.single.queryParameters,
          {'q': 'as', 'limit': '50', 'after_name': 'Asha', 'after_id': '9'});
    });

    test(
        'a prescription goes up as a form: repeated photos, then the text fields',
        () async {
      late http.BaseRequest sent;
      late String body;
      await http.runWithClient(() async {
        final rx = await ApiClient.instance.addPrescription(1,
            photos: [
              [1, 2, 3],
              [4, 5]
            ],
            description: ' twice a day ',
            doctorName: '',
            rxDate: '2026-11-20');
        expect(rx.id, 7);
      },
          () => MockClient((req) async {
                sent = req;
                body = req.body;
                return _json(_rx(7), 201);
              }));
      expect(sent.url.path, '/customers/1/prescriptions');
      expect('name="photos"'.allMatches(body).length, 2);
      expect(body, contains('twice a day'));
      expect(body, contains('2026-11-20'));
      expect(body, isNot(contains('doctor_name')));
    });

    test(
        'a sale carries the customer and prescription ids, and leaves them out when none',
        () async {
      final bodies = <Map<String, dynamic>>[];
      final cart = [
        CartEntry(
            productBatchId: 31,
            productName: 'Pan',
            qty: 1,
            rate: 50,
            gstPct: 12)
      ];
      await http.runWithClient(() async {
        await ApiClient.instance
            .createSale(lineItems: cart, customerId: 4, prescriptionId: 8);
        await ApiClient.instance.createSale(lineItems: cart);
      },
          () => MockClient((req) async {
                bodies.add(jsonDecode(req.body) as Map<String, dynamic>);
                return _json({'sale_id': 1});
              }));
      expect((bodies[0]['customer_id'], bodies[0]['prescription_id']), (4, 8));
      expect(bodies[1].containsKey('customer_id'), isFalse);
      expect(bodies[1].containsKey('prescription_id'), isFalse);
    });

    test('a saved sale reads its links, and an older server has none', () {
      final base = {
        'id': 1,
        'sale_no': 'S1',
        'sale_date': '2026-12-01',
        'subtotal': 1,
        'total_cgst': 0,
        'total_sgst': 0,
        'grand_total': 1,
        'line_items': <Object>[],
      };
      final linked = SaleDetail.fromJson(
          {...base, 'customer_id': 4, 'prescription_id': 8});
      expect((linked.customerId, linked.prescriptionId), (4, 8));
      expect(SaleDetail.fromJson(base).customerId, isNull);
    });
  });

  group('screens', () {
    testWidgets(
        'the list shows customers, searches by what is typed, and opens one',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      final asked = <Map<String, String>>[];
      final server = MockClient((req) async {
        final p = req.url.path;
        if (p == '/customers') {
          asked.add(req.url.queryParameters);
          final q = req.url.queryParameters['q'];
          return _json(q == null
              ? [
                  _row(1, 'Asha', '9876543210'),
                  _row(2, null, '9123456780', sales: 0)
                ]
              : [_row(2, null, '9123456780', sales: 0)]);
        }
        if (p == '/customers/1') {
          return _json({
            ..._row(1, 'Asha', '9876543210'),
            'prescriptions': [_rx(5)]
          });
        }
        if (p == '/customers/1/sales') {
          return _json([
            {
              'id': 11,
              'sale_no': 'S-0011',
              'sale_date': '2026-12-01',
              'payment_mode': 'cash',
              'grand_total': 112,
              'doctor_name': null,
              'prescription_id': 5
            },
          ]);
        }
        return _json({'detail': 'unexpected $p'}, 404);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: CustomersScreen()));
        await _settle(tester);
        expect(find.text('Asha'), findsOneWidget);
        expect(find.text('9123456780'), findsOneWidget);
        expect(find.text('No bills yet'), findsOneWidget);

        await tester.enterText(
            find.byKey(const ValueKey('customers-search')), '91');
        await tester.pump(const Duration(milliseconds: 300));
        await _settle(tester);
        expect(asked.last['q'], '91');
        expect(find.text('Asha'), findsNothing);

        await tester.enterText(
            find.byKey(const ValueKey('customers-search')), '');
        await tester.pump(const Duration(milliseconds: 300));
        await _settle(tester);
        await tester.tap(find.text('Asha'));
        await _settle(tester);
        expect(find.text('Prescriptions'), findsOneWidget);
        expect(find.text('2026-11-20 · Dr Mehta'), findsOneWidget);
        expect(find.text('S-0011'), findsOneWidget);
        expect(find.textContaining('with prescription'), findsOneWidget);
      }, () => server);
    });

    testWidgets(
        'a search that fails says so above the rows it left, and a new search starts at the top',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 600));
      final server = MockClient((req) async {
        if (req.url.path != '/customers') {
          return _json({'detail': 'unexpected'}, 404);
        }
        if (req.url.queryParameters['q'] == 'x') {
          return _json({'detail': 'down'}, 500);
        }
        return _json(
            [for (var i = 0; i < 12; i++) _row(i + 1, 'Cust $i', null)]);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(const MaterialApp(home: CustomersScreen()));
        await _settle(tester);
        await tester.drag(find.byType(ListView).first, const Offset(0, -600));
        await tester.pump();
        await tester.enterText(
            find.byKey(const ValueKey('customers-search')), 'x');
        await tester.pump(const Duration(milliseconds: 300));
        await _settle(tester);
        expect(find.textContaining('Could not load customers'), findsOneWidget);
        expect(find.text('Cust 0'), findsOneWidget,
            reason: 'back at the top, with the failure above it');
      }, () => server);
    });

    testWidgets(
        'a saved bill opens only its own prescription, never the customer\'s list',
        (tester) async {
      kCustomersEnabled = true;
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      final asked = <String>[];
      final server = MockClient((req) async {
        asked.add('${req.method} ${req.url.path}');
        final p = req.url.path;
        if (p == '/sales/7') {
          return _json({
            'id': 7,
            'sale_no': 'S-7',
            'sale_date': '2026-12-01',
            'subtotal': 10,
            'total_cgst': 0,
            'total_sgst': 0,
            'grand_total': 10,
            'customer_id': 1,
            'prescription_id': 5,
            'line_items': <Object>[],
          });
        }
        if (p == '/customers/1/prescriptions/5') {
          return _json(_rx(5, images: []));
        }
        if (p == '/account') return _json({});
        return _json({'detail': 'unexpected $p'}, 404);
      });
      await http.runWithClient(() async {
        await tester
            .pumpWidget(const MaterialApp(home: SaleReceiptScreen(saleId: 7)));
        await _settle(tester);
        await tester.tap(find.byKey(const ValueKey('receipt-prescription')));
        await _settle(tester);
        expect(find.text('2026-11-20 · Dr Mehta'), findsOneWidget);
        expect(find.text('twice a day'), findsOneWidget);
        expect(find.byTooltip('Delete'), findsNothing,
            reason: 'the bill\'s view only reads');
      }, () => server);
      expect(asked, contains('GET /customers/1/prescriptions/5'));
      expect(
          asked.where((a) => a.contains('/prescriptions') && !a.endsWith('/5')),
          isEmpty,
          reason: 'the customer\'s whole list is never asked for');
    });

    testWidgets(
        'a bill with no prescription, or the switch off, shows no Prescription attached',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      Map<String, dynamic> sale(bool linked) => {
            'id': 7,
            'sale_no': 'S-7',
            'sale_date': '2026-12-01',
            'subtotal': 10,
            'total_cgst': 0,
            'total_sgst': 0,
            'grand_total': 10,
            'line_items': <Object>[],
            if (linked) ...{'customer_id': 1, 'prescription_id': 5},
          };
      for (final (on, linked) in [(true, false), (false, true)]) {
        kCustomersEnabled = on;
        await http.runWithClient(() async {
          await tester.pumpWidget(
              const MaterialApp(home: SaleReceiptScreen(saleId: 7)));
          await _settle(tester);
          expect(find.text('Prescription attached'), findsNothing,
              reason: 'switch $on, linked $linked');
        },
            () => MockClient((req) async =>
                req.url.path == '/sales/7' ? _json(sale(linked)) : _json({})));
      }
    });

    testWidgets(
        'a coded customer shows "Code 0001", and editing only the name sends the code back',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 1600));
      Map<String, dynamic>? patched;
      final server = MockClient((req) async {
        final p = req.url.path;
        if (req.method == 'PATCH' && p == '/customers/1') {
          patched = jsonDecode(req.body) as Map<String, dynamic>;
          return _json(_row(1, 'Asha K', '0001'));
        }
        if (p == '/customers/1') {
          return _json({..._row(1, 'Asha', '0001'), 'prescriptions': []});
        }
        if (p == '/customers/1/sales') return _json([]);
        return _json({'detail': 'unexpected $p'}, 404);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(
            const MaterialApp(home: CustomerDetailScreen(customerId: 1)));
        await _settle(tester);
        expect(find.text('Code 0001'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('customer-edit')));
        await _settle(tester);
        await tester.enterText(
            find.byKey(const ValueKey('customer-name')), 'Asha K');
        await tester.tap(find.text('Save'));
        await _settle(tester);
      }, () => server);
      expect(patched, {'name': 'Asha K', 'phone': '0001'},
          reason: 'the pre-filled code passes the form and goes back as it is');
    });

    testWidgets(
        'the sale review picks a customer and a prescription and sends both ids',
        (tester) async {
      kCustomersEnabled = true;
      await tester.binding.setSurfaceSize(const Size(800, 4000));
      Map<String, dynamic>? posted;
      final server = MockClient((req) async {
        final p = req.url.path;
        if (req.method == 'POST' && p == '/sales') {
          posted = jsonDecode(req.body) as Map<String, dynamic>;
          return _json({'sale_id': 3});
        }
        if (p == '/customers') return _json([_row(1, 'Asha', '9876543210')]);
        if (p == '/customers/1/prescriptions') {
          return _json([_rx(5, images: [])]);
        }
        return _json({'detail': 'unexpected $p'}, 404);
      });
      await http.runWithClient(() async {
        await tester.pumpWidget(MaterialApp(
          home: SaleReviewScreen(cart: [
            CartEntry(
                productBatchId: 31,
                productName: 'Pan',
                qty: 1,
                rate: 50,
                gstPct: 12)
          ]),
        ));
        await tester.pump();
        await openDetails(tester);
        expect(find.text('Buyer name (optional)'), findsNothing,
            reason: 'one Customer card, no name or phone boxes');
        expect(find.text('Customer'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('sale-pick-customer')));
        await _settle(tester);
        await tester.tap(find.text('Asha'));
        await _settle(tester);
        // The customer holds the name and phone now.
        expect(
            find.byKey(const ValueKey('sale-customer-label')), findsOneWidget);
        expect(find.text('Buyer name (optional)'), findsNothing);

        await tester.tap(find.byKey(const ValueKey('sale-pick-rx')));
        await _settle(tester);
        await tester.tap(find.text('2026-11-20 · Dr Mehta'));
        await _settle(tester);
        await doneDetails(tester);

        await tester.tap(find.text('Complete sale'));
        await _settle(tester);
      }, () => server);
      expect((posted!['customer_id'], posted!['prescription_id']), (1, 5));
    });

    testWidgets(
        'with the switch off the review shows only the name and phone boxes',
        (tester) async {
      await tester.binding.setSurfaceSize(const Size(800, 4000));
      await tester.pumpWidget(MaterialApp(
        home: SaleReviewScreen(cart: [
          CartEntry(
              productBatchId: 31,
              productName: 'Pan',
              qty: 1,
              rate: 50,
              gstPct: 12)
        ]),
      ));
      await openDetails(tester);
      expect(find.byKey(const ValueKey('sale-pick-customer')), findsNothing);
      expect(find.text('Customer phone (optional)'), findsOneWidget);
    });
  });
}
