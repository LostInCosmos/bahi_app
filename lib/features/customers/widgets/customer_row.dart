import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../models/customer.dart';

/// One customer in a list: an initial, the name (else the phone), and the
/// phone or bill count beneath.
class CustomerRow extends StatelessWidget {
  final Customer customer;
  final VoidCallback onTap;
  final bool showTotals;

  const CustomerRow(
      {super.key,
      required this.customer,
      required this.onTap,
      this.showTotals = true});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final c = customer;
    final sub = [
      if (c.name != null && c.phoneLine != null) c.phoneLine!,
      c.saleCount == 0 ? 'No bills yet' : plural(c.saleCount, 'bill'),
    ].join(' · ');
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
                child: Text(c.label.characters.first.toUpperCase(),
                    style: TextStyle(color: colors.onSecondaryContainer)),
              ),
              const SizedBox(width: Spacing.m),
              Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(c.label,
                          style: const TextStyle(fontWeight: FontWeight.w600),
                          overflow: TextOverflow.ellipsis),
                      Text(sub,
                          style: Theme.of(context)
                              .textTheme
                              .bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant)),
                    ]),
              ),
              if (showTotals && c.saleCount > 0)
                Text(rupees(c.totalSpent), style: amountTextStyle(context)),
            ]),
          ),
        ),
      ),
    );
  }
}
