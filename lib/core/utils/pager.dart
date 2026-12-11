import 'package:flutter/material.dart';

/// Rows asked for at a time by a list that loads as it is scrolled (DAS-219).
/// The server takes 1 to 200.
const int kListPage = 50;

/// A list read a page at a time, newest first. [fetch] gets the last row held
/// (null for the first page) and the page size, and answers the next rows; a
/// page shorter than the size is the last one, as the server's lists end.
///
/// [reload] starts again from page one; a [reload] or [more] that is overtaken
/// by a newer [reload] (a filter changed while it was in flight) is dropped.
class Pager<T> {
  Pager(this.fetch, {this.pageSize = kListPage});

  final Future<List<T>> Function(T? last, int limit) fetch;

  /// Changeable: a screen that must hold the whole of a filtered list (to
  /// total it) asks for the biggest pages the server gives.
  int pageSize;

  final List<T> items = [];
  bool hasMore = false;
  bool loadingMore = false;
  String? moreError;
  int _generation = 0;

  /// The first page. Throws what [fetch] throws, leaving [items] as they were.
  /// Returns false when a newer reload overtook this one (apply nothing).
  Future<bool> reload() async {
    final mine = ++_generation;
    loadingMore = false;
    moreError = null;
    final rows = await fetch(null, pageSize);
    if (mine != _generation) return false;
    items
      ..clear()
      ..addAll(rows);
    hasMore = rows.length >= pageSize;
    return true;
  }

  /// The next page, appended. Returns true when something changed on screen.
  Future<bool> more() async {
    if (!hasMore || loadingMore || items.isEmpty) return false;
    final mine = _generation;
    loadingMore = true;
    moreError = null;
    try {
      final rows = await fetch(items.last, pageSize);
      if (mine != _generation) return false;
      items.addAll(rows);
      hasMore = rows.length >= pageSize;
    } catch (e) {
      if (mine != _generation) return false;
      moreError = '$e';
    }
    loadingMore = false;
    return true;
  }
}

/// Calls [onNearEnd] when the list inside has less than a screen or so left
/// to scroll, so the next page is on its way before the bottom is reached.
class NearEndNotifier extends StatelessWidget {
  const NearEndNotifier(
      {super.key, required this.onNearEnd, required this.child});

  final VoidCallback onNearEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) =>
      NotificationListener<ScrollNotification>(
        onNotification: (n) {
          if (n.metrics.axis == Axis.vertical && n.metrics.extentAfter < 600) {
            onNearEnd();
          }
          return false;
        },
        child: child,
      );
}

/// The row at the foot of a paged list: a spinner while the next page loads,
/// or the failure with a Retry.
class PagerFooter extends StatelessWidget {
  const PagerFooter(
      {super.key, required this.loading, this.error, required this.onRetry});

  final bool loading;
  final String? error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    if (error != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Column(children: [
          Text('Could not load more: $error', textAlign: TextAlign.center),
          TextButton(
              key: const ValueKey('pager-retry'),
              onPressed: onRetry,
              child: const Text('Retry')),
        ]),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Center(
        child: loading
            ? const SizedBox(
                key: ValueKey('pager-spinner'),
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 2))
            : const SizedBox.shrink(),
      ),
    );
  }
}
