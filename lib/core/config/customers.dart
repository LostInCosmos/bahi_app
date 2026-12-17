/// Whether the Customers screen and the customer / prescription pickers on the
/// sale review are shown.
///
/// ON, as on the web app (the user, 2026-12-17: what is deployed on the web is
/// on in the phone's main too). A build for a server without the customers
/// routes can turn it off with `--dart-define=CUSTOMERS=false`. Widget tests
/// start with it off (`test/flutter_test_config.dart`) and set it where they
/// test customers.
bool kCustomersEnabled = const bool.fromEnvironment('CUSTOMERS', defaultValue: true);
