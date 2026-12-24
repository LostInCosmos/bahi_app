// Flow 28 (DAS-236): the shop's service is ending or locked.
//   * An ending-soon shop sees the amber banner on Home (Verify email below it)
//     and on Capture, and a Service row on Account.
//   * A locked shop sees the slate-blue banner, its held photos as "Waiting for
//     renewal" with no Retry, a calm message on tapping one, and the generic
//     402 sheet when a paid call is refused (no sign-out).
//   * After admin unlocks (PATCH /admin/tenants/{id}/service, test server only)
//     the banner goes on the next account read and the held photos move on.
// Needs the DAS-236 seed (shops lock-ending@, lock-hand@ with 3 held photos,
// password lock-test-123, and the admin login), so it is NOT in ALL_FLOWS:
//   E2E_NO_SERVER=1 E2E_PORT=8236 E2E_BACKEND_DIR=<backend worktree> tool/e2e/run.sh flow_28_service_lock
// It unlocks lock-hand@ and releases its photos: Backend reseeds afterwards.
import 'dart:convert';

import 'package:gst_bill_app/core/api/api_client.dart';
import 'package:gst_bill_app/features/auth/data/auth_api.dart';
import 'package:http/http.dart' as http;

import 'e2e/e2e.dart';

const _pw = 'lock-test-123';

void main() {
  e2eFlow('flow_28_service_lock', 'service ending, locked, held photos, refused call, unlock', ($, steps) async {
    await startApp($);

    // --- ending soon -------------------------------------------------------
    await signIn($, email: 'lock-ending@dastavez.test', password: _pw);
    await $(const ValueKey('service-banner')).waitUntilVisible();
    expect(find.textContaining('Your service ends on'), findsOneWidget);
    expect(find.textContaining('sales@dastavez.co.in'), findsWidgets);
    // Verify email sits below the banner while the shop is unverified.
    if ($(const ValueKey('verify-email-button')).exists) {
      final banner = $.tester.getTopLeft(find.byKey(const ValueKey('service-banner'))).dy;
      final verify = $.tester.getTopLeft(find.byKey(const ValueKey('verify-email-button'))).dy;
      expect(banner < verify, isTrue, reason: 'banner first, Verify email below');
      expect(find.text('Optional. Takes a minute.'), findsNothing);
    }
    expect($(const ValueKey('home-start-billing')).exists, isTrue, reason: 'Start billing stays in view');
    await steps.shot('home-ending');

    await openTab($, 'Capture');
    await $(const ValueKey('service-banner')).waitUntilVisible();
    await steps.shot('capture-ending');

    await $(IconButton).which<IconButton>((b) => b.tooltip == 'Account').tap();
    await $(const ValueKey('service-card')).waitUntilVisible();
    expect(find.textContaining('Ends on'), findsWidgets);
    await steps.shot('account-ending');
    await $.platform.android.pressBack();
    await tapLogOut($);
    await loginButton($).waitUntilVisible(timeout: const Duration(seconds: 30));

    // --- locked, with held photos -----------------------------------------
    await signIn($, email: 'lock-hand@dastavez.test', password: _pw);
    await $(const ValueKey('service-banner')).waitUntilVisible();
    expect(find.textContaining('Subscription expired. Please renew by contacting sales at sales@dastavez.co.in.'), findsOneWidget);
    await steps.shot('home-locked');

    await openTab($, 'Capture');
    await $(const ValueKey('service-capture-note')).waitUntilVisible();
    await $('Waiting for renewal').waitUntilVisible(timeout: const Duration(seconds: 40));
    expect(find.text('Waiting for renewal'), findsNWidgets(3));
    expect(find.byTooltip('Read this bill again'), findsNothing, reason: 'a held photo never offers Retry');
    expect(find.text('Failed'), findsNothing, reason: 'and is not a red failure');
    await steps.shot('capture-held');

    await $.tester.tap(find.text('Waiting for renewal').first);
    await $('Kept safely. It will be read after renewal.').waitUntilVisible();
    await steps.shot('held-tapped');

    // --- a refused paid call: the generic 402 sheet, no sign-out -----------
    final list = jsonDecode((await ApiClient.instance.get('/invoices/extract')).body) as Map<String, dynamic>;
    final heldJob = (list['jobs'] as List).cast<Map<String, dynamic>>().firstWhere((j) => j['error_kind'] == 'subscription_expired');
    try {
      await ApiClient.instance.postJson('/invoices/extract/${heldJob['job_id']}/retry', {});
      fail('a locked shop must not be able to read a photo again');
    } on ApiException catch (e) {
      expect(e.statusCode, 402);
    }
    await $(const ValueKey('service-locked-message')).waitUntilVisible();
    expect(find.text('Subscription expired'), findsOneWidget);
    await steps.shot('refused-sheet');
    await $(const ValueKey('service-sheet-ok')).tap();
    expect($(NavigationBar).exists, isTrue, reason: 'a 402 is never a logout');

    await $(IconButton).which<IconButton>((b) => b.tooltip == 'Account').tap();
    await $(const ValueKey('service-card')).waitUntilVisible();
    expect(find.textContaining('Expired.'), findsOneWidget);
    await steps.shot('account-locked');
    await $.platform.android.pressBack();

    // --- admin unlocks: the banner goes on the next read, photos move on ---
    const base = E2E.baseUrl;
    final admin = jsonDecode((await http.post(Uri.parse('$base/admin/login'), headers: {'content-type': 'application/json'}, body: jsonEncode({'username': 'admin', 'password': 'e2e-admin-123'}))).body) as Map<String, dynamic>;
    final unlock = await http.patch(
      Uri.parse('$base/admin/tenants/${ApiClient.instance.tenantId}/service'),
      headers: {'content-type': 'application/json', 'authorization': 'Bearer ${admin['access_token']}'},
      body: jsonEncode({'locked': false}),
    );
    expect(unlock.statusCode, 200, reason: unlock.body);
    await ApiClient.instance.getAccount(); // what opening or resuming the app does
    await $.pump(const Duration(seconds: 1));
    await openTab($, 'Home');
    expect($(const ValueKey('service-banner')).exists, isFalse, reason: 'unlocked: the banner is gone');
    await steps.shot('home-unlocked');

    await openTab($, 'Capture');
    for (var i = 0; i < 60 && $('Waiting for renewal').exists; i++) {
      await $.pump(const Duration(seconds: 2));
      await openTab($, 'Home');
      await openTab($, 'Capture');
    }
    expect($('Waiting for renewal').exists, isFalse, reason: 'the held photos moved on after unlock');
    await steps.shot('capture-unlocked');
  });
}
