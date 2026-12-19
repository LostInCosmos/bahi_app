// Flow 16 (DAS-214): sell 2 of the seeded strip, then Edit sale on the receipt:
// change the quantity to 3 (back asks Discard changes?) and Save changes, then edit past the stock. The bill keeps its number, says
// it was edited and what it was before, and Sales lists it as Edited.
// Needs the build's SALE_EDIT switch (run.sh sets it) and a server with PUT /sales/{id}.
import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_16_edit_sale', 'edit a saved sale and see it marked as edited', ($, steps) async {
    await startApp($);
    await signIn($);

    await openTab($, 'Sell');
    await $('Add item').tap();
    await field($, 'Search a medicine to add').enterText(E2E.productSearch);
    await $(ListTile).containing(E2E.product).$(IconButton).tap();
    await field($, 'Units').enterText('2');
    await $('Add').tap();
    await $('Complete sale').tap();
    await $('Sale complete').waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(find.textContaining('× 2 pcs')).waitUntilVisible();
    await steps.shot('receipt-before');

    await reveal($, find.text('Edit sale'));
    await $('Edit sale').tap();
    await $(find.textContaining('Edit sale 20')).waitUntilVisible();
    await steps.shot('edit-form');
    await $(find.textContaining('× 2 pcs')).tap();
    await field($, 'Units').enterText('3');
    await $('Save').tap();
    await $(find.textContaining('× 3 pcs')).waitUntilVisible();
    await steps.shot('edit-changed');

    // Back with a change asks first; Keep editing stays on the form.
    await $(BackButton).tap();
    await $('Discard changes?').waitUntilVisible();
    await steps.shot('discard-changes');
    await $('Keep editing').tap();
    await $(find.textContaining('Edit sale 20')).waitUntilVisible();

    await $('Save changes').scrollTo().tap();
    await $(find.textContaining('Edited ·')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(find.textContaining('× 3 pcs')).waitUntilVisible();
    await $(find.textContaining('before the edit')).waitUntilVisible();
    await steps.shot('receipt-after');

    // More than the batch holds: the edit still goes through, stock floors at 0.
    await reveal($, find.text('Edit sale'));
    await $('Edit sale').tap();
    await $(find.textContaining('× 3 pcs')).tap();
    await field($, 'Units').enterText('99999');
    await $('Save').tap();
    await $('Save changes').scrollTo().tap();
    await $(find.textContaining('× 99999 pcs')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(find.textContaining('went beyond stock')).waitUntilVisible();
    await steps.shot('floored-at-zero');
  });
}
