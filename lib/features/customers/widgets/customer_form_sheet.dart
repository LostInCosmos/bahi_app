import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/widgets/busy_button.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';

/// Makes a customer, or edits [existing]. Pops the saved [Customer], or null
/// on Cancel. A name alone is allowed; a phone is 6 to 15 digits (country code optional).
class CustomerFormSheet extends StatefulWidget {
  final Customer? existing;
  final String initialName;
  final String initialPhone;

  const CustomerFormSheet(
      {super.key,
      this.existing,
      this.initialName = '',
      this.initialPhone = ''});

  @override
  State<CustomerFormSheet> createState() => _CustomerFormSheetState();
}

class _CustomerFormSheetState extends State<CustomerFormSheet> {
  late final _name =
      TextEditingController(text: widget.existing?.name ?? widget.initialName);
  late final _phone = TextEditingController(
      text: widget.existing?.phone ?? widget.initialPhone);
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_busy) {
      return;
    }
    final typedPhone = _phone.text.trim();
    final phone = cleanPhone(typedPhone);
    if (typedPhone.isNotEmpty && phone == null) {
      setState(() => _error =
          'Enter a phone number of 6 to 15 digits (country code optional).');
      return;
    }
    if (_name.text.trim().isEmpty && phone == null) {
      setState(() => _error = 'Enter a name or a phone number.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final api = ApiClient.instance;
      final saved = widget.existing == null
          ? await api.createCustomer(name: _name.text, phone: phone)
          : await api.updateCustomer(widget.existing!.id,
              name: _name.text.trim(), phone: phone ?? '');
      if (mounted) {
        // The phone is the customer's identity: when another customer already
        // has it the server returns that customer, not a new one. Say so.
        final typedName = _name.text.trim();
        final savedName = saved.name?.trim() ?? '';
        if (widget.existing == null &&
            phone != null &&
            typedName.isNotEmpty &&
            savedName.isNotEmpty &&
            savedName.toLowerCase() != typedName.toLowerCase()) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              duration: const Duration(seconds: 6),
              content: Text(
                  'That number already belongs to $savedName. Using them.')));
        }
        Navigator.of(context).pop(saved);
      }
    } catch (e) {
      if (!mounted) {
        return;
      }
      final taken = e is ApiException && e.statusCode == 409;
      setState(() {
        _error = taken
            ? 'Another customer already has this phone number.'
            : 'Could not save the customer: $e';
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(Spacing.l, Spacing.l, Spacing.l,
          Spacing.l + MediaQuery.viewInsetsOf(context).bottom),
      // Scrolls, so at large text with the keyboard up Save is still reachable.
      child: SingleChildScrollView(
          child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.existing == null ? 'New customer' : 'Edit customer',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Spacing.m),
            TextField(
              key: const ValueKey('customer-name'),
              controller: _name,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: Spacing.s),
            TextField(
              key: const ValueKey('customer-phone'),
              controller: _phone,
              keyboardType: TextInputType.phone,
              decoration: const InputDecoration(labelText: 'Phone'),
            ),
            ErrorText(_error),
            const SizedBox(height: Spacing.l),
            Row(children: [
              Expanded(
                  child: TextButton(
                      onPressed:
                          _busy ? null : () => Navigator.of(context).pop(),
                      child: const Text('Cancel'))),
              const SizedBox(width: Spacing.s),
              Expanded(
                  child: BusyFilledButton(
                      busy: _busy, onPressed: _save, label: 'Save')),
            ]),
          ])),
    );
  }
}
