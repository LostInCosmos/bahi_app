import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/navigation/tab_screen.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/pager.dart';
import '../../../core/utils/share_file.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/date_range_buttons.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/sale_api.dart';
import '../models/sale.dart';
import 'sale_receipt_screen.dart';

class SalesHistoryScreen extends StatefulWidget {
  /// Opened as a page (from Home, DAS-186) rather than as a tab: nothing
  /// calls [SalesHistoryScreenState.refresh] then, so it loads itself.
  final bool loadOnOpen;

  const SalesHistoryScreen({super.key, this.loadOnOpen = false});

  @override
  State<SalesHistoryScreen> createState() => SalesHistoryScreenState();
}

class SalesHistoryScreenState extends State<SalesHistoryScreen> with TabScreen {
  DateTime? _startDate;
  DateTime? _endDate;

  /// The sales, a page at a time (DAS-219); [_qStart]/[_qEnd] are the dates as
  /// they were at the last [refresh], so scrolling on never mixes a half-set
  /// range into a page.
  late final Pager<SaleSummary> _pager = Pager(_fetchPage);
  String? _qStart, _qEnd;
  bool _loading = false;
  bool _exporting = false;
  String? _error;

  // As a tab, no fetch here — see the same note in purchases_screen.dart:
  // HomeScreen's tab switcher calls refresh() the first (and every) time
  // this tab is actually selected, so every tab doesn't fetch on app open.
  @override
  void initState() {
    super.initState();
    if (widget.loadOnOpen) WidgetsBinding.instance.addPostFrameCallback((_) => refresh());
  }

  /// Called by HomeScreen when this tab is selected — IndexedStack keeps this
  /// widget's state alive across tab switches.
  @override
  Future<void> refresh() async {
    if (_loading) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _qStart = isoDate(_startDate);
      _qEnd = isoDate(_endDate);
      final current = await _pager.reload();
      if (!mounted || !current) return;
      setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load sales: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<List<SaleSummary>> _fetchPage(SaleSummary? last, int limit) =>
      ApiClient.instance.listSales(startDate: _qStart, endDate: _qEnd, limit: limit, before: last);

  Future<void> _more() async {
    if (await _pager.more() && mounted) setState(() {});
  }

  Future<void> _export() async {
    if (_exporting) return;
    setState(() {
      _exporting = true;
      _error = null;
    });
    try {
      final bytes =
          await ApiClient.instance.exportSalesExcel(startDate: isoDate(_startDate), endDate: isoDate(_endDate));
      if (!mounted) return;
      await shareBytes(context, bytes,
          name: 'sales_${DateTime.now().millisecondsSinceEpoch}.xlsx', text: 'GST sales export');
    } catch (e) {
      if (mounted) setState(() => _error = 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final footer = _pager.hasMore || _pager.loadingMore || _pager.moreError != null;
    final header = <Widget>[
      DateRangeButtons(
        start: _startDate,
        end: _endDate,
        onChanged: (start, end) => setState(() {
          _startDate = start;
          _endDate = end;
        }),
      ),
      const SizedBox(height: Spacing.m),
      Row(
        children: [
          Expanded(child: BusyOutlinedButton(busy: _loading, onPressed: refresh, label: 'Refresh')),
          const SizedBox(width: Spacing.s),
          Expanded(
              child: BusyFilledButton(busy: _exporting, onPressed: _export, label: 'Export', icon: Icons.ios_share)),
        ],
      ),
      ErrorText(_error),
      const SizedBox(height: Spacing.m),
      // Not under an error: "No sales yet" beneath "Could not load" reads as fact.
      if (_pager.items.isEmpty && !_loading && _error == null)
        const EmptyHint(icon: Icons.point_of_sale_outlined, text: 'No sales yet'),
    ];
    return RefreshIndicator(
      onRefresh: refresh,
      // Built as they scroll into view; the next page is asked for when the
      // end comes near.
      child: NearEndNotifier(
        onNearEnd: _more,
        child: ListView.builder(
          padding: const EdgeInsets.all(Spacing.l),
          itemCount: header.length + _pager.items.length + (footer ? 1 : 0),
          itemBuilder: (context, i) {
            if (i < header.length) return header[i];
            final n = i - header.length;
            if (n >= _pager.items.length) {
              return PagerFooter(loading: _pager.loadingMore, error: _pager.moreError, onRetry: _more);
            }
            return SaleRow(_pager.items[n]);
          },
        ),
      ),
    );
  }
}

/// One sale as a card: its number and buyer, the date and the total; opens the
/// receipt. Also the Day page's sales rows.
class SaleRow extends StatelessWidget {
  final SaleSummary sale;
  const SaleRow(this.sale, {super.key, this.onClosed, this.showDate = true});

  /// The Day page is already one date, so its rows leave it out.
  final bool showDate;

  /// Called when the receipt has closed (the bill may have been edited).
  final VoidCallback? onClosed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final s = sale;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.s),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context)
                .push(MaterialPageRoute(builder: (_) => SaleReceiptScreen(saleId: s.id, primaryActionLabel: 'Close')))
                .then((_) => onClosed?.call());
          },
          child: Padding(
            padding: const EdgeInsets.all(Spacing.m),
            child: Row(children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: colors.secondaryContainer,
                child: Icon(Icons.receipt_outlined, size: 18, color: colors.onSecondaryContainer),
              ),
              const SizedBox(width: Spacing.m),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${s.saleNo}${s.buyerName != null ? ' — ${s.buyerName}' : ''}',
                        style: const TextStyle(fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
                    if (showDate || s.edited)
                      Text(showDate ? (s.edited ? '${s.saleDate} · Edited' : s.saleDate) : 'Edited',
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
                  ],
                ),
              ),
              const SizedBox(width: Spacing.s),
              Text(rupees(s.grandTotal), style: amountTextStyle(context)),
            ]),
          ),
        ),
      ),
    );
  }
}

/// The sales history as a page of its own: Home's "View sales" and its
/// Recent bills' "All" open it (DAS-186; it was the Sales tab).
class SalesHistoryPage extends StatelessWidget {
  const SalesHistoryPage({super.key});

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Sales')),
        body: const SalesHistoryScreen(loadOnOpen: true),
      );
}
