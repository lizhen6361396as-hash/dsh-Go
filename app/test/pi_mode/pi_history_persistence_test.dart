// Pi 模式's kept conversations, drafts, selection and new/resume behaviour.
//
// The controller, the session and the RPC client here are the copied production
// files; Pi itself is the in-process `FakePiServer` (same JSONL protocol, no
// model, no network, no subprocess). The only stand-ins are the DSH selection
// (lib/state/sessions_state.dart, DSH's own store) and the preferences backend.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_core/pi_rpc/records.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_test/flutter_test.dart';

/// The scripted reply the fake Pi streams for one prompt.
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

/// Process-wide preferences, like the platform's: a "restart" (a new backend
/// object over the same map) sees what the previous run wrote.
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

  int shutdowns = 0;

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
    shutdowns += 1;
    await session.dispose();
    await exitEvents.close();
    await faultEvents.close();
  }
}

class Harness {
  Harness({
    PiConversationBackend? backend,
    String master = PiMaster.local,
    bool cancelNewSession = false,
    this.cancelSwitch = false,
    this.switchUnavailable = false,
    this.switchLoadsNothing = false,
    this.failStageWrites = false,
    this.failStageVerify = false,
    this.recordDelay = Duration.zero,
    this.home = '/root',
  }) : backend = backend ?? PrefsBackend(),
       cancelNewSession = cancelNewSession;

  final PiConversationBackend backend;
  final bool cancelNewSession;
  final bool cancelSwitch;
  final bool switchUnavailable;
  final bool switchLoadsNothing;
  final bool failStageWrites;
  final bool failStageVerify;
  final Duration recordDelay;
  final String home;

  FakePiServer? server;
  FakeHandle? handle;

  PiModeController controller({String master = PiMaster.local, String? conversationId}) => PiModeController(
    store: PiConversationStore(backend: backend),
    master: master,
    conversationId: conversationId,
    connector: ([PiStartCancellation? _]) async {
      final FakePiServer created = FakePiServer(
        streamScript: _script,
        recordDelay: recordDelay,
        cancelNewSession: cancelNewSession,
        cancelSwitch: cancelSwitch,
        switchUnavailable: switchUnavailable,
        switchLoadsNothing: switchLoadsNothing,
        failStageWrites: failStageWrites,
        failStageVerify: failStageVerify,
        home: home,
      );
      server = created;
      final FakeHandle made = FakeHandle(await PiSession.connect(created), created);
      handle = made;
      return made;
    },
  );
}

/// Waits until [test] holds, bounded: the fake server answers on microtasks.
Future<void> until(bool Function() test, {Duration timeout = const Duration(seconds: 2)}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not reached in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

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
  // The global Pi controller and the engine choice read these; an empty store
  // keeps every test starting from nothing.
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  test('a conversation Pi answered is kept, and comes back after a restart', () async {
    final Harness first = Harness();
    final PiModeController one = first.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = one.conversationId;
    await one.close();

    // A restart: new controller, same device preferences.
    final PiModeController two = first.controller();
    await two.storeReady;
    expect(two.conversationId, id, reason: 'the same conversation is resumed');
    expect(two.restoredFromStore, isTrue);
    expect(texts(two), <String>['u:ping', 'a:pong']);
    expect(two.phase, PiModePhase.closed, reason: 'reading history never starts Pi');
    expect(two.conversations.single.title, 'ping');
  });

  test('opening a kept conversation hands it to Pi: bash writes the session, switch_session loads it', () async {
    final Harness harness = Harness();
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await one.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    expect(two.restoredFromStore, isTrue);
    // On screen but not in Pi yet: this device's copy only.
    expect(two.context, PiContext.historyOnly);
    expect(two.needsContextConsent, isTrue);

    await two.open();
    // The verified two-step install, in order.
    final List<String> commands = harness.server!.received.map((Map<String, dynamic> c) => '${c['type']}').toList();
    expect(commands.indexOf('bash'), lessThan(commands.indexOf('switch_session')));
    // The file is written under an absolute path, and that path is what Pi was
    // switched to (a `$HOME/…` literal is not found by switch_session).
    expect(harness.server!.currentSessionFile, startsWith('/root/.pi/agent/dsh-go-history/'));
    expect(harness.server!.currentSessionFile, isNot(contains(r'$HOME')));
    expect(two.context, PiContext.loaded);
    expect(two.contextMessages, 2, reason: 'Pi reports the messages it loaded');
    expect(two.needsContextConsent, isFalse);
    expect(harness.server!.currentSessionFile, contains(two.conversationId));
    // The app still shows the same rows.
    expect(texts(two).take(2), <String>['u:ping', 'a:pong']);
    await two.close();
  });

  test('EVIDENCE: after a resume, what Pi would send to the model is history + the new prompt', () async {
    final Harness harness = Harness();
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await one.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    await two.open();
    expect(two.context, PiContext.loaded);
    expect(harness.server!.contextMessages.map((Map<String, dynamic> m) => m['role']), <String>[
      'user',
      'assistant',
    ]);
    expect(harness.server!.contextMessages.first['content'], 'ping');

    final bool sent = await two.send('again');
    expect(sent, isTrue);
    // Pi's own context now holds the kept rows *and* the new prompt: this is
    // exactly what the next request would carry to the model.
    final List<Map<String, dynamic>> context = harness.server!.contextMessages;
    expect(context.map((Map<String, dynamic> m) => m['role']).toList(), <String>['user', 'assistant', 'user']);
    expect(context[0]['content'], 'ping');
    expect(((context[1]['content'] as List<Object?>).first as Map<String, dynamic>)['text'], 'pong');
    expect(context[2]['content'], 'again');
    await two.close();
  });

  test('NO SILENT SEND: an unconfirmed switch refuses the prompt, and consent is not a way past it', () async {
    final Harness harness = Harness(switchUnavailable: true);
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await one.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    await two.open();
    expect(two.context, PiContext.historyOnly, reason: 'the session file could not be loaded');
    expect(two.contextFailure, isNotNull);
    expect(two.nativeDiverged, isTrue, reason: 'the native conversation cannot be vouched for');

    // The rows are still this device's copy, so the predicate says consent is
    // what a prompt would need — but the composer does not offer the question
    // here: agreeing cannot make the prompt legal, so the unconfirmed card and
    // its 重启 come first (chat_screen gates the dialog on `!diverged`).
    expect(two.needsContextConsent, isTrue);

    // Nothing reaches Pi while the rows are not in its context.
    expect(await two.send('sneaky'), isFalse);
    expect(harness.server!.received.where((Map<String, dynamic> c) => c['type'] == 'prompt'), isEmpty);
    expect(harness.server!.contextMessages, isEmpty, reason: 'Pi has no history to send');

    // Agreeing is not a way past a diverged session: the agreement is refused,
    // the prompt stays refused, nothing is sent, and the banner names the way
    // back.
    two.acknowledgeHistoryOnly();
    expect(two.needsContextConsent, isTrue, reason: 'the agreement was refused, so nothing was acknowledged');
    expect(await two.send('agreed'), isFalse);
    expect(two.banner, contains('重启 Pi'));
    expect(
      harness.server!.received.where((Map<String, dynamic> c) => c['type'] == 'prompt'),
      isEmpty,
      reason: 'a prompt must not go into a conversation nobody can name',
    );
    expect(harness.server!.contextMessages, isEmpty);
    await two.close();
  });

  test('a switch that loads nothing is not a continuation: Pi reports 0 messages', () async {
    // Measured on Pi 1.7.0: `switch_session` answers success even for a path it
    // cannot read — it just opens an empty session. Only the message count says
    // whether the history is really in Pi's context.
    final Harness harness = Harness(switchLoadsNothing: true);
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = one.conversationId;
    await one.close();

    final PiModeController two = harness.controller(conversationId: id);
    await two.storeReady;
    await two.open();
    expect(two.context, PiContext.historyOnly, reason: 'success without messages is not a load');
    expect(two.contextFailure, contains('空会话'));
    // Unverified is not a refusal: the native conversation is unknown, so the
    // prompt is refused outright and the restart is the way back — the composer
    // does not offer the consent question here (chat_screen gates on `diverged`).
    expect(two.nativeDiverged, isTrue);
    expect(two.needsContextConsent, isTrue);
    expect(two.contextMessages, 0);
    await two.close();
  });

  test('a refused switch_session (an extension said no) is reported, not papered over', () async {
    final Harness harness = Harness(cancelSwitch: true);
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await one.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    await two.open();
    expect(two.context, PiContext.historyOnly);
    expect(two.contextFailure, contains('取消'));
    expect(two.needsContextConsent, isTrue);
    await two.close();
  });

  test('新对话 keeps the old rows, empties the page and asks Pi for a fresh session', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String firstId = controller.conversationId;
    final String firstDraftKey = controller.composerDraftKey;

    final bool started = await controller.newConversation();
    expect(started, isTrue);
    expect(controller.conversationId, isNot(firstId));
    expect(controller.composerDraftKey, isNot(firstDraftKey));
    expect(controller.transcript.items, isEmpty);
    expect(controller.restoredFromStore, isFalse);
    // Pi was asked, with the verified Pi 1.7.0 command.
    expect(harness.server!.received.map((Map<String, dynamic> c) => c['type']), contains('new_session'));
    // The previous conversation is still there, under its own id.
    expect(controller.conversations.map((PiConversationRecord r) => r.sessionId), contains(firstId));
    await controller.close();
  });

  test('Pi refusing new_session keeps the conversation exactly as it was', () async {
    final Harness harness = Harness(cancelNewSession: true);
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = controller.conversationId;
    final int rows = controller.transcript.items.length;

    final bool started = await controller.newConversation();
    expect(started, isFalse);
    expect(controller.conversationId, id);
    expect(controller.transcript.items.length, rows);
    expect(controller.banner, contains('取消'));
    await controller.close();
  });

  test('resuming another kept conversation shows its rows and seeds them into Pi', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('first'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String firstId = controller.conversationId;
    await controller.newConversation();
    expect(await controller.send('second'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    expect(texts(controller), <String>['u:second', 'a:pong']);

    final bool resumed = await controller.resumeConversation(firstId);
    expect(resumed, isTrue);
    expect(controller.conversationId, firstId);
    expect(texts(controller), <String>['u:first', 'a:pong']);
    expect(controller.context, PiContext.loaded);
    expect(controller.contextMessages, 2);
    expect(harness.server!.currentSessionFile, contains(firstId));
    expect(controller.banner, contains('载入'));
    await controller.close();
  });

  test('a kept conversation can be forgotten, and the page moves on', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = controller.conversationId;
    await controller.close();

    await controller.forgetConversation(id);
    expect(controller.conversations, isEmpty);
    expect(controller.conversationId, isNot(id));
    expect(controller.transcript.items, isEmpty);

    final PiModeController after = harness.controller();
    await after.storeReady;
    expect(after.conversations, isEmpty);
  });

  test('drafts: every kept conversation has its own slot, none of them a DSH one', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    final String keyOne = controller.composerDraftKey;
    expect(keyOne, startsWith('pi:'));
    expect(keyOne, isNot('new'), reason: 'never the DSH new-chat slot');
    expect(keyOne, isNot('session-1'));

    await controller.newConversation();
    final String keyTwo = controller.composerDraftKey;
    expect(keyTwo, isNot(keyOne));
    expect(keyTwo, startsWith('pi:'));

    // A restart comes back to the same conversation, so to the same draft slot.
    await controller.close();
    final PiModeController again = harness.controller(conversationId: keyTwo.substring(3));
    expect(again.composerDraftKey, keyTwo);
  });

  test('engine toggle: DSH selection is never written, and Pi keeps its own place', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String piId = controller.conversationId;
    final String piDraft = controller.composerDraftKey;

    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final CurrentSessionController dsh = container.read(currentSessionProvider.notifier);
    expect(dsh.selectionRevision, 0);

    // While Pi is the engine the page's key is Pi's, and DSH is untouched.
    expect(container.read(chatViewKeyProvider), isNull);
    expect(container.read(piEngineActiveProvider), isFalse);

    // The draft slots the page would use, one per engine.
    final String dshDraft = container.read(currentSessionProvider) ?? 'new';
    expect(dshDraft, isNot(piDraft));

    // Pi's own conversation survives a "toggle" untouched.
    expect(controller.conversationId, piId);
    expect(controller.transcript.items, isNotEmpty);
    expect(dsh.selectionRevision, 0, reason: 'nothing on the Pi path selects a DSH session');
    await controller.close();
  });

  test('a second record key keeps its own rows, and the one selection is the last pick', () async {
    // v30 has one Pi space: one selected conversation for the whole app (see
    // `PiConversationStore.select`). What still separates two record keys is the
    // *rows* — a controller only lists, resumes and forgets the rows filed under
    // its own key — and that is what this pins.
    final PrefsBackend prefs = PrefsBackend();
    final Harness local = Harness(backend: prefs);
    final PiModeController mine = local.controller();
    await mine.open();
    expect(await mine.send('local question'), isTrue);
    await until(() => mine.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await mine.close();

    final Harness other = Harness(backend: prefs);
    final PiModeController theirs = other.controller(master: 'coop/team-7');
    await theirs.storeReady;
    // Rows are filed under the key that wrote them; the *selection* is one value
    // for the whole app (see the store's `select`), so two controllers may well
    // be on the same conversation id — that is not a leak, and it is not
    // isolation either. What separates them is the rows.
    expect(theirs.conversations, isEmpty, reason: 'no local conversation leaks into another key');

    await theirs.open();
    expect(await theirs.send('coop question'), isTrue);
    await until(() => theirs.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await theirs.close();

    // One selection, and it is the conversation used last — the key it was filed
    // under does not give it a selection of its own. The two keys may therefore
    // hold the same *id* (the coop controller adopted the local selection when it
    // started); what keeps them apart is the rows.
    final PiConversationStore store = PiConversationStore(backend: prefs);
    await store.restore();
    expect(store.selectedId(), theirs.conversationId, reason: 'one selection: the last pick');
    expect(store.conversations('coop/team-7').single.title, 'coop question');
    expect(store.conversations(PiMaster.local).single.title, 'local question');

    // The key that owns those rows reopens them ...
    final PiModeController theirsAgain = other.controller(master: 'coop/team-7');
    await theirsAgain.storeReady;
    expect(texts(theirsAgain), <String>['u:coop question', 'a:pong']);

    // ... and the local key still has its own conversation, selection aside.
    final PiModeController mineAgain = local.controller();
    await mineAgain.storeReady;
    expect(mineAgain.conversations.single.title, 'local question');
  });

  // The engine choice is no longer a preference this side owns: after the
  // lifecycle merge the authoritative answer is the native `mode` readback, and
  // an unresolved readback is not Pi. That contract is covered by
  // `engine_policy_watch_test.dart` (unresolved -> dispatch refused, resolved ->
  // policy projected), so the old prefs-based test is gone with its premise.

  test('a closed Pi forgets what it loaded: reopening stages the rows again', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await controller.close();
    // The next Pi is a new process: nothing it loaded is in context any more.
    expect(controller.context, PiContext.historyOnly);
    expect(controller.contextMessages, 0);
    expect(controller.needsContextConsent, isTrue);

    final int bashBefore = harness.server!.received.where((Map<String, dynamic> c) => c['type'] == 'bash').length;
    await controller.open();
    expect(controller.context, PiContext.loaded);
    expect(controller.contextMessages, 2);
    expect(
      harness.server!.received.where((Map<String, dynamic> c) => c['type'] == 'bash').length,
      greaterThan(bashBefore),
      reason: 'the reopen staged the history again',
    );
    await controller.close();
  });

  test('a short write never becomes the session: the rows stay this device\'s copy', () async {
    final Harness harness = Harness(failStageVerify: true);
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await one.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    await two.open();
    expect(two.context, PiContext.historyOnly);
    expect(two.contextFailure, contains('写入会话文件失败'));
    expect(two.needsContextConsent, isTrue);
    // Nothing was published, so Pi has no file to load.
    expect(harness.server!.sessionFiles, isEmpty);
    await two.close();
  });

  test('a failed chunk write is reported, not retried silently', () async {
    final Harness harness = Harness(failStageWrites: true);
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await controller.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    await two.open();
    expect(two.context, PiContext.historyOnly);
    expect(two.contextFailure, isNotNull);
    expect(harness.server!.currentSessionFile, isNull);
    await two.close();
  });

  test('forget is refused while a turn streams', () async {
    // A slow script: the run is still streaming when forget is asked for.
    final Harness harness = Harness(recordDelay: const Duration(milliseconds: 40));
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.streaming);
    final String id = controller.conversationId;
    await controller.forgetConversation(id);
    expect(controller.conversationId, id, reason: 'the answer being written stays');
    expect(controller.banner, contains('正在生成'));
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await until(() => !controller.streaming);
    await controller.forgetConversation(id);
    expect(controller.conversationId, isNot(id), reason: 'allowed once it settled');
    await controller.close();
  });

  test('新对话 does not clear the live conversation when Pi cannot confirm', () async {
    // Pi answers new_session with a failure: the conversation on screen must
    // stand, rows and all.
    final Harness harness = Harness(cancelNewSession: true);
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = controller.conversationId;
    final int rows = controller.transcript.items.length;
    expect(await controller.newConversation(), isFalse);
    expect(controller.conversationId, id);
    expect(controller.transcript.items.length, rows);
    expect(controller.banner, contains('保留'));
    await controller.close();
  });

  test('a conversation id that is not path-safe is never staged', () async {
    // A record written by something else (a hand-edited preferences file) must
    // not be spelled into a shell command, and must not be loaded either.
    final PrefsBackend prefs = PrefsBackend();
    final PiConversationStore store = PiConversationStore(backend: prefs);
    await store.restore();
    await store.save(
      PiConversationRecord(
        key: const PiConversationKey(PiMaster.local, '../../etc/passwd'),
        updatedAt: DateTime.now(),
        items: const <ChatItem>[
          UserMessageItem(id: 'user-1', text: 'smuggled'),
          AssistantTextItem(id: 'assistant-1', text: 'ok', complete: true),
        ],
      ),
    );
    await store.select('../../etc/passwd');

    final Harness harness = Harness(backend: prefs);
    final PiModeController controller = harness.controller();
    await controller.storeReady;
    expect(controller.conversationId, '../../etc/passwd');
    await controller.open();
    expect(controller.context, PiContext.historyOnly);
    expect(controller.contextFailure, contains('id 不合法'));
    expect(harness.server!.sessionFiles, isEmpty, reason: 'nothing was written anywhere');
    expect(controller.needsContextConsent, isTrue);
    await controller.close();
  });

  test('the conversation identity is settled before anything keys off it', () async {
    final Harness harness = Harness();
    final PiModeController first = harness.controller();
    await first.open();
    expect(await first.send('ping'), isTrue);
    await until(() => first.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = first.conversationId;
    await first.close();

    // A fresh process: the id starts as a placeholder and only becomes the kept
    // conversation once the history was read (that is what the draft move waits
    // for, instead of writing into the placeholder slot).
    final PiModeController restarted = harness.controller();
    expect(restarted.conversationId, isNot(id));
    await restarted.conversationSettled;
    expect(restarted.conversationId, id);
    expect(restarted.composerDraftKey, 'pi:$id');
  });

  test('R1: a crash keeps its rows, and the reopen continues from them', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);

    // The process dies: the rows it produced are snapshotted into the kept set
    // before the record is written, so the next open cannot replace them.
    harness.handle!.exitEvents.add(const PiProcessExit(code: 9, expected: false, killedBy: 'signal'));
    await until(() => controller.phase == PiModePhase.failed);
    expect(controller.context, PiContext.historyOnly);
    final String id = controller.conversationId;
    expect(texts(controller), <String>['u:ping', 'a:pong']);

    await controller.open();
    expect(controller.context, PiContext.loaded);
    expect(controller.contextMessages, 2);
    expect(texts(controller), <String>['u:ping', 'a:pong'], reason: 'no duplicates after the snapshot');
    // And a prompt continues from that history, in Pi's own context.
    expect(await controller.send('after crash'), isTrue);
    final List<Map<String, dynamic>> context = harness.server!.contextMessages;
    expect(context.map((Map<String, dynamic> m) => m['role']).toList(), <String>['user', 'assistant', 'user']);
    expect(context.first['content'], 'ping');
    expect(context.last['content'], 'after crash');

    // The stored record still holds the whole conversation, not just a half.
    await controller.close();
    final PiConversationStore store = PiConversationStore(backend: harness.backend);
    await store.restore();
    expect(
      store.record(PiConversationKey(PiMaster.local, id))!.items.length,
      greaterThanOrEqualTo(2),
    );
  });

  test('R2: a transport write failure fails that request at once, not by timeout', () async {
    final FakePiServer server = FakePiServer(streamScript: _script, recordDelay: Duration.zero);
    final PiSession session = await PiSession.connect(server);
    // The very next write (the one this test causes) is rejected by the bridge.
    server.failWrites = 1;
    final Stopwatch watch = Stopwatch()..start();
    Object? thrown;
    try {
      await session.bash('true', excludeFromContext: true);
    } catch (error) {
      thrown = error;
    }
    watch.stop();
    expect(thrown, isA<PiRpcException>());
    expect('$thrown', contains('write failed'));
    expect('$thrown', contains('bash'), reason: 'the error names the command that could not be written');
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)), reason: 'no waiting for the 20 s timeout');
    expect(session.client.pendingCount, 0, reason: 'the pending request is settled, not leaked');
    await session.dispose();
  });

  test('R2: an unreadable Pi home is refused before any prompt can go out', () async {
    // Pi answers $HOME with something that is not a plain absolute path.
    final Harness harness = Harness(home: '/root; rm -rf /');
    final PiModeController one = harness.controller();
    await one.open();
    expect(await one.send('ping'), isTrue);
    await until(() => one.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await one.close();

    final PiModeController two = harness.controller();
    await two.storeReady;
    // Before the connect, the rows are already this device's copy only: a
    // prompt cannot slip out during the restore.
    expect(two.needsContextConsent, isTrue);
    await two.open();
    expect(two.context, PiContext.historyOnly);
    expect(two.contextFailure, contains('家目录'));
    expect(harness.server!.sessionFiles, isEmpty, reason: 'no path was spelled from a bad home');
    expect(await two.send('nope'), isFalse, reason: 'refused, not silently sent without context');
    expect(
      harness.server!.received.where((Map<String, dynamic> c) => c['type'] == 'prompt' && c['message'] == 'nope'),
      isEmpty,
    );
    await two.close();
  });

  test('R3: forgetting the conversation Pi is on asks Pi first, and a refusal keeps everything', () async {
    final Harness harness = Harness(cancelNewSession: true);
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await until(() => !controller.streaming);
    final String id = controller.conversationId;
    final int rows = controller.transcript.items.length;

    expect(await controller.forgetConversation(id), isFalse);
    expect(controller.conversationId, id, reason: 'nothing was deleted, no id advanced');
    expect(controller.transcript.items.length, rows);
    expect(controller.conversations.map((PiConversationRecord r) => r.sessionId), contains(id));
    expect(controller.banner, contains('没有删除'));
    await controller.close();
  });

  test('R3: forgetting an offline conversation needs no Pi and deletes it', () async {
    final Harness harness = Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('ping'), isTrue);
    await until(() => controller.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    final String id = controller.conversationId;
    await controller.close();

    expect(await controller.forgetConversation(id), isTrue);
    expect(controller.conversations, isEmpty);
    expect(controller.conversationId, isNot(id));
  });

  test('R4: a draft alone makes the conversation the one to reopen, with no fallback', () async {
    final PrefsBackend prefs = PrefsBackend();
    final Harness harness = Harness(backend: prefs);

    // An older conversation that has real rows, so a fallback would be visible.
    final PiModeController older = harness.controller(conversationId: 'pi-older');
    await older.open();
    expect(await older.send('older question'), isTrue);
    await until(() => older.transcript.items.whereType<AssistantTextItem>().isNotEmpty);
    await older.close();

    // 新对话 while Pi is not running: a fresh conversation that only ever holds
    // a draft — nothing sent, no rows stored.
    final PiModeController drafting = harness.controller();
    await drafting.storeReady;
    expect(await drafting.newConversation(), isTrue);
    final String draftOnly = drafting.conversationId;
    await drafting.noteDraftActivity();
    expect(drafting.transcript.items, isEmpty);

    // The process dies here. A new one must reopen the draft-only conversation,
    // not the older one that actually has rows.
    final PiModeController restarted = harness.controller();
    await restarted.storeReady;
    expect(restarted.conversationId, draftOnly);
    expect(restarted.transcript.items, isEmpty);
    expect(restarted.composerDraftKey, 'pi:$draftOnly');
  });
}
