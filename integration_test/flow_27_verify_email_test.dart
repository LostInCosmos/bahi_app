// Flow 27 (DAS-233): the shop verifies its email with a one-time code.
//   * Home shows a Verify email button while there is no verified email.
//   * The sheet starts with the login email; a wrong code is refused with the
//     tries left; the mailed code (read from the fake mailer) is accepted at
//     the sixth digit with no Verify tap.
//   * The Home button goes; Account shows the verified email with Change.
// DAS-235: the send only queues the mail; the sheet says "We are sending" until the server says it went out.
// No real mail is ever sent: the server's fake mailer writes the code to its log.
import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_27_verify_email', 'verify the email with a code, from Home', ($, steps) async {
    await startApp($);
    await signIn($);

    await $(const ValueKey('verify-email-button')).waitUntilVisible();
    await steps.shot('home-button');
    await $(const ValueKey('verify-email-button')).tap();
    await $('Verify your email').waitUntilVisible();
    await steps.shot('email-step');
    await $(const ValueKey('verify-primary')).tap();
    await $('Enter the code').waitUntilVisible();
    // DAS-235: the mail is queued, so the sheet says it is being sent.
    await $(RegExp(r'We are sending your 6-digit code to ')).waitUntilVisible();
    await steps.shot('code-step');

    final code = await mailedCode(E2E.email);
    final wrong = code == '000000' ? '111111' : '000000';
    await $(const ValueKey('verify-code-field')).enterText(wrong);
    await $(const ValueKey('verify-message')).waitUntilVisible();
    await $(RegExp(r'That code is not right\. \d tries? left\.')).waitUntilVisible();
    await steps.shot('wrong-code');

    await $(const ValueKey('verify-code-field')).enterText(code);
    await $('Email verified').waitUntilVisible();
    await steps.shot('verified');
    // The sheet closes itself; the Home button is gone for good.
    for (var i = 0; i < 40 && $('Email verified').exists; i++) {
      await $.tester.pump(const Duration(milliseconds: 300));
    }
    expect($('Email verified').exists, isFalse);
    expect($(const ValueKey('verify-email-button')).exists, isFalse);

    // Account shows which email is verified, with Change.
    await $(IconButton).which<IconButton>((b) => b.tooltip == 'Account').tap();
    await $(const ValueKey('verified-email-card')).waitUntilVisible();
    await $(const ValueKey('change-email')).waitUntilVisible();
    await steps.shot('account-row');
  });
}
