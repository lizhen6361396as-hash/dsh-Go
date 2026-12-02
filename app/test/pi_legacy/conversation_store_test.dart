// Kept Pi conversations: the store on its own.
//
// Everything here runs against the copied production file
// (lib/pi_legacy/pi_conversation_store.dart) with an in-memory backend, so the
// encode → write → read → decode path is the real one.

import 'package:dsh_app/pi_legacy/chat_models.dart';
import 'package:dsh_app/pi_legacy/pi_conversation_store.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryBackend implements PiConversationBackend {
  MemoryBackend([this.value]);

  String? value;
  int writes = 0;
  int removes = 0;

  @override
  Future<String?> read(String key) async => value;

  @override
  Future<void> write(String key, String value) async {
    writes += 1;
    this.value = value;
  }

  @override
  Future<void> remove(String key) async {
    removes += 1;
    value = null;
  }
}

PiConversationRecord record(
  String master,
  String id, {
  required DateTime at,
  List<ChatItem>? items,
}) => PiConversationRecord(
  key: PiConversationKey(master, id),
  createdAt: at,
  updatedAt: at,
  items: items ??
      <ChatItem>[
        UserMessageItem(id: 'user-1', text: '你好 $id'),
        AssistantTextItem(id: 'assistant-1', text: '回答 $id', complete: true),
      ],
);

void main() {
  test('a kept conversation survives a restart of the store', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();
    await store.save(record(PiMaster.local, 'pi-1', at: DateTime.fromMillisecondsSinceEpoch(1000)));
    await store.select('pi-1');

    final PiConversationStore again = PiConversationStore(backend: backend);
    await again.restore();
    final PiConversationRecord? kept = again.record(const PiConversationKey(PiMaster.local, 'pi-1'));
    expect(kept, isNotNull);
    expect(kept!.items.length, 2);
    expect(kept.items.first, isA<UserMessageItem>());
    expect((kept.items.first as UserMessageItem).text, '你好 pi-1');
    expect((kept.items.last as AssistantTextItem).complete, isTrue);
    expect(again.selectedId(), 'pi-1');
    expect(again.resumeTarget(PiMaster.local)?.sessionId, 'pi-1');
  });

  test('every kind of row round-trips, tool cards included', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();
    await store.save(
      PiConversationRecord(
        key: const PiConversationKey(PiMaster.local, 'pi-kinds'),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(5),
        items: const <ChatItem>[
          UserMessageItem(id: 'user-1', text: '跑一下'),
          ThinkingItem(id: 'think-1', text: '想', complete: true),
          ToolCardItem(
            id: 'tool-1',
            toolName: 'bash',
            argsPreview: 'ls',
            output: 'a.txt',
            status: ToolStatus.failed,
            durationMs: 12,
          ),
          NoticeItem(id: 'notice-1', text: '注意', kind: NoticeKind.warning),
          AssistantTextItem(id: 'assistant-1', text: '好', complete: false, contentIndex: 2),
        ],
      ),
    );
    final PiConversationStore again = PiConversationStore(backend: backend);
    await again.restore();
    final List<ChatItem> items = again.record(const PiConversationKey(PiMaster.local, 'pi-kinds'))!.items;
    expect(items.map((ChatItem i) => i.runtimeType).toList(), <Type>[
      UserMessageItem,
      ThinkingItem,
      ToolCardItem,
      NoticeItem,
      AssistantTextItem,
    ]);
    final ToolCardItem tool = items[2] as ToolCardItem;
    expect(tool.status, ToolStatus.failed);
    expect(tool.durationMs, 12);
    expect((items[3] as NoticeItem).kind, NoticeKind.warning);
    expect((items[4] as AssistantTextItem).contentIndex, 2);
    expect((items[4] as AssistantTextItem).complete, isFalse);
  });

  test('one master never sees or clears another master\'s rows, and there is one selection', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();
    await store.save(record(PiMaster.local, 'pi-local', at: DateTime.fromMillisecondsSinceEpoch(10)));
    // A second record key, as a test (or a future second engine) would use.
    await store.save(record('coop/team-7', 'pi-coop', at: DateTime.fromMillisecondsSinceEpoch(20)));
    // One selection for the whole app: the last pick wins, whatever key it was
    // filed under. v29 kept one per master, because a second space meant a second
    // "my conversation"; v30 has one space, so a second selection would be a
    // second truth (see `select`).
    await store.select('pi-local');
    await store.select('pi-coop');
    expect(store.selectedId(), 'pi-coop');

    expect(store.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId), <String>['pi-local']);
    expect(store.conversations('coop/team-7').map((PiConversationRecord r) => r.sessionId), <String>['pi-coop']);
    // The selection is resolved *inside* a master's rows, so each key reopens its
    // own conversation while the selection itself stays one value.
    expect(store.selectedRecord(PiMaster.local)?.sessionId, 'pi-coop');
    expect(store.selectedRecord(PiMaster.local)?.items, isEmpty,
        reason: 'the selected id has no rows under this key');
    expect(store.resumeTarget(PiMaster.local)?.sessionId, 'pi-local',
        reason: 'no rows for the selection under this key: the newest one here is shown');
    expect(store.resumeTarget('coop/team-7')?.sessionId, 'pi-coop');

    // The escaping keeps a master containing `/` from addressing another one.
    expect(store.record(const PiConversationKey(PiMaster.local, 'pi-coop')), isNull);
    expect(store.record(const PiConversationKey('coop/team-7', 'pi-coop')), isNotNull);

    await store.clearMaster('coop/team-7');
    expect(store.conversations('coop/team-7'), isEmpty);
    expect(store.conversations(PiMaster.local), hasLength(1));

    final PiConversationStore again = PiConversationStore(backend: backend);
    await again.restore();
    expect(again.conversations(PiMaster.local), hasLength(1));
    expect(again.conversations('coop/team-7'), isEmpty);
  });

  test('rows are bounded: newest kept, long text cut, flag says so', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend, maxItems: 4, maxTextChars: 8);
    await store.restore();
    await store.save(
      PiConversationRecord(
        key: const PiConversationKey(PiMaster.local, 'pi-big'),
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1),
        items: <ChatItem>[
          for (int i = 0; i < 10; i++) UserMessageItem(id: 'user-$i', text: 'message number $i'),
        ],
      ),
    );
    final PiConversationRecord kept = store.record(const PiConversationKey(PiMaster.local, 'pi-big'))!;
    expect(kept.items.length, 4);
    expect(kept.items.first.id, 'user-6');
    expect((kept.items.first as UserMessageItem).text.length, 8);
    expect(kept.truncated, isTrue);
  });

  test('the store keeps a bounded number of conversations and keeps the selected one', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend, maxConversations: 3);
    await store.restore();
    // The one on screen when the flood starts must not be dropped by it.
    await store.save(record(PiMaster.local, 'pi-0', at: DateTime.fromMillisecondsSinceEpoch(0)));
    await store.select('pi-0');
    for (int i = 1; i < 5; i++) {
      await store.save(record(PiMaster.local, 'pi-$i', at: DateTime.fromMillisecondsSinceEpoch(i)));
    }
    await store.save(record(PiMaster.local, 'pi-9', at: DateTime.fromMillisecondsSinceEpoch(9)));
    final List<String> ids = store.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId).toList();
    expect(ids.length, lessThanOrEqualTo(3));
    expect(ids, contains('pi-9'));
    expect(ids, contains('pi-0'));
  });

  test('an unknown version or corrupt payload reads as empty, never throws', () async {
    for (final String payload in <String>['{"v":99,"conversations":{}}', 'not json at all', '[]']) {
      final PiConversationStore store = PiConversationStore(backend: MemoryBackend(payload));
      await store.restore();
      expect(store.restored, isTrue);
      expect(store.conversations(PiMaster.local), isEmpty);
      expect(store.resumeTarget(PiMaster.local), isNull);
    }
  });

  test('an empty conversation is not kept; removing the shown one drops the selection', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend);
    await store.restore();
    await store.save(record(PiMaster.local, 'pi-empty', at: DateTime.now(), items: const <ChatItem>[]));
    expect(store.conversations(PiMaster.local), isEmpty);

    await store.save(record(PiMaster.local, 'pi-1', at: DateTime.now()));
    await store.select('pi-1');
    await store.remove(const PiConversationKey(PiMaster.local, 'pi-1'));
    expect(store.selectedId(), isNull);
    expect(store.conversations(PiMaster.local), isEmpty);
  });

  test('the title is the first thing asked', () async {
    final PiConversationStore store = PiConversationStore(backend: MemoryBackend());
    await store.restore();
    final PiConversationRecord withTitle = record(
      PiMaster.local,
      'pi-title',
      at: DateTime.now(),
      items: <ChatItem>[
        const NoticeItem(id: 'notice-1', text: '先说明'),
        const UserMessageItem(id: 'user-1', text: '帮我看下 这个  问题'),
      ],
    );
    expect(withTitle.title, '帮我看下 这个 问题');
  });

  test('the document stays under its byte ceiling, dropping the oldest', () async {
    final MemoryBackend backend = MemoryBackend();
    final PiConversationStore store = PiConversationStore(backend: backend, maxBytes: 4000, maxTextChars: 6000);
    await store.restore();
    for (int i = 0; i < 8; i++) {
      await store.save(
        PiConversationRecord(
          key: PiConversationKey(PiMaster.local, 'pi-$i'),
          updatedAt: DateTime.fromMillisecondsSinceEpoch(i),
          items: <ChatItem>[UserMessageItem(id: 'user-$i', text: 'x' * 2000)],
        ),
      );
    }
    expect(backend.value!.length, lessThanOrEqualTo(4000));
    final PiConversationStore again = PiConversationStore(backend: backend);
    await again.restore();
    final List<String> ids = again.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId).toList();
    expect(ids, contains('pi-7'), reason: 'the newest is kept');
    expect(ids, isNot(contains('pi-0')), reason: 'the oldest was dropped to fit');
  });
}
