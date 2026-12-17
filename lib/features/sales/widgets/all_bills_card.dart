import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/utils/format.dart';
import '../../../core/widgets/confirm_dialog.dart';
import '../models/open_bills.dart';

/// Every open bill, for when the tabs no longer show them all (DAS-229):
/// search by customer or item, newest first, and the bills untouched for over
/// a day under "Older than a day" with a bulk discard that asks first. Nothing
/// is deleted on its own.
Future<void> showAllBillsCard(BuildContext context, OpenBills store) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => AllBillsCard(store: store),
    );

class AllBillsCard extends StatefulWidget {
  const AllBillsCard({super.key, required this.store});

  final OpenBills store;

  @override
  State<AllBillsCard> createState() => _AllBillsCardState();
}

class _AllBillsCardState extends State<AllBillsCard> {
  String _query = '';

  static String _ago(Duration d) {
    if (d.inMinutes < 1) return 'just now';
    if (d.inMinutes < 60) return '${d.inMinutes} min ago';
    if (d.inHours < 24) return '${d.inHours} h ago';
    return d.inDays < 2 ? 'yesterday' : '${d.inDays} days ago';
  }

  Widget _row(OpenBill b, DateTime now, {required bool older}) => ListTile(
        key: ValueKey('all-bills-${b.id}'),
        contentPadding: EdgeInsets.zero,
        title: Text(b.label),
        subtitle: Text(
          '${b.lines.isEmpty ? 'empty' : plural(b.lines.length, 'item')} · ${_ago(now.difference(b.touchedAt))}',
          style: older
              ? TextStyle(color: Theme.of(context).colorScheme.error)
              : null,
        ),
        trailing: Text(rupees(b.total)),
        onTap: () {
          widget.store.select(b.id);
          Navigator.of(context).pop();
        },
      );

  Future<void> _discardOlder() async {
    final ok = await showConfirmDialog(
      context,
      title: 'Discard older bills?',
      message:
          'Bills not touched for over a day will be removed. Nothing in them has been saved.',
      confirmLabel: 'Discard',
      cancelLabel: 'Keep them',
      destructive: true,
    );
    if (ok && mounted) {
      setState(() => widget.store.discardOlder(DateTime.now()));
    }
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final now = DateTime.now();
    final found = store.search(_query);
    final recent = [
      for (final b in found)
        if (!store.isOlder(b, now) || b.id == store.currentId) b
    ];
    final older = [
      for (final b in found)
        if (store.isOlder(b, now) && b.id != store.currentId) b
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.85,
        child: Padding(
          padding:
              const EdgeInsets.fromLTRB(Spacing.l, Spacing.l, Spacing.l, 0),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('All bills · ${store.bills.length}',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: Spacing.s),
            TextField(
              key: const ValueKey('all-bills-search'),
              onChanged: (v) => setState(() => _query = v),
              decoration: const InputDecoration(
                  labelText: 'Search by customer or item',
                  suffixIcon: Icon(Icons.search)),
            ),
            Expanded(
              child: ListView(children: [
                for (final b in recent) _row(b, now, older: false),
                if (older.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: Spacing.m),
                    child: Row(children: [
                      Expanded(
                          child: Text('Older than a day',
                              style: Theme.of(context).textTheme.labelLarge)),
                      TextButton(
                        key: const ValueKey('discard-older'),
                        onPressed: _discardOlder,
                        child: const Text('Discard older bills'),
                      ),
                    ]),
                  ),
                for (final b in older) _row(b, now, older: true),
                if (found.isEmpty)
                  const Padding(
                      padding: EdgeInsets.all(Spacing.xl),
                      child: Center(child: Text('No bills found'))),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
