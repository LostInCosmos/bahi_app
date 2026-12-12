import '../../../core/utils/json.dart';

/// What the Day page works out on the phone, ported from the web's
/// `dashboard/models/dayView.js` so both show the same figures: moving between
/// days, the title, the day's totals, which way a finger moved. Dates are
/// "YYYY-MM-DD" in local time, like the server's `sale_date`.

DateTime _parse(String iso) => DateTime.parse(iso);

String _iso(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// The day [n] days from [iso].
String addDays(String iso, int n) {
  final d = _parse(iso);
  return _iso(DateTime(d.year, d.month, d.day + n));
}

String dayIso(DateTime d) => _iso(d);

final _shape = RegExp(r'^\d{4}-\d{2}-\d{2}$');

/// True for a well-formed date that is today or earlier. A later day has
/// nothing to show yet.
bool isOpenableDay(String? iso, DateTime today) {
  if (iso == null || !_shape.hasMatch(iso)) return false;
  return DateTime.tryParse(iso) != null && iso.compareTo(_iso(today)) <= 0;
}

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec'
];

/// "Today", "Yesterday" or "Fri, 11 Dec" (with the year when it is not this
/// year's).
String dayTitle(String iso, DateTime today) {
  final t = _iso(today);
  if (iso == t) return 'Today';
  if (iso == addDays(t, -1)) return 'Yesterday';
  final d = _parse(iso);
  final text = '${_weekdays[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}';
  return d.year == today.year ? text : '$text ${d.year}';
}

/// One letter for the week strip: M T W T F S S.
String weekdayInitial(String iso) => _weekdays[_parse(iso).weekday - 1][0];

/// The days of the week strip: [date] in the middle, three on each side.
List<String> weekStrip(String date) =>
    [for (var n = -3; n <= 3; n++) addDays(date, n)];

/// The day's figures: from the server's GET /sales/summary (DAS-222) or, when
/// that is missing, added up from the day's two lists ([fromServer] false, and
/// no cash/online, discount or GST then).
class DaySummary {
  final double salesTotal;
  final int saleCount;
  final double purchasesTotal;
  final int purchaseCount;
  final double discount;
  final double gst;
  final double cash;
  final double online;
  final double? profit;

  /// Sold lines with no purchase rate or MRP: left out of [profit].
  final int profitMissing;
  final bool fromServer;

  const DaySummary({
    required this.salesTotal,
    required this.saleCount,
    required this.purchasesTotal,
    required this.purchaseCount,
    this.discount = 0,
    this.gst = 0,
    this.cash = 0,
    this.online = 0,
    this.profit,
    this.profitMissing = 0,
    this.fromServer = false,
  });

  double? get averageBill => saleCount > 0 ? salesTotal / saleCount : null;

  /// Added up from the day's own lists, for a server without the summary.
  factory DaySummary.fromLists(
          {required List<double> saleTotals,
          required List<double> purchaseTotals}) =>
      DaySummary(
        salesTotal: saleTotals.fold(0.0, (a, b) => a + b),
        saleCount: saleTotals.length,
        purchasesTotal: purchaseTotals.fold(0.0, (a, b) => a + b),
        purchaseCount: purchaseTotals.length,
      );

  /// The one-day `totals` of the server's answer. A day without a sale or a
  /// bill is missing from the server's list, so missing keys are zeros. Null
  /// when the answer is not one we can read: the page then uses its own sums.
  static DaySummary? fromSummary(Object? body) {
    if (body is! Map<String, dynamic>) return null;
    final t = body['totals'];
    if (t is! Map<String, dynamic>) return null;
    return DaySummary(
      salesTotal: t.dblOr('sales_total'),
      saleCount: t.intOr('sales_count'),
      purchasesTotal: t.dblOr('purchases_total'),
      purchaseCount: t.intOr('purchases_count'),
      discount: t.dblOr('discount'),
      gst: t.dblOr('gst'),
      cash: t.dblOr('cash_total'),
      online: t.dblOr('online_total'),
      // Held back until the user signs off the profit tile (web mockup
      // Dastavez-profit-mockup): the server already sends it.
      profit: kDayProfitShown ? t.dbl('profit') : null,
      profitMissing: kDayProfitShown ? t.intOr('profit_lines_missing') : 0,
      fromServer: true,
    );
  }
}

/// Whether the Day page's Profit tile (and the medicine list behind it) shows
/// when the server sends a profit. OFF in builds; `--dart-define=DAY_PROFIT=true`
/// turns it on (the e2e run does).
bool kDayProfitShown = const bool.fromEnvironment('DAY_PROFIT');

const swipeMinPx = 60.0;
const swipeMaxMs = 700;

enum SwipeDirection { next, previous }

/// Which way a finger went: [SwipeDirection.next] (moved left, the day after),
/// [SwipeDirection.previous] (moved right) or null for a tap, a scroll (mostly
/// vertical), a short move or a slow drag.
SwipeDirection? swipeDirection(double dx, double dy, int ms) {
  if (ms > swipeMaxMs || dx.abs() < swipeMinPx || dx.abs() < dy.abs() * 1.5) {
    return null;
  }
  return dx < 0 ? SwipeDirection.next : SwipeDirection.previous;
}

enum Change { up, down, same }

/// How the day's sales compare with the day before, or null when there is
/// nothing to compare (no earlier sales).
({int pct, Change direction})? salesChange(double now, double? before) {
  if (before == null || !(before > 0) || !now.isFinite) return null;
  final pct = ((now - before) / before * 100).round();
  return (
    pct: pct.abs(),
    direction: pct > 0 ? Change.up : (pct < 0 ? Change.down : Change.same)
  );
}

/// Cash's share of cash + online as a whole percent, or null when nothing was
/// paid either way.
int? cashShare(double cash, double online) {
  final total = cash + online;
  return total > 0 ? (cash / total * 100).round() : null;
}
