// Flow 20 (DAS-216): a customer with only a name gets a short code in the phone
// field ("0001"), shown as "Code 0001" in the list and on the customer's page.
// Editing only the name of a coded customer saves (the form pre-fills the code),
// the code is found by search, and clearing the phone gives a new code.
import 'e2e/e2e.dart';

String _codeShown($) {
  final text = $.tester.widget<Text>(find.textContaining('Code 0').first).data!;
  return text.replaceFirst('Code ', '');
}

void main() {
  e2eFlow('flow_20_customer_code',
      'a name-only customer gets a code that works everywhere',
      ($, steps) async {
    await startApp($);
    await signIn($);
    await openCustomers($);

    // A name only: the server gives it a code.
    await $(const ValueKey('customers-add')).tap();
    await $(const ValueKey('customer-name')).enterText('Coded Customer');
    await hideKeyboard($);
    await $('Save').tap();
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    await $('Coded Customer').waitUntilVisible();
    await $(find.textContaining('Code 0'))
        .waitUntilVisible(timeout: const Duration(seconds: 20));
    final code = _codeShown($);
    debugPrint('E2E CODE first=$code');
    await steps.shot('detail-coded');

    // The edit form pre-fills the code; changing only the name must save.
    await $(const ValueKey('customer-edit')).tap();
    await $(const ValueKey('customer-name')).waitUntilVisible();
    await steps.shot('edit-form-prefilled-code');
    await $(const ValueKey('customer-name')).enterText('Coded Renamed');
    await hideKeyboard($);
    await $('Save').tap();
    await $('Coded Renamed').waitUntilVisible();
    expect(_codeShown($), code,
        reason: 'the code stays when only the name changes');
    await steps.shot('renamed-code-kept');

    // The list shows it as a code, and the code finds the customer.
    await $(BackButton).tap();
    await searchCustomers($, code);
    // The unfiltered list is still on screen until the search answers: wait for it to go.
    for (var i = 0; i < 60 && $(Card).containing('E2E ASHA').exists; i++) {
      await $.pump(const Duration(milliseconds: 500));
    }
    expect($(Card).containing('E2E ASHA').exists, isFalse, reason: 'searching the code leaves only the customers that match it');
    await $(Card).containing('Coded Renamed').waitUntilVisible();
    await $(find.textContaining('Code $code')).waitUntilVisible();
    await steps.shot('list-search-by-code');

    // Clearing the phone: the server gives a new code (no client change).
    await $(Card).containing('Coded Renamed').tap();
    await $(const ValueKey('customer-edit')).tap();
    await $(const ValueKey('customer-phone')).enterText('');
    await hideKeyboard($);
    await $('Save').tap();
    await $(find.textContaining('Code 0'))
        .waitUntilVisible(timeout: const Duration(seconds: 20));
    debugPrint('E2E CODE after clearing=${_codeShown($)}');
    await steps.shot('phone-cleared-new-code');
  });
}
