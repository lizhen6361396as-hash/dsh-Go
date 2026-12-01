// SPDX-License-Identifier: AGPL-3.0
// Regression: the engine page's Pi row must always have a live button, must
// cancel a start that is still handshaking, and must never drop a tap silently.
//
// The bug this pins down (v3, build installed on the phone): the row computed
// 启动 / 停止 / 重启 from one `busy` flag, and `open()` / `restart()` returned
// with a bare `return` when that flag was set. A start spends its whole
// handshake (25 s start + 25 s `get_state` + up to 10 s cleanup) in exactly that
// state, so for that window all three buttons were dead, the failure card's
// 重启 Pi did nothing at all, and nothing could cancel the native child.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_engine_buttons_test.dart`
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/bridge_transport.dart';
import 'package:dsh_app/pi_core/pi_rpc/pi_rpc_client.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_failure_text.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';

/// A handle that does nothing: these tests are about the lifecycle around it.
class _Handle implements PiRuntimeHandle {
  _Handle();

  int shutdowns = 0;

  /// A real (empty) session over an in-memory host: the lifecycle tests only
  /// need `_attach` to succeed, not a Pi that answers.
  @override
  PiSession get session => _session ??=
      PiSession(PiRpcClient(BridgePiTransport(InMemoryStdioHost())));
  PiSession? _session;

  @override
  Stream<PiProcessExit> get exits => const Stream<PiProcessExit>.empty();

  @override
  Stream<PiBridgeFault> get faults => const Stream<PiBridgeFault>.empty();

  @override
  bool get degraded => false;

  @override
  PiBridgeFault? get fault => null;

  @override
  PiStdioStatus get status =>
      const PiStdioStatus(state: PiStdioProtocol.stateRunning);

  @override
  List<String> get notes => const <String>[];

  @override
  Future<void> shutdown() async => shutdowns++;
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // The delegation capability is derived from the native readback; these tests
    // are about the row's own rules, so they start from "not available".
    PiPolicyRelay.delegateAvailable = false;
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    if (piMode.isOpen || piMode.busy) await piMode.close();
  });

  test('while a start is handshaking the row still offers cancel', () async {
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    PiStartCancellation? token;
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) {
        token = cancellation;
        return handshake.future;
      },
    );

    unawaited(controller.open());
    await Future<void>.delayed(Duration.zero);

    expect(controller.phase, PiModePhase.connecting);
    expect(controller.busy, isTrue);
    // The three capsules of the old row, plus the cancel that replaces 启动.
    expect(controller.startAllowed, isFalse,
        reason: '启动 Pi must not start a second generation');
    expect(controller.restartAllowed, isFalse,
        reason: '重启 Pi would stack on the same child');
    expect(controller.stopAllowed, isTrue,
        reason: '停止 Pi cancels a start in flight');
    expect(controller.cancelAllowed, isTrue,
        reason: 'a start must always be escapable');
    expect(token, isNotNull,
        reason: 'the connector is handed a cancellation token');

    await controller.close();
    if (!handshake.isCompleted) handshake.complete(_Handle());
  });

  test('cancel ends the start at once and leaves 启动 usable', () async {
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    PiStartCancellation? token;
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) {
        token = cancellation;
        return handshake.future;
      },
    );

    unawaited(controller.open());
    await Future<void>.delayed(Duration.zero);
    expect(controller.cancelAllowed, isTrue);

    await controller.cancelStart();
    expect(controller.cancelling, isTrue, reason: 'the row says 正在取消启动 Pi…');
    expect(token!.cancelled, isTrue,
        reason: 'the native side is really told to stop');
    expect(controller.cancelAllowed, isFalse,
        reason: 'cancel is asked for once');

    if (!handshake.isCompleted) {
      handshake.completeError(
          PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled));
    }
    await Future<void>.delayed(const Duration(milliseconds: 20));

    // Asked for, not broken: no failure card, and 启动 works again.
    expect(controller.phase, PiModePhase.closed);
    expect(controller.failure, isNull);
    expect(controller.failureDetail, isNull);
    expect(controller.banner, contains('已取消'));
    expect(controller.busy, isFalse);
    expect(controller.startAllowed, isTrue);
  });

  test('a tap that cannot be honoured says why instead of doing nothing',
      () async {
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    int starts = 0;
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) {
        starts++;
        return handshake.future;
      },
    );

    unawaited(controller.open());
    await Future<void>.delayed(Duration.zero);

    final String? before = controller.banner;
    await controller.restart();
    expect(controller.banner, isNot(before),
        reason: 'the failure card\'s 重启 Pi must react');
    expect(controller.banner, contains('取消'));
    expect(starts, 1, reason: 'no second generation is stacked on the first');

    await controller.close();
    if (!handshake.isCompleted) handshake.complete(_Handle());
  });

  test('a failed handshake is retryable and keeps its stage', () async {
    int attempts = 0;
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) async {
        attempts++;
        if (attempts == 1) {
          throw PiBridgeUnavailable(
            'Pi 已启动，但握手没有回应',
            detail:
                'PiRpcException(transport closed before the response arrived, id: get_state-1)',
            stage: PiStage.failedHandshake,
          );
        }
        return _Handle();
      },
    );

    await controller.open();
    expect(controller.phase, PiModePhase.failed);
    expect(controller.failureDetail, contains('failed:handshake'));
    expect(controller.startAllowed, isTrue, reason: '启动 Pi is the retry');
    expect(controller.restartAllowed, isTrue);

    await controller.open();
    expect(attempts, 2, reason: 'the retry reaches the connector');
    expect(controller.phase, PiModePhase.ready);
  });

  test('a start that outlives its page is ended, and publishes nothing', () async {
    // The engine page can be popped (or the app torn down) while a start is still
    // handshaking. That start must not publish into a disposed controller — a
    // `notifyListeners()` there is a hard error, and the child it produced must
    // be ended instead of attached to nobody.
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) => handshake.future,
    );
    int notified = 0;
    controller.addListener(() => notified++);

    unawaited(controller.open());
    await Future<void>.delayed(Duration.zero);
    expect(controller.isDisposed, isFalse);
    controller.dispose();
    expect(controller.isDisposed, isTrue);

    final int before = notified;
    final _Handle late = _Handle();
    handshake.complete(late);
    await Future<void>.delayed(const Duration(milliseconds: 30));

    expect(late.shutdowns, 1, reason: 'the late child is ended, not left running');
    expect(notified, before, reason: 'nothing is published into the dead page');
  });

  test('a handle from a superseded start is shut down, not attached', () async {
    final Completer<PiRuntimeHandle> first = Completer<PiRuntimeHandle>();
    final _Handle late = _Handle();
    int calls = 0;
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) {
        calls++;
        return calls == 1
            ? first.future
            : Future<PiRuntimeHandle>.value(_Handle());
      },
    );

    unawaited(controller.open());
    await Future<void>.delayed(Duration.zero);
    // Closed while the first start is still connecting, then a new one starts.
    unawaited(controller.close());
    await controller.cancelStart();
    first.complete(late);
    await Future<void>.delayed(const Duration(milliseconds: 20));

    expect(late.shutdowns, 1,
        reason: 'the late handle is ended, not left running');
    expect(controller.phase, isNot(PiModePhase.ready));
    expect(controller.busy, isFalse);
  });

  test('the engine row shows the failure detail redacted and bounded',
      () async {
    // The phone's own text, paths and ids included.
    const String detail = 'Pi 已启动，但握手没有回应 · '
        'PiRpcException(transport closed before the response arrived, id: get_state-1) · '
        '阶段 failed:handshake · /data/user/0/io.github.ccch1mneyyy.dsh_app.test/files/runtime/rootfs '
        '· token=AbCdEfGhIjKlMnOpQrStUvWxYz012345';
    final String brief = PiFailureText.brief('Pi 已启动，但握手没有回应', detail: detail);

    expect(brief, contains('failed:handshake'));
    expect(brief, contains('PiRpcException'));
    expect(brief.length, lessThanOrEqualTo(PiFailureText.defaultMaxLength));
    expect(brief, isNot(contains('/data/user/0')));
    expect(brief, isNot(contains('AbCdEfGhIjKlMnOpQrStUvWxYz012345')));
    expect(brief, isNot(contains('id: get_state-1')));
  });

  testWidgets('the row probe shows 取消 while starting and 启动 after a failure',
      (WidgetTester tester) async {
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) => handshake.future,
    );

    await tester
        .pumpWidget(MaterialApp(home: _RowProbe(controller: controller)));
    unawaited(controller.open());
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(find.text('label:cancel'), findsOneWidget);
    expect(find.text('cancel:true'), findsOneWidget);
    expect(find.text('restart:false'), findsOneWidget);

    handshake.completeError(
      PiBridgeUnavailable('Pi 已启动，但握手没有回应',
          detail: 'x', stage: PiStage.failedHandshake),
    );
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(find.text('label:start'), findsOneWidget);
    expect(find.text('start:true'), findsOneWidget);
    expect(find.text('restart:true'), findsOneWidget);
    expect(find.text('busy:false'), findsOneWidget);
  });

  test('Pi 模式 never reaches the DSH engine', () {
    // Rule 1 of this feature, as a check instead of a comment: nothing under
    // lib/pi_mode may import the runtime bridge, engine control, or a DSH
    // session store it could write to.
    //
    // Comments are stripped first: these very files name those paths precisely
    // to say they never touch them. And `currentSessionProvider` is the one
    // allowed read — `chatViewKeyProvider` projects the DSH selection so the
    // DSH chat still renders when Pi is not the chosen engine; it never takes
    // `.notifier` and never writes, which is what the assertions below pin.
    final List<String> offenders = <String>[];
    for (final FileSystemEntity entity in Directory('lib/pi_mode').listSync()) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final String source = entity
          .readAsStringSync()
          .split('\n')
          .where((String line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final String forbidden in <String>[
        'runtime/runtime_bridge',
        'state/engine_control',
        'sessionsProvider',
        'currentSessionProvider.notifier',
        'runtime_state',
      ]) {
        if (source.contains(forbidden))
          offenders.add('${entity.path} -> $forbidden');
      }
    }
    expect(offenders, isEmpty);
  });
}

/// The engine page's Pi row, reduced to what decides its text and its buttons.
///
/// It listens to the injected controller the way the real row listens to the
/// global one, so the enablement rules are exercised without a provider.
class _RowProbe extends StatelessWidget {
  const _RowProbe({required this.controller});

  final PiModeController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (BuildContext context, Widget? _) {
          final bool busy = controller.busy;
          final bool stopping = controller.stopping;
          return Column(
            children: <Widget>[
              Text('busy:$busy'),
              Text('label:${busy || stopping ? 'cancel' : 'start'}'),
              Text('start:${controller.startAllowed}'),
              Text('stop:${controller.stopAllowed}'),
              Text('restart:${controller.restartAllowed}'),
              Text('cancel:${controller.cancelAllowed}'),
            ],
          );
        },
      );
}
