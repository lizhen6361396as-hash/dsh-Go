// Pi 模式: one conversation at a time, and never a record of the one just left.
//
// The rules this file pins down:
//   * a session handed another conversation refuses the previous one's records
//     until Pi answered the handover (the barrier in pi_core/chat/pi_session.dart);
//   * selecting, creating or deleting is refused while a turn is still pending,
//     so nothing is ever adopted on top of an answer still being written;
//   * a refused handover puts the previous conversation back — same id, same
//     rows, same Pi context — instead of showing rows Pi does not hold;
//   * each conversation keeps its own draft slot, and each policy space keeps
//     its own conversations (isolation by key, not by naming).
//
// Pi itself is the in-process `FakePiServer`: same JSONL protocol, no model, no
// subprocess. Run inside the app tree:
//   flutter test test/pi_mode/pi_conversation_switch_test.dart
import 'dart:async';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const List<Map<String, dynamic>> _script = <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'message_start',
    'message': <String, dynamic>{'role': 'assistant', 'content': <Object>[]},
  },
  <String, dynamic>{
    'type': 'message_update',
    'assistantMessageEvent': <String, dynamic>{'type': 'text_delta', 'contentIndex': 0, 'delta': 'pong'},
  },
  <String, dynamic>{
    'type': 'message_end',
    'message': <String, dynamic>{
      'role': 'assistant',
      'content': <Object>[
        <String, dynamic>{'type': 'text', 'text': 'pong'},
      ],
    },
  },
  <String, dynamic>{'type': 'agent_settled', 'aborted': false},
];

/// One whole assistant turn, as Pi streams it — used for a record that arrives
/// after the app has already moved on.
List<Map<String, dynamic>> _leakTurn(String text) => <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'message_start',
    'message': <String, dynamic>{'role': 'assistant', 'content': <Object>[]},
  },
  <String, dynamic>{
    'type': 'message_update',
    'assistantMessageEvent': <String, dynamic>{'type': 'text_delta', 'contentIndex': 0, 'delta': text},
  },
  <String, dynamic>{
    'type': 'message_end',
    'message': <String, dynamic>{
      'role': 'assistant',
      'content': <Object>[
        <String, dynamic>{'type': 'text', 'text': text},
      ],
    },
  },
  <String, dynamic>{'type': 'agent_settled', 'aborted': false},
];

class PrefsBackend implements PiConversationBackend {
  PrefsBackend([Map<String, String>? shared]) : shared = shared ?? <String, String>{};

  final Map<String, String> shared;

  @override
  Future<String?> read(String key) async => shared[key];

  @override
  Future<void> write(String key, String value) async => shared[key] = value;

  @override
  Future<void> remove(String key) async => shared.remove(key);
}

class FakeHandle implements PiRuntimeHandle {
  FakeHandle(this.session, this.server);

  @override
  final PiSession session;

  final FakePiServer server;
  final StreamController<PiProcessExit> exitEvents = StreamController<PiProcessExit>.broadcast();
  final StreamController<PiBridgeFault> faultEvents = StreamController<PiBridgeFault>.broadcast();

  @override
  Stream<PiProcessExit> get exits => exitEvents.stream;

  @override
  Stream<PiBridgeFault> get faults => faultEvents.stream;

  @override
  bool degraded = false;

  @override
  PiBridgeFault? fault;

  @override
  PiStdioStatus status = const PiStdioStatus(state: 'running', pid: 7, session: 'ephemeral');

  @override
  List<String> notes = const <String>[];

  @override
  Future<void> shutdown() async {
    await session.dispose();
    await exitEvents.close();
    await faultEvents.close();
  }
}

class Harness {
  Harness({
    bool cancelSwitch = false,
    this.switchLoadsNothing = false,
    this.recordDelay = Duration.zero,
    this.commandDelay = Duration.zero,
  }) : cancelSwitch = cancelSwitch;

  final bool cancelSwitch;
  final bool switchLoadsNothing;
  final Duration recordDelay;
  final Duration commandDelay;
  final PiConversationBackend backend = PrefsBackend();
  FakePiServer? server;

  PiModeController controller({String master = PiMaster.local, String? conversationId}) => PiModeController(
    store: PiConversationStore(backend: backend),
    master: master,
    conversationId: conversationId,
    connector: ([PiStartCancellation? _]) async {
      final FakePiServer created = FakePiServer(
        streamScript: _script,
        recordDelay: recordDelay,
        commandDelay: commandDelay,
        cancelSwitch: cancelSwitch,
        switchLoadsNothing: switchLoadsNothing,
      );
      server = created;
      return FakeHandle(await PiSession.connect(created), created);
    },
  );
}

Future<void> until(bool Function() test, {Duration timeout = const Duration(seconds: 2)}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not reached in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

List<String> textsOf(PiSession session) => <String>[
  for (final AssistantTextItem item in session.transcript.items.whereType<AssistantTextItem>()) item.text,
];

List<String> texts(PiModeController controller) => <String>[
  for (final ChatItem item in controller.transcript.items)
    switch (item) {
      UserMessageItem() => 'u:${item.text}',
      AssistantTextItem() => 'a:${item.text}',
      NoticeItem() => 'n:${item.text}',
      ToolCardItem() => 'c:${item.toolName}',
      ThinkingItem() => 'k:${item.text}',
    },
];

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('barrier: a session handed another conversation', () {
    test('refuses the previous conversation records until the handover is settled', () async {
      final FakePiServer server = FakePiServer(streamScript: _script, recordDelay: Duration.zero);
      final PiSession session = await PiSession.connect(server);
      expect(await session.send('first'), isTrue);
      await until(() => session.transcript.items.whereType<AssistantTextItem>().isNotEmpty);

      // Control: with no handover running, a record pushed by hand does reach
      // the rows — so the refusal below is the barrier, not a delivery delay.
      for (final Map<String, dynamic> record in _leakTurn('control')) {
        server.emitRecord(record);
      }
      await until(() => textsOf(session).contains('control'));

      // The app seals the rows for a handover: nothing is cleared yet, so a
      // refusal costs nothing, and the previous turn's records are refused.
      final int before = session.transcript.items.length;
      session.sealConversation();
      expect(session.transcript.items.length, before, reason: 'sealing keeps the rows');
      expect(session.sealed, isTrue);
      final int epoch = session.epoch;
      for (final Map<String, dynamic> record in _leakTurn('leaked')) {
        server.emitRecord(record);
      }
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(
        textsOf(session),
        isNot(contains('leaked')),
        reason: 'a late record of the conversation just left is not drawn',
      );

      // Pi answered: the handover commits, the rows of the conversation left
      // behind go, and records belong to the new one.
      session.commitConversation();
      expect(session.sealed, isFalse);
      expect(session.transcript.items, isEmpty);
      expect(session.epoch, epoch);
      for (final Map<String, dynamic> record in _leakTurn('next')) {
        server.emitRecord(record);
      }
      await until(() => textsOf(session).contains('next'));
      await session.dispose();
    });
  });

  group('selection is refused while a turn is pending', () {
    test('a streaming turn blocks new and resume, and keeps the conversation', () async {
      final Harness harness = Harness(recordDelay: const Duration(milliseconds: 120));
      final PiModeController controller = harness.controller();
      await controller.open();
      expect(await controller.send('ping'), isTrue);
      final String id = controller.conversationId;
      expect(controller.turnPending, isTrue);

      expect(await controller.newConversation(), isFalse);
      expect(controller.conversationId, id);
      expect(await controller.resumeConversation(id), isFalse);
      expect(controller.conversationId, id);

      await until(() => !controller.turnPending);
      expect(controller.conversationId, id, reason: 'nothing moved while the answer was being written');
      await controller.close();
    });
  });

  group('a handover in flight interlocks', () {
    test('a second switch, a new conversation and a prompt are all refused', () async {
      final Harness harness = Harness();
      final PiModeController controller = harness.controller();
      await controller.open();
      expect(await controller.send('first'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String first = controller.conversationId;
      await controller.newConversation();
      expect(await controller.send('second'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String second = controller.conversationId;

      // Not awaited: the claim is made before the first await, so everything
      // below runs while the handover is still in flight.
      final Future<bool> handover = controller.resumeConversation(first);
      expect(controller.handoverRunning, isTrue);
      expect(await controller.newConversation(), isFalse);
      expect(await controller.resumeConversation(second), isFalse);
      expect(await controller.send('third'), isFalse);
      expect(await handover, isTrue);
      expect(controller.conversationId, first);
      await controller.close();
    });
  });

  group('a refused handover keeps the previous selection', () {
    test('resume that Pi refuses leaves the conversation and its rows in place', () async {
      final Harness harness = Harness(cancelSwitch: true);
      final PiModeController controller = harness.controller();
      await controller.open();
      expect(await controller.send('first'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String firstId = controller.conversationId;
      await controller.newConversation();
      expect(await controller.send('second'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String secondId = controller.conversationId;
      final List<String> before = texts(controller);

      final bool resumed = await controller.resumeConversation(firstId);
      expect(resumed, isFalse);
      expect(controller.conversationId, secondId, reason: 'the previous conversation stays selected');
      expect(texts(controller), before);
      expect(controller.banner, contains('仍停在原来的对话'));
      // Its Pi context is untouched: the app never claims a history Pi refused.
      expect(controller.needsContextConsent, isFalse);
      await controller.close();
    });
  });

  group('after a definite refusal nothing is lost', () {
    test('rows stay on screen and the stored conversation keeps both exchanges', () async {
      final Harness harness = Harness(cancelSwitch: true);
      final PiModeController controller = harness.controller();
      await controller.open();
      expect(await controller.send('first'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String firstId = controller.conversationId;
      await controller.newConversation();
      expect(await controller.send('second'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final List<String> secondRows = texts(controller);

      // The handover Pi refuses.
      expect(await controller.resumeConversation(firstId), isFalse);
      expect(controller.conversationId, isNot(firstId), reason: 'the previous conversation is still selected');
      expect(texts(controller), secondRows, reason: 'its rows are untouched');
      expect(controller.nativeDiverged, isFalse, reason: 'a refusal is definite: nothing diverged');
      expect(controller.transcript.streaming, isFalse);

      // Sending still works, and it must not replace what was already kept.
      expect(await controller.send('third'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().length >= 2);
      final String live = texts(controller).join(',');

      // A restart reads what the store really holds for this conversation.
      await controller.close();
      final PiModeController after = harness.controller(conversationId: controller.conversationId);
      await after.storeReady;
      expect(after.transcript.items, isNotEmpty, reason: 'the conversation was kept');
      expect(
        texts(after).join(','),
        contains('second'),
        reason: 'the exchange from before the refused handover is still stored',
      );
      expect(texts(after).join(','), contains('third'));
      expect(live, contains('second'));
    });

    test('a switch Pi answers without loading anything stops sending (fail-closed)', () async {
      final Harness harness = Harness(switchLoadsNothing: true);
      final PiModeController controller = harness.controller();
      await controller.open();
      expect(await controller.send('first'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String firstId = controller.conversationId;
      await controller.newConversation();
      expect(await controller.send('second'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String secondId = controller.conversationId;
      final List<String> before = texts(controller);

      expect(await controller.resumeConversation(firstId), isFalse);
      expect(controller.conversationId, secondId, reason: 'the previous conversation stays selected');
      expect(texts(controller), before, reason: 'its rows are untouched');
      expect(controller.nativeDiverged, isTrue, reason: 'an unconfirmed switch is not a refusal');
      expect(controller.transcript.streaming, isFalse);
      expect(await controller.send('third'), isFalse, reason: 'nothing is sent into an unconfirmed conversation');
      expect(controller.banner, contains('没能确认'));

      // The store still holds the conversation exactly as it was.
      await controller.close();
      final PiModeController after = harness.controller(conversationId: secondId);
      await after.storeReady;
      expect(texts(after).join(','), contains('second'));
    });
  });

  group('a stop during a handover is serialised', () {
    test('the page lands on the conversation the handover reported, and both stay stored', () async {
      final Harness harness = Harness(commandDelay: const Duration(milliseconds: 40));
      final PiModeController controller = harness.controller();
      await controller.open();
      expect(await controller.send('first'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String first = controller.conversationId;
      await controller.newConversation();
      expect(await controller.send('second'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String second = controller.conversationId;

      final Future<bool> handover = controller.resumeConversation(first);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      // Queued behind the handover instead of tearing the session down under it.
      final Future<void> stopping = controller.close();
      final bool resumed = await handover;
      await stopping;
      final String landed = controller.conversationId;
      expect(resumed ? landed == first : landed == second, isTrue);
      expect(controller.nativeDiverged, isFalse);

      final PiModeController after = harness.controller(conversationId: landed);
      await after.storeReady;
      final Set<String> ids = <String>{for (final PiConversationRecord r in after.conversations) r.sessionId};
      expect(ids, containsAll(<String>[first, second]));
    });
  });

  group('a running handover is visible', () {
    test('the controller notifies while a resume and a retry are still running', () async {
      final Harness harness = Harness(commandDelay: const Duration(milliseconds: 60));
      final PiModeController controller = harness.controller();
      int notifies = 0;
      controller.addListener(() => notifies += 1);
      await controller.open();
      expect(await controller.send('one'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      final String first = controller.conversationId;
      await controller.newConversation();
      expect(await controller.send('two'), isTrue);
      await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final int beforeResume = notifies;
      final Future<bool> resume = controller.resumeConversation(first);
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(controller.handoverRunning, isTrue);
      expect(notifies, greaterThan(beforeResume), reason: 'the page can show the handover');
      await resume;
      await Future<void>.delayed(const Duration(milliseconds: 60));

      final int beforeRetry = notifies;
      final Future<bool> retry = controller.retryHistoryInstall();
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(controller.handoverRunning, isTrue);
      expect(notifies, greaterThan(beforeRetry));
      await retry;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(controller.handoverRunning, isFalse);
      await controller.close();
    });
  });

  group('isolation by key', () {
    test('each conversation has its own draft slot, and each space its own master', () async {
      final Harness harness = Harness();
      final PiModeController controller = harness.controller();
      final String first = controller.composerDraftKey;
      expect(first, startsWith('pi:'));
      await controller.newConversation();
      final String second = controller.composerDraftKey;
      expect(second, isNot(first));

      final PiModeController cooperative = harness.controller(master: PiMaster.cooperative);
      expect(cooperative.composerDraftKey, isNot(first));
      expect(cooperative.composerDraftKey, isNot(second));
      // A cooperative conversation is not listed in the independent space.
      expect(controller.conversations.map((PiConversationRecord r) => r.sessionId), isNot(contains(
        cooperative.composerDraftKey.substring(3),
      )));
    });
  });
}
