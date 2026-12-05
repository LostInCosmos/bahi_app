import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../models/customer.dart';
import 'prescription_image.dart';

/// A prescription as a row: its first photo, the date and doctor, and what it
/// says. [selected] marks the one a sale is linked to.
class PrescriptionCard extends StatelessWidget {
  final Prescription rx;
  final bool selected;
  final VoidCallback? onTap;

  const PrescriptionCard(
      {super.key, required this.rx, this.selected = false, this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      shape: selected
          ? RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(AppRadius.card),
              side: BorderSide(color: colors.primary, width: 2))
          : null,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.card),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(Spacing.m),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 56,
                height: 56,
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
                    Text(
                      [
                        if (rx.images.isNotEmpty)
                          plural(rx.images.length, 'photo'),
                        if (rx.description != null) rx.description!,
                      ].join(' · '),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context)
                          .textTheme
                          .bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ]),
            ),
            if (selected) Icon(Icons.check_circle, color: colors.primary),
          ]),
        ),
      ),
    );
  }
}
