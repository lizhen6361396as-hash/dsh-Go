// SPDX-License-Identifier: AGPL-3.0
// Lifecycle tests for Pi 模式, over the Pi prototype's in-process fake server.
//
// What they pin down:
//   * open -> ready, with the model label Pi reported
//   * a prompt lands in the transcript (user item + streamed reply)
//   * close stops Pi exactly once and keeps a read-only transcript
//   * a fatal overflow exit surfaces as a restartable failure, not a hang
//   * a missing native bridge shows a reason while the overlay stays open
//
// Run inside the app tree: `flutter test test/pi_mode/pi_mode_controller_test.dart`
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';

const List<Map<String, dynamic>> _script = <Map<String, dynamic>>[
  <String, dynamic>{
    'type': 'message_start',
    'message': <String, dynamic>{'role': 'assistant', 'content': <Object>[]},
  },
  <String, dynamic>{
    'type': 'message_update',
    'assistantMessageEvent': <String, dynamic>{
      'type': 'text_delta',
      'contentIndex': 0,
      'delta': 'pong',
    },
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

class _FakeHandle implements PiRuntimeHandle {
  _FakeHandle(this.session);

  @override
  final PiSession session;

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

Future<_FakeHandle> _connectFake() async {
  final FakePiServer server = FakePiServer(streamScript: _script, recordDelay: Duration.zero);
  return _FakeHandle(await PiSession.connect(server));
}

void main() {
  test('open reaches ready and reports the model Pi named', () async {
    final _FakeHandle handle = await _connectFake();
    final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
    await controller.open();
    expect(controller.phase, PiModePhase.ready);
    expect(controller.isReady, isTrue);
    expect(controller.modelLabel, 'fake/pi-demo');
    expect(controller.busy, isFalse);
    await controller.close();
  });

  test('a prompt becomes a user item plus the streamed reply', () async {
    final _FakeHandle handle = await _connectFake();
    final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
    await controller.open();

    await controller.send('ping');
    await pumpEventQueue();

    expect(controller.transcript.items.whereType<UserMessageItem>().single.text, 'ping');
    final String reply = controller.transcript.items
        .whereType<AssistantTextItem>()
        .map((AssistantTextItem item) => item.text)
        .join();
    expect(reply, 'pong');
    await controller.close();
  });

  test('close stops Pi once and keeps a read-only transcript', () async {
    final _FakeHandle handle = await _connectFake();
    final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
    await controller.open();
    await controller.send('ping');
    await pumpEventQueue();

    await controller.close();
    expect(handle.shutdowns, 1);
    expect(controller.phase, PiModePhase.closed);
    expect(controller.isOpen, isFalse);
    expect(controller.hasHistory, isTrue);
    expect(controller.transcript.items.whereType<AssistantTextItem>(), isNotEmpty);
  });

  test('a fatal overflow exit is a restartable failure, not a hang', () async {
    final _FakeHandle handle = await _connectFake();
    final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
    await controller.open();

    handle.faultEvents.add(const PiBridgeFault(code: 'stdout_overflow'));
    handle.exitEvents.add(const PiProcessExit(code: 0, expected: false, killedBy: 'overflow'));
    await pumpEventQueue();

    expect(controller.phase, PiModePhase.failed);
    expect(controller.canRestart, isTrue);
    expect(controller.degraded, isTrue);
    expect(controller.lastExit?.overflowed, isTrue);
    expect(controller.failure, isNotNull);
    await controller.close();
  });

  test('a Pi that died stops naming the model it last used', () async {
    final _FakeHandle handle = await _connectFake();
    final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
    await controller.open();
    expect(controller.currentModel, isNotNull);
    expect(controller.modelAvailability, isNot(PiModelAvailability.offline));

    handle.exitEvents.add(const PiProcessExit(code: 1, expected: false));
    await pumpEventQueue();

    expect(controller.phase, PiModePhase.failed);
    // The pill puts a model ahead of its own state, so a remembered one would
    // read as "selected and usable" over an offline kernel: it must be gone.
    expect(controller.currentModel, isNull);
    expect(controller.modelAvailability, PiModelAvailability.offline);
    await controller.close();
  });

  test('a missing native bridge shows a reason and stays open', () async {
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? _]) async => throw PiBridgeUnavailable(
        '这个安装包没有 Pi 桥接',
        detail: 'MissingPluginException',
        stage: PiStage.failedNoBridge,
      ),
    );
    await controller.open();
    expect(controller.phase, PiModePhase.failed);
    expect(controller.isOpen, isTrue);
    expect(controller.failure, contains('Pi 桥接'));
    // The detail names the native half *and* the stage that failed, so a report
    // from a phone says where the handshake stopped.
    expect(controller.failureDetail, contains('MissingPluginException'));
    expect(controller.failureDetail, contains('failed:no_bridge'));
    await controller.close();
    expect(controller.phase, PiModePhase.closed);
  });
}
