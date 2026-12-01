// Antigravity (agy) as a selected, persistent mode inside the same app shell.
//
// This is UI-level selection, not an engine: no `EngineMode`, no
// `ChatEngine`, no delegation switch. The host sheet chooses agy, the chat
// page draws agy instead of a DSH session, and choosing DSH/Pi again leaves
// the mode. The ACP session itself is kept (an explicit continued state):
// leaving does not stop the child, and nothing is ever sent by leaving.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'agy_controller.dart';
import 'agy_wire.dart';

class AgyModeController extends Notifier<bool> {
  AgyController? _controller;

  @override
  bool build() {
    ref.onDispose(() {
      // App container going away: stop orderly, then let the controller go.
      unawaited(_controller?.close());
      _controller = null;
    });
    return false;
  }

  /// The one controller the shell and the page share. Created lazily; its
  /// session survives a temporary switch back to DSH/Pi.
  AgyController get controller => _controller ??= AgyController(transport: AgyChannelTransport());

  bool get hasSession => _controller?.sessionId != null;

  /// Selects agy in the shell. Idempotent, and it **starts nothing**.
  ///
  /// Entering is a view change, the same rule Pi follows: the page attaches to whatever the host
  /// already runs (its session, its turn, its history) and otherwise shows the stopped state with
  /// the start control. Starting is the person's action, from the chat card or the engine page.
  Future<void> enter() async {
    if (state) return;
    state = true;
    await controller.open();
  }

  /// Leaves the shell view but keeps the session: an explicit continued state.
  ///
  /// A pending permission never survives the switch — it is cancelled on the wire, not just
  /// hidden, so the agent stops waiting and no approval can be given from a page nobody sees.
  void leave() {
    if (!state) return;
    _controller?.cancelPendingPermission();
    state = false;
  }
}

final agyModeProvider = NotifierProvider<AgyModeController, bool>(AgyModeController.new);
