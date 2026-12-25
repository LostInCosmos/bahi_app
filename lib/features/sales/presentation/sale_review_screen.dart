import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/inline_message.dart';
import '../../inventory/data/product_catalog.dart';
import '../../../core/config/customers.dart';
import '../../customers/data/customer_api.dart';
import '../../customers/models/customer.dart';
import '../../customers/widgets/customer_picker_sheet.dart';
import '../../customers/widgets/prescription_image.dart';
import '../../customers/widgets/rx_picker_sheet.dart';
import '../data/sale_api.dart';
import '../models/open_bills.dart';
import '../models/sale.dart';
import '../models/sale_date.dart';
import '../models/sale_totals.dart';
import '../widgets/cart_line_editor.dart';
import '../widgets/discount_field.dart';
import '../widgets/stock_note.dart';
import '../widgets/totals_card.dart';
import 'sale_add_item_page.dart';
import '../../../core/api/idempotency.dart';

/// Buyer GSTIN stays optional and out of the way — needed for a business
/// customer, irrelevant for the walk-in retail sale that's the common case.
///
/// Pops with the new sale's id on success, or null if the user backed out.
/// Either way `cart` (owned by [SalesScreen]) may have been mutated in place
/// by row removals and edits — the caller re-renders off the same list either way.
///
/// With [editing] (DAS-214) it changes a saved sale instead: filled in from it,
/// the bill number and (unless picked) the date kept, "Save changes" sends the
/// whole bill to PUT /sales/{id}, and it pops with the server's answer (a map:
/// `sale_id`, `oversold`, ...) or null.
class SaleReviewScreen extends StatefulWidget {
  final List<CartEntry> cart;
  final SaleDetail? editing;

  /// The cart's key, held by whoever holds the cart; none when editing a bill.
  final IdempotencyKey? saleKey;

  /// The Sell tab's bill page (DAS-229): this is one of the shop's open bills.
  /// Its lines are [cart], its key is [saleKey], and what the form holds is
  /// kept in the bill so switching bills, or closing the app, loses nothing.
  /// The page has no app bar and no back: the tab around it owns those.
  final OpenBill? bill;
  final OpenBills? bills;

  /// Add item pressed (bill page only).
  final VoidCallback? onAddItem;

  /// The voice-sale button beside Add item (bill page only; shown when the
  /// shop has voice on).
  final VoidCallback? onVoice;

  /// The sale was saved: its id, and the names the server said went beyond stock.
  final void Function(int saleId, List<String> oversold)? onSaved;

  /// A save started or ended, so the tabs can show it.
  final void Function(bool saving)? onSaving;
  const SaleReviewScreen({
    super.key,
    required this.cart,
    this.editing,
    this.saleKey,
    this.bill,
    this.bills,
    this.onAddItem,
    this.onVoice,
    this.onSaved,
    this.onSaving,
  });

  @override
  State<SaleReviewScreen> createState() => _SaleReviewScreenState();
}

class _SaleReviewScreenState extends State<SaleReviewScreen> {
  /// One sale, however many times Complete sale has to be sent.
  late final _saleKey = widget.bill?.key ?? widget.saleKey ?? IdempotencyKey();
  OpenBill? get _bill => widget.bill;
  String _synced = '';
  final _buyerNameController = TextEditingController();
  final _buyerGstinController = TextEditingController();
  final _buyerPhoneController = TextEditingController();
  final _doctorController = TextEditingController();

  /// Cash unless the shopkeeper taps Online (the user, DAS-150).
  PaymentMode _paymentMode = PaymentMode.cash;

  /// Another day the shopkeeper picked; null is today (the default).
  DateTime? _saleDate;

  /// The server's refusal of the date, under the date row.
  String? _dateError;

  /// The server's refusal of the phone or the doctor, under its field.
  String? _phoneError;
  String? _doctorError;
  final _saleDiscountController = TextEditingController();
  DiscountKind _saleDiscountKind = DiscountKind.amount;
  String? _message;
  bool _saving = false;

  /// The customer and prescription this sale is linked to (customers-rx). A
  /// linked sale hides the name and phone boxes: the customer holds both.
  Customer? _customer;
  Prescription? _rx;

  SaleDetail? get _editing => widget.editing;

  @override
  void initState() {
    super.initState();
    final b = _bill;
    if (b != null) _restoreFromBill(b);
    final e = _editing;
    if (e == null) return;
    _buyerNameController.text = e.buyerName ?? '';
    _buyerGstinController.text = e.buyerGstin ?? '';
    _buyerPhoneController.text = e.buyerPhone ?? '';
    _doctorController.text = e.doctorName ?? '';
    _paymentMode = e.paymentMode ?? PaymentMode.cash;
    final d = e.discount;
    if (d != null) _saleDiscountController.text = numText(d.value);
    final cid = e.customerId;
    if (kCustomersEnabled && cid != null) {
      _customer = Customer(id: cid, name: e.buyerName, phone: e.buyerPhone);
      final rid = e.prescriptionId;
      if (rid != null) _rx = Prescription(id: rid, customerId: cid);
    }
    _openedAs = _signature();
    // Back's question follows the typing: rebuild so PopScope sees the change.
    for (final c in [
      _buyerNameController,
      _buyerGstinController,
      _buyerPhoneController,
      _doctorController
    ]) {
      c.addListener(_typed);
    }
  }

  /// What the form held when this bill was last stored (DAS-229).
  void _restoreFromBill(OpenBill b) {
    final d = b.details;
    _buyerNameController.text = '${d['buyer_name'] ?? ''}';
    _buyerGstinController.text = '${d['buyer_gstin'] ?? ''}';
    _buyerPhoneController.text = '${d['buyer_phone'] ?? ''}';
    _doctorController.text = '${d['doctor'] ?? ''}';
    _paymentMode =
        PaymentMode.fromWire(d['payment'] as String?) ?? PaymentMode.cash;
    _saleDate =
        d['sale_date'] == null ? null : DateTime.tryParse('${d['sale_date']}');
    _saleDiscountController.text = '${d['discount_value'] ?? ''}';
    _saleDiscountKind = d['discount_kind'] == 'percentage'
        ? DiscountKind.percentage
        : DiscountKind.amount;
    final c = d['customer'];
    if (kCustomersEnabled && c is Map) {
      _customer = Customer(
          id: c['id'] as int,
          name: c['name'] as String?,
          phone: c['phone'] as String?);
      final rid = d['rx_id'];
      if (rid is int) _rx = Prescription(id: rid, customerId: _customer!.id);
    }
    for (final c in [
      _buyerNameController,
      _buyerGstinController,
      _buyerPhoneController,
      _doctorController
    ]) {
      c.addListener(_syncBill);
    }
    _synced = _signature();
  }

  /// Writes the form into the open bill when it changed. Never during a
  /// build: the tabs listen to the store.
  void _syncBill() {
    final b = _bill;
    final store = widget.bills;
    if (b == null || store == null) return;
    final sig = _signature();
    if (sig == _synced) return;
    _synced = sig;
    final d = b.details;
    d['buyer_name'] = _buyerNameController.text;
    d['buyer_gstin'] = _buyerGstinController.text;
    d['buyer_phone'] = _buyerPhoneController.text;
    d['doctor'] = _doctorController.text;
    d['payment'] = _paymentMode.wire;
    d['sale_date'] = isoDate(_saleDate);
    d['discount_value'] = _saleDiscountController.text;
    d['discount_kind'] = _saleDiscountKind.wire;
    d['customer'] = _customer == null
        ? null
        : {
            'id': _customer!.id,
            'name': _customer!.name,
            'phone': _customer!.phone
          };
    d['rx_id'] = _rx?.id;
    d['label'] =
        _customer != null ? _customer!.label : _buyerNameController.text.trim();
    scheduleMicrotask(store.edited);
  }

  void _typed() {
    if (mounted && _changed != _askedAboutChange) {
      setState(() => _askedAboutChange = _changed);
    }
  }

  bool _askedAboutChange = false;

  /// What the form held when it opened (edit mode): back asks first once it differs.
  String _openedAs = '';

  /// Everything the shopkeeper can change on this form, as one string.
  String _signature() => [
        for (final c in widget.cart)
          '${c.productBatchId}/${c.qty}/${c.rate}/${c.discount?.kind.wire}${c.discount?.value}',
        _buyerNameController.text,
        _buyerGstinController.text,
        _buyerPhoneController.text,
        _doctorController.text,
        _saleDiscountController.text,
        _saleDiscountKind.wire,
        _paymentMode.wire,
        '$_saleDate',
        '${_customer?.id}/${_rx?.id}',
      ].join('|');

  bool get _changed =>
      _editing != null && !_saving && _signature() != _openedAs;

  Future<void> _askDiscard() async {
    final leave = await showConfirmDialog(
      context,
      title: 'Discard changes?',
      message: 'The bill stays as it was saved.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep editing',
      destructive: true,
    );
    if (leave && mounted) Navigator.of(context).pop();
  }

  Future<void> _pickCustomer() async {
    final picked = await showModalBottomSheet<Customer>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const CustomerPickerSheet(),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (picked.id != _customer?.id) {
        _rx = null; // a prescription belongs to its customer
      }
      _customer = picked;
      _phoneError = null;
    });
    _typed();
  }

  /// Back to typing a name and phone: the boxes return holding the customer's.
  void _unlinkCustomer() {
    final c = _customer;
    if (c == null) return;
    setState(() {
      _buyerNameController.text = c.name ?? '';
      _buyerPhoneController.text = c.phone ?? '';
      _customer = null;
      _rx = null;
    });
    _typed();
  }

  Future<void> _pickRx() async {
    final c = _customer;
    if (c == null) return;
    final picked = await showModalBottomSheet<Prescription>(
      context: context,
      isScrollControlled: true,
      builder: (_) => RxPickerSheet(customerId: c.id, selectedId: _rx?.id),
    );
    if (picked == null || !mounted) return;
    setState(() => _rx = picked);
    _typed();
  }

  /// The bill's own day and the days it may move to: its month, up to today.
  DateTime get _originalDate => DateTime.parse(_editing!.saleDate);
  ({DateTime first, DateTime last}) _editWindow(DateTime today) {
    final o = _originalDate;
    final monthEnd = DateTime(o.year, o.month + 1, 0);
    final day = DateTime(today.year, today.month, today.day);
    return (
      first: DateTime(o.year, o.month, 1),
      last: monthEnd.isAfter(day) ? day : monthEnd
    );
  }

  @override
  void dispose() {
    _buyerNameController.dispose();
    _buyerGstinController.dispose();
    _buyerPhoneController.dispose();
    _doctorController.dispose();
    _saleDiscountController.dispose();
    _sheetTick.dispose();
    super.dispose();
  }

  Discount? get _saleDiscount =>
      parseDiscount(_saleDiscountController.text, _saleDiscountKind);

  /// Worked out once per build; the server decides the real numbers when the
  /// sale is saved, by the same rules (`sale_totals.dart`).
  SaleTotals get _totals => computeSale([for (final c in widget.cart) c.input],
      saleDiscount: _saleDiscount);

  static String _offLabel(Discount d) => d.kind == DiscountKind.percentage
      ? '${percent(d.value)} off'
      : '${rupees(d.value)} off';

  /// Qty, price and the line's own discount, by the add sheet's rules. The
  /// line keeps its place; everything else on the screen stays as typed.
  Future<void> _edit(int index) async {
    final edited = await showCartLineEditor(context, widget.cart[index]);
    if (edited == null || !mounted) return;
    setState(() => widget.cart[index] = edited);
    widget.bills?.edited();
  }

  void _remove(int index) {
    setState(() => widget.cart.removeAt(index));
    if (widget.cart.isEmpty && _editing == null && _bill == null) {
      Navigator.of(context).pop();
    }
    _syncBill();
    widget.bills?.edited();
  }

  /// How the server refuses a batch that no longer exists: `batch 12 not found`.
  static final _goneBatch = RegExp(r'batch (\d+) not found');

  /// A batch in the cart was merged into another by our team (DAS-93) after it
  /// was picked. Its line comes out of the cart, the product list is fetched
  /// again, and the shopkeeper adds it again — nothing else in the cart changes.
  void _dropGoneBatch(int batchId) {
    final gone = widget.cart
        .where((c) => c.productBatchId == batchId)
        .map((c) => c.productName)
        .toSet();
    ProductCatalog.instance.noteMergedAway();
    setState(() {
      widget.cart.removeWhere((c) => c.productBatchId == batchId);
      _message =
          '${gone.isEmpty ? 'A medicine' : gone.join(', ')} was merged into another by our team and '
          'has been taken out of the cart. Add it again from the list.';
    });
  }

  Future<void> _addItem() async {
    final entry = await Navigator.of(context).push<CartEntry>(
        MaterialPageRoute(builder: (_) => const SaleAddItemPage()));
    if (entry == null || !mounted) return;
    setState(() => widget.cart.add(entry));
  }

  Future<void> _complete() async {
    if (_saving || widget.cart.isEmpty) return;
    final bill = _bill;
    final store = widget.bills;
    if (bill != null && store != null) {
      // A send older than the server's memory of its key: the old key is
      // meaningless, so a new attempt gets a new one (the shopkeeper was told
      // to check Sales first).
      if (store.needsCheck(bill, DateTime.now())) bill.key.answered();
      store.markSent(bill, DateTime.now());
      widget.onSaving?.call(true);
    }
    setState(() {
      _saving = true;
      _message = null;
      _phoneError = null;
      _doctorError = null;
      _dateError = null;
    });
    var saved = false;
    try {
      final editing = _editing;
      if (editing != null) {
        final result = await ApiClient.instance.editSale(
          editing.id,
          buyerName: _buyerNameController.text.trim(),
          buyerGstin: _buyerGstinController.text.trim(),
          buyerPhone: _buyerPhoneController.text.trim(),
          doctorName: _doctorController.text.trim(),
          customerId: _customer?.id,
          prescriptionId: _rx?.id,
          paymentMode: _paymentMode,
          saleDate: _saleDate,
          lineItems: widget.cart,
          discount: _saleDiscount,
          idempotency: _saleKey,
        );
        // PUT leaves a link it is not given as it was, so taking one off is
        // its own call: the customer unlinked, or the prescription dropped.
        if (kCustomersEnabled &&
            ((_customer == null && editing.customerId != null) ||
                (_rx == null && editing.prescriptionId != null))) {
          await ApiClient.instance
              .linkSaleCustomer(editing.id, customerId: _customer?.id);
        }
        if (!mounted) return;
        Navigator.of(context).pop(result);
        return;
      }
      final result = await ApiClient.instance.createSale(
        buyerName: _buyerNameController.text.trim(),
        buyerGstin: _buyerGstinController.text.trim(),
        buyerPhone: _buyerPhoneController.text.trim(),
        doctorName: _doctorController.text.trim(),
        customerId: _customer?.id,
        prescriptionId: _rx?.id,
        paymentMode: _paymentMode,
        saleDate: _saleDate,
        lineItems: widget.cart,
        discount: _saleDiscount,
        idempotency: _saleKey,
      );
      saved = true;
      if (!mounted) return;
      if (bill != null && widget.onSaved != null) {
        final over = result['oversold'];
        widget.onSaved!(result['sale_id'] as int, [
          if (over is List)
            for (final o in over)
              if (o is Map) '${o['product_name']}'
        ]);
        return;
      }
      Navigator.of(context).pop(result['sale_id'] as int);
    } on ApiException catch (e) {
      final detail = e.detail;
      if (!mounted) return;
      final gone =
          e.statusCode == 404 ? _goneBatch.firstMatch(e.message) : null;
      if (detail is Map && detail['error'] == 'batch_expired') {
        final expiry = DateTime.tryParse('${detail['expiry_date']}');
        setState(
            () => _message = '${detail['product_name']}: this batch expired on '
                '${expiry == null ? detail['expiry_date'] : shortDate(expiry)}, before the sale date. '
                'Change the date or the batch.');
      } else if (e.statusCode == 422 &&
          detail is String &&
          e.field == 'sale_date') {
        setState(() => _dateError = detail);
        unawaited(_openDetails());
      } else if (detail is Map && detail['error'] == 'key_reused') {
        // The cart changed after a send whose answer was lost (DAS-225).
        setState(() => _message =
            'This sale may already be saved. Check Sales history before saving again.');
      } else if (detail is Map && detail['error'] == 'date_outside_month') {
        setState(() => _dateError =
            '${detail['message'] ?? 'A bill can only move within its own month.'}');
        unawaited(_openDetails());
      } else if (detail is Map && detail['error'] == 'insufficient_stock') {
        setState(() => _message = 'Not enough stock for ${detail['product_name']}: '
            'requested ${detail['requested']}, available ${detail['available']}.');
      } else if (gone != null) {
        _dropGoneBatch(int.parse(gone.group(1)!));
      } else if (e.statusCode == 422 &&
          detail is String &&
          e.field == 'doctor_name') {
        setState(() => _doctorError = detail);
        unawaited(_openDetails());
      } else if (e.statusCode == 422 &&
          detail is String &&
          (e.field == 'buyer_phone' ||
              (e.field == null && detail.toLowerCase().contains('phone')))) {
        setState(() => _phoneError = detail);
        unawaited(_openDetails());
      } else if (detail is Map && detail['error'] == 'bad_discount') {
        setState(() => _message =
            'The discount is more than the amount it is taken from. Check it and try again.');
      } else {
        setState(() =>
            _message = '${_editing == null ? 'Sale' : 'The edit'} failed: $e');
      }
    } catch (e) {
      if (mounted) {
        setState(() =>
            _message = '${_editing == null ? 'Sale' : 'The edit'} failed: $e');
      }
    } finally {
      if (bill != null && store != null) {
        if (mounted) {
          store.settle(bill);
          widget.onSaving?.call(false);
        } else {
          unawaited(store.finishOnDevice(bill, saved: saved));
        }
      }
      if (mounted) setState(() => _saving = false);
    }
  }

  /// The one Customer card: a prompt to pick one, or who it is for with the
  /// prescription on a card of its own below. Name and phone live here, not in
  /// separate fields.
  Widget _customerTile(BuildContext context) {
    final c = _customer;
    final colors = Theme.of(context).colorScheme;
    final small = Theme.of(context)
        .textTheme
        .bodySmall
        ?.copyWith(color: colors.onSurfaceVariant);
    if (c == null) {
      return Card(
        child: InkWell(
          key: const ValueKey('sale-pick-customer'),
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: _pickCustomer,
          child: Padding(
            padding: const EdgeInsets.all(Spacing.m),
            child: Row(children: [
              CircleAvatar(
                backgroundColor: colors.secondaryContainer,
                child: Icon(Icons.person, color: colors.onSecondaryContainer),
              ),
              const SizedBox(width: Spacing.m),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Customer',
                          style: TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                          'Search by name or phone, or add a new one. Leave empty for a plain sale.',
                          style: small),
                    ]),
              ),
            ]),
          ),
        ),
      );
    }
    final rx = _rx;
    final initial =
        c.label.trim().isEmpty ? '?' : c.label.trim()[0].toUpperCase();
    return Column(children: [
      Card(
        child: Padding(
          padding: const EdgeInsets.all(Spacing.m),
          child: Row(children: [
            CircleAvatar(
              backgroundColor: colors.secondaryContainer,
              child: Text(initial,
                  style: TextStyle(
                      color: colors.onSecondaryContainer,
                      fontWeight: FontWeight.w600)),
            ),
            const SizedBox(width: Spacing.m),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(c.label,
                        key: const ValueKey('sale-customer-label'),
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    if (c.name != null && c.phoneLine != null)
                      Text(c.phoneLine!, style: small),
                  ]),
            ),
            TextButton(
                key: const ValueKey('sale-change-customer'),
                onPressed: _pickCustomer,
                child: const Text('Change')),
            IconButton(
                key: const ValueKey('sale-unlink-customer'),
                tooltip: 'Remove customer',
                onPressed: _unlinkCustomer,
                icon: const Icon(Icons.close)),
          ]),
        ),
      ),
      if (rx == null)
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            key: const ValueKey('sale-pick-rx'),
            onPressed: _pickRx,
            icon: const Icon(Icons.medical_information_outlined),
            label: const Text('Attach a prescription'),
          ),
        )
      else
        Card(
          child: InkWell(
            key: const ValueKey('sale-pick-rx'),
            borderRadius: BorderRadius.circular(AppRadius.card),
            onTap: _pickRx,
            child: Padding(
              padding: const EdgeInsets.all(Spacing.m),
              child: Row(children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: rx.images.isEmpty
                        ? ColoredBox(
                            color: colors.secondaryContainer,
                            child: Icon(Icons.notes,
                                color: colors.onSecondaryContainer))
                        : PrescriptionImage(path: rx.images.first),
                  ),
                ),
                const SizedBox(width: Spacing.m),
                Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(rx.label,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                            overflow: TextOverflow.ellipsis),
                        if (rx.description != null)
                          Text(rx.description!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: small),
                      ]),
                ),
                IconButton(
                  key: const ValueKey('sale-unlink-rx'),
                  tooltip: 'Remove prescription',
                  onPressed: () {
                    setState(() => _rx = null);
                    _typed();
                  },
                  icon: const Icon(Icons.close),
                ),
              ]),
            ),
          ),
        ),
    ]);
  }

  /// The note under the tabs when a send of this bill got no answer (DAS-229).
  Widget? _unsureNote(BuildContext context) {
    final b = _bill;
    final store = widget.bills;
    if (b == null || store == null || b.sentAt == null || _saving) return null;
    final now = DateTime.now();
    final text = store.needsCheck(b, now)
        ? 'This bill was being saved and the answer never came. Check Sales to see if it is there before saving it again.'
        : 'The app closed while this bill was being saved. It may already be saved. Check Sales, or press Complete sale again: that is safe for the next day.';
    return Card(
      key: const ValueKey('unsure-send-note'),
      color: Theme.of(context).colorScheme.tertiaryContainer,
      child:
          Padding(padding: const EdgeInsets.all(Spacing.m), child: Text(text)),
    );
  }

  @override
  Widget build(BuildContext context) {
    _syncBill();
    final totals = _totals;
    if (_bill != null) return _body(context, totals);
    return PopScope(
      canPop: !_changed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _askDiscard();
      },
      child: Scaffold(
        appBar: AppBar(
            title: Text(_editing == null
                ? 'Review sale'
                : 'Edit sale ${_editing!.saleNo}')),
        body: _body(context, totals),
      ),
    );
  }

  Widget _body(BuildContext context, SaleTotals totals) {
    final embedded = _bill != null;
    final unsure = _unsureNote(context);
    final list = ListView(
      padding: const EdgeInsets.all(Spacing.l),
      children: [
        if (unsure != null) unsure,
        if (embedded) ...[
          Row(children: [
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('bill-add-item'),
                onPressed: _saving ? null : widget.onAddItem,
                icon: const Icon(Icons.add),
                label: const Text('Add item'),
              ),
            ),
            if (widget.onVoice != null)
              ValueListenableBuilder<bool>(
                valueListenable: ApiClient.instance.voiceEnabledNotifier,
                builder: (context, voiceOn, _) => voiceOn
                    ? Padding(
                        padding: const EdgeInsets.only(left: Spacing.s),
                        child: IconButton.filledTonal(
                          key: const ValueKey('voice-sale'),
                          tooltip: 'Voice sale',
                          onPressed: _saving ? null : widget.onVoice,
                          icon: const Icon(Icons.mic),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
          ]),
          const SizedBox(height: Spacing.s),
          if (widget.cart.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: Spacing.xxl),
              child: Column(children: [
                Icon(Icons.shopping_cart_outlined,
                    size: 40,
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
                const SizedBox(height: Spacing.s),
                Text('No items yet',
                    style: Theme.of(context).textTheme.titleMedium),
                const Text('Tap Add item to start this bill'),
              ]),
            ),
        ],
        if (_editing != null) ...[
          Card(
            key: const ValueKey('edit-sale-note'),
            child: Padding(
              padding: const EdgeInsets.all(Spacing.m),
              child: Text(
                  'You are changing a saved bill. The bill number stays ${_editing!.saleNo} and the '
                  'earlier version is kept. Discounts are kept as fixed rupee amounts: if you change a quantity, '
                  'check the discount.'),
            ),
          ),
          const SizedBox(height: Spacing.s),
        ],
        for (var i = 0; i < widget.cart.length; i++)
          _cartRow(context, i, totals),
        if (_editing != null)
          TextButton.icon(
            key: const ValueKey('edit-sale-add-item'),
            onPressed: _addItem,
            icon: const Icon(Icons.add_circle_outline),
            label: const Text('Add item'),
          ),
        ErrorText(_message),
      ],
    );
    // One page (DAS-232): the lines above, and below them a bar with the total
    // and Complete sale. Everything else about the bill (customer, discount,
    // how it was paid, the date, the doctor, the buyer's GSTIN, the sum) is in
    // the details sheet the bar opens.
    return Column(children: [
      Expanded(child: list),
      _bar(context, totals),
    ]);
  }

  /// Why Complete sale cannot be pressed, in a few words, or null.
  String? _barProblem(SaleTotals totals) {
    if (_dateError != null) return 'Check the sale date';
    if (_phoneError != null) return 'Check the phone number';
    if (_doctorError != null) return 'Check the doctor name';
    if (totals.saleError != null) return 'Fix the discount on the whole sale';
    if (totals.itemErrors.isNotEmpty) return 'Fix the discount on a line';
    return null;
  }

  /// "3 items · Cash · Asha Verma": what the details sheet holds, at a glance.
  String _barSummary(SaleTotals totals) {
    final who = _customer?.label ??
        (_buyerNameController.text.trim().isEmpty
            ? 'No customer'
            : _buyerNameController.text.trim());
    final off = _saleDiscount;
    return [
      plural(widget.cart.length, 'item'),
      _paymentMode.label,
      who,
      if (off != null && totals.saleError == null) _offLabel(off),
    ].join(' · ');
  }

  Widget _bar(BuildContext context, SaleTotals totals) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final problem = _barProblem(totals);
    final large = MediaQuery.textScalerOf(context).scale(1) >= 1.3;
    final who = InkWell(
      key: const ValueKey('bill-details'),
      borderRadius: BorderRadius.circular(8),
      onTap: _openDetails,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Flexible(
                child: Text(rupees(totals.grandTotal),
                    key: const ValueKey('bill-total'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge
                        ?.copyWith(fontWeight: FontWeight.w800)),
              ),
              Icon(Icons.expand_less, color: colors.onSurfaceVariant),
            ]),
            Text(problem ?? _barSummary(totals),
                key: const ValueKey('bill-summary'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                    color: problem != null
                        ? colors.error
                        : colors.onSurfaceVariant)),
          ],
        ),
      ),
    );
    return Material(
      elevation: 8,
      color: colors.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
              Spacing.l, Spacing.s, Spacing.l, Spacing.s),
          child: large
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                      who,
                      const SizedBox(height: Spacing.s),
                      SizedBox(
                          width: double.infinity,
                          child: _completeButton(totals)),
                    ])
              : Row(children: [
                  Expanded(child: who),
                  const SizedBox(width: Spacing.m),
                  _completeButton(totals),
                ]),
        ),
      ),
    );
  }

  /// Rebuilds the open details sheet when the form behind it changes.
  final _sheetTick = ValueNotifier<int>(0);
  bool _sheetOpen = false;

  @override
  void setState(VoidCallback fn) {
    super.setState(fn);
    _sheetTick.value++;
  }

  Future<void> _openDetails() async {
    if (_sheetOpen) return;
    _sheetOpen = true;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => AnimatedBuilder(
        animation: _sheetTick,
        builder: (ctx, _) => _detailsSheet(ctx),
      ),
    );
    _sheetOpen = false;
    if (mounted) setState(() {}); // the bar's summary follows what was typed
  }

  Widget _detailsSheet(BuildContext context) {
    final totals = _totals;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        key: const ValueKey('bill-details-sheet'),
        padding: const EdgeInsets.fromLTRB(
            Spacing.l, 0, Spacing.l, Spacing.l),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
                _editing != null
                    ? 'Edit sale ${_editing!.saleNo} · details'
                    : '${_bill?.label ?? 'Sale'} · details',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Spacing.m),
            if (kCustomersEnabled) ...[
              _customerTile(context),
              const SizedBox(height: Spacing.s),
            ],
            if (!kCustomersEnabled) ...[
              TextField(
                controller: _buyerNameController,
                onChanged: (_) => setState(() {}),
                decoration:
                    const InputDecoration(labelText: 'Buyer name (optional)'),
              ),
              const SizedBox(height: Spacing.s),
              TextField(
                controller: _buyerPhoneController,
                keyboardType: TextInputType.phone,
                onChanged: (_) {
                  if (_phoneError != null) setState(() => _phoneError = null);
                },
                decoration: InputDecoration(
                    labelText: 'Customer phone (optional)',
                    errorText: _phoneError),
              ),
              const SizedBox(height: Spacing.s),
            ],
            DiscountField(
              label: 'Discount on whole sale',
              controller: _saleDiscountController,
              kind: _saleDiscountKind,
              onKindChanged: (k) => setState(() => _saleDiscountKind = k),
              onChanged: () => setState(() {}),
              errorText: totals.saleError,
            ),
            const SizedBox(height: Spacing.m),
            Text('Paid by', style: Theme.of(context).textTheme.labelLarge),
            const SizedBox(height: Spacing.xs),
            SegmentedButton<PaymentMode>(
              key: const ValueKey('payment-mode'),
              style: const ButtonStyle(
                  visualDensity:
                      VisualDensity(vertical: 2)), // 48 px tall (DAS-225)
              segments: [
                for (final m in PaymentMode.values)
                  ButtonSegment(value: m, label: Text(m.label)),
              ],
              selected: {_paymentMode},
              onSelectionChanged: (s) => setState(() => _paymentMode = s.first),
            ),
            const SizedBox(height: Spacing.m),
            _saleDateRow(context),
            const SizedBox(height: Spacing.s),
            TextField(
              controller: _doctorController,
              textCapitalization: TextCapitalization.words,
              maxLength: 200,
              onChanged: (_) {
                if (_doctorError != null) setState(() => _doctorError = null);
              },
              decoration: InputDecoration(
                  labelText: 'Prescribed by (optional)',
                  hintText: "Doctor's name",
                  counterText: '',
                  errorText: _doctorError),
            ),
            const SizedBox(height: Spacing.s),
            TextField(
              controller: _buyerGstinController,
              decoration: const InputDecoration(
                  labelText:
                      'Buyer GSTIN (optional — leave blank for a retail sale)'),
            ),
            const SizedBox(height: Spacing.m),
            SaleTotalsCard(
              items: totals.items,
              itemDiscounts: totals.itemDiscounts,
              saleDiscount: totals.saleDiscount,
              tax: totals.tax,
              total: totals.grandTotal,
            ),
            const SizedBox(height: Spacing.m),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                key: const ValueKey('bill-details-done'),
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Done'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _completeButton(SaleTotals totals) => BusyFilledButton(
        busy: _saving,
        onPressed: widget.cart.isEmpty || totals.hasError ? null : _complete,
        label: _editing == null ? 'Complete sale' : 'Save changes',
      );

  /// The sale's date: today unless the shopkeeper picks another day. Any past
  /// day for now (the user), never a future one; see sale_date.dart.
  Widget _saleDateRow(BuildContext context) {
    final today = DateTime.now();
    final editing = _editing != null;
    final shown = _saleDate ?? (editing ? _originalDate : today);
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            key: const ValueKey('sale-date'),
            leading: const Icon(Icons.event_rounded),
            title: const Text('Sale date'),
            subtitle: Text(editing
                ? '${shortDate(shown)} · ${_saleDate == null ? 'same month only' : 'changed'}'
                : '${shortDate(shown)} · ${_saleDate == null ? 'today' : 'changed'}'),
            trailing: _saleDate == null
                ? const Icon(Icons.edit_calendar_rounded)
                : TextButton(
                    onPressed: () => setState(() {
                      _saleDate = null;
                      _dateError = null;
                    }),
                    child: Text(editing ? 'Keep date' : 'Use today'),
                  ),
            onTap: () async {
              final window =
                  editing ? _editWindow(today) : saleDateWindow(today);
              final picked = await showDatePicker(
                context: context,
                initialDate: shown,
                firstDate: window.first,
                lastDate: window.last,
                helpText: 'Sale date',
              );
              if (picked == null || !mounted) return;
              setState(() {
                _saleDate = editing
                    ? (sameDay(picked, _originalDate) ? null : picked)
                    : (sameDay(picked, today) ? null : picked);
                _dateError = null;
              });
            },
          ),
        ),
        if (_dateError != null)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xs, left: Spacing.l),
            child: Text(_dateError!,
                style: TextStyle(color: theme.colorScheme.error)),
          ),
      ],
    );
  }

  /// Another open bill holds this batch too (DAS-229): one short line. One or
  /// two bills are named ("Also in Bill 3 (3), Bill 4 (1)"); more are counted
  /// ("Also in 9 other bills") and tapping lists them.
  Widget? _alsoInOtherBills(CartEntry c) {
    final b = _bill;
    final store = widget.bills;
    if (b == null || store == null) return null;
    final others = store.heldElsewhere(b, c.productBatchId);
    if (others.isEmpty) return null;
    if (others.length <= 2) {
      return StockNote('Also in ${others.map((o) => '${o.label} (${numText(o.qty)})').join(', ')}');
    }
    return StockNote('Also in ${others.length} other bills',
        onTap: () => showModalBottomSheet<void>(
              context: context,
              showDragHandle: true,
              isScrollControlled: true,
              builder: (ctx) => SafeArea(
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(ctx).height * 0.7),
                  child: ListView(padding: const EdgeInsets.fromLTRB(Spacing.l, 0, Spacing.l, Spacing.l), children: [
                    Text('${c.productName} is also in', style: Theme.of(ctx).textTheme.titleMedium),
                    for (final o in others)
                      ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(o.label), trailing: Text(numText(o.qty))),
                  ]),
                ),
              ),
            ));
  }

  /// A line: what it comes to after its own discount, with the undiscounted
  /// amount struck through and the discount as typed beneath.
  Widget _cartRow(BuildContext context, int i, SaleTotals totals) {
    final c = widget.cart[i];
    final line = totals.lines[i];
    final theme = Theme.of(context);
    final off = line.itemDiscountPaise > 0 && c.discount != null;
    // With larger text the price block no longer fits beside the name, so it
    // goes under the batch (DAS-225).
    final largeText = MediaQuery.textScalerOf(context).scale(14) > 14.5;
    final struck = off
        ? Text(
            rupees(line.gross),
            style: theme.textTheme.bodySmall?.copyWith(
              decoration: TextDecoration.lineThrough,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        : null;
    final net = Text(
      rupees(off ? line.gross - line.itemDiscount : line.gross),
      style: largeText
          ? theme.textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w600)
          : null,
    );
    final offText = off
        ? Text(_offLabel(c.discount!), style: theme.textTheme.bodySmall)
        : null;
    final also = _alsoInOtherBills(c);
    return Card(
      child: ListTile(
        onTap: () => _edit(i),
        title: Text('${c.productName} × ${c.qtyText}'),
        subtitle: c.shortStockNote == null && also == null && !largeText
            ? Text(batchLabel(c.batchNo))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(batchLabel(c.batchNo)),
                  if (c.shortStockNote != null) StockNote(c.shortStockNote!),
                  if (also != null) also,
                  if (largeText) ...[
                    const SizedBox(height: Spacing.xs),
                    Wrap(
                      spacing: Spacing.s,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        net,
                        if (struck != null) struck,
                        if (offText != null) offText
                      ],
                    ),
                  ],
                ],
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!largeText)
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (struck != null) struck,
                  net,
                  if (offText != null) offText
                ],
              ),
            IconButton(
                icon: const Icon(Icons.edit_outlined),
                tooltip: 'Edit',
                onPressed: () => _edit(i)),
            IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: 'Remove',
                onPressed: () => _remove(i)),
          ],
        ),
      ),
    );
  }
}
