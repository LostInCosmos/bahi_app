// Flow 24 (DAS-229): several open bills. Three bills with a medicine each
// (the first with "Save price and discount for next time" ticked), switching,
// the app started again keeps them, two are completed (each its own sale),
// the cap of 10 turns New bill off, All bills searches, Log out keeps the
// bills' lines, and the bill screens at large text.
import 'package:gst_bill_app/main.dart';

import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_24_multi_bills', 'several open bills: add, switch, restart, complete, cap, search, log out', ($, steps) async {
    await startApp($);
    await signIn($);
    await openTab($, 'Sell');

    Future<void> addLine(String units, {bool remember = false}) async {
      await $('Add item').tap();
      await field($, 'Search a medicine to add').enterText(E2E.productSearch);
      await $(ListTile).containing(E2E.product).$(IconButton).tap();
      if (remember) {
        final tick = find.byWidgetPredicate((w) => w.key is ValueKey<String> && (w.key! as ValueKey<String>).value.startsWith('remember-'));
        await $(tick).scrollTo().tap();
        await steps.shot('remember-tick');
      }
      await field($, 'Units').enterText(units);
      await $('Add').tap();
    }

    Future<void> newBill() async {
      await $(const ValueKey('new-bill')).tap();
      await $.pumpAndSettle();
    }

    // A tab may sit half off the row's edge: scroll it in, then tap.
    Future<void> selectBill(String label) async {
      await $.tester.ensureVisible(find.text(label).first);
      await $.pumpAndSettle();
      await $(label).tap();
      await $.pumpAndSettle();
    }

    await addLine('1', remember: true);
    await steps.shot('bill-1');
    await newBill();
    await addLine('2');
    await newBill();
    await addLine('3');
    await steps.shot('three-bills');
    for (final label in ['Bill 1', 'Bill 2', 'Bill 3']) {
      expect(find.text(label), findsWidgets, reason: '$label is a tab');
    }

    // Switch back to the first and look at it.
    await selectBill('Bill 1');
    await steps.shot('switched-to-bill-1');

    // The app started again (a fresh widget tree in the same process): the
    // bills are read back from the device.
    await $.pumpWidget(const SizedBox());
    await $.pumpWidgetAndSettle(const GstBillApp());
    await $(const ValueKey('home-start-billing')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await openTab($, 'Sell');
    await $('Bill 3').waitUntilVisible(timeout: const Duration(seconds: 20));
    expect(find.text('Bill 2'), findsWidgets);
    await steps.shot('after-restart');

    // Complete two bills; each is its own sale (its own idempotency key).
    for (final label in ['Bill 1', 'Bill 2']) {
      await selectBill(label);
      await $('Complete sale').tap();
      await $('Sale complete').waitUntilVisible(timeout: const Duration(seconds: 60));
      await steps.shot('sold-${label.toLowerCase().replaceAll(' ', '-')}');
      await $('New sale').tap();
      await $.pumpAndSettle();
    }
    expect(find.text('Bill 1'), findsNothing, reason: 'a completed bill is gone');
    await $('Bill 3').waitUntilVisible(timeout: const Duration(seconds: 20));

    // Fill up to the cap of 10. New bill is off while the current bill is
    // empty, so each bill gets a line before the next one is opened.
    IconButton newBillButton() => $.tester.widget<IconButton>(find.byKey(const ValueKey('new-bill')));
    for (var i = 0; i < 12; i++) {
      await addLine('1');
      if (newBillButton().onPressed == null) break;
      await newBill();
    }
    expect($.tester.widget<IconButton>(find.byKey(const ValueKey('new-bill'))).onPressed, isNull,
        reason: 'New bill is off at 10 bills');
    expect(find.text('10 bills open (the most)'), findsOneWidget);
    expect(find.text('Also in 9 other bills'), findsWidgets, reason: 'one short line, however many bills hold the batch');
    await steps.shot('cap-10');

    // All bills: search by medicine finds bills; a miss says so.
    await $(const ValueKey('all-bills')).tap();
    await $(const ValueKey('all-bills-search')).waitUntilVisible();
    await steps.shot('all-bills');
    await $(const ValueKey('all-bills-search')).enterText('E2E PARA');
    await $.pumpAndSettle();
    expect(find.text('No bills found'), findsNothing);
    await steps.shot('all-bills-search-hit');
    await $(const ValueKey('all-bills-search')).enterText('zzqq');
    await $.pumpAndSettle();
    await $('No bills found').waitUntilVisible();
    await steps.shot('all-bills-search-miss');
    await $.platform.android.pressBack();
    await $.pumpAndSettle();

    // Large text on the bill screens.
    $.tester.platformDispatcher.textScaleFactorTestValue = 1.5;
    await $.pumpAndSettle();
    await steps.shot('large-text-bills');
    await selectBill('Bill 3');
    await steps.shot('large-text-bill-3');
    $.tester.platformDispatcher.clearAllTestValues();
    await $.pumpAndSettle();

    // Log out keeps the bills' lines (only customer fields are cleared).
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    await openTab($, 'Home');
    await tapLogOut($);
    await loginButton($).waitUntilVisible();
    await signIn($);
    await openTab($, 'Sell');
    await $('Bill 3').waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('after-log-out-and-in');
  });
}
