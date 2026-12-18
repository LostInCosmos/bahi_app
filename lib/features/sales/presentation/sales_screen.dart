import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/navigation/tab_screen.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/poll.dart';
import '../../../core/utils/snack.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/inline_message.dart';
import '../../inventory/data/inventory_api.dart';
import '../../inventory/data/product_catalog.dart';
import '../../inventory/models/product.dart';
import '../../inventory/widgets/product_name.dart';
import '../../voice/data/voice_api.dart';
import '../../voice/models/voice.dart';
import '../../voice/presentation/voice_order_review_screen.dart';
import '../../voice/presentation/voice_sale_screen.dart';
import '../models/sale.dart';
import '../models/sale_totals.dart';
import '../widgets/discount_field.dart';
import '../widgets/stock_note.dart';
import 'sale_receipt_screen.dart';
import 'sale_review_screen.dart';
import '../models/open_bills.dart';
import '../widgets/add_item_card.dart';
import '../widgets/all_bills_card.dart';
import '../widgets/bill_tabs.dart';

/// One submitted-but-not-yet-opened voice note, tracked here rather than on
/// VoiceSaleScreen itself so the owner can record a second note immediately
/// after submitting the first, instead of waiting through the ~7-10s
/// transcribe+parse round trip before they're even allowed to start another.
enum _VoiceJobStatus { processing, ready, failed }

class _VoiceJobItem {
  final int jobId;
  _VoiceJobStatus status = _VoiceJobStatus.processing;
  VoiceOrder? order;
  String? errorMessage;
  _VoiceJobItem({required this.jobId});
}

/// Same search idea as the inventory tab, different tap action — one
/// component's worth of behavior, reused instead of kept in sync twice.
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key});

  @override
  State<SalesScreen> createState() => SalesScreenState();
}

class SalesScreenState extends State<SalesScreen> with TabScreen {
  final _catalog = ProductCatalog.instance;
  OpenBills? _bills;

  /// The bill whose save is in flight (its tab says so).
  String? _savingId;
  final List<_VoiceJobItem> _voiceJobs = [];

  @override
  void initState() {
    super.initState();
    _catalog.addListener(_onCatalog);
    unawaited(_loadBills());
    // No _search() here deliberately — see the same note in
    // purchases_screen.dart: HomeScreen's tab switcher calls refresh() the
    // first (and every) time this tab is actually selected, so every tab
    // doesn't fetch on app open. _restoreVoiceJobs still runs unconditionally
    // though — an in-flight voice note needs to resume polling regardless of
    // which tab the owner happens to be looking at.
    _restoreVoiceJobs();
  }

  /// The shop's open bills, from the phone's storage (DAS-229).
  Future<void> _loadBills() async {
    final store = await OpenBills.load(ApiClient.instance.tenantId ?? 0);
    if (!mounted) return;
    store.addListener(_onCatalog);
    setState(() => _bills = store);
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalog);
    _bills?.removeListener(_onCatalog);
    super.dispose();
  }

  void _onCatalog() {
    if (mounted) setState(() {});
  }

  // ==================== in-flight voice job persistence ====================
  // Same tenant-scoped SharedPreferences approach as CaptureScreen's batch
  // persistence — survives the app being killed while a note is still
  // processing, scoped per tenant so switching accounts never leaks one
  // shop's in-flight voice note into another's.
  String? _voiceJobsPrefsKey() {
    final tenantId = ApiClient.instance.tenantId;
    return tenantId == null ? null : 'bahi_voice_jobs_$tenantId';
  }

  Future<void> _persistVoiceJobs() async {
    final key = _voiceJobsPrefsKey();
    if (key == null) return;
    // Just the job id — nothing else is worth caching locally. The server
    // already holds the full state (including the completed order once
    // done), so restore just re-polls; a "failed" job is already shown and
    // dismissible, not worth restoring as a stale chip.
    final ids = _voiceJobs
        .where((j) => j.status != _VoiceJobStatus.failed)
        .map((j) => j.jobId)
        .toList();
    final prefs = await SharedPreferences.getInstance();
    if (ids.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(ids));
    }
  }

  Future<void> _restoreVoiceJobs() async {
    final key = _voiceJobsPrefsKey();
    if (key == null) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null) return;
    List<dynamic> ids;
    try {
      ids = jsonDecode(raw) as List<dynamic>;
    } catch (_) {
      return;
    }
    if (ids.isEmpty || !mounted) return;
    // A restored job is always resumed by polling again, whatever it was
    // doing last session — a job that already finished resolves on the
    // very first poll (the server still has the full result), and a
    // still-processing one just picks the poll loop back up.
    final restored = ids.map((id) => _VoiceJobItem(jobId: id as int)).toList();
    setState(() => _voiceJobs.addAll(restored));
    for (final item in restored) {
      unawaited(_pollVoiceJob(item));
    }
  }

  /// Fetch the shop's products again — on opening the tab and after every
  /// sale, so the stock shown is what is left.
  @override
  Future<void> refresh() => _catalog.refresh();

  Future<void> _addItem() async {
    final store = _bills;
    if (store == null) return;
    final bill = store.current;
    final entry = await showAddItemCard(context);
    if (entry == null || !mounted) return;
    setState(() => bill.lines.add(entry));
    store.edited();
  }

  /// A bill was saved: it leaves the open bills, the stock is fetched again,
  /// and the receipt opens, as it did before open bills and as the web does
  /// (DAS-229). The receipt's "New sale" and Back both return here, to the
  /// bills still open; the line under it names the one now showing.
  void _onSaved(OpenBill bill, int saleId, List<String> oversold) {
    final store = _bills;
    if (store == null) return;
    final name = bill.label;
    store.applySale(bill);
    store.remove(bill.id);
    unawaited(refresh());
    if (!mounted) return;
    final stillOpen = store.bills.length > 1 || store.current.lines.isNotEmpty;
    final notes = [
      if (stillOpen) '${store.current.label} is still open.',
      if (oversold.isNotEmpty) '${oversold.join(', ')} went beyond stock; stock is now 0.',
    ];
    if (notes.isNotEmpty) {
      context.say('$name saved. ${notes.join(' ')}', duration: const Duration(seconds: 6));
    }
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => SaleReceiptScreen(saleId: saleId)));
  }

  Future<void> _discardCurrent() async {
    final store = _bills;
    if (store == null) return;
    final b = store.current;
    final ok = await showConfirmDialog(
      context,
      title: 'Discard this bill?',
      message:
          '${b.label} · ${plural(b.lines.length, 'item')} · ${rupees(b.total)} will be removed. Nothing has been saved.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep it',
      destructive: true,
    );
    if (ok && mounted) store.remove(b.id);
  }

  Future<void> _showAllBills() async {
    final store = _bills;
    if (store == null) return;
    await showAllBillsCard(context, store);
  }

  /// Voice sale is a second entry point into the same sell flow — record a
  /// spoken order, then let the shopkeeper review/confirm it once parsing
  /// finishes, refreshing stock counts here exactly as after a normal cart
  /// checkout. VoiceSaleScreen pops with a job id the moment the recording
  /// is submitted (not once it's parsed) — that's tracked here, in
  /// _voiceJobs, instead of blocking on it, so the owner can immediately
  /// record a second note without waiting for the first to finish.
  Future<void> _openVoiceSale() async {
    final jobId = await Navigator.of(context).push<int>(
      MaterialPageRoute(builder: (_) => const VoiceSaleScreen()),
    );
    if (jobId == null || !mounted) return;
    final item = _VoiceJobItem(jobId: jobId);
    setState(() => _voiceJobs.add(item));
    unawaited(_persistVoiceJobs());
    unawaited(_pollVoiceJob(item));
  }

  Future<void> _pollVoiceJob(_VoiceJobItem item) async {
    try {
      // No interval: the server holds the request until something changes
      // (DAS-21). And no time limit: this phone used to fail a note after 180s
      // of one attempt and drop it, though the server went on to finish it. The
      // server fails a note nobody is working on (after 15 minutes), so it
      // decides — and a dropped connection is only ever "ask again", for as
      // long as this screen is open. A restart picks the note up again.
      final job = await pollUntilTerminal<VoiceOrderJob>(
        fetch: () =>
            ApiClient.instance.getVoiceOrderJob(item.jobId, wait: true),
        isTerminal: (j) => j.isTerminal,
        transientFailures: null,
        stillWanted: () => mounted,
      );
      if (!mounted) return;
      if (job.status == 'done') {
        setState(() {
          item.status = _VoiceJobStatus.ready;
          item.order = job.order;
        });
        unawaited(_persistVoiceJobs());
        _notifyVoiceJobReady(item);
      } else {
        setState(() {
          item.status = _VoiceJobStatus.failed;
          item.errorMessage =
              job.errorMessage ?? 'Could not process that recording.';
        });
        unawaited(_persistVoiceJobs());
      }
    } catch (e) {
      // Only a refusal gets here (the note is gone, say) — or the screen has
      // closed, which needs nothing.
      if (!mounted) return;
      setState(() {
        item.status = _VoiceJobStatus.failed;
        item.errorMessage = e is ApiException
            ? 'Could not get that voice note: ${e.message}'
            : 'Could not get that voice note.';
      });
      unawaited(_persistVoiceJobs());
    }
  }

  /// Surfaces a job finishing as an actual pop-up notification (not just the
  /// chip strip, which the owner might not be looking at if they switched
  /// tabs or started a second recording) — tapping it opens straight into
  /// the review screen, same destination as tapping the chip.
  void _notifyVoiceJobReady(_VoiceJobItem item) {
    if (!mounted) return;
    final count = item.order?.itemCountHeard ?? 0;
    context.say(
      'Voice order ready — ${plural(count, 'item')} heard',
      action: SnackBarAction(
          label: 'View', onPressed: () => _openVoiceJobResult(item)),
      duration: const Duration(seconds: 6),
    );
  }

  /// Tapping a ready chip opens the review screen (same downstream flow as
  /// before — refresh stock after, show the "reversed" snackbar on undo);
  /// tapping a failed one shows the error with a way to dismiss it.
  Future<void> _openVoiceJobResult(_VoiceJobItem item) async {
    if (item.status == _VoiceJobStatus.failed) {
      // Reading the failure is dismissing it: a failed note is not worth a
      // second look, and the chip would otherwise sit there for ever.
      await showMessageDialog(context,
          title: 'Voice note',
          message: item.errorMessage ?? 'Something went wrong.');
      if (mounted) {
        setState(() => _voiceJobs.remove(item));
        unawaited(_persistVoiceJobs());
      }
      return;
    }
    if (item.status != _VoiceJobStatus.ready || item.order == null) return;
    setState(() => _voiceJobs.remove(item));
    unawaited(_persistVoiceJobs());
    final result = await Navigator.of(context).push<String>(
      MaterialPageRoute(
          builder: (_) => VoiceOrderReviewScreen(order: item.order!)),
    );
    if (!mounted) return;
    unawaited(refresh());
    if (result == 'undone') context.say('Sale reversed');
  }

  @override
  Widget build(BuildContext context) {
    final store = _bills;
    if (store == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    final current = store.current;
    return Scaffold(
      body: Column(children: [
        Row(children: [
          const Spacer(),
          if (!current.isEmpty)
            PopupMenuButton<int>(
              key: const ValueKey('bill-menu'),
              onSelected: (_) => _discardCurrent(),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 0, child: Text('Discard this bill'))
              ],
            ),
        ]),
        BillTabs(
          bills: store,
          savingId: _savingId,
          onNew: () => store.add(),
          onAll: _showAllBills,
        ),
        if (_voiceJobs.isNotEmpty)
          Padding(
            padding:
                const EdgeInsets.fromLTRB(Spacing.l, 0, Spacing.l, Spacing.s),
            child: _buildVoiceJobsStrip(context),
          ),
        // Every open bill's page is kept, so a save that is still running
        // finishes whichever tab is showing, and each bill keeps its scroll.
        Expanded(
          child: IndexedStack(
            index: store.bills.indexWhere((b) => b.id == store.currentId),
            children: [
              for (final b in store.bills)
                SaleReviewScreen(
                  key: ValueKey('bill-${b.id}'),
                  cart: b.lines,
                  bill: b,
                  bills: store,
                  onAddItem: _addItem,
                  onSaving: (saving) {
                    if (mounted) {
                      setState(() => _savingId = saving
                          ? b.id
                          : (_savingId == b.id ? null : _savingId));
                    }
                  },
                  onSaved: (id, over) => _onSaved(b, id, over),
                ),
            ],
          ),
        ),
      ]),
      floatingActionButton: ValueListenableBuilder<bool>(
        valueListenable: ApiClient.instance.voiceEnabledNotifier,
        builder: (context, voiceOn, _) => voiceOn
            ? FloatingActionButton(
                heroTag: 'voiceSaleFab',
                tooltip: 'Voice sale',
                onPressed: _openVoiceSale,
                child: const Icon(Icons.mic),
              )
            : const SizedBox.shrink(),
      ),
    );
  }

  /// Compact strip of in-flight/finished voice notes — a shop owner can
  /// have several going at once now that recording one doesn't block
  /// starting the next, so each gets its own small tappable chip instead
  /// of one modal spinner.
  Widget _buildVoiceJobsStrip(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 40,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: _voiceJobs.length,
        separatorBuilder: (context, index) => const SizedBox(width: 8),
        itemBuilder: (context, i) {
          final item = _voiceJobs[i];
          final (icon, label, color) = switch (item.status) {
            _VoiceJobStatus.processing => (
                null,
                'Voice note…',
                colors.secondaryContainer
              ),
            _VoiceJobStatus.ready => (
                Icons.check_circle,
                'Voice note ready',
                colors.primaryContainer
              ),
            _VoiceJobStatus.failed => (
                Icons.error_outline,
                'Voice note failed',
                colors.errorContainer
              ),
          };
          return ActionChip(
            avatar: icon == null ? const ButtonSpinner() : Icon(icon, size: 18),
            label: Text(label),
            backgroundColor: color,
            onPressed: item.status == _VoiceJobStatus.processing
                ? null
                : () => _openVoiceJobResult(item),
          );
        },
      ),
    );
  }
}

/// Bottom sheet for one product: pick a batch (soonest-expiring one flagged
/// "suggested", never forced — a customer asking for a longer-dated pack is
/// common enough that overriding it needs to be one tap), a quantity and a
/// price, then add that line to the cart.
class BatchPickerSheet extends StatefulWidget {
  /// The product tapped: its name shows at once, before its batches arrive.
  final ProductSummary product;
  final void Function(CartEntry entry) onAdd;
  const BatchPickerSheet(
      {super.key, required this.product, required this.onAdd});

  @override
  State<BatchPickerSheet> createState() => BatchPickerSheetState();
}

class BatchPickerSheetState extends State<BatchPickerSheet> {
  ProductDetail? _detail;
  String? _error;
  final Map<int, TextEditingController> _qtyControllers = {};
  final Map<int, TextEditingController> _rateControllers = {};
  final Map<int, TextEditingController> _discountControllers = {};
  final Map<int, DiscountKind> _discountKinds = {};

  /// The tick "Save price and discount for next time" per batch (DAS-229). It
  /// starts on when a remembered value filled the card.
  final Map<int, bool> _remember = {};

  /// A remembered price or discount existed when the card opened.
  bool _hadSaved = false;

  /// Batches whose Add was pressed with no usable price: only then does the
  /// empty price field turn red, so it is not an error before it is touched.
  final Set<int> _priceTried = {};

  @override
  void initState() {
    super.initState();
    // Held already (prefetched while the search was typed): shown at once,
    // with no request.
    final held = ProductCatalog.instance.detailFor(widget.product.id);
    if (held != null && _adopt(held)) return;
    _load();
  }

  /// Takes [detail] as this sheet's batches, only if it is the product this
  /// sheet was opened for: one product's batches are never shown, or sold,
  /// under another's name.
  bool _adopt(ProductDetail detail) {
    if (detail.id != widget.product.id) return false;
    for (final b in detail.batches) {
      _qtyControllers[b.id] = TextEditingController(text: '1');
      // Sold by the tablet (DAS-160): a tablet's share of the MRP to start
      // from. The shop may change it; the MRP itself is sometimes corrected.
      // The batch's own MRP first (a printed MRP is the ceiling), then what
      // the shop remembered for the medicine; the master list's MRP is only a
      // hint and never goes in the price (DAS-229).
      final usesSavedMrp = !b.loose.loose && b.mrp == null && detail.savedMrp != null;
      final price = b.loose.loose ? b.loose.unitMrp : (b.mrp ?? detail.savedMrp);
      _rateControllers[b.id] =
          TextEditingController(text: price?.toStringAsFixed(2) ?? '');
      // A remembered discount always prefills.
      final saved = detail.savedDiscount;
      _discountControllers[b.id] =
          TextEditingController(text: saved == null ? '' : numText(saved.value));
      _discountKinds[b.id] = saved?.type == 'amount'
          ? DiscountKind.amount
          : DiscountKind.percentage;
      _remember[b.id] = saved != null || usesSavedMrp;
    }
    _hadSaved = detail.savedMrp != null || detail.savedDiscount != null;
    _detail = detail;
    return true;
  }

  Future<void> _load() async {
    if (_error != null) setState(() => _error = null);
    try {
      final detail =
          await ProductCatalog.instance.loadDetail(widget.product.id);
      if (!mounted) return;
      if (!_adopt(detail)) {
        return setState(() => _error = 'Could not load this medicine.');
      }
      setState(() {});
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode != 404) {
        return setState(() => _error = 'Could not load product: $e');
      }
      // Merged into another product by our team (DAS-93): the list it was
      // picked from is out of date. Fetch it again and let them pick again.
      ProductCatalog.instance.noteMergedAway();
      context.say(ProductCatalog.mergedAwayMessage);
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not load product: $e');
    }
  }

  /// Ticked: the shop's price and discount for this medicine are remembered;
  /// unticked after a remembered value filled the card: forgotten (DAS-229).
  /// The line is added first; a failure here only says so.
  Future<void> _syncDefaults(ScaffoldMessengerState messenger,
      {required bool remember, double? price, Discount? discount}) async {
    final detail = _detail!;
    if (!remember && !_hadSaved) return;
    try {
      if (remember) {
        final saved = discount == null
            ? null
            : SavedDiscount(discount.kind.wire, discount.value);
        await ApiClient.instance
            .saveSaleDefaults(detail.id, mrp: price, discount: saved);
        ProductCatalog.instance
            .rememberDetail(detail.withSaved(mrp: price, discount: saved));
      } else {
        await ApiClient.instance.clearSaleDefaults(detail.id);
        ProductCatalog.instance.rememberDetail(detail.withSaved());
      }
    } catch (_) {
      messenger.showSnackBar(const SnackBar(
          content:
              Text('The bill line was added, but the price and discount were not saved for next time.')));
    }
  }

  @override
  void dispose() {
    for (final c in _qtyControllers.values) {
      c.dispose();
    }
    for (final c in _rateControllers.values) {
      c.dispose();
    }
    for (final c in _discountControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(
          left: 16,
          right: 16,
          top: 16,
          bottom: MediaQuery.of(context).viewInsets.bottom + 16,
        ),
        child: _detail == null
            ? Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductName(widget.product.name,
                      qualifier: ProductCatalog.instance.index
                          ?.qualifier(widget.product.id),
                      style: Theme.of(context).textTheme.titleMedium),
                  _error != null
                      ? LoadFailed(_error, onRetry: _load)
                      : const SizedBox(
                          height: 120,
                          child: Center(child: CircularProgressIndicator())),
                ],
              )
            : Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ProductName(_detail!.name,
                      qualifier:
                          ProductCatalog.instance.index?.qualifier(_detail!.id),
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 12),
                  if (_detail!.batches.isEmpty)
                    const Text('No batches in stock.'),
                  Flexible(
                      child: SingleChildScrollView(
                          child: Column(children: _buildBatchRows()))),
                ],
              ),
      ),
    );
  }

  List<Widget> _buildBatchRows() {
    bool suggestedShown = false;
    return _detail!.batches.map((b) {
      final isSuggested =
          !suggestedShown && !b.isExpired && b.quantityOnHand > 0;
      if (isSuggested) suggestedShown = true;
      // A batch with none left may still be sold, with a note (DAS-111); an
      // expired one never — the server refuses it too.
      final disabled = b.isExpired;
      final discountKind = _discountKinds[b.id] ?? DiscountKind.percentage;
      final quantity = double.tryParse(_qtyControllers[b.id]!.text) ?? 0;
      final rate = double.tryParse(_rateControllers[b.id]!.text) ?? 0;
      final discount =
          parseDiscount(_discountControllers[b.id]!.text, discountKind);
      final totals = computeSale([
        SaleLineInput(
            qty: quantity, rate: rate, gstPct: b.gstPct, discount: discount)
      ]);
      // With no price there is no line to take a discount off yet.
      final discountError = rate > 0 ? totals.itemErrors[0] : null;
      final priceError = rate <= 0 && _priceTried.contains(b.id)
          ? 'Enter a price above ₹0'
          : null;
      final discounted = rate > 0 &&
          discount != null &&
          discountError == null &&
          totals.itemDiscounts > 0;
      // A loose batch counts tablets everywhere on its row (DAS-160).
      final unit = b.loose;
      final available =
          unit.loose ? unit.unitsOnHand?.toDouble() : b.quantityOnHand;
      final note = quantity > 0
          ? stockNote(quantity, available,
              loose: unit.loose, unitKind: unit.unitKind)
          : null;

      return Card(
        margin: const EdgeInsets.only(bottom: 10),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      '${batchLabel(b.batchNo)}${isSuggested ? "  (suggested)" : ""}',
                      style: const TextStyle(fontWeight: FontWeight.w500),
                    ),
                  ),
                  Text(
                    b.expiryDate ?? '—',
                    style: TextStyle(
                        color: b.isExpired
                            ? Theme.of(context).colorScheme.error
                            : null),
                  ),
                ],
              ),
              Text('Available: ${unit.stock(b.quantityOnHand)}',
                  style:
                      TextStyle(color: Theme.of(context).colorScheme.outline)),
              if (unit.wholeOnly)
                Text('Sold whole only, at the pack\'s MRP',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.outline)),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _qtyControllers[b.id],
                      keyboardType: TextInputType.number,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                          labelText: unit.loose ? unit.fieldLabel : 'Qty'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _rateControllers[b.id],
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                          labelText: unit.loose
                              ? 'Price a ${unit.word} (incl. GST)'
                              : 'Price (incl. GST)',
                          errorText: priceError),
                    ),
                  ),
                ],
              ),
              if (unit.typingHint != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(unit.typingHint!,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline)),
                ),
              if (note != null) StockNote(note),
              const SizedBox(height: 12),
              DiscountField(
                label: 'Discount on this item',
                controller: _discountControllers[b.id]!,
                kind: discountKind,
                onKindChanged: (k) => setState(() => _discountKinds[b.id] = k),
                onChanged: () => setState(() {}),
                errorText: discountError,
              ),
              if (discounted)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    'Line total ${rupees(totals.grandTotal)}  (${rupees(totals.itemDiscounts)} off)',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              if (rate <= 0 && _detail!.masterMrp != null)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                      'Master list MRP ${rupees(_detail!.masterMrp!)} (for reference)',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: Theme.of(context).colorScheme.outline)),
                ),
              CheckboxListTile(
                key: ValueKey('remember-${b.id}'),
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                dense: true,
                value: _remember[b.id] ?? false,
                onChanged: (v) => setState(() => _remember[b.id] = v ?? false),
                title: const Text('Save price and discount for next time'),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: disabled || discountError != null
                      ? null
                      : () {
                          if (quantity <= 0) {
                            context.say('Enter a quantity above 0');
                            return;
                          }
                          // Tablets are whole; the server refuses part of one.
                          if (unit.loose &&
                              quantity != quantity.roundToDouble()) {
                            context
                                .say('Enter a whole number of ${unit.word}s');
                            return;
                          }
                          // A sale with no price is almost always a missing MRP,
                          // not a gift: refuse it. A free sample is a 100% discount.
                          if (rate <= 0) {
                            setState(() => _priceTried.add(b.id));
                            return;
                          }
                          final messenger = ScaffoldMessenger.of(context);
                          unawaited(_syncDefaults(
                              messenger,
                              remember: _remember[b.id] ?? false,
                              price: unit.loose ? null : rate,
                              discount: discounted ? discount : null));
                          widget.onAdd(CartEntry(
                            productBatchId: b.id,
                            productName: ProductCatalog.instance.index
                                    ?.label(_detail!.id, _detail!.name) ??
                                _detail!.name,
                            batchNo: b.batchNo,
                            qty: quantity,
                            rate: rate,
                            gstPct: b.gstPct,
                            discount: discounted ? discount : null,
                            available: available,
                            loose: unit.loose,
                            unitKind: unit.unitKind,
                            pack: _detail!.pack,
                          ));
                        },
                  child: const Text('Add'),
                ),
              ),
            ],
          ),
        ),
      );
    }).toList();
  }
}
