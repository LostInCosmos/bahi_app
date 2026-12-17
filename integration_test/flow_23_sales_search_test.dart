// Flow 23 (DAS-194): sell one strip, then Sales history's search finds that
// bill by its number and by the medicine; a
// one-letter query asks nothing; a miss says so in words; clear brings the list
// back; Refresh keeps the search. Needs a server with GET /sales?q= (DAS-194).
import 'package:gst_bill_app/features/sales/presentation/sales_history_screen.dart';

import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_23_sales_search', 'Sales history search: bill number, medicine, a miss, clear, Refresh', ($, steps) async {
    await startApp($);
    await signIn($);

    await cartToReview($);
    await $('Complete sale').scrollTo().tap();
    await $('View receipt').tap();
    await $('Sale complete').waitUntilVisible(timeout: const Duration(seconds: 30));
    await $('New sale').tap();

    await openTab($, 'Home');
    await $(const ValueKey('home-view-sales')).scrollTo().tap();
    await $(const ValueKey('sales-search')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('history-with-field');

    Future<void> search(String text) async {
      await $(const ValueKey('sales-search')).enterText(text);
      await $.pump(const Duration(milliseconds: 900));
      await $.pumpAndSettle();
    }

    // The bill number (the e2e shop's first bill of the year), dashes and slash and all.
    await search('2026-27/0001');
    await $(find.textContaining('found for “2026-27/0001”, across all dates')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(SaleRow).waitUntilVisible();
    await steps.shot('search-bill-number');

    await search(E2E.productSearch);
    await $(find.textContaining('found for “${E2E.productSearch}”')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(SaleRow).waitUntilVisible();
    await steps.shot('search-medicine');

    await search('zzqq');
    await $(find.text('No bills match “zzqq”, across all dates.')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('search-no-match');

    await search('2026-27');
    await $(find.textContaining('found for “2026-27”')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $('Refresh').tap();
    await $(find.textContaining('found for “2026-27”')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('refresh-keeps-search');

    await $(const ValueKey('sales-search-clear')).tap();
    await $.pumpAndSettle();
    expect(find.textContaining('found for'), findsNothing);
    await steps.shot('cleared');
  });
}
