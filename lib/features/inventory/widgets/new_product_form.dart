import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/date_field.dart';
import '../../../core/widgets/field_pair.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/inventory_api.dart';
import '../data/product_catalog.dart';
import 'add_batch_form.dart';

/// The units a product typed in by hand can be counted in.
const kProductUnits = ['tablet', 'strip', 'capsule', 'bottle', 'tube', 'vial', 'ampoule', 'sachet'];

/// The unit a product name gives away ("ZINCOVIT DROPS" → bottle, "DOLO 650
/// TAB" → tablet), or null when it says nothing: then the shopkeeper picks,
/// rather than a default quietly filing drops and bottles as tablets
/// (DAS-172 review).
String? guessUnit(String name) {
  final n = ' ${name.toUpperCase().replaceAll(RegExp(r'[^A-Z0-9]+'), ' ')} ';
  bool has(List<String> words) => words.any((w) => n.contains(' $w ') || n.contains(' $w') && RegExp(' $w[0-9]').hasMatch(n));
  if (has(['TAB', 'TABS', 'TABLET', 'TABLETS', 'DT', 'MD', 'SR', 'XR', 'ER', 'CR', 'OD'])) return 'tablet';
  if (has(['CAP', 'CAPS', 'CAPSULE', 'CAPSULES', 'SOFTGEL', 'SOFTGELS'])) return 'capsule';
  if (has(['DROPS', 'DROP', 'SYRUP', 'SYP', 'SUSP', 'SUSPENSION', 'SOLUTION', 'SOLN', 'LOTION', 'SHAMPOO', 'OIL', 'ML', 'BOTTLE', 'MOUTHWASH', 'LIQUID'])) return 'bottle';
  if (has(['CREAM', 'GEL', 'OINTMENT', 'OINT', 'TUBE', 'PASTE', 'BALM'])) return 'tube';
  if (has(['INJ', 'INJECTION', 'VIAL'])) return 'vial';
  if (has(['AMP', 'AMPOULE', 'AMPULE'])) return 'ampoule';
  if (has(['SACHET', 'SACHETS', 'POWDER', 'ORS'])) return 'sachet';
  if (has(['STRIP'])) return 'strip';
  return null;
}

/// The form that creates a product the shop does not have yet: name, MRP,
/// GST and unit. With [askQuantity] it also takes the stock (the voice
/// orders' "Add item" box); without it the product starts at 0 stock, to be
/// billed at once from the Sell tab (DAS-172), and [source] says so.
///
/// On success the catalog is refreshed (so every search finds the product)
/// and [onCreated] gets the product and its one batch.
class NewProductForm extends StatefulWidget {
  final String initialName;
  final bool askQuantity;
  final String? source;
  final void Function(CreatedProduct created) onCreated;

  /// The save button's words ("Save and add to bill" from Sell).
  final String submitLabel;

  /// The name already exists (DAS-231): the shop's own medicine, to add a
  /// batch to instead of making a twin. Null: the sentence is shown alone.
  final void Function(int productId, String productName)? onUseExisting;

  /// The "Back" action, when the form sits inside another sheet.
  final VoidCallback? onBack;
  final String backLabel;

  const NewProductForm({
    super.key,
    this.initialName = '',
    this.askQuantity = false,
    this.source,
    required this.onCreated,
    this.submitLabel = 'Create & continue',
    this.onUseExisting,
    this.onBack,
    this.backLabel = 'Back',
  });

  @override
  State<NewProductForm> createState() => _NewProductFormState();
}

class _NewProductFormState extends State<NewProductForm> {
  late final _nameController = TextEditingController(text: widget.initialName);
  final _mrpController = TextEditingController();
  // Empty on purpose (DAS-172 review): a prefilled 0 filed every untouched
  // item as GST-free, and most medicines are 5% or 12%.
  final _gstController = TextEditingController();
  // 0 is fine from Sell and Inventory (a medicine may be added before it arrives);
  // the voice box needs at least 1 (askQuantity).
  late final _qtyController = TextEditingController(text: widget.askQuantity ? '1' : '0');
  final _batchController = TextEditingController();
  final _rateController = TextEditingController();
  DateTime? _expiry;

  /// Set by a 409 on the name: the shop's own medicine of that name.
  ({int id, String name})? _exists;
  late String? _unit = guessUnit(widget.initialName);

  /// Set once the shopkeeper chose a unit by hand: the name no longer re-guesses it.
  bool _unitPicked = false;
  String? _error;
  bool _creating = false;

  @override
  void dispose() {
    _nameController.dispose();
    _mrpController.dispose();
    _gstController.dispose();
    _qtyController.dispose();
    _batchController.dispose();
    _rateController.dispose();
    super.dispose();
  }

  Future<void> _create() async {
    final name = _nameController.text.trim();
    final mrp = double.tryParse(_mrpController.text.trim());
    final gst = double.tryParse(_gstController.text.trim());
    final qty = double.tryParse(_qtyController.text.trim());
    final rateText = _rateController.text.trim();
    final rate = rateText.isEmpty ? null : double.tryParse(rateText);
    if (name.isEmpty) return setState(() => _error = 'Enter a product name.');
    if (mrp == null || mrp <= 0) return setState(() => _error = 'Enter an MRP greater than 0.');
    if (gst == null || gst < 0 || gst > 100) {
      return setState(() => _error = 'Enter the GST rate on the pack: 0, 5, 12 or 18.');
    }
    final unit = _unit;
    if (unit == null) return setState(() => _error = 'Pick a unit: how this item is counted.');
    if (qty == null || qty < 0 || (widget.askQuantity && qty <= 0)) {
      return setState(() => _error = widget.askQuantity ? 'Enter a quantity in stock greater than 0.' : 'Enter a quantity in stock (0 or more).');
    }
    if (rateText.isNotEmpty && (rate == null || rate < 0)) {
      return setState(() => _error = 'Enter a buying rate of 0 or more.');
    }
    setState(() {
      _creating = true;
      _error = null;
      _exists = null;
    });
    try {
      final created = await ApiClient.instance.createProduct(
        name: name,
        mrp: mrp,
        quantity: qty,
        unit: unit,
        gstPct: gst,
        source: widget.source,
        batchNo: _batchController.text,
        expiryDate: _expiry == null ? null : dateForServer(_expiry!),
        purchaseRate: rate,
      );
      if (!mounted) return;
      unawaited(ProductCatalog.instance.refresh()); // so every search finds it from now on
      widget.onCreated(created);
    } on ApiException catch (e) {
      // 409: the name already matches one of the shop's products; the server
      // names it, so the shopkeeper adds a batch to that one instead of
      // making a twin (DAS-231).
      final b = e.body;
      if (e.statusCode == 409 && e.errorCode == 'product_exists' && b != null && b['product_id'] is num) {
        if (mounted) setState(() => _exists = (id: (b['product_id'] as num).toInt(), name: '${b['product_name'] ?? _nameController.text.trim()}'));
      } else if (mounted) {
        setState(() => _error = e.message);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Could not create product: $e');
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          key: const ValueKey('new-product-name'),
          controller: _nameController,
          autofocus: true,
          onChanged: (v) {
            if (!_unitPicked) setState(() => _unit = guessUnit(v));
          },
          textCapitalization: TextCapitalization.characters,
          decoration: const InputDecoration(labelText: 'Product name', isDense: true),
        ),
        const SizedBox(height: Spacing.s),
        FieldPair(
          TextField(
            key: const ValueKey('new-product-mrp'),
            controller: _mrpController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'MRP', isDense: true, prefixText: '₹'),
          ),
          TextField(
            key: const ValueKey('new-product-gst'),
            controller: _gstController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'GST %', isDense: true, hintText: '5, 12, 18…'),
          ),
        ),
        const SizedBox(height: Spacing.s),
        FieldPair(
          TextField(
            key: const ValueKey('new-product-batch'),
            controller: _batchController,
            textCapitalization: TextCapitalization.characters,
            decoration: const InputDecoration(labelText: 'Batch no. (optional)', isDense: true),
          ),
          DateField(label: 'Expiry (optional)', value: _expiry, onChanged: (d) => setState(() => _expiry = d)),
        ),
        const SizedBox(height: Spacing.s),
        FieldPair(
          TextField(
            key: const ValueKey('new-product-qty'),
            controller: _qtyController,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Quantity in stock', isDense: true),
          ),
          DropdownButtonFormField<String>(
            key: const ValueKey('new-product-unit'),
            isExpanded: true,
            initialValue: _unit,
            decoration: const InputDecoration(labelText: 'Unit', isDense: true),
            hint: const Text('Pick one'),
            items: kProductUnits.map((u) => DropdownMenuItem(value: u, child: Text(u))).toList(),
            onChanged: (v) {
              if (v != null) {
                setState(() {
                  _unit = v;
                  _unitPicked = true;
                });
              }
            },
          ),
        ),
        const SizedBox(height: Spacing.s),
        TextField(
          key: const ValueKey('new-product-rate'),
          controller: _rateController,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Buying rate (optional)', isDense: true, prefixText: '₹'),
        ),
        if (!widget.askQuantity)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.s),
            child: Text(
              'You can bill it now. Stock can be 0; selling beyond stock stays allowed.',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.outline),
            ),
          ),
        if (_exists != null)
          Card(
            key: const ValueKey('new-product-exists'),
            margin: const EdgeInsets.only(top: Spacing.m),
            child: Padding(
              padding: const EdgeInsets.all(Spacing.m),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('${_exists!.name} is already in your stock.', style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: Spacing.xs),
                const Text('Add a batch to it instead of a new medicine.'),
                if (widget.onUseExisting != null) ...[
                  const SizedBox(height: Spacing.m),
                  FilledButton(
                    key: const ValueKey('new-product-add-batch'),
                    onPressed: () => widget.onUseExisting!(_exists!.id, _exists!.name),
                    child: Text('Add a batch to ${_exists!.name}'),
                  ),
                ],
                TextButton(onPressed: () => setState(() => _exists = null), child: const Text('Keep typing')),
              ]),
            ),
          )
        else ...[
          ErrorText(_error, padding: const EdgeInsets.only(top: Spacing.s)),
          const SizedBox(height: Spacing.m),
          // Wraps on a narrow phone instead of overflowing.
          OverflowBar(
            alignment: MainAxisAlignment.spaceBetween,
            spacing: Spacing.s,
            children: [
              if (widget.onBack != null)
                TextButton(onPressed: _creating ? null : widget.onBack, child: Text(widget.backLabel)),
              BusyFilledButton(busy: _creating, onPressed: _create, label: widget.submitLabel),
            ],
          ),
        ],
      ],
    );
  }
}

/// [NewProductForm] as a bottom sheet of its own. Pops with what was created,
/// or null if backed out.
///
/// From Sell ([afterSave] false) the sheet closes at once, so the Add item
/// card goes on to the batch step; a name that already exists offers "Add a
/// batch to it" and pops that medicine with the new batch instead. From
/// Inventory ([afterSave] true) it stays: "Saved … Add another batch / Add
/// another medicine / Done" (DAS-231).
Future<CreatedProduct?> showNewProductSheet(BuildContext context,
        {String initialName = '', String? source, bool afterSave = false}) =>
    showModalBottomSheet<CreatedProduct>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => _MedicineSheet(initialName: initialName, source: source, afterSave: afterSave),
    );

enum _Step { form, saved, batch }

class _MedicineSheet extends StatefulWidget {
  final String initialName;
  final String? source;
  final bool afterSave;
  const _MedicineSheet({required this.initialName, this.source, required this.afterSave});

  @override
  State<_MedicineSheet> createState() => _MedicineSheetState();
}

class _MedicineSheetState extends State<_MedicineSheet> {
  _Step _step = _Step.form;
  int _formKey = 0;
  String _savedLine = '';

  /// The medicine the batch form is for, and its MRP to start from.
  ({int id, String name, double? mrp})? _target;

  String _line(String name, String? batchNo, String? expiry, double qtyOnHand) {
    final parts = [
      if (batchNo != null && batchNo.isNotEmpty) 'batch $batchNo',
      if (expiry != null && expiry.isNotEmpty) 'expiry ${DateField.show(DateTime.parse(expiry))}',
      '${numText(qtyOnHand)} ${qtyOnHand == 1 ? 'pack' : 'packs'}',
    ];
    return 'Saved $name: ${parts.join(', ')}.';
  }

  void _created(CreatedProduct c) {
    if (!widget.afterSave) return Navigator.of(context).pop(c);
    setState(() {
      _target = (id: c.product.id, name: c.product.name, mrp: c.product.mrp);
      _savedLine = _line(c.product.name, c.batchNo, c.expiryDate, c.product.quantityOnHand);
      _step = _Step.saved;
    });
  }

  void _batchSaved(AddedBatch b) {
    final t = _target!;
    unawaited(ProductCatalog.instance.refresh());
    if (!widget.afterSave) {
      // From Sell: the Add item card goes on to this medicine's batch step.
      final index = ProductCatalog.instance.index;
      final match = index?.products.where((p) => p.id == t.id);
      if (match != null && match.isNotEmpty) {
        return Navigator.of(context).pop(CreatedProduct(match.first, batchId: b.batchId, batchNo: b.batchNo, expiryDate: b.expiryDate));
      }
    }
    setState(() {
      _savedLine = _line(t.name, b.batchNo, b.expiryDate, b.quantityOnHand);
      _step = _Step.saved;
    });
  }

  Future<void> _useExisting(int id, String name) async {
    // The catalog knows the medicine's latest MRP (batch form starts from it).
    final known = ProductCatalog.instance.index?.products.where((p) => p.id == id);
    setState(() {
      _target = (id: id, name: name, mrp: known != null && known.isNotEmpty ? known.first.mrp : null);
      _step = _Step.batch;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = switch (_step) {
      _Step.batch => 'Add batch · ${_target!.name}',
      _ => 'New medicine',
    };
    final body = switch (_step) {
      _Step.form => NewProductForm(
          key: ValueKey('form-$_formKey'),
          initialName: widget.initialName,
          source: widget.source,
          submitLabel: widget.afterSave ? 'Save' : 'Save and add to bill',
          onBack: () => Navigator.of(context).pop(),
          backLabel: 'Cancel',
          onCreated: _created,
          onUseExisting: _useExisting,
        ),
      _Step.batch => AddBatchForm(
          productId: _target!.id,
          productName: _target!.name,
          initialMrp: _target!.mrp,
          onSaved: _batchSaved,
        ),
      _Step.saved => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.check_circle, color: AppColors.statusSaved),
              const SizedBox(width: Spacing.s),
              Expanded(child: Text(_savedLine, key: const ValueKey('medicine-saved'))),
            ]),
            const SizedBox(height: Spacing.l),
            FilledButton(
              key: const ValueKey('medicine-another-batch'),
              onPressed: () => setState(() => _step = _Step.batch),
              child: Text('Add another batch of ${_target!.name}'),
            ),
            const SizedBox(height: Spacing.s),
            OutlinedButton(
              key: const ValueKey('medicine-another'),
              onPressed: () => setState(() {
                _formKey++;
                _step = _Step.form;
              }),
              child: const Text('Add another medicine'),
            ),
            TextButton(key: const ValueKey('medicine-done'), onPressed: () => Navigator.of(context).pop(), child: const Text('Done')),
          ],
        ),
    };
    return SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(Spacing.l, Spacing.l, Spacing.l, MediaQuery.of(context).viewInsets.bottom + Spacing.l),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(child: Text(title, style: theme.textTheme.titleMedium)),
              IconButton(onPressed: () => Navigator.of(context).pop(), icon: const Icon(Icons.close), tooltip: 'Close'),
            ]),
            const SizedBox(height: Spacing.s),
            body,
          ],
        ),
      ),
    );
  }
}
