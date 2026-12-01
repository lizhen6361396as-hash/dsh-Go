// SPDX-License-Identifier: AGPL-3.0
// 插话 (interjecting): a second message while Pi is still answering.
//
// v29 refused it (`PiSendBlock.streaming`, 「Pi 模式不支持排队或插话」). v30 allows
// it, because Pi's own protocol takes a second prompt mid-run and queues it with
// `streamingBehavior: 'steer'`. Three things have to hold together:
//
//   * the send rule does not block a running turn, and the message really goes
//     out (the fake server refuses a prompt during a run *unless* it is a steer,
//     so `true` here means the steer path was used);
//   * the second message reuses the turn the first one opened — one settle then
//     closes exactly one turn token, and the native busy counter cannot leak;
//   * the interlocks that are not about streaming still refuse: a handover, a
//     diverged session, and the "history is not in Pi" consent gate.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_interjection_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A turn spread over several records, so it stays streaming long enough for a
/// second message to be steered into it.
const List<Map<String, dynamic>> _slowTurn = <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'message_start',
    'message': <String, dynamic>{'role': 'assistant', 'content': <Object>[]},
  },
  <String, dynamic>{
    'type': 'message_update',
    'assistantMessageEvent': <String, dynamic>{'type': 'text_delta', 'contentIndex': 0, 'delta': 'po'},
  },
  <String, dynamic>{
    'type': 'message_update',
    'assistantMessageEvent': <String, dynamic>{'type': 'text_delta', 'contentIndex': 0, 'delta': 'ng'},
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

class _MemoryBackend implements PiConversationBackend {
  final Map<String, String> rows = <String, String>{};
  @override
  Future<String?> read(String key) async => rows[key];
  @override
  Future<void> write(String key, String value) async => rows[key] = value;
  @override
  Future<void> remove(String key) async => rows.remove(key);
}

class _Handle implements PiRuntimeHandle {
  _Handle(this.session);

  @override
  final PiSession session;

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
  List<String> get notes => const <String>[];

  @override
  Future<void> shutdown() async {
    await session.dispose();
    await exitEvents.close();
    await faultEvents.close();
  }
}

class _Harness {
  _Harness({this.recordDelay = const Duration(milliseconds: 25)});

  final Duration recordDelay;
  FakePiServer? server;

  PiModeController controller({PiConversationStore? store, String? conversationId}) => PiModeController(
    store: store ?? PiConversationStore(backend: _MemoryBackend()),
    conversationId: conversationId,
    connector: ([PiStartCancellation? _]) async {
      final FakePiServer created = FakePiServer(streamScript: _slowTurn, recordDelay: recordDelay);
      server = created;
      return _Handle(await PiSession.connect(created));
    },
  );
}

Future<void> _until(bool Function() test, {Duration timeout = const Duration(seconds: 3)}) async {
  final DateTime deadline = DateTime.now().add(timeout);
  while (!test()) {
    if (DateTime.now().isAfter(deadline)) fail('condition not reached in $timeout');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

List<String> _rows(PiModeController controller) => <String>[
      for (final ChatItem item in controller.transcript.items)
        if (item is UserMessageItem) item.text,
    ];

/// Every `turn` call the controller made on `dsh/pi`, as `active` flags.
List<bool> _turnCalls() => <bool>[
      for (final MethodCall call in _channelCalls.where((MethodCall c) => c.method == 'turn'))
        ((call.arguments as Map<Object?, Object?>)['active'] == true),
    ];

List<MethodCall> _channelCalls = <MethodCall>[];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('dsh/pi');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    _channelCalls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      _channelCalls.add(call);
      if (call.method == 'turn') return <String, Object?>{'busy': false, 'turn': (call.arguments as Map)['turn']};
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('the send rule no longer blocks a running turn', () {
    // Pi answered and has a model: a running turn is not a reason to refuse.
    expect(
      piSendBlock(
        ready: true,
        models: const <PiModel>[PiModel(provider: 'p', id: 'm')],
        currentModel: const PiModel(provider: 'p', id: 'm'),
      ),
      isNull,
    );
    // The interlocks that remain are unchanged.
    expect(
      piSendBlock(ready: true, models: const <PiModel>[], currentModel: const PiModel(provider: 'p', id: 'm'), handover: true),
      PiSendBlock.handover,
    );
    expect(
      piSendBlock(ready: true, models: const <PiModel>[], currentModel: const PiModel(provider: 'p', id: 'm'), diverged: true),
      PiSendBlock.unverified,
    );
  });

  test('a second message mid-run is admitted, steered, and shares one turn', () async {
    final _Harness harness = _Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(controller.isReady, isTrue);
    expect(controller.sendBlock, isNull, reason: 'a running turn is not a block');

    expect(await controller.send('first'), isTrue);
    await _until(() => controller.streaming);
    expect(controller.streaming, isTrue);

    // While the answer streams: the fake server rejects a plain prompt during a
    // run, so `true` proves the steer path (`streamingBehavior: 'steer'`).
    expect(await controller.send('second'), isTrue);
    await _until(() => _rows(controller).length == 2);
    expect(_rows(controller), <String>['first', 'second'], reason: 'rows keep the order they were sent in');

    await _until(() => !controller.streaming);
    await Future<void>.delayed(const Duration(milliseconds: 60));

    final List<bool> turns = _turnCalls();
    expect(turns.where((bool active) => active).length, 1,
        reason: 'an interjection reuses the open turn instead of opening a second one');
    expect(turns.where((bool active) => !active).length, 1,
        reason: 'one settle closes exactly one turn token — no leak on the native busy counter');
    expect(
      (_channelCalls.firstWhere((MethodCall c) => c.method == 'turn').arguments as Map<Object?, Object?>)['engine'],
      'pi',
      reason: 'the turn names the engine',
    );
    await controller.close();
  });

  test('a new message after the turn settled opens a new turn', () async {
    final _Harness harness = _Harness(recordDelay: Duration.zero);
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(await controller.send('one'), isTrue);
    await _until(() => !controller.streaming);
    await Future<void>.delayed(const Duration(milliseconds: 40));

    expect(await controller.send('two'), isTrue);
    await _until(() => !controller.streaming);
    await Future<void>.delayed(const Duration(milliseconds: 40));

    final List<bool> turns = _turnCalls();
    expect(turns.where((bool active) => active).length, 2, reason: 'two real turns, two opens');
    expect(turns.where((bool active) => !active).length, 2, reason: 'each closed by its own settle');
    await controller.close();
  });

  test('a handover still refuses a send', () async {
    final PiConversationStore store = PiConversationStore(backend: _MemoryBackend());
    await store.restore();
    await store.save(PiConversationRecord(
      key: const PiConversationKey(PiMaster.local, 'pi-kept-1'),
      updatedAt: DateTime.now(),
      items: <ChatItem>[const UserMessageItem(id: 'u-1', text: 'kept row')],
    ));
    final _Harness harness = _Harness();
    final PiModeController controller = harness.controller(store: store);
    await controller.open();
    expect(controller.isReady, isTrue);

    final Future<bool> moving = controller.resumeConversation('pi-kept-1');
    expect(controller.handoverRunning, isTrue);
    expect(await controller.send('during handover'), isFalse);
    expect(controller.banner, contains('切换对话'));
    await moving;
    await controller.close();
  });

  test('a diverged session still refuses a send', () async {
    final _Harness harness = _Harness();
    final PiModeController controller = harness.controller();
    await controller.open();
    expect(controller.isReady, isTrue);
    controller.session!.markDiverged();
    expect(await controller.send('into an unknown conversation'), isFalse);
    expect(controller.banner, contains('没能确认'));
    expect(controller.sendBlock, PiSendBlock.unverified);
    await controller.close();
  });

  test('the "history is not in Pi" gate still refuses a send', () async {
    // A conversation whose id Pi's staging will refuse (`..`): the rows stay this
    // device's copy, so a prompt would reach the model without them and the gate
    // asks first. That gate is not about streaming, and it still holds.
    final PiConversationStore store = PiConversationStore(backend: _MemoryBackend());
    await store.restore();
    await store.save(PiConversationRecord(
      key: const PiConversationKey(PiMaster.local, 'pi..kept'),
      updatedAt: DateTime.now(),
      items: <ChatItem>[const UserMessageItem(id: 'u-1', text: 'kept row')],
    ));
    await store.select('pi..kept');

    final _Harness harness = _Harness();
    final PiModeController controller = harness.controller(store: store);
    await controller.restoreConversations();
    await controller.open();
    expect(controller.isReady, isTrue);
    expect(controller.needsContextConsent, isTrue, reason: 'Pi does not have these rows');
    expect(await controller.send('without the history'), isFalse);
    expect(controller.banner, contains('先确认'));
    await controller.close();
  });
}
