import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/date_field.dart';
import '../../../core/widgets/field_pair.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/inventory_api.dart';

/// Another batch of a medicine the shop already has (DAS-231): batch no. and
/// expiry (both optional), MRP (starts as the latest batch's), quantity (0
/// is fine) and the buying rate (optional). A batch number the medicine
/// already has answers 409: the form says so and offers to add stock to that
/// batch, or to use a different number.
class AddBatchForm extends StatefulWidget {
  final int productId;
  final String productName;

  /// The medicine's latest batch MRP, to start from.
  final double? initialMrp;
  final void Function(AddedBatch batch) onSaved;
  const AddBatchForm({super.key, required this.productId, required this.productName, this.initialMrp, required this.onSaved});

  @override
  State<AddBatchForm> createState() => _AddBatchFormState();
}

class _AddBatchFormState extends State<AddBatchForm> {
  final _batchNo = TextEditingController();
  final _batchFocus = FocusNode();
  late final _mrp = TextEditingController(text: widget.initialMrp == null ? '' : numText(widget.initialMrp!));
  final _qty = TextEditingController();
  final _rate = TextEditingController();
  DateTime? _expiry;
  String? _error;
  bool _busy = false;

  /// Set by a 409 `batch_exists`: the batch the number belongs to.
  ({int id, String no})? _clash;

  @override
  void dispose() {
    _batchNo.dispose();
    _batchFocus.dispose();
    _mrp.dispose();
    _qty.dispose();
    _rate.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final qty = double.tryParse(_qty.text.trim());
    final mrpText = _mrp.text.trim();
    final mrp = mrpText.isEmpty ? null : double.tryParse(mrpText);
    final rateText = _rate.text.trim();
    final rate = rateText.isEmpty ? null : double.tryParse(rateText);
    if (qty == null || qty < 0) return setState(() => _error = 'Enter a quantity (0 or more).');
    if (mrpText.isNotEmpty && (mrp == null || mrp <= 0)) return setState(() => _error = 'Enter an MRP greater than 0.');
    if (rateText.isNotEmpty && (rate == null || rate < 0)) return setState(() => _error = 'Enter a buying rate of 0 or more.');
    setState(() {
      _busy = true;
      _error = null;
      _clash = null;
    });
    try {
      final batch = await ApiClient.instance.addBatch(
        widget.productId,
        quantity: qty,
        mrp: mrp,
        batchNo: _batchNo.text,
        expiryDate: _expiry == null ? null : dateForServer(_expiry!),
        purchaseRate: rate,
      );
      if (mounted) widget.onSaved(batch);
    } on ApiException catch (e) {
      final d = e.detail;
      if (e.statusCode == 409 && e.errorCode == 'batch_exists' && d is Map) {
        if (mounted) setState(() => _clash = (id: (d['batch_id'] as num).toInt(), no: '${d['batch_no'] ?? _batchNo.text.trim()}'));
      } else if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not save the batch: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _addStock() async {
    final clash = _clash;
    if (clash == null) return;
    final qty = await showModalBottomSheet<double>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _AddStockSheet(productId: widget.productId, batchId: clash.id, batchNo: clash.no),
    );
    if (qty == null || !mounted) return;
    // The sheet already saved it; read the batch back through the same answer.
    widget.onSaved(AddedBatch(batchId: clash.id, batchNo: clash.no, quantityOnHand: qty));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final warn = theme.brightness == Brightness.dark ? const Color(0xFFFCD34D) : AppColors.statusNeedsReview;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FieldPair(
          TextField(
            key: const ValueKey('batch-no'),
            controller: _batchNo,
            focusNode: _batchFocus,
            textCapitalization: TextCapitalization.characters,
            onChanged: (_) {
              if (_clash != null) setState(() => _clash = null);
            },
            decoration: const InputDecoration(labelText: 'Batch no. (optional)', isDense: true),
          ),
          DateField(label: 'Expiry (optional)', value: _expiry, onChanged: (d) => setState(() => _expiry = d)),
        ),
        const SizedBox(height: Spacing.s),
        FieldPair(
          TextField(
            key: const ValueKey('batch-mrp'),
            controller: _mrp,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'MRP', isDense: true, prefixText: '₹'),
          ),
          TextField(
            key: const ValueKey('batch-qty'),
            controller: _qty,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Quantity', isDense: true),
          ),
        ),
        const SizedBox(height: Spacing.s),
        TextField(
          key: const ValueKey('batch-rate'),
          controller: _rate,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Buying rate (optional)', isDense: true, prefixText: '₹'),
        ),
        Padding(
          padding: const EdgeInsets.only(top: Spacing.s),
          child: Text(
            "MRP and GST start as this medicine's latest batch. Change it if this batch is priced differently.",
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (_clash != null) ...[
          const SizedBox(height: Spacing.m),
          Text(
            '${widget.productName} already has batch ${_clash!.no}. Use a different number, or add stock to that batch.',
            key: const ValueKey('batch-exists'),
            style: TextStyle(color: warn),
          ),
          const SizedBox(height: Spacing.s),
          FilledButton(key: const ValueKey('batch-add-stock'), onPressed: _addStock, child: Text('Add stock to batch ${_clash!.no}')),
          const SizedBox(height: Spacing.s),
          OutlinedButton(
            key: const ValueKey('batch-different'),
            onPressed: () {
              setState(() => _clash = null);
              _batchNo.selection = TextSelection(baseOffset: 0, extentOffset: _batchNo.text.length);
              _batchFocus.requestFocus();
            },
            child: const Text('Use a different number'),
          ),
        ] else ...[
          ErrorText(_error, padding: const EdgeInsets.only(top: Spacing.s)),
          const SizedBox(height: Spacing.m),
          BusyFilledButton(busy: _busy, onPressed: _save, label: 'Save batch'),
        ],
      ],
    );
  }
}

/// The quantity to add to a batch that already exists (DAS-231). Pops the
/// quantity added once the server has taken it.
class _AddStockSheet extends StatefulWidget {
  final int productId;
  final int batchId;
  final String batchNo;
  const _AddStockSheet({required this.productId, required this.batchId, required this.batchNo});

  @override
  State<_AddStockSheet> createState() => _AddStockSheetState();
}

class _AddStockSheetState extends State<_AddStockSheet> {
  final _qty = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _qty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final qty = double.tryParse(_qty.text.trim());
    if (qty == null || qty <= 0) return setState(() => _error = 'Enter a quantity greater than 0.');
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final batch = await ApiClient.instance.addStockToBatch(widget.productId, widget.batchId, qty);
      if (mounted) Navigator.of(context).pop(batch.quantityOnHand);
    } on ApiException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not add the stock: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(Spacing.l, Spacing.l, Spacing.l, MediaQuery.viewInsetsOf(context).bottom + Spacing.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Add stock to batch ${widget.batchNo}', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: Spacing.m),
              TextField(
                key: const ValueKey('add-stock-qty'),
                controller: _qty,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'Quantity to add', isDense: true),
              ),
              ErrorText(_error, padding: const EdgeInsets.only(top: Spacing.s)),
              const SizedBox(height: Spacing.m),
              BusyFilledButton(busy: _busy, onPressed: _save, label: 'Add stock'),
            ],
          ),
        ),
      );
}

/// The add-batch form as a bottom sheet of its own (product detail's "Add
/// batch"). Pops the saved batch, or null if backed out.
Future<AddedBatch?> showAddBatchSheet(BuildContext context, {required int productId, required String productName, double? initialMrp}) =>
    showModalBottomSheet<AddedBatch>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(Spacing.l, Spacing.l, Spacing.l, MediaQuery.viewInsetsOf(ctx).bottom + Spacing.l),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(children: [
                Expanded(child: Text('Add batch · $productName', style: Theme.of(ctx).textTheme.titleMedium)),
                IconButton(onPressed: () => Navigator.of(ctx).pop(), icon: const Icon(Icons.close), tooltip: 'Close'),
              ]),
              const SizedBox(height: Spacing.s),
              AddBatchForm(
                productId: productId,
                productName: productName,
                initialMrp: initialMrp,
                onSaved: (b) => Navigator.of(ctx).pop(b),
              ),
            ],
          ),
        ),
      ),
    );
