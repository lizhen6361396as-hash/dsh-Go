// SPDX-License-Identifier: AGPL-3.0
// The Pi banner's X closes the Pi banner.
//
// The banner above the transcript is `piMode.banner` (surfaced as
// `PiChatSnapshot.notice`). `chat_screen.dart` wired its `onDismiss` to
// `chatProvider(sessionId!).notifier.dismissNotice()` — a **DSH session's**
// notice — so tapping the X either cleared the wrong thing or threw on a null id,
// and the line stayed. This file pins the three halves of the fix:
//
//   * `PiModeController.dismissBanner()` clears that line and nothing else;
//   * the chat screen's Pi branch calls it (and no longer reaches for a DSH
//     session with a `!`), while the DSH branch keeps `dismissNotice()`;
//   * the gates that are not the notice stay exactly as they were — a diverged
//     session still refuses a send after the line is gone.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_banner_dismiss_test.dart`
library;

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/pi_core/chat/pi_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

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

PiModeController _controller() => PiModeController(
  store: PiConversationStore(backend: _MemoryBackend()),
  connector: ([PiStartCancellation? _]) async {
    final FakePiServer server = FakePiServer(streamScript: const <Map<String, dynamic>>[]);
    return _Handle(await PiSession.connect(server));
  },
);

/// Everything a person can see of Pi, so "only the banner moved" can be asserted.
Map<String, Object?> _visible(PiModeController c) => <String, Object?>{
  'phase': c.phase.name,
  'busy': c.busy,
  'streaming': c.streaming,
  'ready': c.isReady,
  'diverged': c.nativeDiverged,
  'consent': c.needsContextConsent,
  'sendBlock': c.sendBlock,
  'banner': c.banner,
  'failure': c.failure,
  'items': c.transcript.items.length,
  'conversationId': c.conversationId,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('dsh/pi');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      if (call.method == 'turn') return <String, Object?>{'busy': false, 'turn': (call.arguments as Map)['turn']};
      return null;
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('dismissing the banner clears it and touches nothing else', () async {
    final PiModeController controller = _controller();
    await controller.open();
    controller.session!.markDiverged();
    expect(await controller.send('into an unknown conversation'), isFalse);
    expect(controller.banner, isNotNull, reason: 'the refusal left a line');

    final Map<String, Object?> before = _visible(controller);
    controller.dismissBanner();
    final Map<String, Object?> after = _visible(controller);

    expect(after['banner'], isNull);
    // Every other field is untouched — the notice is not a gate.
    expect(<String, Object?>{...after}..remove('banner'), <String, Object?>{...before}..remove('banner'));

    await controller.close();
  });

  test('a dismissed banner does not open a gate: a diverged session still refuses', () async {
    final PiModeController controller = _controller();
    await controller.open();
    controller.session!.markDiverged();
    await controller.send('first');
    expect(controller.sendBlock, PiSendBlock.unverified);

    controller.dismissBanner();
    expect(controller.banner, isNull);
    expect(controller.nativeDiverged, isTrue, reason: 'the session is still unconfirmed');
    expect(controller.sendBlock, PiSendBlock.unverified, reason: 'and a send is still refused');
    expect(await controller.send('after dismissing the line'), isFalse);

    await controller.close();
  });

  test('the chat screen routes the Pi banner to Pi and keeps DSH on its own', () {
    final String source = File('lib/ui/chat/chat_screen.dart').readAsStringSync();
    // The Pi branch of the notice slot.
    expect(source, contains('piMode.dismissBanner'), reason: 'the X on a Pi banner closes the Pi banner');
    expect(source, isNot(contains('chatProvider(sessionId!)')), reason: 'no `!` on a session id that Pi mode does not have');
    // The DSH half is unchanged.
    expect(source, contains('notifier).dismissNotice()'));
    // And the two live in the same slot, chosen by the mode.
    expect(RegExp(r'piActive\s*\?\s*piMode\.dismissBanner').hasMatch(source), isTrue);
  });

  test('a Pi notice never renders while Pi is off screen, and the DSH notice is a separate value', () {
    // `chat_screen` picks the slot by mode: `piActive ? piChat?.notice : chat?.notice`.
    // The two notices are different values on different objects; the X must
    // therefore be wired per mode, which is what the previous test asserts.
    final String source = File('lib/ui/chat/chat_screen.dart').readAsStringSync();
    expect(source, contains('piChat?.notice'));
    expect(source, contains('chat?.notice'));
  });
}
