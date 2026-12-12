import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/inline_message.dart';
import '../../sales/data/sale_api.dart';
import '../models/day_view.dart';
import '../models/profit_items.dart';

/// The margin's green: the web's mint on the dark theme, the theme's own on light.
Color marginGreen(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark ? const Color(0xFF7EE2B8) : Theme.of(context).colorScheme.primary;

/// What the shop earned on one day, medicine by medicine (DAS-222, the web's
/// ProfitScreen). Margin = MRP minus purchase rate for what was sold, before
/// any discount given. Opened from the Day page's profit tile. One page of
/// GET /sales/day-items at a time (10 rows, Previous / Next).
class ProfitScreen extends StatefulWidget {
  final String date;
  final DateTime? now;
  const ProfitScreen({super.key, required this.date, this.now});

  @override
  State<ProfitScreen> createState() => _ProfitScreenState();
}

class _ProfitScreenState extends State<ProfitScreen> {
  int _offset = 0;
  ProfitPage? _data;

  /// A message, or [_old] for a server without the list.
  String? _error;
  static const _old = 'old';
  DaySummary? _summary;
  int _asked = 0;
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    unawaited(_loadSummary());
    unawaited(_load());
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _loadSummary() async {
    try {
      final j = await ApiClient.instance.salesSummary(startDate: widget.date, endDate: widget.date);
      final s = DaySummary.fromSummary(j);
      if (mounted) setState(() => _summary = s);
    } catch (_) {
      // The list below still works without the total line.
    }
  }

  Future<void> _load() async {
    final mine = ++_asked;
    setState(() {
      _data = null;
      _error = null;
    });
    try {
      final j = await ApiClient.instance.salesDayItems(date: widget.date, limit: kProfitPageSize, offset: _offset);
      if (!mounted || mine != _asked) return;
      final page = ProfitPage.fromJson(j);
      setState(() {
        _data = page;
        _error = page == null ? _old : null;
      });
    } on ApiException catch (e) {
      if (!mounted || mine != _asked) return;
      setState(() => _error = e.statusCode == 404 ? _old : 'Could not load this list: ${e.message}');
    } catch (e) {
      if (!mounted || mine != _asked) return;
      setState(() => _error = 'Could not load this list: $e');
    }
  }

  void _go(int offset) {
    _offset = offset;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final today = widget.now ?? DateTime.now();
    final colors = Theme.of(context).colorScheme;
    final s = _summary;
    final data = _data;
    return Scaffold(
      appBar: AppBar(title: Text('Profit · ${dayTitle(widget.date, today)}')),
      body: SafeArea(
        child: ListView(
          controller: _scroll,
          padding: const EdgeInsets.all(Spacing.l),
          children: [
            if (s?.profit != null)
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Expanded(
                    child: Text('Margin at MRP, before discounts',
                        style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant))),
                Text(rupeesWhole(s!.profit!),
                    key: const ValueKey('profit-total'),
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: marginGreen(context))),
              ]),
            if ((s?.profitMissing ?? 0) > 0)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(
                    '${s!.profitMissing} ${s.profitMissing == 1 ? 'item has' : 'items have'} no purchase rate and ${s.profitMissing == 1 ? 'is' : 'are'} not counted',
                    style: const TextStyle(fontSize: 13, color: Color(0xFFF2C76B))),
              ),
            const SizedBox(height: Spacing.m),
            if (_error == _old)
              const EmptyHint(
                  key: ValueKey('profit-old'),
                  icon: Icons.receipt_long_outlined,
                  text: 'This list is not available yet. Please try again later.')
            else if (_error != null)
              SizedBox(height: 240, child: LoadFailed(_error, onRetry: _load))
            else if (data == null)
              Column(key: const ValueKey('profit-loading'), children: [
                for (var i = 0; i < 4; i++)
                  Container(
                    height: 64,
                    margin: const EdgeInsets.only(bottom: Spacing.s),
                    decoration: BoxDecoration(
                        color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(AppRadius.card)),
                  ),
              ])
            else if (data.items.isEmpty)
              const EmptyHint(
                  key: ValueKey('profit-empty'),
                  icon: Icons.receipt_long_outlined,
                  text: 'Nothing was sold on this day.')
            else ...[
              for (var i = 0; i < data.items.length; i++) _row(context, data.items[i], i),
              const SizedBox(height: Spacing.s),
              _pager(context, data),
              const SizedBox(height: Spacing.m),
              Text(
                  'Margin is MRP minus purchase rate for what was sold. It is before any discount given, so it is not the money the shop kept.',
                  style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, ProfitRow r, int i) {
    final colors = Theme.of(context).colorScheme;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final miss = r.profit == null;
    return Card(
      key: ValueKey('profit-row-$i'),
      margin: const EdgeInsets.only(bottom: Spacing.s),
      child: Padding(
        padding: const EdgeInsets.all(Spacing.m),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: Text(r.name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
            const SizedBox(width: Spacing.s),
            Text(miss ? r.missingReason! : rupeesWhole(r.profit!),
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: miss ? 13 : 16,
                    color: miss ? const Color(0xFFF2C76B) : marginGreen(context))),
          ]),
          const SizedBox(height: Spacing.xs),
          Wrap(spacing: Spacing.m, children: [
            Text('Sold ${r.soldText}', style: muted),
            Text('Purchase ${r.rateText}', style: muted),
            Text('MRP ${r.mrpText}', style: muted),
          ]),
        ]),
      ),
    );
  }

  Widget _pager(BuildContext context, ProfitPage data) {
    final (page, pages) = data.position;
    final muted = TextStyle(fontSize: 13, color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      OutlinedButton(
        key: const ValueKey('profit-prev'),
        onPressed: page <= 1 ? null : () => _go((data.offset - data.limit).clamp(0, 1 << 30)),
        child: const Text('‹ Previous'),
      ),
      Flexible(
        child: Text('Page $page of $pages · ${plural(data.total, 'item')}',
            key: const ValueKey('profit-page'), textAlign: TextAlign.center, style: muted),
      ),
      OutlinedButton(
        key: const ValueKey('profit-next'),
        onPressed: page >= pages ? null : () => _go(data.offset + data.limit),
        child: const Text('Next ›'),
      ),
    ]);
  }
}
