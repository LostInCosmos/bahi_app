/// Whether the Customers screen and the customer / prescription pickers on the
/// sale review are shown.
///
/// OFF until the backend's `customers-rx` branch is deployed (it needs a
/// Supabase ALTER first): against a server without the routes every call
/// would 404. Turn it on for a test build with `--dart-define=CUSTOMERS=true`;
/// tests set it directly. The web app carries the same screens.
bool kCustomersEnabled = const bool.fromEnvironment('CUSTOMERS');
