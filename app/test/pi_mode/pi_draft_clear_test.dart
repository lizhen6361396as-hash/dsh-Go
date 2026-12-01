// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: what an async send may clear when the composer moved underneath it.
//
// The send awaits the controller (which awaits staging, which awaits the
// platform). In that window the person can switch conversation, master or
// engine, type more, or pick another file. These regressions pin the only safe
// answers, at the level where the decision is made (`piDraftClear`), so they run
// without a widget tree:
//
//   * same slot, nothing touched  → submitted text and submitted files go;
//   * same slot, text edited      → the edit stays, files still go;
//   * same slot, another file     → that file stays in the tray;
//   * switched conversation/master→ the composer is not touched at all, and the
//     caller corrects the stored draft of the old slot by key.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_draft_clear_test.dart`
library;

import 'package:dsh_app/pi_core/attachments/pi_draft_clear.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an untouched composer loses exactly what was sent', () {
    final PiDraftClear clear = piDraftClear(
      submittedKey: 'pi:pi-1-1',
      submittedText: 'look at this',
      submittedAttachmentIds: <int>{1, 2},
      currentKey: 'pi:pi-1-1',
      currentText: 'look at this',
    );
    expect(clear.sameSlot, isTrue);
    expect(clear.clearText, isTrue);
    expect(clear.removeAttachmentIds, <int>{1, 2});
  });

  test('text typed during the send is not thrown away', () {
    final PiDraftClear clear = piDraftClear(
      submittedKey: 'pi:pi-1-1',
      submittedText: 'look at this',
      submittedAttachmentIds: <int>{1},
      currentKey: 'pi:pi-1-1',
      currentText: 'look at this and also',
    );
    expect(clear.sameSlot, isTrue);
    expect(clear.clearText, isFalse, reason: 'the person kept typing');
    expect(clear.removeAttachmentIds, <int>{1});
  });

  test('a file picked during the send stays in the tray', () {
    const Set<int> submitted = <int>{1};
    final PiDraftClear clear = piDraftClear(
      submittedKey: 'pi:pi-1-1',
      submittedText: 'look',
      submittedAttachmentIds: submitted,
      currentKey: 'pi:pi-1-1',
      currentText: '',
    );
    // The caller removes only `removeAttachmentIds` from a tray that may now hold
    // {1, 7}: id 7 is the new pick and must survive.
    final Set<int> tray = <int>{1, 7};
    final Set<int> left = tray.difference(clear.removeAttachmentIds);
    expect(left, <int>{7});
  });

  test('a conversation switch during the send clears nothing on screen', () {
    final PiDraftClear clear = piDraftClear(
      submittedKey: 'pi:pi-1-1',
      submittedText: 'look',
      submittedAttachmentIds: <int>{1},
      currentKey: 'pi:pi-2-1',
      currentText: 'typed in the other conversation',
    );
    expect(clear.sameSlot, isFalse);
    expect(clear.clearText, isFalse);
    expect(clear.removeAttachmentIds, isEmpty);
  });

  test('a master switch is a different slot too', () {
    final PiDraftClear clear = piDraftClear(
      submittedKey: 'pi:pi-1-1',
      submittedText: 'look',
      submittedAttachmentIds: <int>{1},
      currentKey: 'pi:pi-9-1',
      currentText: '',
    );
    expect(clear.sameSlot, isFalse);
  });
}
