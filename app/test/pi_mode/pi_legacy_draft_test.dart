// v4's single Pi draft slot, moved into v5's per-conversation slot.
//
// The rule is pure, so it is tested here without a widget tree: a draft typed
// after the update must never be overwritten, and an empty legacy slot must not
// create one.

import 'package:dsh_app/pi_mode/pi_legacy_draft.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('an empty target takes the legacy draft', () {
    expect(PiLegacyDraft.textToMove(legacy: 'v4 里打的字', target: null), 'v4 里打的字');
    expect(PiLegacyDraft.textToMove(legacy: 'v4 里打的字', target: ''), 'v4 里打的字');
    expect(PiLegacyDraft.textToMove(legacy: 'v4 里打的字', target: '   '), 'v4 里打的字');
  });

  test('a draft typed after the update is never overwritten', () {
    expect(PiLegacyDraft.textToMove(legacy: 'v4 里打的字', target: 'v5 里打的字'), isNull);
  });

  test('nothing to move stays nothing', () {
    expect(PiLegacyDraft.textToMove(legacy: null, target: null), isNull);
    expect(PiLegacyDraft.textToMove(legacy: '', target: null), isNull);
    expect(PiLegacyDraft.textToMove(legacy: '   ', target: ''), isNull);
  });

  test('the legacy key is the v4 slot and is not a conversation key', () {
    expect(PiLegacyDraft.legacyKey, 'pi:local');
  });
}
