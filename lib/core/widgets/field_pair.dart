import 'package:flutter/material.dart';

import '../../app/theme/app_theme.dart';

/// Two form fields side by side, stacked once the text is large (1.3x and
/// up) where neither would fit its label or value (DAS-231, found in the
/// mockups at 1.5x).
class FieldPair extends StatelessWidget {
  final Widget a;
  final Widget b;
  const FieldPair(this.a, this.b, {super.key});

  /// From this text scale the pair stacks.
  static const stackFrom = 1.3;

  @override
  Widget build(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(10) / 10;
    if (scale >= stackFrom) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [a, const SizedBox(height: Spacing.s), b]);
    }
    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Expanded(child: a),
      const SizedBox(width: Spacing.s),
      Expanded(child: b),
    ]);
  }
}
