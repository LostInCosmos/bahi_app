// Flow 18 (DAS-216): prescriptions and the sale link, end to end.
//   * New prescription: an empty Save is refused; a camera photo (the emulator's
//     virtual camera); the fifth photo hides the camera button.
//   * A sale for E2E ASHA with that prescription attached (both ids sent).
//   * A sale with only a typed phone makes its customer by itself.
//   * The customer's page lists the bill ("with prescription") and the prescription.
//   * Edit sale: removing the customer unlinks the bill (PATCH /sales/{id}/customer).
//   * Deleting a prescription clears the bills' link to it.
import 'e2e/e2e.dart';

Future<void> _takePhoto($) async {
  await $(const ValueKey('rx-camera')).tap();
  if (await $.platform.mobile
      .isPermissionDialogVisible(timeout: const Duration(seconds: 3))) {
    await $.platform.mobile.grantPermissionWhenInUse();
  }
  await $.platform.mobile.takeCameraPhoto();
}

void main() {
  e2eFlow(
      'flow_18_customer_rx', 'prescriptions, the sale link, unlink and delete',
      ($, steps) async {
    await startApp($);
    await signIn($);

    // --- a sale for E2E ASHA, with a new prescription made inline -------------
    await cartToReview($);
    await openDetails($);
    await reveal($, find.byKey(const ValueKey('sale-pick-customer')));
    await $(const ValueKey('sale-pick-customer')).tap();
    await $('E2E ASHA').waitUntilVisible();
    await steps.shot('picker');
    await $('E2E ASHA').tap();
    await $(const ValueKey('sale-customer-label')).waitUntilVisible();
    await $(const ValueKey('sale-pick-rx')).tap();
    await $('No earlier prescriptions for this customer.').waitUntilVisible();
    await steps.shot('rx-picker-empty');
    await $(const ValueKey('rx-new')).tap();
    await $('New prescription').waitUntilVisible();

    // An empty Save is refused.
    await $('Save prescription').tap();
    await $('Add a photo or a description.').waitUntilVisible();
    await steps.shot('rx-empty-refused');

    // Photos: five of them, then no camera button.
    for (var i = 0; i < 5; i++) {
      await _takePhoto($);
      await $(ValueKey('rx-remove-$i'))
          .waitUntilVisible(timeout: const Duration(seconds: 30));
    }
    expect($(const ValueKey('rx-camera')).exists, isFalse,
        reason: 'at the fifth photo the add buttons go');
    await steps.shot('rx-five-photos');
    await $(const ValueKey('rx-description')).enterText('flow prescription');
    await $(const ValueKey('rx-doctor')).enterText('Mehta');
    await hideKeyboard($);
    await $('Save prescription').scrollTo().tap();

    // Back on the review with it attached; complete the sale.
    await $(find.textContaining('Dr Mehta'))
        .waitUntilVisible(timeout: const Duration(seconds: 90));
    await steps.shot('review-with-rx');
    await doneDetails($);
    await $('Complete sale').scrollTo().tap();
    await $('Sale complete')
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('receipt');
    await $('New sale').tap(); // back to the Sell tab

    // --- a new customer made from the Customer card: no name/phone boxes any more ---
    await cartToReview($);
    await openDetails($);
    expect($('Buyer name (optional)').exists, isFalse,
        reason: 'one Customer card, no name or phone boxes');
    await steps.shot('review-card-empty');
    await reveal($, find.byKey(const ValueKey('sale-pick-customer')));
    await $(const ValueKey('sale-pick-customer')).tap();
    await $(const ValueKey('customer-new')).tap();
    await $(const ValueKey('customer-name')).enterText('Typed Only');
    await $(const ValueKey('customer-phone')).enterText('+971 50 765 4321');
    await hideKeyboard($);
    await $('Save').tap();
    await $(const ValueKey('sale-customer-label')).waitUntilVisible();
    await steps.shot('review-card-new-customer');
    await doneDetails($);
    await $('Complete sale').scrollTo().tap();
    await $('Sale complete')
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await $('New sale').tap();

    await openTab($, 'Home');
    await openCustomers($);
    await searchCustomers($, '971507654321');
    await $('Typed Only').waitUntilVisible();
    await steps.shot('auto-created-customer');
    await searchCustomers($, 'E2E ASHA');
    await $(Card).containing('E2E ASHA').waitUntilVisible();
    await hideKeyboard($);
    await $(Card)
        .containing('E2E ASHA')
        .tap(); // the row, not the search box that holds the same words

    // --- the customer's page: prescription and bill ---------------------------
    await $('Prescriptions').waitUntilVisible();
    await $(find.textContaining('Dr Mehta')).waitUntilVisible();
    await $(find.textContaining('5 photos')).waitUntilVisible();
    await $(find.textContaining('with prescription')).waitUntilVisible();
    await steps.shot('detail-with-rx-and-bill');

    // Open the bill's receipt, then the prescription.
    await $(find.textContaining('with prescription')).tap();
    await $(find.textContaining('× 1 pc'))
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('bill-receipt');

    // "Prescription attached" opens that bill's prescription alone (its 5 photos), read-only.
    await $(const ValueKey('receipt-prescription')).scrollTo().tap();
    await $(find.textContaining('5 photos'))
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(find.textContaining('Dr Mehta')).waitUntilVisible();
    expect($(IconButton).which<IconButton>((b) => b.tooltip == 'Delete').exists,
        isFalse,
        reason: "the bill's view only reads");
    await $.pump(
        const Duration(seconds: 3)); // let the photos load before the shot
    await steps.shot('bill-prescription-only');
    await $(BackButton).tap();
    await $(const ValueKey('receipt-prescription')).waitUntilVisible();

    // Edit sale: it keeps the customer; then remove the customer (unlink).
    await reveal($, find.text('Edit sale'));
    await $('Edit sale').tap();
    await openDetails($);
    await $(const ValueKey('sale-customer-label')).waitUntilVisible();
    await doneDetails($);
    await $('Save changes').tap();
    await $(find.textContaining('Edited ·'))
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(BackButton).tap(); // the receipt closes to the customer's page
    await $(find.textContaining('with prescription')).waitUntilVisible();
    await steps.shot('edit-kept-link');

    await $(find.textContaining('with prescription')).tap();
    await reveal($, find.text('Edit sale'));
    await $('Edit sale').tap();
    await openDetails($);
    await $(const ValueKey('sale-unlink-customer')).tap();
    await doneDetails($);
    await $('Save changes').tap();
    await $(find.textContaining('Edited ·'))
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(BackButton).tap();
    await $('No bills yet')
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('unlinked-no-bills');

    // --- delete the prescription ----------------------------------------------
    await $(find.textContaining('Dr Mehta')).tap();
    await $(find.textContaining('5 photos')).waitUntilVisible();
    await steps.shot('rx-view');
    await $(IconButton).which<IconButton>((b) => b.tooltip == 'Delete').tap();
    await $('Delete prescription?').waitUntilVisible();
    await $('Delete').tap();
    await $('No prescriptions yet')
        .waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('rx-deleted');
  });
}
