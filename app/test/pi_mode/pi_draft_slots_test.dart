// Pi 模式 (Pi mode): the composer draft of a Pi conversation and the draft of a
// DSH conversation are different slots, and both survive a restart.
//
// The chat page picks the slot with `_draftKeyFor` — `piMode.composerDraftKey`
// (`pi:<conversationId>`) while Pi is the engine, the DSH session id (or `new`)
// otherwise. This test pins the store's side of that contract with the real
// DraftStore: separate keys, separate texts, nothing shared, nothing lost.

import 'package:dsh_app/state/draft_store.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a Pi conversation and a DSH session keep their own drafts, across a restart', () async {
    const String piKey = 'pi:pi-1700000000000-1';
    var container = ProviderContainer();
    var store = container.read(draftStoreProvider.notifier);
    store.save(piKey, 'Pi 草稿', const []);
    store.save('dsh-session-1', 'DSH 草稿', const []);
    store.save('new', '新对话草稿', const []);
    await store.flush();
    container.dispose();

    container = ProviderContainer();
    addTearDown(container.dispose);
    store = container.read(draftStoreProvider.notifier);
    await store.flush();
    final drafts = container.read(draftStoreProvider).drafts;
    expect(drafts[piKey]?.text, 'Pi 草稿');
    expect(drafts['dsh-session-1']?.text, 'DSH 草稿');
    expect(drafts['new']?.text, '新对话草稿');
    // Sending from one clears that one only.
    store.clear(piKey);
    await store.flush();
    expect(container.read(draftStoreProvider).drafts.containsKey(piKey), isFalse);
    expect(container.read(draftStoreProvider).drafts['dsh-session-1']?.text, 'DSH 草稿');
  });

  test('two Pi conversations do not share a slot', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final store = container.read(draftStoreProvider.notifier);
    store.save('pi:pi-1', '第一个对话', const []);
    store.save('pi:pi-2', '第二个对话', const []);
    await store.flush();
    final drafts = container.read(draftStoreProvider).drafts;
    expect(drafts['pi:pi-1']?.text, '第一个对话');
    expect(drafts['pi:pi-2']?.text, '第二个对话');
  });
}
