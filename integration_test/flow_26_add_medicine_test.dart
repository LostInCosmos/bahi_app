// Flow 26 (DAS-231): a medicine added by hand with its batch and expiry, from
// Sell (billed at once) and from Inventory; a name that exists offers "Add a
// batch to it"; another batch; a batch number that exists offers Add stock;
// the form at 1.5x text.
import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_26_add_medicine', 'add a medicine with batch and expiry, another batch, a repeated batch number', ($, steps) async {
    await startApp($);
    await signIn($);

    Future<void> pickUnit(String unit) async {
      await $(const ValueKey('new-product-unit')).scrollTo().tap();
      await $.pumpAndSettle();
      await $(unit).last.tap();
      await $.pumpAndSettle();
    }

    // 1. Sell: not in stock -> add it as a new medicine, with batch and expiry, and bill it.
    await openTab($, 'Sell');
    await $('Add item').tap();
    await field($, 'Search a medicine to add').enterText('kalmegh');
    await $(const ValueKey('sale-add-new-product')).tap();
    await $(const ValueKey('new-product-name')).waitUntilVisible();
    await $(const ValueKey('new-product-name')).enterText('KALMEGH');
    await $(const ValueKey('new-product-mrp')).enterText('85');
    await $(const ValueKey('new-product-gst')).enterText('12');
    await $(const ValueKey('new-product-batch')).scrollTo().enterText('B2291');
    await $(const ValueKey('date-expiry')).scrollTo().tap();
    await $.pumpAndSettle();
    await $('OK').tap();
    await $.pumpAndSettle();
    await pickUnit('strip');
    await steps.shot('sell-new-medicine-form');
    await $('Save and add to bill').scrollTo().tap();
    await $('Available: 0').waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('sell-batch-step');
    await $('Add').tap();
    await $(find.textContaining('KALMEGH × ')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('sell-line-added');

    // 2. Inventory: the same name again -> "already in your stock", add a batch to it.
    await openTab($, 'Inventory');
    await $(const ValueKey('inventory-add-medicine')).tap();
    await $(const ValueKey('new-product-name')).waitUntilVisible();
    await $(const ValueKey('new-product-name')).enterText('KALMEGH');
    await $(const ValueKey('new-product-mrp')).enterText('85');
    await $(const ValueKey('new-product-gst')).enterText('12');
    await pickUnit('strip');
    await $('Save').scrollTo().tap();
    await $(const ValueKey('new-product-exists')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('inventory-name-exists');
    await $(const ValueKey('new-product-add-batch')).tap();
    await $('Add batch · KALMEGH').waitUntilVisible();
    await $(const ValueKey('batch-no')).enterText('B2305');
    await $(const ValueKey('batch-qty')).enterText('10');
    await steps.shot('inventory-batch-form');
    await $('Save batch').scrollTo().tap();
    await $(const ValueKey('medicine-saved')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('inventory-saved');
    await $(const ValueKey('medicine-done')).tap();
    await $.pumpAndSettle();

    // 3. Product detail: Add batch with a number the medicine has -> Add stock to it.
    await $(const ValueKey('inventory-search')).enterText('kalmegh');
    await $.pumpAndSettle();
    await $(find.textContaining('KALMEGH')).first.tap();
    await $(const ValueKey('add-batch')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('detail-two-batches');
    await $(const ValueKey('add-batch')).tap();
    await $(const ValueKey('batch-no')).enterText('B2305');
    await $(const ValueKey('batch-qty')).enterText('0');
    await $('Save batch').scrollTo().tap();
    await $(const ValueKey('batch-exists')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('detail-batch-exists');
    await $(const ValueKey('batch-add-stock')).tap();
    await $(const ValueKey('add-stock-qty')).enterText('5');
    await $('Add stock').tap();
    await $.pumpAndSettle();
    await $(const ValueKey('add-batch')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('detail-after-add-stock');

    // 4. Large text: the form stacks its pairs and every control is reachable.
    $.tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await $.pumpAndSettle();
    await $(const ValueKey('add-batch')).tap();
    await $(const ValueKey('batch-no')).waitUntilVisible();
    await steps.shot('large-text-batch-form');
    await $.platform.android.pressBack();
    await $.pumpAndSettle();
    $.tester.platformDispatcher.clearAllTestValues();
    await $.pumpAndSettle();
  });
}
