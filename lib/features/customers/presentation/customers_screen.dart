import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/api/api_client.dart';
import '../../../core/widgets/inline_message.dart';
import '../data/customer_api.dart';
import '../models/customer.dart';
import '../widgets/customer_form_sheet.dart';
import '../widgets/customer_row.dart';
import 'customer_detail_screen.dart';

/// The shop's customers, A-Z, searched by name or phone prefix and paged from
/// the last row (keyset). Opened from Home.
class CustomersScreen extends StatefulWidget {
  const CustomersScreen({super.key});

  @override
  State<CustomersScreen> createState() => _CustomersScreenState();
}

class _CustomersScreenState extends State<CustomersScreen> {
  final _q = TextEditingController();
  final _scroll = ScrollController();
  Timer? _debounce;
  int _seq = 0;
  List<Customer> _rows = [];
  bool _loading = true;
  bool _more = false;
  bool _loadingMore = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 400) {
        _loadMore();
      }
    });
    unawaited(_load());
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final mine = ++_seq;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await ApiClient.instance.listCustomers(q: _q.text);
      if (!mounted || mine != _seq) {
        return;
      }
      setState(() {
        _rows = page;
        _more = page.length >= kCustomerPage;
      });
    } catch (e) {
      if (mounted && mine == _seq) {
        setState(() => _error = 'Could not load customers: $e');
      }
    } finally {
      if (mounted && mine == _seq) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _loadMore() async {
    if (!_more || _loadingMore || _loading || _rows.isEmpty) {
      return;
    }
    final mine = _seq;
    setState(() => _loadingMore = true);
    try {
      final page =
          await ApiClient.instance.listCustomers(q: _q.text, after: _rows.last);
      if (!mounted || mine != _seq) {
        return;
      }
      setState(() {
        _rows = [..._rows, ...page];
        _more = page.length >= kCustomerPage;
      });
    } catch (e) {
      if (mounted && mine == _seq) {
        setState(() => _error = 'Could not load more customers: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _loadingMore = false);
      }
    }
  }

  Future<void> _open(Customer c) async {
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CustomerDetailScreen(customerId: c.id, initial: c)));
    if (mounted) unawaited(_load()); // a name or a bill count may have changed
  }

  Future<void> _add() async {
    final made = await showModalBottomSheet<Customer>(
      context: context,
      isScrollControlled: true,
      builder: (_) => const CustomerFormSheet(),
    );
    if (made != null && mounted) {
      unawaited(_open(made));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Customers')),
      floatingActionButton: FloatingActionButton.extended(
        key: const ValueKey('customers-add'),
        onPressed: _add,
        icon: const Icon(Icons.person_add_alt_1),
        label: const Text('New customer'),
      ),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
              Spacing.l, Spacing.l, Spacing.l, Spacing.s),
          child: TextField(
            key: const ValueKey('customers-search'),
            controller: _q,
            decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search name or phone'),
            onChanged: (_) {
              _debounce?.cancel();
              _debounce = Timer(const Duration(milliseconds: 250), () {
                // A new search starts at its first match, not where the last list was scrolled to.
                if (_scroll.hasClients) _scroll.jumpTo(0);
                unawaited(_load());
              });
            },
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            onRefresh: _load,
            child: _rows.isEmpty
                ? ListView(padding: const EdgeInsets.all(Spacing.l), children: [
                    ErrorText(_error),
                    if (_loading)
                      const Center(
                          child: Padding(
                              padding: EdgeInsets.all(Spacing.xl),
                              child: CircularProgressIndicator())),
                    if (!_loading && _error == null)
                      EmptyHint(
                        icon: Icons.people_outline,
                        text: _q.text.trim().isEmpty
                            ? 'No customers yet. They appear as you bill with a phone number.'
                            : 'No customer matches.',
                      ),
                  ])
                : ListView.builder(
                    controller: _scroll,
                    padding: const EdgeInsets.fromLTRB(
                        Spacing.l, Spacing.s, Spacing.l, 88),
                    // A failure sits above the rows it left in place, so a search that
                    // could not run is never mistaken for its results.
                    itemCount: _rows.length + 1 + (_error != null ? 1 : 0),
                    itemBuilder: (_, k) {
                      if (_error != null && k == 0) {
                        return ErrorText(_error,
                            padding: const EdgeInsets.only(bottom: Spacing.s));
                      }
                      final i = k - (_error != null ? 1 : 0);
                      if (i < _rows.length) {
                        return CustomerRow(
                            customer: _rows[i], onTap: () => _open(_rows[i]));
                      }
                      return _loadingMore
                          ? const Center(
                              child: Padding(
                                  padding: EdgeInsets.all(Spacing.m),
                                  child: CircularProgressIndicator()))
                          : const SizedBox.shrink();
                    },
                  ),
          ),
        ),
      ]),
    );
  }
}
