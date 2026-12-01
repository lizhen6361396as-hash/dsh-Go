// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): the seam between the controller and whatever actually
// reaches Pi.
//
// On this phone that is NativePiRuntime (native stdio bridge -> BridgePiTransport
// -> PiSession). A desktop build, a replay fixture or a test can supply its own
// handle without touching the controller, the page or the switch.
library;

import '../pi_core/chat/pi_session.dart';
import 'pi_stdio_bridge.dart';

/// One live Pi runtime, as the controller needs it.
abstract class PiRuntimeHandle {
  /// The connected chat session (client + reducer behind it).
  PiSession get session;

  /// How the Pi process ended. One event per start.
  Stream<PiProcessExit> get exits;

  /// Fatal bridge errors (v2: `stdout_overflow` / `event_overflow`).
  Stream<PiBridgeFault> get faults;

  /// True once a record was lost: the current answer may be incomplete.
  bool get degraded;

  /// The last fatal error, if any.
  PiBridgeFault? get fault;

  /// What `status`/`start` reported: executable, pid, session kind.
  PiStdioStatus get status;

  /// Bounded local notes (no stderr text, no app diagnostics).
  List<String> get notes;

  /// Stops the Pi process. Never touches the DSH engine.
  Future<void> shutdown();
}

/// One start, cancellable while it is still starting or handshaking.
///
/// The engine page's 「取消」 is this token and nothing else: cancelling it runs
/// whatever the bridge registered — the real `stop` call plus dropping the
/// event subscription — so the native child is ended, not merely ignored. The
/// start that owns the token then fails with [PiBridgeUnavailable] whose stage
/// is `failed:cancelled`, which is how the controller tells a cancellation
/// apart from a broken Pi.
///
/// Deliberately tiny and transport-agnostic: the controller cancels, the bridge
/// decides what cancelling means for its own channels.
class PiStartCancellation {
  PiStartCancellation();

  bool _cancelled = false;
  String? _reason;
  final List<void Function()> _actions = <void Function()>[];

  bool get cancelled => _cancelled;

  /// Why it was cancelled (`user` today), for the notes.
  String? get reason => _reason;

  /// Registers the action that really ends the start. Runs immediately when the
  /// token was already cancelled, so a bridge that wires itself up late cannot
  /// miss the cancellation.
  void onCancel(void Function() action) {
    if (_cancelled) {
      _run(action);
      return;
    }
    _actions.add(action);
  }

  /// Cancels once; later calls are no-ops.
  void cancel([String reason = 'user']) {
    if (_cancelled) return;
    _cancelled = true;
    _reason = reason;
    final List<void Function()> actions = List<void Function()>.of(_actions);
    _actions.clear();
    for (final void Function() action in actions) {
      _run(action);
    }
  }

  /// A cancellation handler must never throw into the canceller (a platform
  /// channel that is already gone is the normal case).
  void _run(void Function() action) {
    try {
      action();
    } catch (_) {
      // Nothing to do: the start itself reports the failure.
    }
  }
}

/// Builds a connected handle. The only injectable piece of Pi 模式.
///
/// The cancellation argument is optional so a test double — or any host that
/// cannot interrupt a start — stays a plain `() async => handle`.
typedef PiRuntimeConnector = Future<PiRuntimeHandle> Function([PiStartCancellation? cancellation]);
