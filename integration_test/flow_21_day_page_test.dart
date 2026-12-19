// Flow 21 (DAS-222): sell one strip, then Home's sales card opens the Day page:
// today's total and one bill, the Sales and Purchase bills tabs, the sale row
// opens its receipt, and the arrow goes to Yesterday (no sales) and back.
// Needs a server with GET /sales/summary (DAS-222); without it the page adds
// the lists up itself and this flow still passes except the Discount tile.
import 'package:gst_bill_app/features/sales/presentation/sales_history_screen.dart';

import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_21_day_page', 'the Day page from Home: totals, tabs, a receipt, yesterday', ($, steps) async {
    await startApp($);
    await signIn($);

    await cartToReview($);
    await $('Complete sale').scrollTo().tap();
    await $('Sale complete').waitUntilVisible(timeout: const Duration(seconds: 30));
    await $('New sale').tap();

    await openTab($, 'Home');
    await $(const ValueKey('home-today-card')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(const ValueKey('home-today-card')).tap();
    await $(const ValueKey('day-sales-total')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await $('Today').waitUntilVisible();
    // Earlier flows in a full run sold today too, so no fixed count: the totals line shows.
    await $(find.textContaining(' · average')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('day-today');

    // The profit tile (the server always sends a figure): tap it for the day's medicines.
    await $(const ValueKey('day-profit-tile')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('day-profit-tile');
    await $(const ValueKey('day-profit-tile')).tap();
    await $('Profit · Today').waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(const ValueKey('profit-row-0')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(find.textContaining('Page 1 of 1')).waitUntilVisible();
    await steps.shot('day-profit-list');
    await $(find.byTooltip('Back')).tap();
    await $(const ValueKey('day-sales-total')).waitUntilVisible(timeout: const Duration(seconds: 20));

    await reveal($, find.byKey(const ValueKey('day-tab-purchases')));
    await $(const ValueKey('day-tab-purchases')).tap();
    await steps.shot('day-purchases-tab');
    await $(const ValueKey('day-tab-sales')).tap();

    // The sale row opens its receipt; Close comes back to the Day page.
    await $(SaleRow).tap();
    await $('Close').waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('day-receipt');
    await $('Close').tap();
    await $(const ValueKey('day-sales-total')).waitUntilVisible();

    // Yesterday: no sales; the arrow to tomorrow is off on today, on after.
    await reveal($, find.byKey(const ValueKey('day-prev')));
    await $(const ValueKey('day-prev')).tap();
    await $('Yesterday').waitUntilVisible(timeout: const Duration(seconds: 20));
    await $('No sales this day').waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('day-yesterday');
    await $(const ValueKey('day-next')).tap();
    await $('Today').waitUntilVisible(timeout: const Duration(seconds: 20));
  });
}
