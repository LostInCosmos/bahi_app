import 'package:flutter/material.dart';

import '../../../app/theme/app_theme.dart';
import '../../../core/widgets/inline_message.dart';
import '../../inventory/data/product_catalog.dart';
import '../../inventory/models/product.dart';
import '../../inventory/widgets/product_name.dart';
import '../models/sale.dart';
import 'sales_screen.dart';

/// Add a line to a sale being edited (DAS-214): the Sell tab's search over the
/// same product list, and the same batch sheet. Pops with the line added, or
/// null when the shopkeeper backs out.
class SaleAddItemPage extends StatefulWidget {
  const SaleAddItemPage({super.key});

  @override
  State<SaleAddItemPage> createState() => _SaleAddItemPageState();
}

class _SaleAddItemPageState extends State<SaleAddItemPage> {
  final _catalog = ProductCatalog.instance;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _catalog.addListener(_changed);
    if (_catalog.index == null) _catalog.refresh();
  }

  @override
  void dispose() {
    _catalog.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _pick(ProductSummary p) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => BatchPickerSheet(
        product: p,
        onAdd: (CartEntry entry) {
          Navigator.of(ctx).pop();
          Navigator.of(context).pop(entry);
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final index = _catalog.index;
    final products = index?.match(_query) ?? const <ProductSummary>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Add item')),
      body: Column(children: [
        Padding(
          padding: const EdgeInsets.all(Spacing.l),
          child: TextField(
            key: const ValueKey('edit-sale-search'),
            autofocus: true,
            onChanged: (v) => setState(() => _query = v),
            decoration: const InputDecoration(labelText: 'Search a medicine to add', suffixIcon: Icon(Icons.search)),
          ),
        ),
        if (_catalog.lastError != null) ErrorText('Could not load medicines: ${_catalog.lastError}'),
        if (index == null && _catalog.isLoading) const Center(child: CircularProgressIndicator()),
        Expanded(
          child: products.isEmpty && index != null
              ? const Center(child: Text('No products found'))
              : ListView.builder(
                  padding: const EdgeInsets.symmetric(horizontal: Spacing.l),
                  itemCount: products.length,
                  itemBuilder: (context, i) {
                    final p = products[i];
                    return Card(
                      child: ListTile(
                        title: ProductName(p.name, qualifier: index?.qualifier(p.id)),
                        subtitle: Text('${p.loose.stock(p.quantityOnHand)} in stock'),
                        trailing: const Icon(Icons.add_circle_outline),
                        onTap: () => _pick(p),
                      ),
                    );
                  },
                ),
        ),
      ]),
    );
  }
}
