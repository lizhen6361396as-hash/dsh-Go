// SPDX-License-Identifier: AGPL-3.0
// The v29 → v30 store migration: the retired cooperative space becomes `local`.
//
// v29 kept a second Pi space (`coop`) whenever the delegation policy was
// cooperative. v30 has one space, so a device that used it must not lose the
// rows it has: they are merged with their id, rows and timestamp, the two old
// selections become one (whichever was touched last), and both are protected
// from the bound-12 eviction until the person picks a conversation again.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_store_migration_test.dart`
library;

import 'dart:convert';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryBackend implements PiConversationBackend {
  MemoryBackend([this.value]);

  String? value;
  int writes = 0;

  @override
  Future<String?> read(String key) async => value;

  @override
  Future<void> write(String key, String value) async {
    writes += 1;
    this.value = value;
  }

  @override
  Future<void> remove(String key) async => value = null;
}

Map<String, Object?> _conversation(int at, String text) => <String, Object?>{
      'at': at,
      'items': <Object?>[
        <String, Object?>{'t': 'u', 'id': 'u-$at', 'text': text},
      ],
    };

String _document({
  required Map<String, Object?> selected,
  required Map<String, Object?> conversations,
}) =>
    jsonEncode(<String, Object?>{'v': 1, 'selected': selected, 'conversations': conversations});

void main() {
  test('a cooperative row is merged into local, id, rows and timestamp intact', () async {
    final MemoryBackend backend = MemoryBackend(_document(
      selected: <String, Object?>{PiMaster.local: 'pi-local-1', PiMaster.cooperative: 'pi-coop-1'},
      conversations: <String, Object?>{
        'local/pi-local-1': _conversation(1000, 'local question'),
        'coop/pi-coop-1': _conversation(5000, 'coop question'),
      },
    ));
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();

    expect(store.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId).toSet(),
        <String>{'pi-local-1', 'pi-coop-1'});
    final PiConversationRecord coop =
        store.conversations(PiMaster.local).firstWhere((PiConversationRecord r) => r.sessionId == 'pi-coop-1');
    expect(coop.master, PiMaster.local, reason: 'only the key changed');
    expect(coop.items.length, 1);
    expect((coop.items.single as UserMessageItem).text, 'coop question');
    expect(coop.updatedAt.millisecondsSinceEpoch, 5000, reason: 'its own timestamp, not "now"');
    expect(store.conversations(PiMaster.cooperative), isEmpty, reason: 'the retired space is empty');
    expect(store.record(const PiConversationKey(PiMaster.cooperative, 'pi-coop-1')), isNull);
  });

  test('the selection is the one that was touched last', () async {
    Future<PiConversationStore> restored(int localAt, int coopAt) async {
      final PiConversationStore store = PiConversationStore(
        backend: MemoryBackend(_document(
          selected: <String, Object?>{PiMaster.local: 'pi-local-1', PiMaster.cooperative: 'pi-coop-1'},
          conversations: <String, Object?>{
            'local/pi-local-1': _conversation(localAt, 'local question'),
            'coop/pi-coop-1': _conversation(coopAt, 'coop question'),
          },
        )),
      );
      await store.restore();
      return store;
    }

    expect((await restored(1000, 5000)).selectedId(), 'pi-coop-1');
    expect((await restored(9000, 5000)).selectedId(), 'pi-local-1');
    // A selection without rows is older than any selection with rows.
    final PiConversationStore dangling = PiConversationStore(
      backend: MemoryBackend(_document(
        selected: <String, Object?>{PiMaster.local: 'pi-draft-only', PiMaster.cooperative: 'pi-coop-1'},
        conversations: <String, Object?>{
          'coop/pi-coop-1': _conversation(5000, 'coop question'),
        },
      )),
    );
    await dangling.restore();
    expect(dangling.selectedId(), 'pi-coop-1');
  });

  test('a single old selection is simply adopted', () async {
    final PiConversationStore coopOnly = PiConversationStore(
      backend: MemoryBackend(_document(
        selected: <String, Object?>{PiMaster.cooperative: 'pi-coop-1'},
        conversations: <String, Object?>{
          'coop/pi-coop-1': _conversation(5000, 'coop question'),
        },
      )),
    );
    await coopOnly.restore();
    expect(coopOnly.selectedId(), 'pi-coop-1');
    expect(coopOnly.resumeTarget()?.sessionId, 'pi-coop-1');
  });

  test('both merged selections survive the bound-12 eviction until the person picks', () async {
    final Map<String, Object?> conversations = <String, Object?>{
      'local/pi-local-1': _conversation(1000, 'local question'),
      'coop/pi-coop-1': _conversation(2000, 'coop question'),
    };
    // Eleven newer conversations: without the protection the two old ones would
    // be exactly what the bound drops first.
    for (int i = 0; i < 11; i++) {
      conversations['local/pi-flood-$i'] = _conversation(10000 + i, 'flood $i');
    }
    final PiConversationStore store = PiConversationStore(
      backend: MemoryBackend(_document(
        selected: <String, Object?>{PiMaster.local: 'pi-local-1', PiMaster.cooperative: 'pi-coop-1'},
        conversations: conversations,
      )),
    );
    await store.restore();

    final List<String> ids = store.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId).toList();
    expect(ids.length, lessThanOrEqualTo(12), reason: 'the store stays inside its bound');
    expect(ids, contains('pi-local-1'), reason: 'the local selection was protected');
    expect(ids, contains('pi-coop-1'), reason: 'and so was the merged one');
    expect(ids, isNot(contains('pi-flood-0')), reason: 'the oldest flood rows were dropped instead');
  });

  test('once the person picks a conversation the bound applies again', () async {
    final Map<String, Object?> conversations = <String, Object?>{
      'local/pi-local-1': _conversation(1000, 'local question'),
      'coop/pi-coop-1': _conversation(2000, 'coop question'),
    };
    for (int i = 0; i < 11; i++) {
      conversations['local/pi-flood-$i'] = _conversation(10000 + i, 'flood $i');
    }
    final MemoryBackend backend = MemoryBackend(_document(
      selected: <String, Object?>{PiMaster.local: 'pi-local-1', PiMaster.cooperative: 'pi-coop-1'},
      conversations: conversations,
    ));
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();
    await store.select('pi-flood-10');
    // One more save is what triggers the bound again.
    await store.save(PiConversationRecord(
      key: const PiConversationKey(PiMaster.local, 'pi-new'),
      updatedAt: DateTime.fromMillisecondsSinceEpoch(20000),
      items: <ChatItem>[const UserMessageItem(id: 'u-new', text: 'new')],
    ));
    final List<String> ids = store.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId).toList();
    expect(ids.length, lessThanOrEqualTo(12));
    expect(ids, contains('pi-flood-10'), reason: 'the new selection is kept');
    expect(ids, contains('pi-new'));
    expect(ids, isNot(contains('pi-local-1')), reason: 'the merge protection ended with the pick');
  });

  test('the merged document is what gets written from then on', () async {
    final MemoryBackend backend = MemoryBackend(_document(
      selected: <String, Object?>{PiMaster.cooperative: 'pi-coop-1'},
      conversations: <String, Object?>{
        'coop/pi-coop-1': _conversation(5000, 'coop question'),
      },
    ));
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();
    await store.flush();
    final Map<String, Object?> written =
        (jsonDecode(backend.value!) as Map<Object?, Object?>).cast<String, Object?>();
    final Map<Object?, Object?> conversations = written['conversations']! as Map<Object?, Object?>;
    expect(conversations.keys, <String>['local/pi-coop-1']);
    expect(written['selected'], <String, Object?>{PiMaster.local: 'pi-coop-1'});
  });

  test('a document with no cooperative rows is untouched', () async {
    final PiConversationStore store = PiConversationStore(
      backend: MemoryBackend(_document(
        selected: <String, Object?>{PiMaster.local: 'pi-local-1'},
        conversations: <String, Object?>{'local/pi-local-1': _conversation(1000, 'local question')},
      )),
    );
    await store.restore();
    expect(store.conversations(PiMaster.local).single.sessionId, 'pi-local-1');
    expect(store.selectedId(), 'pi-local-1');
  });
}
