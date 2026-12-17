import 'dart:async';

import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/inline_message.dart';
import '../../inventory/data/product_catalog.dart';
import '../../inventory/models/product.dart';
import '../../inventory/widgets/new_product_form.dart';
import '../../inventory/widgets/product_name.dart';
import '../models/sale.dart';
import '../presentation/sales_screen.dart' show BatchPickerSheet;

/// Add item (DAS-229): a card from the bottom of the bill. Search and pick the
/// medicine, then its batch, price, quantity and discount in the same card,
/// then Add. Pops with the line, or null when the shopkeeper closes it.
Future<CartEntry?> showAddItemCard(BuildContext context) =>
    showModalBottomSheet<CartEntry>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => const AddItemCard(),
    );

class AddItemCard extends StatefulWidget {
  const AddItemCard({super.key});

  @override
  State<AddItemCard> createState() => _AddItemCardState();
}

class _AddItemCardState extends State<AddItemCard> {
  final _catalog = ProductCatalog.instance;
  final _search = TextEditingController();
  Timer? _prefetchTimer;
  String _query = '';
  ProductSummary? _picked;

  @override
  void initState() {
    super.initState();
    _catalog.addListener(_onCatalog);
    if (_catalog.index == null) unawaited(_catalog.refresh());
  }

  @override
  void dispose() {
    _catalog.removeListener(_onCatalog);
    _prefetchTimer?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onCatalog() {
    if (mounted) setState(() {});
  }

  /// As the search is typed, the batches of the top few matches are loaded in
  /// the background, so the one tapped opens at once (DAS-94).
  void _onQuery(String typed) {
    setState(() => _query = typed);
    _prefetchTimer?.cancel();
    if (typed.trim().length < 2) return;
    _prefetchTimer = Timer(const Duration(milliseconds: 300), () {
      final matches = _catalog.index?.match(_query) ?? const <ProductSummary>[];
      _catalog.prefetchDetails(
          matches.take(ProductCatalog.prefetchCount).map((p) => p.id));
    });
  }

  /// The item is not in the shop's list (DAS-172): create it, then bill it.
  Future<void> _addNewProduct() async {
    final created = await showNewProductSheet(context,
        initialName: _query.trim(), source: 'sale');
    if (created == null || !mounted) return;
    setState(() => _picked = created.product);
  }

  Widget _newProductButton() => TextButton.icon(
        key: const ValueKey('sale-add-new-product'),
        onPressed: _addNewProduct,
        icon: const Icon(Icons.add_circle_outline, size: 18),
        label: const Text("Can't find it? Add as new product"),
      );

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height * 0.85;
    final picked = _picked;
    if (picked != null) {
      return SizedBox(
        height: height,
        child: Column(children: [
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              key: const ValueKey('add-card-back'),
              onPressed: () => setState(() => _picked = null),
              icon: const Icon(Icons.arrow_back),
              label: const Text('Search again'),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              child: BatchPickerSheet(
                  product: picked,
                  onAdd: (entry) => Navigator.of(context).pop(entry)),
            ),
          ),
        ]),
      );
    }
    final index = _catalog.index;
    final products = index?.match(_query) ?? const <ProductSummary>[];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SizedBox(
        height: height,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
                Spacing.l, Spacing.l, Spacing.l, Spacing.s),
            child: TextField(
              key: const ValueKey('sale-search'),
              controller: _search,
              autofocus: true,
              onChanged: _onQuery,
              decoration: InputDecoration(
                labelText: 'Search a medicine to add',
                suffixIcon: _query.isEmpty
                    ? const Icon(Icons.search)
                    : IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'Clear search',
                        onPressed: () {
                          _search.clear();
                          _onQuery('');
                        },
                      ),
              ),
              textInputAction: TextInputAction.search,
            ),
          ),
          if (_catalog.lastError != null)
            ErrorText('Could not load medicines: ${_catalog.lastError}'),
          if (index == null && _catalog.isLoading)
            const Padding(
                padding: EdgeInsets.all(Spacing.xxl),
                child: Center(child: CircularProgressIndicator())),
          Expanded(
            child: products.isEmpty && index != null
                ? Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('No products found'),
                      if (_query.trim().isNotEmpty) _newProductButton(),
                    ]),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.l),
                    itemCount: products.length +
                        (_query.trim().isNotEmpty && index != null ? 1 : 0),
                    itemBuilder: (context, i) {
                      if (i == products.length) {
                        return Padding(
                          padding: const EdgeInsets.only(top: Spacing.s),
                          child: Center(child: _newProductButton()),
                        );
                      }
                      final p = products[i];
                      return Card(
                        child: ListTile(
                          title: ProductName(p.name,
                              qualifier: index?.qualifier(p.id)),
                          subtitle: Text(
                              '${p.loose.stock(p.quantityOnHand)} in stock'),
                          // The finger is down: start loading its batches now.
                          trailing: Listener(
                            onPointerDown: (_) =>
                                _catalog.prefetchDetails([p.id]),
                            child: IconButton(
                              icon: const Icon(Icons.add_circle_outline),
                              tooltip: 'Add to sale',
                              onPressed: () => setState(() => _picked = p),
                            ),
                          ),
                          // Opens with none in stock too: a sale may go beyond the
                          // stock, with a note (DAS-111).
                          onTap: () => setState(() => _picked = p),
                        ),
                      );
                    },
                  ),
          ),
        ]),
      ),
    );
  }
}
