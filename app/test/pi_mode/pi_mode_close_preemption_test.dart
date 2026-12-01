// SPDX-License-Identifier: AGPL-3.0
// Regression: 停止 / leaving Pi 模式 must not wait for a start that is
// handshaking.
//
// The single operation owner serialises every lifecycle call, which is what
// keeps a resume and a new conversation from interleaving. A handshake, though,
// can take a minute (25 s start + 25 s `get_state`) and a native side that never
// answers takes forever — so a close that queued behind that slot made 「停止」
// and leaving Pi 模式 wait for the very start they are meant to cancel. That is
// the "nothing to press" report this file's sibling (pi_engine_buttons_test)
// pins one level up, back again at the lifecycle.
//
// Two shapes of the race are covered, plus the ordinary mode-leave path that
// must not regress:
//   * the start is already handshaking when the close arrives;
//   * the close lands while `open()` is still queued, before `_starting` is set.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_mode_close_preemption_test.dart`
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/bridge_transport.dart';
import 'package:dsh_app/pi_core/pi_rpc/pi_rpc_client.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';

/// A handle that does nothing: these tests are about the lifecycle around it.
class _Handle implements PiRuntimeHandle {
  _Handle();

  int shutdowns = 0;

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
    // One Pi space, no policy gate: only the derived delegation capability is
    // process state here.
    PiPolicyRelay.delegateAvailable = false;
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  test('a close during a handshake tears down instead of queueing behind it', () async {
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

    // Bounded: a close that queued behind the handshake would never return.
    await controller.close().timeout(const Duration(seconds: 5));
    expect(token!.cancelled, isTrue,
        reason: 'the native child is told to stop before the teardown');
    expect(controller.phase, PiModePhase.closed);
    expect(controller.isOpen, isFalse);

    // The late handle is not attached over the closed page: it is shut down.
    final _Handle late = _Handle();
    handshake.complete(late);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(late.shutdowns, 1,
        reason: 'a start that answers after the close keeps no child alive');
    expect(controller.isOpen, isFalse);
  });

  test('a close that lands before the start is claimed starts nothing', () async {
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    int starts = 0;
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) {
        starts++;
        return handshake.future;
      },
    );

    // Both are queued in the same turn: the close is requested before the start
    // that was queued first has claimed `_starting`.
    final Future<void> opened = controller.open();
    final Future<void> closed = controller.close();
    await closed.timeout(const Duration(seconds: 5));
    await opened.timeout(const Duration(seconds: 5));

    expect(starts, 0, reason: 'a page that is leaving does not start a child');
    expect(controller.isOpen, isFalse);
    expect(controller.busy, isFalse);
    if (!handshake.isCompleted) handshake.complete(_Handle());
  });

  test('leaving Pi 模式 with no start in flight still closes at once', () async {
    final _Handle handle = _Handle();
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) async => handle,
    );

    await controller.open();
    expect(controller.isOpen, isTrue);

    await controller.close().timeout(const Duration(seconds: 5));
    expect(controller.isOpen, isFalse);
    expect(handle.shutdowns, 1, reason: 'the child goes away with the overlay');
  });

  test('重启 during a handshake says why instead of queueing behind it', () async {
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) => handshake.future,
    );

    unawaited(controller.open());
    await Future<void>.delayed(Duration.zero);
    expect(controller.busy, isTrue);

    // A restart tap while the start holds the slot must answer now, not after
    // the handshake: bounded here for the same reason as the close above.
    await controller.restart().timeout(const Duration(seconds: 5));
    expect(controller.banner, contains('取消'),
        reason: 'the tap says what is holding the start');

    await controller.close().timeout(const Duration(seconds: 5));
    if (!handshake.isCompleted) handshake.complete(_Handle());
  });
}
