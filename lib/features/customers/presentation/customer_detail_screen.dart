import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../../../core/widgets/inline_message.dart';
import '../../sales/presentation/sale_receipt_screen.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';
import '../widgets/customer_form_sheet.dart';
import '../widgets/prescription_card.dart';
import 'add_prescription_screen.dart';
import 'prescription_view_screen.dart';

const int _billsPage = 20;

/// One customer: who they are, their bills (open one for its receipt) and
/// their prescriptions (view, add, delete).
class CustomerDetailScreen extends StatefulWidget {
  final int customerId;

  /// The list row, shown at once while the detail loads.
  final Customer? initial;

  const CustomerDetailScreen(
      {super.key, required this.customerId, this.initial});

  @override
  State<CustomerDetailScreen> createState() => _CustomerDetailScreenState();
}

class _CustomerDetailScreenState extends State<CustomerDetailScreen> {
  Customer? _customer;
  List<CustomerSale> _sales = [];
  bool _moreSales = false;
  bool _loading = true;
  bool _loadingMoreSales = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _customer = widget.initial;
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final api = ApiClient.instance;
      final results = await Future.wait<Object>([
        api.getCustomer(widget.customerId),
        api.customerSales(widget.customerId, limit: _billsPage)
      ]);
      if (!mounted) {
        return;
      }
      final sales = results[1] as List<CustomerSale>;
      setState(() {
        _customer = results[0] as Customer;
        _sales = sales;
        _moreSales = sales.length >= _billsPage;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not load this customer: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _moreBills() async {
    if (_loadingMoreSales || _sales.isEmpty) {
      return;
    }
    setState(() => _loadingMoreSales = true);
    try {
      final page = await ApiClient.instance.customerSales(widget.customerId,
          limit: _billsPage, before: _sales.last);
      if (!mounted) {
        return;
      }
      setState(() {
        _sales = [..._sales, ...page];
        _moreSales = page.length >= _billsPage;
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not load more bills: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _loadingMoreSales = false);
      }
    }
  }

  Future<void> _edit() async {
    final saved = await showModalBottomSheet<Customer>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CustomerFormSheet(existing: _customer),
    );
    if (saved != null && mounted) {
      unawaited(_load());
    }
  }

  Future<void> _addRx() async {
    final made = await Navigator.of(context).push<Prescription>(
      MaterialPageRoute(
          builder: (_) => AddPrescriptionScreen(customerId: widget.customerId)),
    );
    if (made != null && mounted) {
      unawaited(_load());
    }
  }

  Future<void> _viewRx(Prescription rx) async {
    final deleted = await Navigator.of(context).push<bool>(MaterialPageRoute(
      builder: (_) => PrescriptionViewScreen(
        rx: rx,
        onDelete: () async {
          final ok = await showConfirmDialog(context,
              title: 'Delete prescription?',
              message: 'Its photos are removed. Bills linked to it stay.',
              confirmLabel: 'Delete',
              destructive: true);
          if (!ok) return false;
          await ApiClient.instance.deletePrescription(widget.customerId, rx.id);
          return true;
        },
      ),
    ));
    if (deleted == true && mounted) {
      unawaited(_load());
    }
  }

  /// A bill can be edited from its receipt (its customer, its total), so the
  /// page reads again when the receipt closes.
  Future<void> _openBill(CustomerSale sale) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) =>
            SaleReceiptScreen(saleId: sale.id, primaryActionLabel: 'Close')));
    if (mounted) unawaited(_load());
  }

  @override
  Widget build(BuildContext context) {
    final c = _customer;
    final colors = Theme.of(context).colorScheme;
    final rows = <Widget>[
      if (c != null) ...[
        Text(c.label,
            style: Theme.of(context)
                .textTheme
                .headlineSmall
                ?.copyWith(fontWeight: FontWeight.w700)),
        if (c.name != null && c.phoneLine != null)
          Text(c.phoneLine!, style: TextStyle(color: colors.onSurfaceVariant)),
        const SizedBox(height: Spacing.m),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(Spacing.m),
            child: Column(children: [
              KeyValueRow('Bills', '${c.saleCount}'),
              KeyValueRow('Spent', rupees(c.totalSpent)),
              if (c.lastSaleDate != null)
                KeyValueRow('Last bill', c.lastSaleDate!),
            ]),
          ),
        ),
        const SizedBox(height: Spacing.l),
      ],
      ErrorText(_error, padding: EdgeInsets.zero),
      if (_loading && c == null)
        const Center(
            child: Padding(
                padding: EdgeInsets.all(Spacing.xl),
                child: CircularProgressIndicator())),
      if (c != null) ...[
        Row(children: [
          const Expanded(child: SectionTitle('Prescriptions')),
          TextButton.icon(
              key: const ValueKey('customer-add-rx'),
              onPressed: _addRx,
              icon: const Icon(Icons.add),
              label: const Text('Add')),
        ]),
        if (c.prescriptions.isEmpty && !_loading)
          const EmptyHint(
              icon: Icons.medical_information_outlined,
              text: 'No prescriptions yet'),
        for (final rx in c.prescriptions)
          PrescriptionCard(rx: rx, onTap: () => _viewRx(rx)),
        const SizedBox(height: Spacing.l),
        const SectionTitle('Bills'),
        if (_sales.isEmpty && !_loading)
          const EmptyHint(icon: Icons.receipt_outlined, text: 'No bills yet'),
        for (final s in _sales) _BillRow(sale: s, onTap: () => _openBill(s)),
        if (_moreSales)
          Center(
            child: TextButton(
              key: const ValueKey('customer-more-bills'),
              onPressed: _loadingMoreSales ? null : _moreBills,
              child: Text(_loadingMoreSales ? 'Loading…' : 'Show older bills'),
            ),
          ),
      ],
    ];
    return Scaffold(
      appBar: AppBar(title: Text(c?.label ?? 'Customer'), actions: [
        if (c != null)
          IconButton(
              key: const ValueKey('customer-edit'),
              tooltip: 'Edit',
              icon: const Icon(Icons.edit_outlined),
              onPressed: _edit),
      ]),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView.builder(
          padding: const EdgeInsets.all(Spacing.l),
          itemCount: rows.length,
          itemBuilder: (_, i) => rows[i],
        ),
      ),
    );
  }
}

class _BillRow extends StatelessWidget {
  final CustomerSale sale;
  final VoidCallback onTap;
  const _BillRow({required this.sale, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.s),
      child: Card(
        child: InkWell(
          borderRadius: BorderRadius.circular(AppRadius.card),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(Spacing.m),
            child: Row(children: [
              CircleAvatar(
                  radius: 20,
                  backgroundColor: colors.secondaryContainer,
                  child: Icon(Icons.receipt_outlined,
                      size: 18, color: colors.onSecondaryContainer)),
              const SizedBox(width: Spacing.m),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(sale.saleNo,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(
                        [
                          sale.saleDate,
                          if (sale.doctorName != null) 'Dr ${sale.doctorName}',
                          if (sale.prescriptionId != null) 'with prescription'
                        ].join(' · '),
                        style: Theme.of(context)
                            .textTheme
                            .bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ]),
              ),
              Text(rupees(sale.grandTotal), style: amountTextStyle(context)),
            ]),
          ),
        ),
      ),
    );
  }
}
