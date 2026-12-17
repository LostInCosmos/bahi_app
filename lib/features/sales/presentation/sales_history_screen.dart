import 'dart:async';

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

  /// The search as sent (DAS-194): what was typed, once typing paused for
  /// 300 ms and it was 2 or more letters; empty is no search.
  final _searchController = TextEditingController();
  Timer? _debounce;
  String _qSearch = '';
  bool _searching = false;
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
  Future<void> refresh({bool force = false}) async {
    if (_loading && !force) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      _qStart = isoDate(_startDate);
      _qEnd = isoDate(_endDate);
      _qSearch = _applied(_searchController.text);
      final current = await _pager.reload();
      if (!mounted || !current) return;
      setState(() {});
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load sales: $e');
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _searching = false;
        });
      }
    }
  }

  static String _applied(String typed) => typed.trim().length >= 2 ? typed.trim() : '';

  /// The field changed: 300 ms after typing stops the list is asked again. The
  /// list on screen stays until the answer arrives.
  void _onSearchChanged(String typed) {
    setState(() {});
    _debounce?.cancel();
    if (_applied(typed) == _qSearch) return;
    _debounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() => _searching = true);
      unawaited(refresh(force: true));
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() {});
    if (_qSearch.isNotEmpty) {
      setState(() => _searching = true);
      unawaited(refresh(force: true));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// The dates a search is inside, in words, as on the web:
  /// "across all dates", "from 01 Dec 2026", "01 Dec 2026 to 17 Dec 2026".
  String _rangeText() {
    final s = _qStart == null ? null : DateTime.tryParse(_qStart!);
    final e = _qEnd == null ? null : DateTime.tryParse(_qEnd!);
    if (s != null && e != null) return '${shortDate(s)} to ${shortDate(e)}';
    if (s != null) return 'from ${shortDate(s)}';
    if (e != null) return 'up to ${shortDate(e)}';
    return 'across all dates';
  }

  /// `1 bill found for “ramesh”, across all dates` (a "+" when more pages wait).
  String _foundLine() {
    final n = _pager.items.length;
    final count = n == 1 && !_pager.hasMore ? '1 bill' : '$n${_pager.hasMore ? '+' : ''} bills';
    return '$count found for “$_qSearch”, ${_rangeText()}';
  }

  Future<List<SaleSummary>> _fetchPage(SaleSummary? last, int limit) =>
      ApiClient.instance.listSales(startDate: _qStart, endDate: _qEnd, limit: limit, before: last, q: _qSearch);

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
      const SizedBox(height: Spacing.m),
      TextField(
        key: const ValueKey('sales-search'),
        controller: _searchController,
        onChanged: _onSearchChanged,
        textInputAction: TextInputAction.search,
        decoration: InputDecoration(
          labelText: 'Search by customer, bill no. or medicine',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchController.text.isEmpty
              ? null
              : IconButton(
                  key: const ValueKey('sales-search-clear'),
                  icon: const Icon(Icons.close),
                  tooltip: 'Clear search',
                  onPressed: _clearSearch,
                ),
        ),
      ),
      if (_searching)
        const Padding(padding: EdgeInsets.only(top: Spacing.s), child: Text('Searching…'))
      else if (_qSearch.isNotEmpty && _error == null && _pager.items.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: Spacing.s),
          child: Text(_foundLine(), key: const ValueKey('sales-found-line')),
        ),
      ErrorText(_error),
      const SizedBox(height: Spacing.m),
      // Not under an error: "No sales yet" beneath "Could not load" reads as fact.
      if (_pager.items.isEmpty && !_loading && _error == null && _qSearch.isEmpty)
        const EmptyHint(icon: Icons.point_of_sale_outlined, text: 'No sales yet'),
      if (_pager.items.isEmpty && !_loading && _error == null && _qSearch.isNotEmpty)
        EmptyHint(icon: Icons.search_off, text: 'No bills match “$_qSearch”, ${_rangeText()}.'),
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
