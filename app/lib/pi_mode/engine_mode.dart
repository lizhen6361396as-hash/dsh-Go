// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// The two engine switches: DSH on/off and Pi on/off, independent of each other.
//
// v29 had one mutually exclusive mode (DSH *or* Pi) plus a persisted delegation
// policy. v30 replaces both with two plain switches the native side owns:
//
//   * DSH on/off and Pi on/off are independent; both may be on at once;
//   * when both are on, the two engines may hand one bounded task to each other
//     (single hop). That capability is **derived and reported by the native
//     side** (`delegateAvailable` + `delegateReason`), never persisted here and
//     never chosen in the UI — the 「独立 / 协作」 pill is gone;
//   * which engine's conversation the *page* shows is pure UI (`ChatEngine`),
//     see `pi_engine.dart`.
//
// Nothing here reads a credential: the two engines keep their own auth, and the
// delegated child of either one starts with its own home and no inherited key.
//
// Wire contract (`dsh/pi`, shared with the Android side — do not rename):
//
//   mode   -> {dshOn, piOn, delegateAvailable, delegateReason?, dshPhase?,
//              piPhase?, busyTurn, since?}
//   setEngine {engine: 'dsh'|'pi', on: bool, confirmBusy?: bool}
//          -> {result: {code, detail?, steps[]}, mode: <the map above>}
//   turn   {active, turn, engine: 'dsh'|'pi'} -> {busy}
//
// and one event channel `dsh/pi/mode` carrying the state map plus
// `{type: 'mode', committed, detail?}`.
library;

import 'dart:async';

import 'package:flutter/services.dart';

/// Which engine a switch, a turn or a delegation names.
///
/// Kept as "which side", not "the selected mode": both sides may be on, so this
/// only ever labels one of them.
enum EngineChoice {
  dsh('dsh'),
  pi('pi');

  const EngineChoice(this.wire);

  final String wire;

  static EngineChoice? parse(Object? value) {
    for (final EngineChoice choice in values) {
      if (choice.wire == value) return choice;
    }
    return null;
  }
}

/// What arrived on the mode channels.
///
/// There are exactly **two** shapes, and they describe the same thing:
///
///  * the **event** (`type: 'mode'`), pushed on `dsh/pi/mode` when a switch
///    settles (and again as the channel's first frame);
///  * the **one-shot answer** of the `mode` method, which is a method result and
///    carries **no `type` marker** at all.
///
/// Both are authoritative, so both have to be accepted: a gate that required the
/// marker dropped the cold-start answer, and the app booted showing two engines
/// off over a phone that had Pi running. One classifier answers for every
/// consumer — the watch's `fromPayload` and the engine controller's
/// `applyModeEvent` — so the two can never disagree again.
enum ModePayloadKind {
  /// The phone's state: no `type`, an empty one, or `type: 'mode'` — and both
  /// switches present as booleans.
  state,

  /// Some other record on the same channel (a `stdio` frame, a `started`/`error`
  /// frame): never a readback, whatever fields it happens to carry.
  foreign,

  /// Readback-shaped, but a switch is missing or is not a boolean. Dropped, not
  /// read as "both off": half an answer must never become a state.
  half,
}

abstract final class ModePayload {
  static ModePayloadKind classify(Object? payload) {
    if (payload is! Map) return ModePayloadKind.foreign;
    final Object? type = payload['type'];
    // A method result has no `type`; the event channel's frames say `mode`.
    final bool isModeType = type == null || type == '' || type == 'mode';
    if (!isModeType) return ModePayloadKind.foreign;
    final Object? dshOn = payload['dshOn'];
    final Object? piOn = payload['piOn'];
    return dshOn is bool && piOn is bool ? ModePayloadKind.state : ModePayloadKind.half;
  }

  /// True when [payload] is the phone's state, in either shape.
  static bool isState(Object? payload) => classify(payload) == ModePayloadKind.state;

  /// The switches [payload] carries, or null when it is not a readback.
  static EngineSwitches? switchesOf(Object? payload) =>
      isState(payload) ? EngineSwitches.fromMap(payload) : null;
}

/// The `setEngine` result codes, exactly as the native side reports them.
abstract final class EngineSetCode {
  static const String started = 'engine_started';
  static const String stopped = 'engine_stopped';
  static const String already = 'engine_already';
  static const String startFailed = 'engine_start_failed';
  static const String stopFailed = 'engine_stop_failed';
  static const String busy = 'engine_busy';
  static const String unavailable = 'engine_unavailable';
}

/// What the native side says about the two switches. Read-only: the UI never
/// writes it, it only reports what the phone answered.
class EngineSwitches {
  const EngineSwitches({
    this.dshOn = false,
    this.piOn = false,
    this.delegateAvailable = false,
    this.delegateReason,
    this.dshPhase,
    this.piPhase,
    this.busyTurn = false,
    this.since,
  });

  /// The DSH engine is on.
  final bool dshOn;

  /// The Pi engine is on.
  final bool piOn;

  /// Both switches are on: that alone is what lets the two engines hand each
  /// other one bounded task. Derived and reported by the native side; there is
  /// no persisted policy behind it any more, and nothing here claims the
  /// delegation tool is mounted.
  final bool delegateAvailable;

  /// Why delegation is unavailable; null when it is available or when the
  /// native side said nothing about it.
  final String? delegateReason;

  /// The DSH engine's own phase (`running`, `stopped`, `starting`, …).
  final String? dshPhase;

  /// Pi's phase as the native side sees it.
  final String? piPhase;

  /// A turn is in flight in either engine.
  final bool busyTurn;

  /// When the current state was entered (millis since epoch), when reported.
  final int? since;

  /// Everything off: what a build without the channel reports.
  static const EngineSwitches off = EngineSwitches();

  bool isOn(EngineChoice engine) => engine == EngineChoice.pi ? piOn : dshOn;

  /// Both switches are on: delegation is the only question left.
  bool get bothOn => dshOn && piOn;

  EngineSwitches copyWith({
    bool? dshOn,
    bool? piOn,
    bool? delegateAvailable,
    String? delegateReason,
    String? dshPhase,
    String? piPhase,
    bool? busyTurn,
    int? since,
    bool clearDelegateReason = false,
  }) =>
      EngineSwitches(
        dshOn: dshOn ?? this.dshOn,
        piOn: piOn ?? this.piOn,
        delegateAvailable: delegateAvailable ?? this.delegateAvailable,
        delegateReason: clearDelegateReason ? null : (delegateReason ?? this.delegateReason),
        dshPhase: dshPhase ?? this.dshPhase,
        piPhase: piPhase ?? this.piPhase,
        busyTurn: busyTurn ?? this.busyTurn,
        since: since ?? this.since,
      );

  /// Reads one state map — the `mode` method's answer, a `setEngine` answer's
  /// `mode`, or a `type: mode` event.
  ///
  /// Missing booleans are false here; the *watch* is the one that treats a
  /// missing switch as an unusable frame (see `engine_policy_watch.dart`), so a
  /// half-understood payload can never become "both off".
  static EngineSwitches fromMap(Object? value) {
    if (value is! Map) return off;
    return EngineSwitches(
      dshOn: value['dshOn'] == true,
      piOn: value['piOn'] == true,
      delegateAvailable: value['delegateAvailable'] == true,
      delegateReason: value['delegateReason'] as String?,
      dshPhase: value['dshPhase'] as String?,
      piPhase: value['piPhase'] as String?,
      busyTurn: value['busyTurn'] == true,
      since: (value['since'] as num?)?.toInt(),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is EngineSwitches &&
      other.dshOn == dshOn &&
      other.piOn == piOn &&
      other.delegateAvailable == delegateAvailable &&
      other.delegateReason == delegateReason &&
      other.dshPhase == dshPhase &&
      other.piPhase == piPhase &&
      other.busyTurn == busyTurn &&
      other.since == since;

  @override
  int get hashCode => Object.hash(
        dshOn,
        piOn,
        delegateAvailable,
        delegateReason,
        dshPhase,
        piPhase,
        busyTurn,
        since,
      );

  @override
  String toString() => 'EngineSwitches(dshOn: $dshOn, piOn: $piOn, delegate: $delegateAvailable)';
}

/// The outcome of one `setEngine`, as the phone performed it.
class EngineSetResult {
  const EngineSetResult({
    required this.code,
    required this.switches,
    this.detail,
    this.steps = const <String>[],
  });

  /// One of [EngineSetCode]; an unknown code is never treated as success.
  final String code;

  /// The state read back after the attempt. Never a guess.
  final EngineSwitches switches;
  final String? detail;
  final List<String> steps;

  /// The switch happened (it was already in that state, or it moved).
  bool get ok => code == EngineSetCode.started || code == EngineSetCode.stopped || code == EngineSetCode.already;

  /// A turn is running: the same request may be retried with `confirmBusy`.
  bool get busy => code == EngineSetCode.busy;

  /// This build (or this phone) has no such engine.
  bool get unavailable => code == EngineSetCode.unavailable;

  static EngineSetResult fromMap(Object? value) {
    if (value is! Map) {
      return const EngineSetResult(
        code: EngineSetCode.unavailable,
        switches: EngineSwitches.off,
        detail: 'no answer',
      );
    }
    final Object? result = value['result'];
    final Map<Object?, Object?> map = result is Map ? result : const <Object?, Object?>{};
    return EngineSetResult(
      code: map['code'] as String? ?? EngineSetCode.unavailable,
      switches: EngineSwitches.fromMap(value['mode']),
      detail: map['detail'] as String?,
      steps: (map['steps'] as List<Object?>? ?? const <Object?>[]).map((Object? e) => '$e').toList(growable: false),
    );
  }
}

/// The `dsh/pi` channel's engine half: `mode` reads, `setEngine` switches, and
/// `turn` opens/closes the normal root turn a delegation belongs to.
class EngineModeClient {
  const EngineModeClient({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('dsh/pi');

  final MethodChannel _channel;

  /// What the phone actually has on. A build without the channel reports both
  /// off, and the watch above keeps that frame unresolved.
  Future<EngineSwitches> read() async {
    try {
      return EngineSwitches.fromMap(await _channel.invokeMethod<Object?>('mode'));
    } on MissingPluginException {
      return EngineSwitches.off;
    } on PlatformException {
      return EngineSwitches.off;
    }
  }

  /// Turns one engine on or off. The native side starts/stops that engine,
  /// verifies it, and answers with the state it ended in; a refusal (a turn in
  /// flight, an engine this build does not have) is reported, never hidden.
  ///
  /// [confirmBusy] answers "a turn is running — do it anyway?" and is only sent
  /// after a first answer said [EngineSetCode.busy].
  Future<EngineSetResult> setEngine(EngineChoice engine, bool on, {bool confirmBusy = false}) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>('setEngine', <String, Object?>{
        'engine': engine.wire,
        'on': on,
        if (confirmBusy) 'confirmBusy': true,
      });
      return EngineSetResult.fromMap(value);
    } on MissingPluginException {
      return const EngineSetResult(
        code: EngineSetCode.unavailable,
        switches: EngineSwitches.off,
        detail: 'this build has no engine switch channel',
      );
    } on PlatformException catch (error) {
      return EngineSetResult(
        code: error.code,
        switches: EngineSwitches.off,
        detail: error.message,
      );
    }
  }

  /// Opens or closes a **normal root turn** for [engine]. A delegation belongs to
  /// one turn, so the chat calls this when a prompt starts and when the turn
  /// settles: closing it also cancels a live delegated child. [turn] is the
  /// caller's own opaque token (stable for one conversation), and an already open
  /// turn is reused rather than reopened — a second message inside a streaming
  /// turn is a steer, not a new turn.
  Future<bool> turn({required bool active, required String turn, required EngineChoice engine}) async {
    try {
      final Object? value = await _channel.invokeMethod<Object?>('turn', <String, Object?>{
        'active': active,
        'turn': turn,
        'engine': engine.wire,
      });
      return value is Map && value['busy'] != null;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
