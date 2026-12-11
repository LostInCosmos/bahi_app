// Flow 17 (DAS-216): the Customers list and its forms against the real server
// seeded with E2E_CUSTOMERS=1 (62 customers: E2E ASHA, E2E CUST 001..060, E2E RAVI).
//
// Probes (search by phone digits, with spaces, with +91) are logged as
// "E2E PROBE ...", not asserted: the report says what the server did.
import 'e2e/e2e.dart';

Future<void> _openNewCustomer($) async {
  await $(const ValueKey('customers-add')).tap();
  await $(const ValueKey('customer-name')).waitUntilVisible();
}

Future<void> _saveCustomer($, {String name = '', String phone = ''}) async {
  if (name.isNotEmpty) await $(const ValueKey('customer-name')).enterText(name);
  if (phone.isNotEmpty) await $(const ValueKey('customer-phone')).enterText(phone);
  await hideKeyboard($);
  await $('Save').tap();
}

Future<void> _probe($, String label, String query, String expectText) async {
  await searchCustomers($, query);
  await $.pump(const Duration(seconds: 2));
  await $.pumpAndTrySettle();
  debugPrint('E2E PROBE $label "$query": ${$(expectText).exists ? 'FOUND' : 'NOT FOUND'} "$expectText"');
}

void main() {
  e2eFlow('flow_17_customers', 'customers list, search, paging, create, edit', ($, steps) async {
    await startApp($);
    await signIn($);
    await openCustomers($);
    await $('E2E ASHA').waitUntilVisible(timeout: const Duration(seconds: 30));
    await steps.shot('list-first-page');

    // Paging past 50: E2E RAVI is the 62nd row, so it is only here once page two came.
    for (var i = 0; i < 40 && !$('E2E RAVI').exists; i++) {
      await $.tester.fling(find.byType(ListView).first, const Offset(0, -1200), 3000);
      await $.pump(const Duration(milliseconds: 400));
      await $.pumpAndTrySettle();
    }
    expect($('E2E RAVI').exists, isTrue, reason: 'page two (rows 51-62) was fetched by scrolling');
    await steps.shot('list-paged-past-50');

    // Search by name prefix.
    await searchCustomers($, 'E2E CUST 05');
    await $('E2E CUST 050').waitUntilVisible();
    expect($('E2E ASHA').exists, isFalse);
    await steps.shot('search-name');

    // Search by phone: digits, then the forms a shopkeeper might type (logged, not asserted).
    await searchCustomers($, '9876500001');
    await $('E2E ASHA').waitUntilVisible();
    await steps.shot('search-phone');
    await _probe($, 'phone with spaces', '98765 00001', 'E2E ASHA');
    await _probe($, 'phone with +91', '+91 9876500001', 'E2E ASHA');

    // No result.
    await searchCustomers($, 'zzzz nobody');
    await $('No customer matches.').waitUntilVisible();
    await steps.shot('search-none');

    // Offline: the search fails with a sentence, and the list recovers when the network is back.
    await searchCustomers($, '');
    await $('E2E ASHA').waitUntilVisible();
    await $.platform.mobile.disableWifi();
    await $.platform.mobile.disableCellular();
    try {
      await searchCustomers($, 'E2E R');
      await $(find.textContaining('Could not load customers')).waitUntilVisible(timeout: const Duration(seconds: 90));
      await steps.shot('offline-error');
    } finally {
      await $.platform.mobile.enableWifi();
      await $.platform.mobile.enableCellular();
    }
    await searchCustomers($, 'E2E RAVI');
    await $('E2E RAVI').waitUntilVisible(timeout: const Duration(seconds: 60));
    await searchCustomers($, '');

    // Create: name + phone.
    await _openNewCustomer($);
    await steps.shot('new-form');
    await _saveCustomer($, name: 'Flow Name', phone: '9000100001');
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    expect($('Flow Name').exists, isTrue);
    await steps.shot('created-name-phone');
    await $(BackButton).tap();

    // Name only.
    await _openNewCustomer($);
    await _saveCustomer($, name: 'Name Only');
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    await steps.shot('created-name-only');
    await $(BackButton).tap();

    // Phone only: the phone is its label.
    await _openNewCustomer($);
    await _saveCustomer($, phone: '9000100002');
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    expect(find.text('9000100002'), findsWidgets);
    await steps.shot('created-phone-only');
    await $(BackButton).tap();

    // The same phone twice answers with the existing customer.
    await _openNewCustomer($);
    await _saveCustomer($, name: 'Another Name', phone: '9000100001');
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    expect($('Flow Name').exists, isTrue, reason: 'the existing customer, not a new one');
    expect($('Another Name').exists, isFalse);
    await steps.shot('same-phone-returns-existing');

    // Edit the name.
    await $(const ValueKey('customer-edit')).tap();
    await $(const ValueKey('customer-name')).waitUntilVisible();
    await $(const ValueKey('customer-name')).enterText('Flow Renamed');
    await hideKeyboard($);
    await $('Save').tap();
    await $('Flow Renamed').waitUntilVisible();
    await steps.shot('edited-name');

    // A phone another customer has: 409 phone_taken, said in a sentence.
    await $(const ValueKey('customer-edit')).tap();
    await $(const ValueKey('customer-phone')).enterText('9876500001');
    await hideKeyboard($);
    await $('Save').tap();
    await $('Another customer already has this phone number.').waitUntilVisible();
    await steps.shot('phone-clash');
    await $('Cancel').tap();
    await $(BackButton).tap();

    // A Dubai number is a customer like any other, and typed another way it is the same one.
    await _openNewCustomer($);
    await _saveCustomer($, name: 'Dubai Buyer', phone: '+971 50 123 4567');
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    expect($('Dubai Buyer').exists, isTrue);
    await steps.shot('created-dubai');
    await $(BackButton).tap();
    await _openNewCustomer($);
    await _saveCustomer($, name: 'Dubai Again', phone: '00971501234567');
    await $(find.byKey(const ValueKey('customer-edit'))).waitUntilVisible();
    expect($('Dubai Buyer').exists, isTrue, reason: '00971... is the same number as +971...');
    await steps.shot('dubai-same-number');
    await $(BackButton).tap();

    // A bad phone is refused on the phone before any request.
    await _openNewCustomer($);
    await _saveCustomer($, name: 'Bad Phone', phone: '12345');
    await $(find.textContaining('6 to 15 digits')).waitUntilVisible();
    await steps.shot('bad-phone');
  });
}
