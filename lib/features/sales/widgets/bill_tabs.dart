import 'package:flutter/material.dart';

import '../../../core/utils/format.dart';
import '../models/open_bills.dart';

/// The row of open bills at the top of Sell (DAS-229): one tab per bill, the
/// open one scrolled into view, "All bills" first once there are many, and
/// "New bill" last (off while the open bill is empty, and at the cap).
class BillTabs extends StatefulWidget {
  const BillTabs(
      {super.key,
      required this.bills,
      required this.onNew,
      required this.onAll,
      this.savingId});

  final OpenBills bills;
  final VoidCallback onNew;
  final VoidCallback onAll;

  /// The bill whose save is in flight.
  final String? savingId;

  /// Shown from here on: the row no longer fits without scrolling.
  static const manyFrom = 4;

  @override
  State<BillTabs> createState() => _BillTabsState();
}

class _BillTabsState extends State<BillTabs> {
  final _scroll = ScrollController();
  final _currentKey = GlobalKey();

  @override
  void didUpdateWidget(BillTabs old) {
    super.didUpdateWidget(old);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _currentKey.currentContext;
      if (c != null) {
        Scrollable.ensureVisible(c,
            duration: const Duration(milliseconds: 200), alignment: 0.5);
      }
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  String _sub(OpenBill b, DateTime now) {
    if (b.id == widget.savingId) return 'Saving…';
    final age = widget.bills.isOlder(b, now)
        ? '${_age(now.difference(b.touchedAt))} · '
        : '';
    return b.lines.isEmpty
        ? '${age}empty'
        : '$age${plural(b.lines.length, 'item')} · ${rupees(b.total)}';
  }

  static String _age(Duration d) =>
      d.inDays < 2 ? 'yesterday' : '${d.inDays} days ago';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final store = widget.bills;
    final now = DateTime.now();
    final atCap = store.bills.length >= OpenBills.maxBills;
    final row = SizedBox(
      // Grows with the text size: two lines of text must fit at 150% (found by flow 24).
      height: MediaQuery.textScalerOf(context).scale(66),
      child: Row(children: [
        if (store.bills.length >= BillTabs.manyFrom)
          Padding(
            padding: const EdgeInsets.only(left: 16),
            child: FilledButton.tonalIcon(
              key: const ValueKey('all-bills'),
              onPressed: widget.onAll,
              icon: const Icon(Icons.view_list_outlined, size: 18),
              label: Text('All bills · ${store.bills.length}'),
            ),
          ),
        Expanded(
          child: ListView(
            controller: _scroll,
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            children: [
              for (final b in store.bills)
                Padding(
                  key: b.id == store.currentId ? _currentKey : ValueKey('tab-${b.id}'),
                  padding: const EdgeInsets.only(right: 8),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => store.select(b.id),
                    child: Container(
                      width: 132,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: b.id == store.currentId ? cs.primaryContainer : cs.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(12),
                        border: b.id == store.currentId ? Border.all(color: cs.primary, width: 1.5) : null,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(b.label,
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w700)),
                          Text(_sub(b, now),
                              maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        // Always in reach, however many bills there are.
        Padding(
          padding: const EdgeInsets.only(right: 12),
          child: IconButton.outlined(
            key: const ValueKey('new-bill'),
            tooltip: 'New bill',
            onPressed: store.canAdd ? widget.onNew : null,
            icon: const Icon(Icons.add),
          ),
        ),
      ]),
    );
    if (!atCap) return row;
    return Column(mainAxisSize: MainAxisSize.min, children: [
      row,
      const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 4),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('${OpenBills.maxBills} bills are open. Finish or discard one to start another.',
              style: TextStyle(fontSize: 12)),
        ),
      ),
    ]);
  }
}
