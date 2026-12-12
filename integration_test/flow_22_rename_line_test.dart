// Flow 22 (DAS-223): rename a medicine on a saved purchase bill. Needs the extra
// seed Backend's ops script adds (a saved bill SEED-1 whose first line is
// "DOLO 65O TAB", a master "DOLO 650 TAB", and a bill SEED-2 under admin
// review), so run.sh does not list it: bring the server up, seed, then
// E2E_NO_SERVER=1 tool/e2e/run.sh flow_22_rename_line. Renaming SEED-1 changes
// it, so the server is reseeded for each run.
import 'e2e/e2e.dart';

void main() {
  e2eFlow('flow_22_rename_line', 'rename a line: matched, saved as typed, and refused under review', ($, steps) async {
    await startApp($);
    await signIn($);
    await openTab($, 'Purchases');

    await $(find.textContaining('SEED-1')).waitUntilVisible(timeout: const Duration(seconds: 30));
    await $(find.textContaining('SEED-1')).tap();
    await $('DOLO 65O TAB').waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(const ValueKey('line-edit-0')).scrollTo();
    await steps.shot('line');

    await $(const ValueKey('line-edit-0')).tap();
    await $('Medicine name').waitUntilVisible();
    await steps.shot('sheet');
    // A name no master matches stays as typed.
    await $(const ValueKey('rename-name')).enterText('NOT A REAL MEDICINE XYZ');
    await hideKeyboard($);
    await $(const ValueKey('rename-save')).tap();
    // Sent to admin as a new medicine: no chip, the pencil stays.
    await $('DOLO 65O TAB').waitUntilVisible(timeout: const Duration(seconds: 20)); // the old name, struck through
    expect($(const ValueKey('line-chip-0')).exists, isFalse, reason: 'no chip for a name sent to admin');
    expect($(const ValueKey('line-edit-0')).exists, isTrue, reason: 'it stays editable');
    await steps.shot('saved-as-typed');

    // The name of a master joins it.
    await $(const ValueKey('line-edit-0')).tap();
    await $('Medicine name').waitUntilVisible();
    // Typing two letters or more offers the master names; tapping one fills the field.
    await $(const ValueKey('rename-name')).enterText('DOLO 65');
    await $(const ValueKey('rename-suggestion-0')).waitUntilVisible(timeout: const Duration(seconds: 20));
    // The row shows the master's pack and last price beside its name.
    expect(find.textContaining('₹33'), findsWidgets, reason: 'the row shows the price');
    await steps.shot('suggestions');
    await $(const ValueKey('rename-suggestion-0')).tap();
    await hideKeyboard($);
    await $(const ValueKey('rename-save')).tap();
    await $(find.text('✓ Matched to DOLO 650 TAB')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('matched');

    // The line that just joined a master is locked now: no pencil on it, the
    // lock on the line after the bill is opened again.
    expect($(const ValueKey('line-edit-0')).exists, isFalse, reason: 'a matched line cannot be renamed again');
    await $.platform.android.pressBack();
    await $(find.textContaining('SEED-1')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(find.textContaining('SEED-1')).tap();
    await $(find.textContaining("Verified · name can't be changed")).waitUntilVisible(timeout: const Duration(seconds: 20));
    expect($(const ValueKey('line-edit-0')).exists, isFalse);
    expect($(const ValueKey('line-edit-1')).exists, isTrue, reason: 'only the linked line is locked');
    await steps.shot('locked');

    // A bill whose line was already master-linked.
    await $.platform.android.pressBack();
    await $(find.textContaining('SEED-3')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(find.textContaining('SEED-3')).tap();
    await $(find.textContaining("Verified · name can't be changed")).waitUntilVisible(timeout: const Duration(seconds: 20));
    expect($(const ValueKey('line-edit-0')).exists, isFalse);
    await steps.shot('already-linked');
    await $.platform.android.pressBack();
    await $(find.textContaining('SEED-2')).waitUntilVisible(timeout: const Duration(seconds: 20));

    // The bill under admin review: the server's own words, the sheet stays, Close.
    await $(find.textContaining('SEED-2')).tap();
    await $(const ValueKey('line-edit-0')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await $(const ValueKey('line-edit-0')).tap();
    await $('Medicine name').waitUntilVisible();
    // Patrol's own enterText waits for the field to count as visible, which it did
    // not here with the keyboard rising over the sheet; the field is there.
    await $.pump(const Duration(seconds: 1));
    await $.tester.enterText(find.byKey(const ValueKey('rename-name')), 'ANOTHER NAME');
    await $.pump();
    await hideKeyboard($);
    await $(const ValueKey('rename-save')).tap();
    await $(find.textContaining('Our team is checking this bill right now')).waitUntilVisible(timeout: const Duration(seconds: 20));
    await steps.shot('under-review');
    await $(const ValueKey('rename-close')).tap();
    for (var i = 0; i < 20 && $('Medicine name').exists; i++) {
      await $.pump(const Duration(milliseconds: 500));
    }
    expect($('Medicine name').exists, isFalse, reason: 'Close leaves the sheet');
  });
}
