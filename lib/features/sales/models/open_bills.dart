import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/api/idempotency.dart';
import 'sale.dart';
import 'sale_totals.dart';

/// One bill the shopkeeper has started and not yet saved (DAS-229). Kept on
/// this phone only: the server never sees a bill until Complete sale.
class OpenBill {
  OpenBill({
    required this.id,
    required this.number,
    List<CartEntry>? lines,
    Map<String, dynamic>? details,
    IdempotencyKey? key,
    this.sentAt,
    DateTime? startedAt,
    DateTime? touchedAt,
  })  : lines = lines ?? [],
        details = details ?? {},
        key = key ?? IdempotencyKey(keptAcrossEdits: true),
        startedAt = startedAt ?? DateTime.now(),
        touchedAt = touchedAt ?? DateTime.now();

  final String id;

  /// "Bill 3". Not the sale number: that is given by the server at save.
  final int number;

  final List<CartEntry> lines;

  /// What the review fields hold (customer name, phone, GSTIN, doctor, payment
  /// mode, sale date, picks), as the screen writes them.
  final Map<String, dynamic> details;

  /// This bill's own Idempotency-Key: a retry of this bill is never a second
  /// sale, and no other bill shares it.
  final IdempotencyKey key;

  /// When a save of this bill was last sent and no answer came back.
  DateTime? sentAt;
  final DateTime startedAt;
  DateTime touchedAt;

  /// Who the bill is for, as the tab shows it (`label` is written by the form).
  String get customer => ('${details['label'] ?? ''}').trim();
  String get label => customer.isNotEmpty ? customer : 'Bill $number';
  bool get isEmpty => lines.isEmpty && customer.isEmpty;
  double get total => lines.fold(0.0, (s, l) => s + l.lineAmount);

  Map<String, dynamic> toJson() => {
        'id': id,
        'number': number,
        'lines': [for (final l in lines) cartEntryToJson(l)],
        'details': details,
        'key': key.value,
        'key_fingerprint': key.fingerprint,
        'sent_at': sentAt?.toUtc().toIso8601String(),
        'started_at': startedAt.toUtc().toIso8601String(),
        'touched_at': touchedAt.toUtc().toIso8601String(),
      };

  factory OpenBill.fromJson(Map<String, dynamic> j) => OpenBill(
        id: j['id'] as String,
        number: j['number'] as int,
        lines: [
          for (final l in (j['lines'] as List))
            cartEntryFromJson(l as Map<String, dynamic>)
        ],
        details: Map<String, dynamic>.from(j['details'] as Map),
        key: IdempotencyKey.restore(
          value: j['key'] as String,
          fingerprint: j['key_fingerprint'] as String?,
          keptAcrossEdits: true,
        ),
        sentAt: _time(j['sent_at']),
        startedAt: _time(j['started_at']),
        touchedAt: _time(j['touched_at']),
      );

  static DateTime? _time(Object? v) =>
      v == null ? null : DateTime.parse(v as String).toLocal();
}

Map<String, dynamic> cartEntryToJson(CartEntry e) => {
      'batch': e.productBatchId,
      'name': e.productName,
      'batch_no': e.batchNo,
      'qty': e.qty,
      'rate': e.rate,
      'gst': e.gstPct,
      'discount': e.discount == null
          ? null
          : {'kind': e.discount!.kind.wire, 'value': e.discount!.value},
      'available': e.available,
      'loose': e.loose,
      'unit_kind': e.unitKind,
      'pack': e.pack,
    };

CartEntry cartEntryFromJson(Map<String, dynamic> j) {
  final d = j['discount'] as Map?;
  return CartEntry(
    productBatchId: j['batch'] as int,
    productName: j['name'] as String,
    batchNo: j['batch_no'] as String?,
    qty: (j['qty'] as num).toDouble(),
    rate: (j['rate'] as num).toDouble(),
    gstPct: (j['gst'] as num).toDouble(),
    discount: d == null
        ? null
        : Discount(DiscountKind.values.firstWhere((k) => k.wire == d['kind']),
            (d['value'] as num).toDouble()),
    available: (j['available'] as num?)?.toDouble(),
    loose: j['loose'] as bool? ?? false,
    unitKind: j['unit_kind'] as String?,
    pack: j['pack'] as String?,
  );
}

/// The shop's open bills: at most [maxBills], kept in storage so they survive
/// leaving the screen and closing the app.
class OpenBills extends ChangeNotifier {
  OpenBills._(this._prefs, this._shopId);

  static const maxBills = 10;

  /// The server keeps an Idempotency-Key 24 hours. A bill whose send got no
  /// answer is safe to send again while the key is younger than this, and is
  /// "check Sales first" after it.
  static const retryWindow = Duration(hours: 20);
  static const staleAfter = Duration(days: 1);

  final SharedPreferences _prefs;
  final int _shopId;
  final List<OpenBill> bills = [];
  String? currentId;
  int _seq = 0;

  String get _storageKey => 'open_bills_$_shopId';

  /// Loads this shop's bills. A different shop's bills are dropped from the
  /// phone, so one shop never sees another's customers.
  /// The details that name a person: removed from every open bill when the
  /// shopkeeper signs out, so the next person on a shared phone does not see a
  /// customer's name or phone. The lines, the price, the discount and the
  /// payment stay (DAS-229).
  static const customerDetailKeys = [
    'buyer_name',
    'buyer_phone',
    'buyer_gstin',
    'doctor',
    'customer',
    'rx_id',
    'label',
  ];

  /// Clears [customerDetailKeys] on every open bill kept for [shopId], in
  /// storage. Only an explicit Sign out calls this; a session the server
  /// ended (a 401) keeps the bills whole, as the same shop signs back in.
  static Future<void> clearCustomersOnDevice(int shopId, {SharedPreferences? prefs}) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    final key = 'open_bills_$shopId';
    final raw = p.getString(key);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      for (final b in (j['bills'] as List)) {
        final d = (b as Map<String, dynamic>)['details'];
        if (d is Map) {
          for (final k in customerDetailKeys) {
            d.remove(k);
          }
        }
      }
      await p.setString(key, jsonEncode(j));
    } catch (_) {
      await p.remove(key); // unreadable: better gone than kept with names in it
    }
  }

  static Future<OpenBills> load(int shopId, {SharedPreferences? prefs}) async {
    final p = prefs ?? await SharedPreferences.getInstance();
    for (final k in p
        .getKeys()
        .where((k) => k.startsWith('open_bills_') && k != 'open_bills_$shopId')
        .toList()) {
      await p.remove(k);
    }
    final store = OpenBills._(p, shopId);
    final raw = p.getString(store._storageKey);
    if (raw != null) {
      try {
        final j = jsonDecode(raw) as Map<String, dynamic>;
        store.bills.addAll([
          for (final b in (j['bills'] as List))
            OpenBill.fromJson(b as Map<String, dynamic>)
        ]);
        store.currentId = j['current'] as String?;
        store._seq = j['seq'] as int? ?? 0;
      } catch (_) {
        // Unreadable: start clean rather than crash on every open.
        store.bills.clear();
      }
    }
    if (store.bills.isEmpty) store._startOne();
    if (store.currentId == null ||
        store.bills.every((b) => b.id != store.currentId)) {
      store.currentId = store.bills.first.id;
    }
    return store;
  }

  OpenBill get current => bills.firstWhere((b) => b.id == currentId);

  /// "New bill" is off while the current bill is empty, and at the cap.
  bool get canAdd => bills.length < maxBills && !current.isEmpty;

  OpenBill _startOne() {
    // Numbers restart once nothing is open.
    if (bills.isEmpty) _seq = 0;
    final b = OpenBill(
        id: '${DateTime.now().microsecondsSinceEpoch}-${++_seq}', number: _seq);
    bills.add(b);
    currentId = b.id;
    return b;
  }

  OpenBill? add() {
    if (!canAdd) return null;
    final b = _startOne();
    _changed();
    return b;
  }

  void select(String id) {
    if (bills.every((b) => b.id != id)) return;
    currentId = id;
    _dropEmptyOthers();
    _changed(touch: false);
  }

  /// A bill emptied and left behind disappears, the last one stays.
  void _dropEmptyOthers() {
    bills
        .removeWhere((b) => b.id != currentId && b.isEmpty && bills.length > 1);
  }

  /// Something on the current bill changed: stamp it and store it.
  void edited() => _changed();

  /// A saved or discarded bill goes; another becomes current, or a fresh one.
  void remove(String id) {
    bills.removeWhere((b) => b.id == id);
    if (bills.isEmpty) {
      _startOne();
    } else if (currentId == id) {
      currentId = (bills.toList()
            ..sort((a, b) => b.touchedAt.compareTo(a.touchedAt)))
          .first
          .id;
    }
    _changed(touch: false);
  }

  /// The other open bills that hold this batch, with how much each has: what
  /// the shopkeeper is told so two bills do not quietly sell the same stock
  /// (no reservation: DAS-111 lets a sale go beyond stock; this only informs).
  List<({String label, double qty})> heldElsewhere(OpenBill except, int batchId) => [
        for (final b in bills)
          if (b.id != except.id)
            // One entry per bill, however many lines of the batch it has.
            if (b.lines.any((l) => l.productBatchId == batchId))
              (
                label: b.label,
                qty: b.lines.where((l) => l.productBatchId == batchId).fold(0.0, (t, l) => t + l.qty)
              ),
      ];

  /// A bill was saved: what it sold comes off the stock the other open bills
  /// remember for the same batches, so their notes are right at once.
  void applySale(OpenBill saved) {
    for (final b in bills) {
      if (b.id == saved.id) continue;
      for (var i = 0; i < b.lines.length; i++) {
        final l = b.lines[i];
        final a = l.available;
        if (a == null) continue;
        final sold = saved.lines.where((s) => s.productBatchId == l.productBatchId).fold(0.0, (x, s) => x + s.qty);
        if (sold > 0) {
          b.lines[i] = l.edited(qty: l.qty, rate: l.rate, discount: l.discount, available: a - sold < 0 ? 0 : a - sold);
        }
      }
    }
    _changed(touch: false);
  }

  /// After a send: if the key was ended the server answered, so nothing is
  /// outstanding; if not (timeout, dropped), the send stays unanswered.
  void settle(OpenBill b) {
    if (b.key.fingerprint == null) {
      b.sentAt = null;
    }
    _changed(touch: false);
  }

  /// The answer to [b]'s save came after its screen was gone (signed out while
  /// it saved). Only storage is changed, and only this bill: a [saved] one
  /// goes, so it cannot be billed again; another keeps its key as it now is.
  /// Not [_changed]: that would write every bill back with the customers Sign
  /// out has just removed.
  Future<void> finishOnDevice(OpenBill b, {required bool saved}) async {
    await _prefs.reload();
    final raw = _prefs.getString(_storageKey);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final kept = (j['bills'] as List).cast<Map<String, dynamic>>();
      if (saved) {
        kept.removeWhere((x) => x['id'] == b.id);
      } else {
        for (final x in kept.where((x) => x['id'] == b.id)) {
          x['key'] = b.key.value;
          x['key_fingerprint'] = b.key.fingerprint;
          if (b.key.fingerprint == null) x['sent_at'] = null;
        }
      }
      await _prefs.setString(_storageKey, jsonEncode(j));
    } catch (_) {
      // Unreadable: loading it drops it.
    }
  }

  void markSent(OpenBill b, DateTime now) {
    b.sentAt = now;
    _changed(touch: false);
  }

  /// The server answered: the next send is a new attempt.
  void markAnswered(OpenBill b) {
    b.sentAt = null;
    b.key.answered();
    _changed(touch: false);
  }

  /// A send of [b] got no answer and is still inside the server's 24 hours.
  bool retryIsSafe(OpenBill b, DateTime now) =>
      b.sentAt != null && now.difference(b.sentAt!) < retryWindow;

  /// A send of [b] got no answer and is too old to retry: the shopkeeper must
  /// look in Sales first.
  bool needsCheck(OpenBill b, DateTime now) =>
      b.sentAt != null && now.difference(b.sentAt!) >= retryWindow;

  bool isOlder(OpenBill b, DateTime now) =>
      now.difference(b.touchedAt) >= staleAfter;

  /// Discards every bill untouched for over a day (the "Older" list's bulk
  /// action, after the shopkeeper confirms); the open one is never among them.
  int discardOlder(DateTime now) {
    final gone = bills
        .where((b) => b.id != currentId && isOlder(b, now))
        .map((b) => b.id)
        .toList();
    bills.removeWhere((b) => gone.contains(b.id));
    _changed(touch: false);
    return gone.length;
  }

  /// Bills matching [query] by customer name or item, newest touched first.
  List<OpenBill> search(String query) {
    final q = query.trim().toLowerCase();
    final list = bills
        .where((b) =>
            q.isEmpty ||
            b.customer.toLowerCase().contains(q) ||
            b.lines.any((l) => l.productName.toLowerCase().contains(q)))
        .toList()
      ..sort((a, b) => b.touchedAt.compareTo(a.touchedAt));
    return list;
  }

  void _changed({bool touch = true}) {
    if (touch && bills.any((b) => b.id == currentId)) {
      current.touchedAt = DateTime.now();
    }
    _prefs.setString(
      _storageKey,
      jsonEncode({
        'bills': [for (final b in bills) b.toJson()],
        'current': currentId,
        'seq': _seq
      }),
    );
    notifyListeners();
  }
}
