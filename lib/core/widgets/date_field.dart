import 'package:flutter/material.dart';

import '../utils/format.dart';

/// An optional date shown as "31 Aug 2028", picked with the system date
/// picker (DAS-231's expiry). Any date is allowed, a past one too: the server
/// shows it as expired. [onChanged] gets null when it is cleared.
class DateField extends StatelessWidget {
  final String label;
  final DateTime? value;
  final ValueChanged<DateTime?> onChanged;
  const DateField({super.key, required this.label, required this.value, required this.onChanged});

  static const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  static String show(DateTime d) => '${d.day} ${_months[d.month - 1]} ${d.year}';

  Future<void> _pick(BuildContext context) async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: value ?? DateTime(now.year + 1, now.month, now.day),
      firstDate: DateTime(2000),
      lastDate: DateTime(2100),
    );
    if (picked != null) onChanged(picked);
  }

  @override
  Widget build(BuildContext context) => TextField(
        key: ValueKey('date-${label.toLowerCase().split(' ').first}'),
        controller: TextEditingController(text: value == null ? '' : show(value!)),
        readOnly: true,
        onTap: () => _pick(context),
        decoration: InputDecoration(
          labelText: label,
          isDense: true,
          suffixIcon: value == null
              ? const Icon(Icons.calendar_today_outlined)
              : IconButton(icon: const Icon(Icons.close), tooltip: 'Clear', onPressed: () => onChanged(null)),
        ),
      );
}

/// A date as the server takes it: `2028-08-31`.
String dateForServer(DateTime d) => isoDate(d) ?? '';
