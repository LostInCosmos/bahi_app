import 'dart:async';

import 'package:gst_bill_app/core/config/customers.dart';

/// Widget tests run with Customers off unless they switch it on (the app
/// itself has it on, as the web does).
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  kCustomersEnabled = false;
  await testMain();
}
