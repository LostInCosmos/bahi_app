// Flow 19 (DAS-216): another shop's customers never show. Signs in as the
// second seeded shop (E2E_CUSTOMERS=1): only its own customer is listed, and
// the first shop's are not found by name or phone.
import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_19_customers_other_shop', "another shop's customers never show", ($, steps) async {
    await startApp($);
    await signIn($, email: E2E.otherEmail, password: E2E.otherPassword);
    await openCustomers($);
    await $('OTHER SHOP CUSTOMER').waitUntilVisible(timeout: const Duration(seconds: 30));
    expect($('E2E ASHA').exists, isFalse);
    expect($('E2E RAVI').exists, isFalse);
    await steps.shot('own-customers-only');

    await searchCustomers($, 'E2E');
    await $('No customer matches.').waitUntilVisible();
    await searchCustomers($, '9876500001');
    await $('No customer matches.').waitUntilVisible();
    await steps.shot('first-shop-not-found');
  });
}
