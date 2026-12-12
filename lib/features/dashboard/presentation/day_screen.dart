import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/inline_message.dart';
import '../../invoice/data/invoice_api.dart';
import '../../invoice/models/invoice.dart';
import '../../invoice/presentation/invoice_detail_screen.dart';
import '../../sales/data/sale_api.dart';
import '../../sales/models/sale.dart';
import '../../sales/presentation/sales_history_screen.dart';
import '../models/day_view.dart';
import 'profit_screen.dart';

/// One day in the shop: what was sold, what was bought and the day's totals
/// (DAS-222, the web's DayScreen). Opened from Home's sales card and each bar
/// of its 14-day chart. A swipe, the arrows or the week strip move to another
/// day. Per day: the sales (GET /sales), the purchase bills dated that day
/// (GET /invoices, by the bill's date) and the server's figures (GET
/// /sales/summary); a server without the summary gets the page's own sums.
class DayScreen extends StatefulWidget {
  final String date;

  /// Test hook: what "today" is.
  final DateTime? now;

  const DayScreen({super.key, required this.date, this.now});

  @override
  State<DayScreen> createState() => _DayScreenState();
}

class _Day {
  final List<SaleSummary> sales;
  final List<InvoiceSummary> invoices;
  final DaySummary summary;
  const _Day(this.sales, this.invoices, this.summary);
}

class _DayScreenState extends State<DayScreen> {
  // Days fetched this visit: a swipe back is instant and the next day is ready
  // before it is asked for.
  final _cache = <String, _Day>{};
  late final DateTime _today = widget.now ?? DateTime.now();
  late String _date =
      isOpenableDay(widget.date, _today) ? widget.date : dayIso(_today);
  _Day? _day;
  String? _error;
  bool _purchasesTab = false;
  SwipeDirection _slide = SwipeDirection.next;

  // The finger: where it went down, when, and how far the page has followed.
  Offset? _down;
  DateTime? _downAt;
  double _dx = 0;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open(_date));
  }

  Future<_Day> _fetch(String date) async {
    final results = await Future.wait<Object?>([
      ApiClient.instance.listSales(startDate: date, endDate: date),
      ApiClient.instance
          .listInvoices(startDate: date, endDate: date, byBillDate: true),
      // A server without the summary answers 404: the page adds the lists up.
      ApiClient.instance
          .salesSummary(startDate: date, endDate: date)
          .then<Object?>((b) => b, onError: (_) => null),
    ]);
    final sales = results[0] as List<SaleSummary>;
    final invoices = results[1] as List<InvoiceSummary>;
    final day = _Day(
      sales,
      invoices,
      DaySummary.fromSummary(results[2]) ??
          DaySummary.fromLists(
            saleTotals: [for (final s in sales) s.grandTotal],
            purchaseTotals: [for (final i in invoices) i.grandTotal],
          ),
    );
    _cache[date] = day;
    return day;
  }

  /// Shows [date]: from the cache at once if it was seen, and asks again either
  /// way (today's figures change while it is open). The days either side are
  /// fetched after, so the next swipe has nothing to wait for.
  Future<void> _open(String date) async {
    setState(() {
      _date = date;
      _day = _cache[date];
      _error = null;
    });
    try {
      final day = await _fetch(date);
      if (!mounted || _date != date) return;
      setState(() => _day = day);
      for (final n in [addDays(date, -1), addDays(date, 1)]) {
        if (isOpenableDay(n, _today) && !_cache.containsKey(n)) {
          unawaited(_fetch(n).then((_) {
            if (mounted) setState(() {});
          }, onError: (_) {}));
        }
      }
    } catch (e) {
      if (mounted && _date == date) {
        setState(() => _error = 'Could not load this day: $e');
      }
    }
  }

  void _go(SwipeDirection dir) {
    final target = addDays(_date, dir == SwipeDirection.next ? 1 : -1);
    if (!isOpenableDay(target, _today)) return;
    _slide = dir;
    unawaited(_open(target));
  }

  void _jump(String d) {
    if (d == _date || !isOpenableDay(d, _today)) return;
    _slide =
        d.compareTo(_date) > 0 ? SwipeDirection.next : SwipeDirection.previous;
    unawaited(_open(d));
  }

  // Raw pointer events rather than a drag recogniser: the list keeps scrolling
  // up and down, and only a mostly horizontal, quick movement changes the day.
  void _pointerDown(PointerDownEvent e) {
    _down = e.position;
    _downAt = DateTime.now();
  }

  void _pointerMove(PointerMoveEvent e) {
    final d = _down;
    if (d == null) return;
    final delta = e.position - d;
    if (delta.dx.abs() > 12 && delta.dx.abs() > delta.dy.abs() * 1.5) {
      // The page follows the finger a little, so the swipe feels held.
      setState(() {
        _dragging = true;
        _dx = delta.dx * 0.35;
      });
    }
  }

  void _pointerUp(PointerEvent e) {
    final d = _down;
    final at = _downAt;
    _down = null;
    _downAt = null;
    if (_dx != 0 || _dragging) {
      setState(() {
        _dx = 0;
        _dragging = false;
      });
    }
    if (d == null || at == null || e is PointerCancelEvent) return;
    final delta = e.position - d;
    final dir = swipeDirection(
        delta.dx, delta.dy, DateTime.now().difference(at).inMilliseconds);
    if (dir != null) _go(dir);
  }

  @override
  Widget build(BuildContext context) {
    final canNext = isOpenableDay(addDays(_date, 1), _today);
    return Scaffold(
      appBar: AppBar(title: const Text('Day')),
      body: Listener(
        onPointerDown: _pointerDown,
        onPointerMove: _pointerMove,
        onPointerUp: _pointerUp,
        onPointerCancel: _pointerUp,
        child: ListView(
          key: const ValueKey('day-list'),
          padding: const EdgeInsets.all(Spacing.l),
          children: [
            _nav(context, canNext),
            const SizedBox(height: Spacing.s),
            _week(context),
            const SizedBox(height: Spacing.m),
            AnimatedContainer(
              duration:
                  _dragging ? Duration.zero : const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              transform: Matrix4.translationValues(_dx, 0, 0),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween(
                            begin: Offset(
                                _slide == SwipeDirection.next ? 0.08 : -0.08,
                                0),
                            end: Offset.zero)
                        .animate(anim),
                    child: child,
                  ),
                ),
                child:
                    KeyedSubtree(key: ValueKey(_date), child: _page(context)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _nav(BuildContext context, bool canNext) {
    final colors = Theme.of(context).colorScheme;
    return Row(children: [
      IconButton(
        key: const ValueKey('day-prev'),
        tooltip: 'Previous day',
        onPressed: () => _go(SwipeDirection.previous),
        icon: const Icon(Icons.chevron_left),
      ),
      Expanded(
        child: Column(children: [
          Text(dayTitle(_date, _today),
              key: const ValueKey('day-title'),
              style:
                  const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          Text(_date,
              style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
        ]),
      ),
      IconButton(
        key: const ValueKey('day-next'),
        tooltip: 'Next day',
        onPressed: canNext ? () => _go(SwipeDirection.next) : null,
        icon: const Icon(Icons.chevron_right),
      ),
    ]);
  }

  Widget _week(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(children: [
      for (final d in weekStrip(_date))
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Opacity(
              opacity: isOpenableDay(d, _today) ? 1 : 0.3,
              child: Material(
                color: d == _date
                    ? colors.primary
                    : colors.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: InkWell(
                  key: ValueKey('day-chip-$d'),
                  borderRadius: BorderRadius.circular(AppRadius.control),
                  onTap: isOpenableDay(d, _today) ? () => _jump(d) : null,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.s),
                    child: Column(children: [
                      Text(weekdayInitial(d),
                          style: TextStyle(
                              fontSize: 11,
                              color: (d == _date
                                      ? colors.onPrimary
                                      : colors.onSurface)
                                  .withValues(alpha: 0.75))),
                      Text('${int.parse(d.substring(8))}',
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: d == _date
                                  ? FontWeight.w800
                                  : FontWeight.w500,
                              color: d == _date
                                  ? colors.onPrimary
                                  : colors.onSurface)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }

  Widget _page(BuildContext context) {
    final day = _day;
    if (day == null) {
      if (_error != null) {
        return LoadFailed(_error, onRetry: () => _open(_date));
      }
      return const Padding(
        padding: EdgeInsets.only(top: Spacing.xxl),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    final s = day.summary;
    final before = _cache[addDays(_date, -1)]?.summary.salesTotal;
    final change = salesChange(s.salesTotal, before);
    final split = s.fromServer ? cashShare(s.cash, s.online) : null;
    final colors = Theme.of(context).colorScheme;
    final onHero = colors.onPrimaryContainer;

    final tiles = <Widget>[
      _Tile('Purchases', rupeesWhole(s.purchasesTotal),
          plural(s.purchaseCount, 'bill')),
      if (s.fromServer && s.saleCount > 0) ...[
        _Tile('Discount given', rupeesWhole(s.discount), 'on the sales'),
        _Tile('GST collected', rupeesWhole(s.gst), 'on the sales'),
      ],
    ];

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Card(
        color: colors.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.l),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Sales',
                style: TextStyle(color: onHero.withValues(alpha: 0.85))),
            Text(rupeesWhole(s.salesTotal),
                key: const ValueKey('day-sales-total'),
                style: Theme.of(context)
                    .textTheme
                    .displaySmall
                    ?.copyWith(fontWeight: FontWeight.w800, color: onHero)),
            Text(
              '${plural(s.saleCount, 'bill')}${s.averageBill != null ? ' · average ${rupeesWhole(s.averageBill!)}' : ''}',
              style: TextStyle(color: onHero.withValues(alpha: 0.85)),
            ),
            if (change != null) ...[
              const SizedBox(height: Spacing.xs),
              Container(
                key: const ValueKey('day-delta'),
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                decoration: BoxDecoration(
                    color: onHero.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(AppRadius.chip)),
                child: Text(
                  '${change.direction == Change.up ? '▲' : change.direction == Change.down ? '▼' : '●'} '
                  '${change.direction == Change.same ? 'Same as' : '${change.pct}% ${change.direction == Change.up ? 'more' : 'less'} than'}'
                  ' the day before',
                  style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600, color: onHero),
                ),
              ),
            ],
            if (split != null) ...[
              const SizedBox(height: Spacing.m),
              ClipRRect(
                borderRadius: BorderRadius.circular(AppRadius.chip),
                child: SizedBox(
                  height: 10,
                  child: Row(children: [
                    Expanded(
                        flex: split,
                        child: Container(
                            key: const ValueKey('day-split-cash'),
                            color: onHero)),
                    Expanded(
                        flex: 100 - split,
                        child:
                            Container(color: onHero.withValues(alpha: 0.28))),
                  ]),
                ),
              ),
              const SizedBox(height: Spacing.xs),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('Cash ${rupeesWhole(s.cash)}',
                    style: TextStyle(
                        fontSize: 13, color: onHero.withValues(alpha: 0.9))),
                Text('Online ${rupeesWhole(s.online)}',
                    style: TextStyle(
                        fontSize: 13, color: onHero.withValues(alpha: 0.9))),
              ]),
            ],
          ]),
        ),
      ),
      if (s.profit != null)
        Padding(
          padding: const EdgeInsets.only(bottom: Spacing.xs),
          child: _ProfitTile(
              profit: s.profit!,
              missing: s.profitMissing,
              onTap: () => Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => ProfitScreen(date: _date, now: widget.now)))),
        ),
      for (var i = 0; i < tiles.length; i += 2)
        Padding(
          padding: const EdgeInsets.only(bottom: Spacing.xs),
          child: Row(children: [
            Expanded(child: tiles[i]),
            // An odd last tile fills its row instead of leaving a hole.
            if (i + 1 < tiles.length) ...[
              const SizedBox(width: Spacing.xs),
              Expanded(child: tiles[i + 1])
            ],
          ]),
        ),
      const SizedBox(height: Spacing.s),
      Row(children: [
        Expanded(
            child: _tab('Sales', day.sales.length, !_purchasesTab,
                () => setState(() => _purchasesTab = false), 'day-tab-sales')),
        const SizedBox(width: Spacing.s),
        Expanded(
            child: _tab(
                'Purchase bills',
                day.invoices.length,
                _purchasesTab,
                () => setState(() => _purchasesTab = true),
                'day-tab-purchases')),
      ]),
      const SizedBox(height: Spacing.s),
      if (!_purchasesTab) ...[
        if (day.sales.isEmpty)
          const EmptyHint(
              icon: Icons.receipt_long_outlined, text: 'No sales this day'),
        for (final sale in day.sales)
          SaleRow(sale,
              showDate: false, onClosed: () => unawaited(_open(_date))),
      ] else ...[
        if (day.invoices.isEmpty)
          const EmptyHint(
              icon: Icons.receipt_long_outlined,
              text: 'No purchase bills dated this day'),
        for (final inv in day.invoices)
          _BillRow(inv, onClosed: () => unawaited(_open(_date))),
      ],
    ]);
  }

  Widget _tab(
      String label, int count, bool on, VoidCallback onTap, String key) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: on ? colors.primary : colors.surfaceContainerHighest,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: InkWell(
        key: ValueKey(key),
        borderRadius: BorderRadius.circular(AppRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: Spacing.m),
          child: Center(
            child: Text('$label  $count',
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: on ? colors.onPrimary : colors.onSurface)),
          ),
        ),
      ),
    );
  }
}

/// The day's margin at MRP (DAS-222, the web's profit tile): above the other
/// tiles, shown only when the server sends a profit; opens the medicine list.
class _ProfitTile extends StatelessWidget {
  final double profit;
  final int missing;
  final VoidCallback onTap;
  const _ProfitTile({required this.profit, required this.missing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = colors.onSurfaceVariant;
    return Card(
      key: const ValueKey('day-profit-tile'),
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.card),
          side: BorderSide(color: colors.primary.withValues(alpha: 0.6))),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.m),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Profit · margin at MRP, before discounts', style: TextStyle(fontSize: 12, color: muted)),
                Text(rupeesWhole(profit),
                    key: const ValueKey('day-profit-value'),
                    style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: marginGreen(context))),
                Text('Tap to see each medicine', style: TextStyle(fontSize: 12, color: muted)),
                if (missing > 0)
                  Text(
                      '$missing ${missing == 1 ? 'item has' : 'items have'} no purchase rate and ${missing == 1 ? 'is' : 'are'} not counted',
                      key: const ValueKey('day-profit-missing'),
                      style: const TextStyle(fontSize: 12, color: Color(0xFFF2C76B))),
              ]),
            ),
            Icon(Icons.chevron_right, color: colors.primary),
          ]),
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final String title;
  final String value;
  final String sub;
  const _Tile(this.title, this.value, this.sub);

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(title, style: TextStyle(fontSize: 12, color: muted)),
          Text(value,
              style:
                  const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
          Text(sub, style: TextStyle(fontSize: 12, color: muted)),
        ]),
      ),
    );
  }
}

/// A purchase bill of the day: the supplier's letter, "supplier — number",
/// whether it has been reviewed, and the total; opens the bill.
class _BillRow extends StatelessWidget {
  final InvoiceSummary inv;
  final VoidCallback onClosed;
  const _BillRow(this.inv, {required this.onClosed});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.s),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute(
                  builder: (_) => InvoiceDetailScreen(invoiceId: inv.id)))
              .then((_) => onClosed()),
          child: Padding(
            padding: const EdgeInsets.all(Spacing.m),
            child: Row(children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: colors.secondaryContainer,
                child: Text(
                    inv.vendorName.isEmpty
                        ? '?'
                        : inv.vendorName[0].toUpperCase(),
                    style: TextStyle(
                        color: colors.onSecondaryContainer,
                        fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: Spacing.m),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${inv.vendorName} — ${inv.invoiceNo}',
                          style: const TextStyle(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis),
                      Text(inv.reviewed ? 'Reviewed' : 'Not reviewed',
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant)),
                    ]),
              ),
              const SizedBox(width: Spacing.s),
              Text(rupees(inv.grandTotal), style: amountTextStyle(context)),
            ]),
          ),
        ),
      ),
    );
  }
}
