import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';

/// The amber note under a quantity the batch does not hold (DAS-111): a
/// warning to the shopkeeper, not an error, and never on the bill.
class StockNote extends StatelessWidget {
  final String text;

  /// When set the note is one tappable line with a chevron (DAS-229: "Also in 9 other bills").
  final VoidCallback? onTap;
  const StockNote(this.text, {super.key, this.onTap});

  @override
  Widget build(BuildContext context) {
    // amber-700 is too dark to read on the dark theme: amber-300 there.
    final color = Theme.of(context).brightness == Brightness.dark ? const Color(0xFFFCD34D) : AppColors.statusNeedsReview;
    if (onTap == null) {
      return Padding(padding: const EdgeInsets.only(top: Spacing.xs), child: Text(text, style: TextStyle(color: color)));
    }
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.only(top: Spacing.xs),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: color))),
          Icon(Icons.chevron_right, size: 18, color: color),
        ]),
      ),
    );
  }
}
