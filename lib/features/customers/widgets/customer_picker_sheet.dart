import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';
import 'customer_form_sheet.dart';
import 'customer_row.dart';

/// Choose a customer for a sale: search by name or phone, or make a new one.
/// Pops the [Customer], or null on dismiss.
class CustomerPickerSheet extends StatefulWidget {
  const CustomerPickerSheet({super.key});

  @override
  State<CustomerPickerSheet> createState() => _CustomerPickerSheetState();
}

class _CustomerPickerSheetState extends State<CustomerPickerSheet> {
  final _q = TextEditingController();
  Timer? _debounce;
  int _seq = 0;
  List<Customer>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final mine = ++_seq;
    try {
      final found =
          await ApiClient.instance.listCustomers(q: _q.text, limit: 20);
      if (mounted && mine == _seq) {
        setState(() {
          _rows = found;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted && mine == _seq) {
        setState(() => _error = 'Could not load customers: $e');
      }
    }
  }

  Future<void> _addNew() async {
    final typed = _q.text.trim();
    final isPhone = typed.isNotEmpty && RegExp(r'^[\d\s+-]+$').hasMatch(typed);
    final made = await showModalBottomSheet<Customer>(
      context: context,
      isScrollControlled: true,
      builder: (_) => CustomerFormSheet(
          initialName: isPhone ? '' : typed,
          initialPhone: isPhone ? typed : ''),
    );
    if (made != null && mounted) {
      Navigator.of(context).pop(made);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Customer>[];
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(Spacing.l, Spacing.l, Spacing.l,
            Spacing.l + MediaQuery.viewInsetsOf(context).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Customer', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Spacing.s),
            TextField(
              key: const ValueKey('customer-search'),
              controller: _q,
              keyboardType: TextInputType.text,
              decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search),
                  hintText: 'Search name or phone'),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 250), _load);
              },
            ),
            const SizedBox(height: Spacing.s),
            OutlinedButton.icon(
              key: const ValueKey('customer-new'),
              onPressed: _addNew,
              icon: const Icon(Icons.add),
              label: Text(_q.text.trim().isEmpty
                  ? 'New customer'
                  : 'New customer "${_q.text.trim()}"'),
            ),
            ErrorText(_error),
            const SizedBox(height: Spacing.s),
            Expanded(
              child: _rows == null && _error == null
                  ? const Center(child: CircularProgressIndicator())
                  : rows.isEmpty
                      ? const Center(
                          child: Text('No customer matches. Add one above.'))
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, i) => CustomerRow(
                              customer: rows[i],
                              showTotals: false,
                              onTap: () => Navigator.of(context).pop(rows[i])),
                        ),
            ),
          ]),
        ),
      ),
    );
  }
}
