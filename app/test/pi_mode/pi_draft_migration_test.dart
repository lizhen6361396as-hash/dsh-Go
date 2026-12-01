// v4 → v5 draft move, against the real DraftStore.
//
// v4 kept one Pi draft under `pi:local`; v5 keeps a slot per Pi conversation
// (`pi:<conversationId>`). The app runs this once per start
// (`piDraftMigrationProvider`), and it must never overwrite a draft typed after
// the update. The target provider is overridden here so the test names the
// conversation instead of needing a live one.

import 'package:dsh_app/pi_mode/pi_draft_migration.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_legacy_draft.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/state/draft_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _target = 'pi:pi-1700000000000-7';

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // There is one Pi space now, and it always accepts the v4 slot: the move
    // does not depend on the native readback any more.
    PiPolicyRelay.delegateAvailable = false;
  });

  test('the v4 draft lands in the Pi conversation slot and leaves the old one empty', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [piDraftTargetProvider.overrideWithValue(_target)],
    );
    addTearDown(container.dispose);
    final DraftStore store = container.read(draftStoreProvider.notifier);
    store.save(PiLegacyDraft.legacyKey, 'v4 里打的字', const <DraftAttachment>[]);
    await store.flush();

    await container.read(piDraftMigrationProvider.future);
    final Map<String, ChatDraft> drafts = container.read(draftStoreProvider).drafts;
    expect(drafts[_target]?.text, 'v4 里打的字');
    expect(drafts.containsKey(PiLegacyDraft.legacyKey), isFalse);
  });

  test('a draft typed after the update is never overwritten', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [piDraftTargetProvider.overrideWithValue(_target)],
    );
    addTearDown(container.dispose);
    final DraftStore store = container.read(draftStoreProvider.notifier);
    store.save(PiLegacyDraft.legacyKey, 'v4 里打的字', const <DraftAttachment>[]);
    store.save(_target, 'v5 里打的字', const <DraftAttachment>[]);
    await store.flush();

    await container.read(piDraftMigrationProvider.future);
    final Map<String, ChatDraft> drafts = container.read(draftStoreProvider).drafts;
    expect(drafts[_target]?.text, 'v5 里打的字');
    // Not silently deleted either: the old text stays where it was.
    expect(drafts[PiLegacyDraft.legacyKey]?.text, 'v4 里打的字');
  });

  test('nothing to move changes nothing', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [piDraftTargetProvider.overrideWithValue(_target)],
    );
    addTearDown(container.dispose);
    await container.read(piDraftMigrationProvider.future);
    expect(container.read(draftStoreProvider).drafts, isEmpty);
  });
}
