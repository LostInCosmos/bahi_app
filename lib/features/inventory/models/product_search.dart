import '../../../core/utils/format.dart';
import 'product.dart';

// Python's `\w` on a str is "isalnum() or _": Unicode letters and numbers,
// not combining marks. Dart's `\w` is ASCII-only even with `unicode: true`,
// so the classes are spelled out — a Devanagari matra is dropped on both sides.
final _notWordOrSpace = RegExp(r'[^\p{L}\p{N}_\s]', unicode: true);
final _spaces = RegExp(r'\s+');

final _notLetterOrDigit = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// The words of [text] for the fuzzy search: lower-case, split on everything
/// that is not a letter or a digit (DAS-194).
List<String> searchWords(String text) =>
    text.toLowerCase().split(_notLetterOrDigit).where((w) => w.isNotEmpty).toList();

/// The server's `normalize_product_name`, step for step: lower-case, trim,
/// drop punctuation, collapse spaces. A search on the phone must normalise
/// exactly as the server does, or it would find different products than the
/// server's own search for the same text (DAS-94).
String normalizeProductName(String name) =>
    name.toLowerCase().trim().replaceAll(_notWordOrSpace, '').replaceAll(_spaces, ' ');

/// A shop's products, ready to search as the shopkeeper types. Each name is
/// normalised once, when the list arrives, not on every keystroke.
///
/// It also knows which products share a name. Since ADR-020 the server keeps
/// the same brand in another pack, or at another price, as a product of its
/// own, so a shop can hold two "PROMINENT CHARCOAL" (60GM at ₹140, 100GM at
/// ₹185). Wherever a name stands alone, [qualifier] says what tells such a
/// product from its namesakes — and says nothing for the common case, a name
/// the shop has once. Worked out here, once per list, not per row.
class ProductIndex {
  final List<ProductSummary> products;
  final Map<int, ProductSummary> _byId;

  /// Only products whose name another product shares have an entry; a value
  /// is the pack, failing that the MRP, failing that nothing (null) — see
  /// [qualifierFor].
  final Map<int, String?> _qualifiers;

  /// For the fuzzy search (DAS-194), worked out once per list: each name's
  /// words, the words run together, and the run-together tails from each word.
  final List<List<String>> _words;
  final List<String> _compact;

  ProductIndex(List<ProductSummary> products)
      : this._(products, [for (final p in products) normalizeProductName(p.name)]);

  ProductIndex._(this.products, List<String> keys)
      : _byId = {for (final p in products) p.id: p},
        _qualifiers = _sharedNameQualifiers(products, keys),
        _words = [for (final p in products) searchWords(p.name)],
        _compact = [for (final p in products) searchWords(p.name).join()];

  static Map<int, String?> _sharedNameQualifiers(List<ProductSummary> products, List<String> keys) {
    final byKey = <String, List<ProductSummary>>{};
    for (var i = 0; i < products.length; i++) {
      (byKey[keys[i]] ??= []).add(products[i]);
    }
    return {
      for (final group in byKey.values)
        if (group.length > 1)
          for (final p in group) p.id: qualifierFor(p, group),
    };
  }

  /// What tells [p] from the other products in [namesakes] (a group of
  /// products with its name, [p] included): its pack when no namesake prints
  /// the same pack, else its MRP when the list carries one (the soonest
  /// in-stock batch's), else its pack anyway, else nothing.
  static String? qualifierFor(ProductSummary p, List<ProductSummary> namesakes) {
    final pack = p.pack?.trim();
    final hasPack = pack != null && pack.isNotEmpty;
    // "60GM" and "60 gm" are the same pack.
    String packKey(String s) => normalizeProductName(s).replaceAll(' ', '');
    final key = hasPack ? packKey(pack) : null;
    final packUnique = hasPack && !namesakes.any((o) => o.id != p.id && o.pack != null && packKey(o.pack!) == key);
    if (packUnique) return pack;
    if (p.mrp != null) return '₹${wholeOrFixed2(p.mrp!)}';
    return hasPack ? pack : null;
  }

  /// The products that fit what was typed, best first; ties keep the list's
  /// order (by name). One rule on both apps (DAS-194, web's `ProductIndex.match`):
  /// words are split on anything that is not a letter or digit, so "T HEAL",
  /// "THEAL", "t-heal" and "T.HEAL" all find T-HEAL. Ranks: 0 the same name,
  /// 1 starts with it, 2 every typed word starts a name word (any order) or
  /// it starts at a word, 3 it is inside the name. Under [_typoBelow] results
  /// a typo pass follows (rank 4): a word may be one letter off (two on words
  /// of 7+ letters), but a word with a digit never is: 625 is not 650.
  /// Nothing typed is every product.
  List<ProductSummary> match(String query) {
    final qt = searchWords(query);
    if (qt.isEmpty) return products;
    final qc = qt.join();
    final ranked = <(int, int)>[];
    final seen = <int>{};
    for (var i = 0; i < products.length; i++) {
      final r = _rank(i, qt, qc);
      if (r >= 0) {
        ranked.add((r, i));
        seen.add(i);
      }
    }
    if (ranked.length < _typoBelow) {
      for (var i = 0; i < products.length; i++) {
        if (!seen.contains(i) && _typoMatches(_words[i], qt)) ranked.add((4, i));
      }
    }
    ranked.sort((a, b) => a.$1 != b.$1 ? a.$1.compareTo(b.$1) : a.$2.compareTo(b.$2));
    return [for (final r in ranked) products[r.$2]];
  }

  static const _typoBelow = 5;

  int _rank(int i, List<String> qt, String qc) {
    final compact = _compact[i];
    if (compact == qc) return 0;
    if (compact.startsWith(qc)) return 1;
    if (_prefixesOf(_words[i], qt)) return 2;
    if (compact.contains(qc)) return 3;
    return -1;
  }

  /// Every typed word starts a name word, a name word serving one typed word.
  static bool _prefixesOf(List<String> words, List<String> qt) {
    final used = <int>{};
    for (final t in qt) {
      var found = false;
      for (var k = 0; k < words.length; k++) {
        if (!used.contains(k) && words[k].startsWith(t)) {
          used.add(k);
          found = true;
          break;
        }
      }
      if (!found) return false;
    }
    return true;
  }

  static final _hasDigit = RegExp(r'\p{N}', unicode: true);

  static bool _typoMatches(List<String> words, List<String> qt) {
    final used = <int>{};
    for (final t in qt) {
      final digits = _hasDigit.hasMatch(t);
      final allowed = digits ? 0 : (t.length >= 7 ? 2 : (t.length >= 4 ? 1 : 0));
      var hit = -1;
      for (var k = 0; k < words.length && hit < 0; k++) {
        if (used.contains(k)) continue;
        final w = words[k];
        if (w.startsWith(t) ||
            (allowed > 0 &&
                (_within(t, w, allowed) || _within(t, w.length > t.length ? w.substring(0, t.length) : w, allowed)))) {
          hit = k;
        }
      }
      if (hit < 0) return false;
      used.add(hit);
    }
    return true;
  }

  static final _rowA = List<int>.filled(80, 0);
  static final _rowB = List<int>.filled(80, 0);

  /// Levenshtein distance of [a] and [b] is at most [max]. Two reused rows: no
  /// allocation per word, which keeps a 1,600-name scan fast on a cheap phone.
  static bool _within(String a, String b, int max) {
    if ((a.length - b.length).abs() > max) return false;
    if (b.length >= _rowA.length) return false;
    var prev = _rowA, cur = _rowB;
    for (var j = 0; j <= b.length; j++) {
      prev[j] = j;
    }
    for (var i = 1; i <= a.length; i++) {
      cur[0] = i;
      var rowMin = i;
      final ca = a.codeUnitAt(i - 1);
      for (var j = 1; j <= b.length; j++) {
        var v = prev[j - 1] + (ca == b.codeUnitAt(j - 1) ? 0 : 1);
        if (prev[j] + 1 < v) v = prev[j] + 1;
        if (cur[j - 1] + 1 < v) v = cur[j - 1] + 1;
        cur[j] = v;
        if (v < rowMin) rowMin = v;
      }
      if (rowMin > max) return false;
      final t = prev;
      prev = cur;
      cur = t;
    }
    return prev[b.length] <= max;
  }

  ProductSummary? byId(int id) => _byId[id];

  /// True when another product of the shop has this product's name.
  bool sharesName(int id) => _qualifiers.containsKey(id);

  /// Shown beside the name only when the shop has the name more than once:
  /// the pack ("60GM"), or the MRP ("₹185") when the pack is missing or the same.
  /// Null for a name the shop has once — the display stays as it was.
  String? qualifier(int id) => _qualifiers[id];

  /// [name] with its [qualifier], for a plain string: `PROMINENT CHARCOAL · 60GM`.
  String label(int id, String name) {
    final q = qualifier(id);
    return q == null ? name : '$name · $q';
  }
}

/// The same day a month after [today], held to the month's last day: 31 Jan
/// gives 28 (or 29) Feb, not 3 Mar.
DateTime oneMonthAfter(DateTime today) {
  final lastDay = DateTime(today.year, today.month + 2, 0).day;
  return DateTime(today.year, today.month + 1, today.day > lastDay ? lastDay : today.day);
}

/// The products in [products] with stock that expires between [today] and a
/// month after it, both days included, soonest first; a tie keeps the list's
/// order (by name).
///
/// A product's `expiryDate` is its soonest-expiring in-stock batch that has
/// not expired (DAS-81), so a product has a batch expiring this month exactly
/// when that one does. Stock already expired is not on the list: the server
/// leaves it out of that date.
List<ProductSummary> expiringWithinAMonth(List<ProductSummary> products, DateTime today) {
  final from = isoDate(today)!;
  final to = isoDate(oneMonthAfter(today))!;
  // YYYY-MM-DD strings sort as the dates do.
  final expiring = [
    for (final p in products)
      if (p.expiryDate != null && p.expiryDate!.compareTo(from) >= 0 && p.expiryDate!.compareTo(to) <= 0) p,
  ];
  return expiring..sort((a, b) => a.expiryDate!.compareTo(b.expiryDate!));
}

/// "Expires in 9 days · 09 Nov 2026" for a product whose stock expires
/// within a month of [today] (see [expiringWithinAMonth]); null otherwise.
/// The row's own detail line runs out of width before its expiry, so this
/// is the line that shows the date the filter is about.
String? expiryWarning(ProductSummary p, DateTime today) {
  if (expiringWithinAMonth([p], today).isEmpty) return null;
  final expiry = DateTime.parse(p.expiryDate!);
  final days = DateTime.utc(expiry.year, expiry.month, expiry.day)
      .difference(DateTime.utc(today.year, today.month, today.day))
      .inDays;
  final when = switch (days) { 0 => 'Expires today', 1 => 'Expires tomorrow', _ => 'Expires in $days days' };
  return '$when · ${shortDate(expiry)}';
}

/// A pack count at or under this is "running low": the Inventory chip and
/// the Home tab's tile count with the same rule (DAS-186; Web's LOW_STOCK_AT).
const kLowStockAt = 5;

int _byName(ProductSummary a, ProductSummary b) => a.name.toLowerCase().compareTo(b.name.toLowerCase());

/// In stock but at most [kLowStockAt] packs, fewest first.
List<ProductSummary> runningLow(List<ProductSummary> products) => [
      for (final p in products)
        if (p.quantityOnHand > 0 && p.quantityOnHand <= kLowStockAt) p,
    ]..sort((a, b) => a.quantityOnHand != b.quantityOnHand ? a.quantityOnHand.compareTo(b.quantityOnHand) : _byName(a, b));

/// Nothing on the shelf, by name.
List<ProductSummary> outOfStock(List<ProductSummary> products) => [
      for (final p in products)
        if (p.quantityOnHand <= 0) p,
    ]..sort(_byName);

/// Which stock chip is on in Inventory: one at a time (DAS-186).
enum StockFilter { low, out }

/// What another tab asks Inventory to show: the Home tab's tiles and links.
class InventoryFilter {
  final bool expiring;
  final StockFilter? stock;
  const InventoryFilter({this.expiring = false, this.stock});
}
