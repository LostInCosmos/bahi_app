// Flow 15: the Purchases tab searches by supplier name or invoice number and
// totals the bills it finds (the web's search, ported). A photographed bill is
// saved first; then the search finds it by a piece from the middle of the
// supplier's name, shows the card, and a search that matches nothing says so.
import 'package:gst_bill_app/features/capture/models/batch_item.dart';
import 'package:gst_bill_app/features/capture/widgets/batch_item_card.dart';
import 'package:gst_bill_app/features/capture/widgets/upload_history.dart';

import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_15_purchases_search', 'search Purchases by supplier name and see the total', ($, steps) async {
    await startApp($);
    await signIn($);
    await openTab($, 'Capture');
    if ($('Take photo').exists) {
      await $('Take photo').tap();
    } else {
      await $('Add another').tap();
    }
    if (await $.platform.mobile.isPermissionDialogVisible(timeout: const Duration(seconds: 3))) {
      await $.platform.mobile.grantPermissionWhenInUse();
    }
    await $.platform.mobile.takeCameraPhoto();
    await $('Adjust corners').waitUntilVisible(timeout: const Duration(seconds: 30));
    await $('Confirm this page').tap();
    await $(find.byElementPredicate((e) {
      final w = e.widget;
      if (w is BatchItemCard) return w.item.status == BatchItemStatus.saved;
      return w is Text && w.data == 'Saved' && e.findAncestorWidgetOfExactType<UploadHistory>() != null;
    }, description: 'a saved bill card'))
        .waitUntilExists(timeout: E2E.billSaved);

    await openTab($, 'Purchases');
    await $(find.textContaining(E2E.vendor)).waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('purchases');

    // Part of the name, from its middle, in another case.
    await field($, 'Search supplier name or invoice number').enterText('pharma');
    await $(const ValueKey('purchases-total')).waitUntilVisible(timeout: const Duration(seconds: 20));
    // However many bills of that supplier earlier flows left in the shop.
    expect($(find.textContaining('${E2E.vendor} · ')).exists, isTrue);
    await steps.shot('search-total');

    await field($, 'Search supplier name or invoice number').enterText('zzzz');
    await $('No bills match').waitUntilVisible(timeout: const Duration(seconds: 20));
    expect($(const ValueKey('purchases-total')).exists, isFalse);
    await steps.shot('no-match');

    await field($, 'Search supplier name or invoice number').enterText('');
    await $(find.textContaining(E2E.vendor)).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('cleared');
  });
}
