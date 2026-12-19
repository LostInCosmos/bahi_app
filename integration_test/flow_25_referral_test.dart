// Flow 25 (DAS-230): referral codes. The seeded shop's own code on Account
// (Copy), a new shop signs up with that code (no not-found line), another
// with a wrong code (the line shows, signup works), a third with none and
// it too has its own code. Needs a server with referrals (backend DAS-230).
import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_25_referral', 'own code on Account; signup with a valid code, a wrong one and none', ($, steps) async {
    await startApp($);
    await signIn($);

    Future<String> ownCode() async {
      await $(IconButton).which<IconButton>((b) => b.tooltip == 'Account').tap();
      await $(const ValueKey('referral-own-code')).waitUntilVisible(timeout: const Duration(seconds: 30));
      return $.tester.widget<SelectableText>(find.byKey(const ValueKey('referral-own-code'))).data!;
    }

    Future<void> logOutFromHome() async {
      await Future<void>.delayed(const Duration(milliseconds: 1500));
      await tapLogOut($);
      await loginButton($).waitUntilVisible();
    }

    Future<void> signUp(String email, String shop, {String code = ''}) async {
      await $('Sign up').tap();
      await field($, 'Shop / tenant name').enterText(shop);
      await field($, 'Email').enterText(email);
      await field($, 'Password').enterText(E2E.password);
      if (code.isNotEmpty) await $(const ValueKey('referral-code')).scrollTo().enterText(code);
      await $(const ValueKey('accept-terms')).scrollTo().tap();
      await steps.shot('signup-form-${code.isEmpty ? 'no-code' : code}');
      await createAccountButton($).scrollTo().tap();
      // The optional email step after signup (DAS-233): skip it.
      await $(const ValueKey('verify-skip')).waitUntilVisible();
      await $(const ValueKey('verify-skip')).tap();
      await $(const ValueKey('home-start-billing')).waitUntilVisible(timeout: const Duration(seconds: 30));
    }

    final code = await ownCode();
    expect(RegExp(r'^[A-Z0-9]{4}-[A-Z0-9]{3}$').hasMatch(code), isTrue, reason: 'code shaped K4PD-7M2, got $code');
    await steps.shot('own-code');
    await $(const ValueKey('referral-copy')).tap();
    await $('Code copied').waitUntilVisible();
    await steps.shot('copied');
    await $(find.byTooltip('Back')).tap();
    await logOutFromHome();

    await signUp('e2e-ref-a@dastavez.test', 'E2E Referred Shop', code: code.toLowerCase());
    expect(find.text('Code not found, you can continue without it'), findsNothing, reason: 'a valid code (typed in lower case)');
    await steps.shot('home-valid-code');
    await logOutFromHome();

    await signUp('e2e-ref-b@dastavez.test', 'E2E Wrong Code Shop', code: 'NOPE-0000');
    await $('Code not found, you can continue without it').waitUntilVisible(timeout: const Duration(seconds: 10));
    await steps.shot('home-wrong-code');
    await logOutFromHome();

    await signUp('e2e-ref-c@dastavez.test', 'E2E No Code Shop');
    final own = await ownCode();
    expect(own == code, isFalse, reason: 'every shop has its own code');
    await steps.shot('home-no-code-own-card');
  });
}
