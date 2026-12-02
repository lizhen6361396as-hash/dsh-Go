// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// The local DSH engine's one switch: what the phone has on, and the one request
// that changes it.
//
// Pi mode was removed from this build. What is left of the old two-switch
// surface is the DSH half only, and this file is that half:
//
//   * one readback of the DSH engine (`mode`), one event stream
//     (`dsh/pi/mode`), one switch request (`setEngine` with `engine: 'dsh'`);
//   * no Pi process, no delegation, no "which engine does the page show" — the
//     chat page, the drawer and the engine page all talk to the DSH engine.
//
// The wire names are **not** renamed: the Android side still answers
// `dsh/pi` / `dsh/pi/mode`, and a build where only one side moved must keep
// talking. `EnginePiRemoved` below is the whole of what this build knows about
// the removed half: the wire word, so a stale caller is reported as unavailable
// instead of silently switching something.
//
// Wire contract (shared with the Android side):
//
//   mode   -> {dshOn, dshPhase?, busyTurn?, since?}
//   setEngine {engine: 'dsh', on: bool, confirmBusy?: bool}
//          -> {result: {code, detail?, steps[]}, mode: <the map above>}
//   event channel `dsh/pi/mode` carrying the same map plus
//   {type: 'mode', committed?, detail?}
//
// A payload without `dshOn` as a boolean is **not** a readback and is dropped:
// half an answer must never be read as "the engine is off".
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dsh_engine_text.dart';

/// The channel names, kept exactly as the Android side answers them.
abstract final class DshEngineWire {
  /// `mode`, `setEngine`.
  static const MethodChannel methods = MethodChannel('dsh/pi');

  /// `type: 'mode'` frames: the readback that follows a switch.
  static const EventChannel events = EventChannel('dsh/pi/mode');

  /// The engine this build switches.
  static const String engine = 'dsh';

  /// The engine word the wire still understands and this build no longer has.
  /// Nothing here sends it; it exists so a report or a log can name the removed
  /// half instead of calling it unknown.
  static const String removedEngine = 'pi';
}

/// The `setEngine` result codes, exactly as the phone reports them.
abstract final class DshEngineSetCode {
  static const String started = 'engine_started';
  static const String stopped = 'engine_stopped';
  static const String already = 'engine_already';
  static const String startFailed = 'engine_start_failed';
  static const String stopFailed = 'engine_stop_failed';
  static const String busy = 'engine_busy';
  static const String unavailable = 'engine_unavailable';
}

/// What the phone says about the DSH switch.
///
/// Every optional field is read tolerantly: an older native side that still
/// sends `piOn`, `piPhase` or `delegateAvailable` on the same map is ignored,
/// not rejected — those keys are simply not part of this shape any more.
class DshEngineSwitches {
  const DshEngineSwitches({this.dshOn = false, this.dshPhase, this.busyTurn = false, this.since});

  /// The DSH engine is on.
  final bool dshOn;

  /// Its own phase (`running`, `stopped`, `starting`, …).
  final String? dshPhase;

  /// A turn is in flight in this engine.
  final bool busyTurn;

  /// When the current state was entered (millis since epoch), when reported.
  final int? since;

  /// Everything off: what a build without the channel reports.
  static const DshEngineSwitches off = DshEngineSwitches();

  /// Reads one state map — the `mode` method's answer, a `setEngine` answer's
  /// `mode`, or a `type: mode` event.
  ///
  /// Null when the payload is not a readback this build can trust: not a map,
  /// some other record on the same channel, or a map whose `dshOn` is missing
  /// or not a boolean. Callers drop a null instead of guessing.
  static DshEngineSwitches? fromPayload(Object? payload) {
    if (payload is! Map) return null;
    final Object? type = payload['type'];
    // A method result carries no `type`; the event channel's frames say `mode`.
    if (!(type == null || type == '' || type == 'mode')) return null;
    final Object? dshOn = payload['dshOn'];
    if (dshOn is! bool) return null;
    return DshEngineSwitches(
      dshOn: dshOn,
      dshPhase: payload['dshPhase'] as String?,
      busyTurn: payload['busyTurn'] == true,
      since: (payload['since'] as num?)?.toInt(),
    );
  }
}

/// The outcome of one `setEngine`, as the phone performed it.
class DshEngineSetResult {
  const DshEngineSetResult({
    required this.code,
    required this.switches,
    this.detail,
    this.steps = const <String>[],
  });

  /// One of [DshEngineSetCode]; an unknown code is never treated as success.
  final String code;

  /// The state read back after the attempt. Never a guess.
  final DshEngineSwitches switches;

  final String? detail;
  final List<String> steps;

  /// The switch happened (it was already in that state, or it moved).
  bool get ok =>
      code == DshEngineSetCode.started || code == DshEngineSetCode.stopped || code == DshEngineSetCode.already;

  /// A turn is running: the same request may be retried with `confirmBusy`.
  bool get busy => code == DshEngineSetCode.busy;

  /// This build (or this phone) has no such engine.
  bool get unavailable => code == DshEngineSetCode.unavailable;

  static DshEngineSetResult fromMap(Object? value) {
    if (value is! Map) {
      return const DshEngineSetResult(
        code: DshEngineSetCode.unavailable,
        switches: DshEngineSwitches.off,
        detail: 'no answer',
      );
    }
    final Object? result = value['result'];
    final Map<Object?, Object?> map = result is Map ? result.cast<Object?, Object?>() : const <Object?, Object?>{};
    return DshEngineSetResult(
      code: map['code'] as String? ?? DshEngineSetCode.unavailable,
      switches: DshEngineSwitches.fromPayload(value['mode']) ?? DshEngineSwitches.off,
      detail: map['detail'] as String?,
      steps: (map['steps'] as List<Object?>? ?? const <Object?>[]).map((Object? e) => '$e').toList(growable: false),
    );
  }
}

/// The `dsh/pi` channel's engine half: `mode` reads, `setEngine` switches.
class DshEngineClient {
  const DshEngineClient({MethodChannel methods = DshEngineWire.methods}) : _methods = methods;

  final MethodChannel _methods;

  /// What the phone actually has on, or null when this build cannot read it.
  Future<DshEngineSwitches?> read() async {
    try {
      return DshEngineSwitches.fromPayload(await _methods.invokeMethod<Object?>('mode'));
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Turns the DSH engine on or off. The native side starts/stops it, verifies
  /// it, and answers with the state it ended in; a refusal (a turn in flight) is
  /// reported, never hidden.
  ///
  /// [confirmBusy] answers "a turn is running — do it anyway?" and is only sent
  /// after a first answer said [DshEngineSetCode.busy].
  Future<DshEngineSetResult> setOn(bool on, {bool confirmBusy = false}) async {
    try {
      final Object? value = await _methods.invokeMethod<Object?>('setEngine', <String, Object?>{
        'engine': DshEngineWire.engine,
        'on': on,
        if (confirmBusy) 'confirmBusy': true,
      });
      return DshEngineSetResult.fromMap(value);
    } on MissingPluginException {
      return const DshEngineSetResult(
        code: DshEngineSetCode.unavailable,
        switches: DshEngineSwitches.off,
        detail: 'this build has no engine switch channel',
      );
    } on PlatformException catch (error) {
      return DshEngineSetResult(code: error.code, switches: DshEngineSwitches.off, detail: error.message);
    }
  }
}

/// What this side believes about the DSH switch, and whether it read it yet.
class DshEngineState {
  const DshEngineState({
    this.dshOn = false,
    this.dshPhase,
    this.busyTurn = false,
    this.resolved = false,
    this.inFlight = false,
    this.switchError,
  });

  /// The DSH engine is on.
  final bool dshOn;

  /// The phone's own phase word for it, when it reported one.
  final String? dshPhase;

  /// A turn is in flight.
  final bool busyTurn;

  /// True once a readback succeeded at least once. A state that was never read
  /// may not be dispatched on (see `dshPolicyWireProvider`).
  final bool resolved;

  /// A switch request is in flight, so the switch shows a ring.
  final bool inFlight;

  /// Why the last switch did not happen (busy, failed, unavailable). Cleared by
  /// the next clean readback.
  final String? switchError;

  DshEngineState copyWith({
    bool? dshOn,
    String? dshPhase,
    bool? busyTurn,
    bool? resolved,
    bool? inFlight,
    String? switchError,
    bool clearError = false,
    bool clearPhase = false,
  }) =>
      DshEngineState(
        dshOn: dshOn ?? this.dshOn,
        dshPhase: clearPhase ? null : (dshPhase ?? this.dshPhase),
        busyTurn: busyTurn ?? this.busyTurn,
        resolved: resolved ?? this.resolved,
        inFlight: inFlight ?? this.inFlight,
        switchError: clearError ? null : (switchError ?? this.switchError),
      );
}

/// The switch the engine page, the host sheet and the chat's idle action read.
class DshEngineController extends Notifier<DshEngineState> {
  DshEngineController({DshEngineClient client = const DshEngineClient()}) : _client = client;

  final DshEngineClient _client;

  /// Bumped by every accepted event. A `mode` read that was already in flight
  /// when an event arrived carries an older generation and is discarded: the
  /// event is newer than the request, so the request must not win.
  int _generation = 0;

  @override
  DshEngineState build() => const DshEngineState();

  /// One authoritative readback — **either** shape — applied immediately.
  ///
  /// The `dsh/pi/mode` event says `type: 'mode'`; the `mode` **method's** answer
  /// is a method result and carries no `type` marker at all. Both are the
  /// phone's state, so both are applied. Anything else on the channel is
  /// ignored, fail-closed, and a half answer is dropped instead of being read as
  /// "off".
  ///
  /// `committed == false` is a refusal — the switch stays where it really is,
  /// and [DshEngineState.switchError] says why.
  void applyModeEvent(Object? payload) {
    final DshEngineSwitches? switches = DshEngineSwitches.fromPayload(payload);
    if (switches == null) return;
    _generation++;
    final Map<Object?, Object?> map =
        payload is Map ? payload.cast<Object?, Object?>() : const <Object?, Object?>{};
    // Only an explicit `committed: false` is a refusal (the native side always
    // sends it on one). A clean readback carries no `committed` key at all, so
    // the line clears itself as soon as the phone reports the requested state.
    final bool refused = map['committed'] == false;
    final String? detail = (map['detail'] as String?)?.trim();
    state = state.copyWith(
      dshOn: switches.dshOn,
      dshPhase: switches.dshPhase,
      clearPhase: switches.dshPhase == null,
      busyTurn: switches.busyTurn,
      resolved: true,
      switchError: refused && detail != null && detail.isNotEmpty ? detail : null,
      clearError: !refused,
    );
  }

  /// Re-reads `mode` once. Called on start and after a switch settles.
  Future<void> refresh() async {
    final int generation = _generation;
    final DshEngineSwitches? read = await _client.read();
    // Nothing was read (a build without the channel), or an event landed while
    // the read was in flight: both leave the last good answer alone.
    if (read == null || generation != _generation) return;
    state = state.copyWith(
      dshOn: read.dshOn,
      dshPhase: read.dshPhase,
      clearPhase: read.dshPhase == null,
      busyTurn: read.busyTurn,
      resolved: true,
      clearError: true,
    );
  }

  /// Turns the DSH engine on or off through the native side and follows the
  /// answer.
  ///
  /// What a failure leaves behind is deliberately narrow: a **reason**, never a
  /// bare "it did not work". [DshEngineSetCode.busy] is a question ("a turn is
  /// running — switch anyway?") and records nothing.
  Future<DshEngineSetResult> setOn(bool on, {bool confirmBusy = false}) async {
    state = state.copyWith(inFlight: true, clearError: true);
    final DshEngineSetResult result = await _client.setOn(on, confirmBusy: confirmBusy);
    state = state.copyWith(
      dshOn: result.switches.dshOn,
      dshPhase: result.switches.dshPhase,
      clearPhase: result.switches.dshPhase == null,
      busyTurn: result.switches.busyTurn,
      resolved: true,
      inFlight: false,
    );
    if (result.ok) {
      state = state.copyWith(clearError: true);
    } else {
      final String? reason = _reasonText(result);
      if (reason != null) state = state.copyWith(switchError: reason);
    }
    // The answer is the fast path; `mode` is the truth, and a missed frame must
    // not leave the page describing an engine that is not running.
    unawaited(refresh());
    return result;
  }

  /// Turns the DSH engine on (idempotent on the native side).
  Future<DshEngineSetResult> start({bool confirmBusy = false}) => setOn(true, confirmBusy: confirmBusy);

  /// Turns the DSH engine off.
  Future<DshEngineSetResult> stop({bool confirmBusy = false}) => setOn(false, confirmBusy: confirmBusy);

  /// What to say when a switch did not happen: the phone's own words, or one
  /// specific sentence when the phone has no engine to switch. Never anything
  /// for [DshEngineSetCode.busy] — that is a question, not a failure.
  static String? _reasonText(DshEngineSetResult result) {
    if (result.busy) return null;
    if (result.unavailable) return DshEngineText.engineUnavailable;
    final String? detail = result.detail?.trim();
    return detail == null || detail.isEmpty ? null : detail;
  }

  /// Dismisses the switch error (the line is tappable).
  void clearSwitchError() {
    if (state.switchError == null) return;
    state = state.copyWith(clearError: true);
  }
}

final dshEngineProvider = NotifierProvider<DshEngineController, DshEngineState>(DshEngineController.new);

/// The preference v29–v32 wrote for "which engine the chat page shows".
///
/// The key stays readable and is **mapped**, never deleted: this build has one
/// engine, so every stored selection — `'pi'`, `'dsh'`, or a value from a build
/// that knew something else — means the DSH engine. A device that was left on Pi
/// therefore opens on a working conversation source instead of nothing, and the
/// preference file keeps its shape for a build that might read it again.
abstract final class DshLegacySelection {
  /// Unchanged from v30: the key is part of the stored schema.
  static const String preferenceKey = 'pi_shown_engine_v1';

  /// The only engine a selection can mean now.
  static const String mapped = 'dsh';

  /// What [stored] means in this build. Null (nothing stored) stays "follow the
  /// engine that is on", which is now always DSH.
  static String? selectionOf(String? stored) => stored == null ? null : mapped;

  /// True when a stored value has to be rewritten so the file says what the app
  /// does.
  static bool needsRewrite(String? stored) => stored != null && stored != mapped;

  /// Rewrites a legacy selection to [mapped] once per launch. A failure here is
  /// not a reason to stop the app: the mapping above already answers correctly.
  static Future<void> mapStoredSelection() async {
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      final String? stored = prefs.getString(preferenceKey);
      if (!needsRewrite(stored)) return;
      await prefs.setString(preferenceKey, mapped);
    } catch (_) {
      // No preferences backend: nothing to rewrite, and nothing to lose.
    }
  }
}

/// The one native readback: `mode` once, then `dsh/pi/mode` events, for the whole
/// life of the app. A FutureProvider, so a second build cannot start it twice,
/// and nothing polls.
final dshEngineBootstrapProvider = FutureProvider<void>((Ref ref) async {
  unawaited(DshLegacySelection.mapStoredSelection());
  final DshEngineController controller = ref.read(dshEngineProvider.notifier);
  final StreamSubscription<Object?> subscription = DshEngineWire.events
      .receiveBroadcastStream()
      .where((Object? payload) => payload is Map && payload['type'] == 'mode')
      .listen(controller.applyModeEvent, onError: (Object _) {
        // A broken stream is not a state: the last readback stands.
      });
  ref.onDispose(() => unawaited(subscription.cancel()));
  await controller.refresh();
});
