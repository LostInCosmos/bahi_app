import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';
import '../presentation/add_prescription_screen.dart';
import 'prescription_card.dart';

/// Choose which of a customer's earlier prescriptions goes with this sale, or
/// add a new one. Pops the [Prescription], or null on dismiss.
class RxPickerSheet extends StatefulWidget {
  final int customerId;
  final int? selectedId;

  const RxPickerSheet({super.key, required this.customerId, this.selectedId});

  @override
  State<RxPickerSheet> createState() => _RxPickerSheetState();
}

class _RxPickerSheetState extends State<RxPickerSheet> {
  List<Prescription>? _rows;
  String? _error;

  @override
  void initState() {
    super.initState();
    ApiClient.instance.customerPrescriptions(widget.customerId).then((r) {
      if (mounted) {
        setState(() => _rows = r);
      }
    }).catchError((Object e) {
      if (mounted) {
        setState(() => _error = 'Could not load prescriptions: $e');
      }
    });
  }

  Future<void> _addNew() async {
    final made = await Navigator.of(context).push<Prescription>(
      MaterialPageRoute(
          builder: (_) => AddPrescriptionScreen(customerId: widget.customerId)),
    );
    if (made != null && mounted) {
      Navigator.of(context).pop(made);
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows ?? const <Prescription>[];
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(Spacing.l),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.7,
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Prescription',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Spacing.s),
            OutlinedButton.icon(
              key: const ValueKey('rx-new'),
              onPressed: _addNew,
              icon: const Icon(Icons.add),
              label: const Text('New prescription'),
            ),
            ErrorText(_error),
            const SizedBox(height: Spacing.s),
            Expanded(
              child: _rows == null && _error == null
                  ? const Center(child: CircularProgressIndicator())
                  : rows.isEmpty
                      ? const Center(
                          child: Text(
                              'No earlier prescriptions for this customer.'))
                      : ListView.builder(
                          itemCount: rows.length,
                          itemBuilder: (_, i) => PrescriptionCard(
                            rx: rows[i],
                            selected: rows[i].id == widget.selectedId,
                            onTap: () => Navigator.of(context).pop(rows[i]),
                          ),
                        ),
            ),
          ]),
        ),
      ),
    );
  }
}
