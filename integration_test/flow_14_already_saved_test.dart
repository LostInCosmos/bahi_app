// Flow 14 (DAS-207): opening a second copy of a saved bill offers Discard and
// View at once, not only after a refused Save.
//
// One photo is taken and auto-saves; then the flow submits that same stored
// photo again through the API ("a second copy", as the fake extractor reads a
// photo by its bytes, a second camera shot would be a new bill). The copy is
// refused as a duplicate and waits, flagged. Opening it shows the Already saved dialog:
// Close leaves the card, View opens the saved bill, Discard removes the copy.
import 'dart:convert';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/core/utils/offset_2d.dart';
import 'package:gst_bill_app/features/capture/models/batch_item.dart';
import 'package:gst_bill_app/features/capture/models/status_filter.dart';
import 'package:gst_bill_app/features/capture/models/upload_summary.dart';
import 'package:gst_bill_app/features/capture/widgets/batch_item_card.dart';
import 'package:gst_bill_app/features/invoice/data/invoice_api.dart';

import 'e2e/e2e.dart';

PatrolFinder _flagged(PatrolIntegrationTester $) => $(find.byElementPredicate((e) {
      final w = e.widget;
      if (w is BatchItemCard) return w.item.status == BatchItemStatus.needsReview;
      if (w.runtimeType.toString() == '_UploadCard') {
        return uploadCategory((w as dynamic).upload as UploadSummary) == 'review';
      }
      return false;
    }, description: 'the flagged copy'));

Future<void> _photograph(PatrolIntegrationTester $) async {
  if ($('Take photo').exists) {
    await $('Take photo').tap();
  } else {
    await $('Add another').tap();
  }
  if (await $.platform.mobile.isPermissionDialogVisible(timeout: const Duration(seconds: 3))) {
    await $.platform.mobile.grantPermissionWhenInUse();
  }
  await $.platform.mobile.takeCameraPhoto();
  await $('Adjust corners').waitUntilVisible(timeout: const Duration(seconds: 30));
  await $('Confirm this page').tap();
  // In a full run this tap was twice seen to leave the crop screen up (the
  // screenshot showed "Adjust corners" still there, nothing busy): the same
  // flow alone passes. Tap again if the screen has not gone after 10 s.
  for (var i = 0; i < 20 && $('Adjust corners').exists; i++) {
    await $.pump(const Duration(milliseconds: 500));
  }
  if ($('Adjust corners').exists) {
    debugPrint('E2E flow 14: crop screen still up, tapping Confirm again');
    await $('Confirm this page').tap();
  }
}

Future<void> _openFlagged(PatrolIntegrationTester $) async {
  await _flagged($).first.tap();
  await $('Edit').waitUntilVisible(timeout: const Duration(seconds: 20));
  await $('Edit').tap();
  await $('Already saved').waitUntilVisible(timeout: const Duration(seconds: 20));
}

void main() {
  e2eFlow('flow_14_already_saved', 'a second copy of a saved bill offers Discard and View on opening', ($, steps) async {
    await startApp($);
    await signIn($);
    await openTab($, 'Capture');

    await _photograph($);
    await $('Saved').waitUntilExists(timeout: E2E.billSaved);
    await steps.shot('first-saved');
    // Two server-side copies of one picture: the same bytes cropped the same
    // way, so the fake extractor reads both as the same bill.
    final res = await ApiClient.instance.get('/invoices/extract');
    final first = ((jsonDecode(res.body) as Map)['jobs'] as List).first as Map;
    final bytes = await ApiClient.instance.fetchImage(first['source_image'] as String);
    const corners = [Offset2D(0, 0), Offset2D(400, 0), Offset2D(400, 400), Offset2D(0, 400)];
    Future<int> copy() async => ApiClient.instance.submitExtraction(await ApiClient.instance
        .preprocess(imageBytes: bytes, filename: 'copy.jpg', corners: corners, rotationDegrees: 0));
    final original = await copy();
    for (var i = 0; i < 60; i++) {
      final r = await ApiClient.instance.get('/invoices/extract');
      final jobs = (jsonDecode(r.body) as Map)['jobs'] as List;
      if (jobs.any((j) => (j as Map)['job_id'] == original && j['invoice_id'] != null)) break;
      await Future<void>.delayed(const Duration(seconds: 1));
    }
    await copy(); // refused: it repeats the bill just saved
    // The list is asked again when the tab is selected.
    await openTab($, 'Home');
    await openTab($, 'Capture');
    await _flagged($).waitUntilExists(timeout: E2E.billSaved);
    await steps.shot('second-flagged');

    // Close: nothing changes.
    await _openFlagged($);
    await steps.shot('dialog');
    await $('Close').tap();
    await _flagged($).waitUntilExists(timeout: const Duration(seconds: 10));
    await steps.shot('closed');

    // View: the saved bill opens; back returns to the grid.
    await _openFlagged($);
    await $('View saved bill').tap();
    await $('Invoice').waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('viewed');
    await $.platform.android.pressBack();

    // Discard: the copy goes.
    await _openFlagged($);
    await $('Discard this copy').tap();
    await $('Bill discarded.').waitUntilVisible(timeout: const Duration(seconds: 20));
    expect(_flagged($).exists, isFalse, reason: 'the copy is gone');
    await steps.shot('discarded');
  });
}
