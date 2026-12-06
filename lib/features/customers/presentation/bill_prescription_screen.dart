import 'package:flutter/material.dart';

import '../../../core/api/api_client.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';
import 'prescription_view_screen.dart';

/// The prescription a saved bill carries, and only that one: opened from the
/// receipt's "Prescription attached", not from the customer's whole list. It
/// is read-only (deleting a prescription is done from the customer's page).
class BillPrescriptionScreen extends StatefulWidget {
  final int customerId;
  final int prescriptionId;

  /// Test hook: stands in for the server read.
  final Future<Prescription> Function(int customerId, int prescriptionId)?
      loader;

  const BillPrescriptionScreen(
      {super.key,
      required this.customerId,
      required this.prescriptionId,
      this.loader});

  @override
  State<BillPrescriptionScreen> createState() => _BillPrescriptionScreenState();
}

class _BillPrescriptionScreenState extends State<BillPrescriptionScreen> {
  Prescription? _rx;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _error = null);
    try {
      final load = widget.loader ?? ApiClient.instance.getPrescription;
      final rx = await load(widget.customerId, widget.prescriptionId);
      if (mounted) {
        setState(() => _rx = rx);
      }
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Could not load the prescription: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rx = _rx;
    if (rx != null) {
      return PrescriptionViewScreen(rx: rx);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Prescription')),
      body: _error != null
          ? LoadFailed(_error, onRetry: _load)
          : const Center(child: CircularProgressIndicator()),
    );
  }
}
