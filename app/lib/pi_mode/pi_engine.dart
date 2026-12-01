// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): which engine the chat page is talking to.
//
// The chat page is the app's own chat page — same header, same message list,
// same markdown, same tool cards, same composer. What changes is where the
// conversation comes from: the DSH engine, or Pi in its own local process.
//
// Three rules this file keeps:
//
//  1. Pi is not a DSH session. [piChatKey] never enters
//     `currentSessionProvider`, never reaches `sessionsProvider`, and no DSH
//     call (create/select/load/rename/delete/fork) ever sees it. DSH's
//     selection, drafts and restore preferences are untouched by switching.
//  2. Switching engines never touches the DSH engine. Nothing here imports
//     `state/engine_control.dart` or the runtime bridge: choosing Pi starts
//     Pi's own process, choosing DSH stops Pi. Start/stop/restart of the DSH
//     engine stay the engine page's three capsules.
//  3. One place decides what the chat shows: [chatViewKeyProvider]. The chat
//     screen reads it instead of reading the DSH selection directly.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/sessions_state.dart' show currentSessionProvider;
import 'pi_mode_controller.dart';

/// The conversation key Pi's transcript is rendered under.
///
/// Deliberately not shaped like a DSH session id (DSH ids are opaque tokens
/// from the Host): nothing can ever hand this string to the Host by accident,
/// and a Host can never return it.
const String piChatKey = 'pi:local';

/// True for the synthetic Pi conversation key, false for every DSH session.
bool isPiChatKey(String? key) => key == piChatKey;

/// Which conversation source the chat page is showing.
enum ChatEngine { dsh, pi }

class PiEngineState {
  const PiEngineState({this.engine = ChatEngine.dsh});

  final ChatEngine engine;

  bool get isPi => engine == ChatEngine.pi;

  PiEngineState copyWith({ChatEngine? engine}) => PiEngineState(engine: engine ?? this.engine);
}

/// The engine switch behind the engine page's DSH / Pi selector.
///
/// Which engine was chosen is remembered on this device, independently of the
/// DSH side: the DSH selection keeps its own saved preference
/// (`CurrentSessionController`), and the Pi conversation it comes back to is
/// the one the Pi store recorded ([PiConversationStore.selectedId]) — never a
/// DSH session id, and never a value written by the DSH restore.
class PiEngineController extends Notifier<PiEngineState> {
  /// `{"engine":"pi"}` — the DSH side has its own key and is not written here.
  static const String preferenceKey = 'pi_engine_choice_v1';

  /// A tap after the saved choice was read wins over it.
  bool _touched = false;
  Future<void>? _ready;

  /// Resolves once the saved choice was read. Tests wait on this instead of
  /// sleeping; the app never blocks on it.
  Future<void> get ready => _ready ??= _restore();

  @override
  PiEngineState build() {
    unawaited(ready);
    return const PiEngineState();
  }

  Future<void> _restore() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? raw = prefs.getString(preferenceKey);
      if (raw == null || _touched) return;
      final Object? saved = jsonDecode(raw);
      if (saved is! Map || saved['engine'] != 'pi') return;
      // The kept conversation comes back with the choice: Pi itself keeps
      // nothing (`--no-session`), the app's store does. Reading it is not
      // starting Pi — the process waits for 启动, so a launch costs no model
      // call and no child process.
      await piMode.storeReady;
      if (_touched) return;
      state = const PiEngineState(engine: ChatEngine.pi);
    } catch (_) {
      // No preferences backend (tests) or an unreadable value: DSH, as before.
    }
  }

  /// Shows Pi in the chat page and starts Pi's own process. The DSH engine is
  /// not started, stopped or restarted by this.
  Future<void> selectPi() async {
    final bool wasPi = state.isPi;
    if (!wasPi) state = const PiEngineState(engine: ChatEngine.pi);
    _touched = true;
    unawaited(_persist(ChatEngine.pi));
    // Idempotent: an already open Pi is not restarted.
    await piMode.open();
  }

  /// Shows the DSH conversation again and stops Pi. The DSH engine keeps
  /// running exactly as it was; the previously selected DSH session is still
  /// selected, because it was never touched.
  Future<void> selectDsh() async {
    final bool wasPi = state.isPi;
    if (wasPi) state = const PiEngineState();
    _touched = true;
    unawaited(_persist(ChatEngine.dsh));
    await piMode.close();
  }

  Future<void> _persist(ChatEngine engine) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(preferenceKey, jsonEncode(<String, String>{'engine': engine.name}));
    } catch (_) {}
  }

  /// Starts Pi without changing which conversation is shown (the engine page's
  /// Pi row): a stopped Pi can be brought up before switching to it.
  Future<void> startPi() => piMode.open();

  /// Stops Pi's process and nothing else.
  Future<void> stopPi() => piMode.close();

  /// Restarts Pi in place (after a crash); the DSH engine is not involved.
  Future<void> restartPi() => piMode.restart();
}

final piEngineProvider = NotifierProvider<PiEngineController, PiEngineState>(PiEngineController.new);

/// Every change of the Pi controller as a stream: [PiModeController] is a
/// [ChangeNotifier], and providers need a listenable they can watch.
///
/// The value is a **revision**, not `void`, and that is the whole point:
/// Riverpod only notifies when the new state differs from the previous one
/// (`ProviderElement.defaultUpdateShouldNotify` is `previous != next`, and
/// `AsyncValue.==` compares the carried value), so two `AsyncData<void>(null)`
/// are equal. A `Stream<void>` therefore delivered exactly one rebuild and then
/// froze every watcher at its first value — the engine page kept saying
/// 「正在启动本机 Pi…」 with its three buttons disabled while the controller had
/// long moved to `failed` or `ready`. A counter makes every notification a
/// distinct `AsyncData<int>`, so each phase change reaches every view.
final piModeUpdatesProvider = StreamProvider<int>((ref) async* {
  int revision = 0;
  yield revision;
  await for (final _ in piMode.updates) {
    yield ++revision;
  }
});

/// What the chat page renders, read-only.
///
/// Pi while Pi is the chosen engine, the selected DSH session otherwise. It is
/// a projection, not the selection: writing it back is not possible, so the
/// DSH selection (and its saved restore preference) never learns about Pi.
final chatViewKeyProvider = Provider<String?>((ref) {
  if (ref.watch(piEngineProvider).isPi) return piChatKey;
  return ref.watch(currentSessionProvider);
});

/// True when the chat page is the Pi conversation.
final piEngineActiveProvider = Provider<bool>((ref) => ref.watch(piEngineProvider).isPi);

/// Which kept Pi conversation is on screen, as a change signal.
///
/// The chat page watches this to move the composer draft with the conversation
/// (a new one, a resumed one): each kept conversation has its own slot
/// (`piMode.composerDraftKey`), so nothing typed in one shows up in another —
/// and none of them is a DSH session's slot.
final piConversationIdProvider = Provider<String>((ref) {
  ref.watch(piModeUpdatesProvider);
  return piMode.conversationId;
});

/// Pi's phase, for the chat page's composer and the engine page's row.
final piPhaseProvider = Provider<PiModePhase>((ref) {
  ref.watch(piModeUpdatesProvider);
  return piMode.phase;
});

/// Pi can take a prompt now.
final piReadyProvider = Provider<bool>((ref) {
  ref.watch(piModeUpdatesProvider);
  return piMode.isReady;
});
