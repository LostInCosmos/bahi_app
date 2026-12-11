import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../models/customer.dart';
import '../widgets/prescription_image.dart';

/// A prescription full size: its photos to pinch and swipe through, then the
/// doctor, date and description. Pops `true` when [onDelete] answered that it deleted.
class PrescriptionViewScreen extends StatelessWidget {
  final Prescription rx;

  /// Null hides the Delete button (the picker on the sale review only views).
  final Future<bool> Function()? onDelete;

  const PrescriptionViewScreen({super.key, required this.rx, this.onDelete});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(rx.label), actions: [
        if (onDelete != null)
          IconButton(
            tooltip: 'Delete',
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final nav = Navigator.of(context);
              if (await onDelete!() && nav.mounted) {
                nav.pop(true);
              }
            },
          ),
      ]),
      body: ListView(padding: const EdgeInsets.all(Spacing.l), children: [
        if (rx.description != null) ...[
          Text(rx.description!),
          const SizedBox(height: Spacing.m),
        ],
        if (rx.images.isNotEmpty)
          Text(plural(rx.images.length, 'photo'),
              style: Theme.of(context).textTheme.labelLarge),
        for (final path in rx.images)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.s),
            child: AspectRatio(
              aspectRatio: 3 / 4,
              child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 5,
                  child: PrescriptionImage(
                      path: path, width: 1280, fit: BoxFit.contain)),
            ),
          ),
      ]),
    );
  }
}
