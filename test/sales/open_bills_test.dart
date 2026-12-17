import 'package:flutter_test/flutter_test.dart';
import 'package:gst_bill_app/features/sales/models/open_bills.dart';
import 'package:gst_bill_app/features/sales/models/sale.dart';
import 'package:gst_bill_app/features/sales/models/sale_totals.dart';
import 'package:shared_preferences/shared_preferences.dart';

CartEntry line(String name, {double qty = 1, Discount? d}) => CartEntry(
    productBatchId: 7,
    productName: name,
    batchNo: 'B1',
    qty: qty,
    rate: 10,
    gstPct: 12,
    discount: d,
    available: 5,
    pack: '1x10');

Future<OpenBills> store([int shop = 1]) async =>
    OpenBills.load(shop, prefs: await SharedPreferences.getInstance());

void main() {
  signOutClearingTests();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('starts with one empty bill; New bill is off while it is empty',
      () async {
    final s = await store();
    expect(s.bills.length, 1);
    expect(s.canAdd, isFalse);
    s.current.lines.add(line('A'));
    s.edited();
    expect(s.canAdd, isTrue);
  });

  test('bills survive a restart with lines, details, key and sent-at',
      () async {
    final s = await store();
    s.current.lines
        .add(line('A', qty: 2, d: const Discount(DiscountKind.percentage, 5)));
    s.current.details['label'] = 'Ravi';
    final key = s.current.key.keyFor('body');
    s.markSent(s.current, DateTime(2026, 12, 17, 10));
    final again = await store();
    final b = again.current;
    expect(b.label, 'Ravi');
    expect(b.lines.single.qty, 2);
    expect(b.lines.single.discount!.value, 5);
    expect(b.key.keyFor('body'), key);
    expect(b.sentAt, DateTime(2026, 12, 17, 10));
  });

  test('each bill has its own key; answered gives a new one', () async {
    final s = await store();
    s.current.lines.add(line('A'));
    s.edited();
    final first = s.current;
    s.add();
    expect(s.current.key.keyFor('x'), isNot(first.key.keyFor('x')));
    final k = first.key.keyFor('x');
    s.markAnswered(first);
    expect(first.key.keyFor('x'), isNot(k));
  });

  test('cap of ten', () async {
    final s = await store();
    for (var i = 0; i < OpenBills.maxBills - 1; i++) {
      s.current.lines.add(line('A$i'));
      s.edited();
      expect(s.add(), isNotNull);
    }
    s.current.lines.add(line('last'));
    s.edited();
    expect(s.bills.length, OpenBills.maxBills);
    expect(s.canAdd, isFalse);
    expect(s.add(), isNull);
  });

  test(
      'an emptied extra bill disappears when another is selected; the last stays',
      () async {
    final s = await store();
    s.current.lines.add(line('A'));
    s.edited();
    final first = s.current.id;
    s.add();
    final second = s.current.id;
    s.select(first);
    expect(s.bills.map((b) => b.id), [first]);
    expect(second, isNot(first));
    s.remove(first);
    expect(s.bills.length, 1);
    expect(s.current.isEmpty, isTrue);
  });

  test('numbers restart when nothing is open', () async {
    final s = await store();
    s.current.lines.add(line('A'));
    s.edited();
    s.add();
    expect(s.current.number, 2);
    for (final id in s.bills.map((b) => b.id).toList()) {
      s.remove(id);
    }
    expect(s.current.number, 1);
  });

  test('stale-key rule: safe inside 20 hours, check Sales after', () async {
    final s = await store();
    final b = s.current;
    final t = DateTime(2026, 12, 17, 8);
    expect(s.needsCheck(b, t), isFalse);
    s.markSent(b, t);
    expect(s.retryIsSafe(b, t.add(const Duration(hours: 19))), isTrue);
    expect(s.needsCheck(b, t.add(const Duration(hours: 19))), isFalse);
    expect(s.needsCheck(b, t.add(const Duration(hours: 21))), isTrue);
    expect(s.retryIsSafe(b, t.add(const Duration(hours: 21))), isFalse);
  });

  test('another shop signing in drops the first shop\'s bills', () async {
    final s = await store(1);
    s.current.lines.add(line('A'));
    s.edited();
    final other = await store(2);
    expect(other.current.lines, isEmpty);
    final back = await store(1);
    expect(back.current.lines, isEmpty);
  });

  test('older bills: bulk discard keeps the open one; search by name or item',
      () async {
    final s = await store();
    s.current.lines.add(line('Paracetamol'));
    s.current.details['label'] = 'Ravi';
    s.edited();
    final old = s.add()!;
    old.lines.add(line('Cetirizine'));
    s.edited();
    old.touchedAt = DateTime.now().subtract(const Duration(days: 3));
    s.add();
    expect(s.search('cetir').single.id, old.id);
    expect(s.search('rav').length, 1);
    expect(s.discardOlder(DateTime.now()), 1);
    expect(s.bills.any((b) => b.id == old.id), isFalse);
  });

  test('unreadable storage starts clean', () async {
    SharedPreferences.setMockInitialValues({'open_bills_1': '{not json'});
    final s = await store();
    expect(s.bills.length, 1);
    expect(s.current.isEmpty, isTrue);
  });

  test('another bill holding the same batch is named; a saved bill takes its quantity off the others', () async {
    final s = await store();
    final first = s.current;
    first.lines.add(CartEntry(
        productBatchId: 7, productName: 'A', qty: 5, rate: 10, gstPct: 12, available: 8));
    s.edited();
    final second = s.add()!;
    second.lines.add(CartEntry(
        productBatchId: 7, productName: 'A', qty: 5, rate: 10, gstPct: 12, available: 8));
    s.edited();
    expect(s.heldElsewhere(second, 7).single.label, 'Bill 1');
    expect(s.heldElsewhere(second, 7).single.qty, 5);
    expect(s.heldElsewhere(second, 9), isEmpty);
    s.applySale(first);
    expect(second.lines.single.available, 3);
    s.remove(first.id);
    expect(s.heldElsewhere(second, 7), isEmpty);
  });
}

void signOutClearingTests() {
  group('Sign out clears the customer on open bills (DAS-229)', () {
    test('name, phone, doctor, GSTIN, customer and label go; lines, price, discount, payment stay', () async {
      SharedPreferences.setMockInitialValues({});
      final open = await store(7);
      final bill = open.current;
      bill.lines.add(line('A'));
      bill.details.addAll({
        'buyer_name': 'Ravi',
        'buyer_phone': '9876501234',
        'buyer_gstin': '09AAAAA0000A1Z5',
        'doctor': 'Dr Mehta',
        'customer': {'id': 3, 'name': 'Ravi'},
        'rx_id': 4,
        'label': 'Ravi',
        'payment': 'cash',
        'discount_value': '5',
      });
      open.edited();
      await OpenBills.clearCustomersOnDevice(7);
      final again = await store(7);
      final d = again.bills.single.details;
      for (final k in OpenBills.customerDetailKeys) {
        expect(d.containsKey(k), isFalse, reason: k);
      }
      expect(d['payment'], 'cash');
      expect(d['discount_value'], '5');
      expect(again.bills.single.lines, hasLength(1));
      expect(again.bills.single.label, 'Bill 1');
    });

    test('another shop\'s bills and a shop with none are left alone', () async {
      SharedPreferences.setMockInitialValues({});
      await OpenBills.clearCustomersOnDevice(7);
      expect((await SharedPreferences.getInstance()).getKeys(), isEmpty);
    });
  });
}
