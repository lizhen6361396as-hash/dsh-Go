// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): which engine the chat page is talking to.
//
// The chat page is the app's own chat page — same header, same message list,
// same markdown, same tool cards, same composer. What changes is where the
// conversation comes from: the DSH engine, or Pi in its own local process.
//
// Two questions, kept apart on purpose
// -----------------------------------
// v29 had one mutually exclusive mode, so "which engine runs" and "which engine
// the page shows" were the same fact. v30 has two independent switches
// (`dshOn`, `piOn`, both may be on) plus a purely visual choice:
//
//   * [PiEngineState.dshOn] / [PiEngineState.piOn] come from the native side and
//     say what the phone is actually running. Nothing here invents them.
//   * [PiEngineState.shown] is **pure UI**: whose conversations the page and the
//     drawer list right now. It is remembered in a preference
//     ([PiShownEngine.preferenceKey]) and defaults to "whichever engine is on".
//     It never starts or stops anything.
//
// Three rules this file keeps:
//
//  1. Pi is not a DSH session. [piChatKey] never enters
//     `currentSessionProvider`, never reaches `sessionsProvider`, and no DSH
//     call (create/select/load/rename/delete/fork) ever sees it. DSH's
//     selection, drafts and restore preferences are untouched by switching.
//  2. Switching engines never touches the DSH engine's own controls: the engine
//     page's DSH switch is the one that starts or stops it, and Pi's child is
//     opened and closed through [PiModeController] only.
//  3. One place decides what the chat shows: [chatViewKeyProvider]. The chat
//     screen reads it instead of reading the DSH selection directly.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../state/sessions_state.dart' show currentSessionProvider;
import 'engine_mode.dart';
import 'engine_policy_watch.dart';
import 'pi_mode_availability.dart';
import 'pi_mode_controller.dart';
import 'pi_mode_strings.dart';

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

/// Where "which engine the page shows" is remembered.
///
/// A UI preference, nothing more: it is not a mode, it starts nothing, and a
/// value this build does not understand is simply no preference.
abstract final class PiShownEngine {
  static const String preferenceKey = 'pi_shown_engine_v1';

  static ChatEngine? parse(String? raw) => switch (raw) {
        'pi' => ChatEngine.pi,
        'dsh' => ChatEngine.dsh,
        _ => null,
      };

  static String wire(ChatEngine engine) => engine == ChatEngine.pi ? 'pi' : 'dsh';
}

class PiEngineState {
  const PiEngineState({
    this.shown = ChatEngine.dsh,
    this.dshOn = false,
    this.piOn = false,
    this.delegateAvailable = false,
    this.delegateReason,
    this.dshPhase,
    this.piPhase,
    this.busyTurn = false,
    this.inFlight,
    this.switchError,
    this.shownRemembered = false,
    this.pending,
  });

  /// Which engine's conversations the page shows. Pure UI, remembered.
  final ChatEngine shown;

  /// The DSH engine is on (native).
  final bool dshOn;

  /// The Pi engine is on (native).
  final bool piOn;

  /// Both are on and the delegation tool is mounted and ready (native).
  final bool delegateAvailable;

  /// Why delegation is unavailable; null when it is available.
  final String? delegateReason;

  final String? dshPhase;
  final String? piPhase;
  final bool busyTurn;

  /// The switch a request is in flight for, so the page can show it working.
  final EngineChoice? inFlight;

  /// Why the last switch did not happen (busy, failed, unavailable). Cleared on
  /// the next successful one.
  final String? switchError;

  /// True once the person (or an earlier run) chose [shown] explicitly; until
  /// then the page follows whichever engine is on.
  final bool shownRemembered;

  /// The switch a readback has not confirmed yet, if any.
  ///
  /// Kept so the error can clear itself the moment the phone reports the state
  /// that was asked for, instead of waiting for the person to dismiss a stale
  /// line. Not rendered: [switchError] is.
  final ({EngineChoice engine, bool on})? pending;

  bool get isPi => shown == ChatEngine.pi;

  /// Both switches are on, so the engines may call each other.
  bool get bothOn => dshOn && piOn;

  PiEngineState copyWith({
    ChatEngine? shown,
    bool? dshOn,
    bool? piOn,
    bool? delegateAvailable,
    String? delegateReason,
    String? dshPhase,
    String? piPhase,
    bool? busyTurn,
    EngineChoice? inFlight,
    bool clearInFlight = false,
    String? switchError,
    bool clearError = false,
    bool? shownRemembered,
    ({EngineChoice engine, bool on})? pending,
    bool clearPending = false,
  }) =>
      PiEngineState(
        shown: shown ?? this.shown,
        dshOn: dshOn ?? this.dshOn,
        piOn: piOn ?? this.piOn,
        delegateAvailable: delegateAvailable ?? this.delegateAvailable,
        delegateReason: delegateReason ?? this.delegateReason,
        dshPhase: dshPhase ?? this.dshPhase,
        piPhase: piPhase ?? this.piPhase,
        busyTurn: busyTurn ?? this.busyTurn,
        inFlight: clearInFlight ? null : (inFlight ?? this.inFlight),
        pending: clearPending ? null : (pending ?? this.pending),
        switchError: clearError ? null : (switchError ?? this.switchError),
        shownRemembered: shownRemembered ?? this.shownRemembered,
      );
}

/// The two engine switches and the page's own choice behind the engine page.
class PiEngineController extends Notifier<PiEngineState> {
  PiEngineController({EngineModeClient modes = const EngineModeClient()}) : _modes = modes;

  final EngineModeClient _modes;

  @override
  PiEngineState build() {
    // The remembered choice is read once, without blocking the first frame: the
    // default ("whichever engine is on") is a good answer until it arrives.
    unawaited(_restoreShown());
    return const PiEngineState();
  }

  Future<void> _restoreShown() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final ChatEngine? stored = PiShownEngine.parse(prefs.getString(PiShownEngine.preferenceKey));
      if (stored == null) return;
      state = state.copyWith(
        shown: ref.read(piModeAvailableProvider) ? stored : ChatEngine.dsh,
        shownRemembered: true,
      );
    } catch (_) {
      // No preferences backend: the default stands, and the choice is not lost
      // for this run.
    }
  }

  Future<void> _rememberShown(ChatEngine engine) async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      await prefs.setString(PiShownEngine.preferenceKey, PiShownEngine.wire(engine));
    } catch (_) {
      // A preference that cannot be written is not a reason to refuse the tap.
    }
  }

  /// One authoritative readback — **either** shape — applied immediately.
  ///
  /// The `dsh/pi/mode` event says `type: 'mode'`; the `mode` **method's** answer
  /// is a method result and carries no `type` marker at all. Both are the
  /// phone's state, so both are applied: gating on the marker dropped the
  /// cold-start answer, and the app booted showing both switches off over a
  /// phone that had Pi running (see [ModePayload]).
  ///
  /// Anything else on the channel is ignored, fail-closed: a `stdio` frame never
  /// moves the engine surface, and a half answer (a switch missing or not a
  /// boolean) is dropped instead of being read as "both off".
  ///
  /// `committed == false` is a refusal — the switches stay where they really
  /// are, and [PiEngineState.switchError] says why.
  void applyModeEvent(Map<Object?, Object?> event) {
    final EngineSwitches? switches = ModePayload.switchesOf(event);
    if (switches == null) return;
    _applySwitches(switches);
    if (event['committed'] == false) {
      // Only an explicit `committed: false` is a refusal (the native side always
      // sends it on one). It explains itself only when it has something to say:
      // no bare 「没能切换这个引擎」 when the phone reported no reason.
      final String? detail = (event['detail'] as String?)?.trim();
      if (detail != null && detail.isNotEmpty) state = state.copyWith(switchError: detail);
    } else {
      // A **clean** readback carries no `committed` key at all — the `mode`
      // method's answer is a plain state map. Treating "not true" as "refused"
      // is what made the line stick: the phone was fine, and the notice stayed.
      state = state.copyWith(clearError: true, clearPending: true);
    }
  }

  void _applySwitches(EngineSwitches switches) {
    final bool piAvailable = ref.read(piModeAvailableProvider);
    // One write per readback: a switch that is applied must not fire two
    // rebuilds (and must not look like two transitions to a listener).
    // With no explicit choice yet, the page follows whichever engine is on, Pi
    // winning a tie so a phone that had Pi running does not open on an empty DSH
    // page.
    final ChatEngine shown = !piAvailable
        ? ChatEngine.dsh
        : (state.shownRemembered ? state.shown : (switches.piOn ? ChatEngine.pi : ChatEngine.dsh));
    // The phone reached the state that was asked for: the error it left behind
    // is stale, and clears itself. (A refusal keeps its reason — it never
    // matches the request.)
    final ({EngineChoice engine, bool on})? asked = state.pending;
    final bool satisfied = asked != null && switches.isOn(asked.engine) == asked.on;
    state = state.copyWith(
      dshOn: switches.dshOn,
      piOn: piAvailable && switches.piOn,
      delegateAvailable: piAvailable && switches.delegateAvailable,
      delegateReason: piAvailable ? switches.delegateReason : null,
      dshPhase: switches.dshPhase,
      piPhase: piAvailable ? switches.piPhase : null,
      busyTurn: switches.busyTurn,
      shown: shown,
      clearError: satisfied,
      clearPending: satisfied,
    );
  }

  /// Turns one engine on or off through the native side and follows the answer.
  ///
  /// What a failure leaves behind is deliberately narrow: a **reason**, never a
  /// bare "it did not work". [EngineSetCode.busy] is a question ("a turn is
  /// running — switch anyway?") and records nothing, so declining it leaves no
  /// red line behind; any other refusal is shown only when the phone said why,
  /// and clears itself as soon as a readback reports the state that was asked
  /// for ([PiEngineState.pending]).
  Future<EngineSetResult> setEngine(EngineChoice engine, bool on, {bool confirmBusy = false}) async {
    if (engine == EngineChoice.pi && !ref.read(piModeAvailableProvider)) {
      return EngineSetResult(
        code: EngineSetCode.unavailable,
        switches: EngineSwitches(dshOn: state.dshOn, piOn: false),
      );
    }
    state = state.copyWith(inFlight: engine, clearError: true, pending: (engine: engine, on: on));
    final EngineSetResult result = await _modes.setEngine(engine, on, confirmBusy: confirmBusy);
    _applySwitches(result.switches);
    state = state.copyWith(clearInFlight: true);
    if (!result.ok) {
      final String? reason = _reasonText(result);
      // Only a real reason is recorded — and `clearError` would win over it in
      // `copyWith`, so the two cases are kept apart.
      state = reason == null ? state.copyWith(clearError: true) : state.copyWith(switchError: reason);
      if (result.busy) {
        // The question the dialog asks: nothing is wrong, and nothing was
        // asked for yet — drop the request so a later readback cannot "confirm"
        // a switch the person declined.
        state = state.copyWith(clearPending: true);
      }
      return result;
    }
    state = state.copyWith(clearError: true, clearPending: true);
    if (on) {
      // Turning an engine on is also "show me that engine": the page and the
      // drawer follow, and the choice is remembered like a tap on the row.
      await show(engine == EngineChoice.pi ? ChatEngine.pi : ChatEngine.dsh);
    }
    if (engine == EngineChoice.pi) {
      // Pi's child is this side's (the stdio bridge owns it, and its events come
      // back over `dsh/pi/events`): the switch says it may run, this starts it.
      if (on) {
        unawaited(piMode.open());
      } else {
        unawaited(piMode.close());
      }
    }
    // The event is the fast path; the `mode` method is the truth, and a missed
    // frame must not leave the page describing an engine that is not running.
    unawaited(ref.read(enginePolicyWatchProvider.notifier).refresh());
    return result;
  }

  /// Turns Pi on (idempotent on the native side).
  Future<EngineSetResult> startPi({bool confirmBusy = false}) =>
      setEngine(EngineChoice.pi, true, confirmBusy: confirmBusy);

  /// Turns Pi off. Its process goes with it; the DSH engine is not involved.
  Future<EngineSetResult> stopPi({bool confirmBusy = false}) =>
      setEngine(EngineChoice.pi, false, confirmBusy: confirmBusy);

  /// Turns the DSH engine on (the engine page's own start).
  Future<EngineSetResult> startDsh({bool confirmBusy = false}) =>
      setEngine(EngineChoice.dsh, true, confirmBusy: confirmBusy);

  /// Turns the DSH engine off. Pi's process is not involved.
  Future<EngineSetResult> stopDsh({bool confirmBusy = false}) =>
      setEngine(EngineChoice.dsh, false, confirmBusy: confirmBusy);

  /// Restarts Pi's process in place (after a crash). The switch is not flipped:
  /// the engine was on and stays on, only its child is replaced.
  Future<void> restartPi() async {
    if (ref.read(piModeAvailableProvider)) await piMode.restart();
  }

  /// Shows [engine] in the page and the drawer. Pure UI: nothing is started or
  /// stopped, and the DSH selection is never written.
  Future<void> show(ChatEngine engine) async {
    if (engine == ChatEngine.pi && !ref.read(piModeAvailableProvider)) return;
    final bool changed = state.shown != engine || !state.shownRemembered;
    state = state.copyWith(shown: engine, shownRemembered: true);
    if (changed) await _rememberShown(engine);
  }

  /// What to say when a switch did not happen: the phone's own words, or one
  /// specific sentence when the phone has no engine to switch. Never a bare
  /// 「没能切换这个引擎」, and never anything for [EngineSetCode.busy] — that is a
  /// question, not a failure.
  static String? _reasonText(EngineSetResult result) {
    if (result.busy) return null;
    if (result.unavailable) return PiText.engineUnavailable;
    final String? detail = result.detail?.trim();
    return detail == null || detail.isEmpty ? null : detail;
  }

  /// Dismisses the switch error (the line is tappable).
  void clearSwitchError() {
    if (state.switchError == null) return;
    state = state.copyWith(clearError: true);
  }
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
/// Pi while the page shows Pi ([PiEngineState.shown]), the selected DSH session
/// otherwise. It is a projection, not a selection: writing it back is not
/// possible, so the DSH selection (and its saved restore preference) never
/// learns about Pi.
final chatViewKeyProvider = Provider<String?>((ref) {
  if (ref.watch(piEngineProvider).isPi) return piChatKey;
  return ref.watch(currentSessionProvider);
});

/// True when the chat page and the drawer list Pi's conversations.
final piEngineActiveProvider = Provider<bool>((ref) => ref.watch(piEngineProvider).isPi);

/// The Pi conversation the page is on, so a new or resumed one switches the
/// composer's draft slot (the slot is `pi:<conversationId>`).
///
/// Restored here after the lifecycle merge replaced this file: `chat_screen`
/// listens to it, and without it the draft would stay on the previous slot.
final piConversationIdProvider = Provider<String>((Ref ref) {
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
