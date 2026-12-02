// SPDX-License-Identifier: AGPL-3.0
// One authoritative readback of the two engine switches.
//
// The native side owns them: it starts and stops each engine and it is the only
// thing that can say whether both are on. Everything on this side — Pi's
// conversations, DSH session ownership, the chat surface, the engine page — has
// to follow **that** answer and nothing else:
//
//   * the initial value comes from the `mode` method (one call, on start);
//   * later values come from the `type: mode` event the native side pushes when a
//     switch settles, including a refused one (`committed: false`) — the payload
//     still describes what the phone has on;
//   * until the first successful readback the state is **unresolved**, and an
//     unresolved state dispatches nothing (fail closed). It is never guessed
//     from "Pi was chosen last time" or from the presence of a running process.
//
// Delegation is no longer a policy. `delegateAvailable` (with `delegateReason`
// when it is false) is derived by the native side from the two switches and the
// delegation tool's readiness; this side only reports it. There is nothing to
// persist and nothing to choose.
//
// Channel: `dsh/pi/mode` for the events — a channel of its own, *not* the stdio
// stream on `dsh/pi/events` that belongs to the Pi host, so the readback keeps
// running while Pi is up (two listeners on one EventChannel would replace each
// other's sink).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'engine_mode.dart';
import 'engine_policy_native.dart';
import 'pi_engine.dart';
import 'pi_mode_availability.dart';
import 'pi_mode_controller.dart';

/// What the native side says about the two switches, and whether it said
/// anything yet.
class EnginePolicyState {
  const EnginePolicyState({
    this.dshOn = false,
    this.piOn = false,
    this.delegateAvailable = false,
    this.delegateReason,
    this.dshPhase,
    this.piPhase,
    this.busyTurn = false,
    this.since,
    this.committed = true,
    this.resolved = false,
    this.error,
    this.raw,
  });

  /// The DSH engine is on.
  final bool dshOn;

  /// The Pi engine is on.
  final bool piOn;

  /// Both engines are on, which is what lets them call each other. Derived by
  /// the native side from the two switches — never a mounted-tool claim.
  final bool delegateAvailable;

  /// Why delegation is unavailable; null when it is available or nothing was
  /// said about it.
  final String? delegateReason;

  final String? dshPhase;
  final String? piPhase;
  final bool busyTurn;
  final int? since;

  /// False for a refused switch: the fields still describe the phone, so the UI
  /// never has to guess.
  final bool committed;

  /// True once a readback succeeded at least once.
  final bool resolved;

  final String? error;

  /// The last payload as the native side sent it, so a consumer that wants the
  /// full readback (the engine controller) can apply it verbatim.
  final Map<Object?, Object?>? raw;

  /// Nothing may be dispatched on an unresolved readback.
  bool get dispatchAllowed => resolved;

  /// Both switches are on: the only state in which the engines may call each
  /// other. [delegateAvailable] is the native side's answer to exactly that
  /// question, so the two normally agree.
  bool get bothOn => dshOn && piOn;

  /// The switches as the plain value the rest of the app reads.
  EngineSwitches get switches => EngineSwitches(
        dshOn: dshOn,
        piOn: piOn,
        delegateAvailable: delegateAvailable,
        delegateReason: delegateReason,
        dshPhase: dshPhase,
        piPhase: piPhase,
        busyTurn: busyTurn,
        since: since,
      );

  EnginePolicyState copyWith({
    bool? dshOn,
    bool? piOn,
    bool? delegateAvailable,
    String? delegateReason,
    String? dshPhase,
    String? piPhase,
    bool? busyTurn,
    int? since,
    bool? committed,
    bool? resolved,
    String? error,
    bool clearError = false,
  }) =>
      EnginePolicyState(
        dshOn: dshOn ?? this.dshOn,
        piOn: piOn ?? this.piOn,
        delegateAvailable: delegateAvailable ?? this.delegateAvailable,
        delegateReason: delegateReason ?? this.delegateReason,
        dshPhase: dshPhase ?? this.dshPhase,
        piPhase: piPhase ?? this.piPhase,
        busyTurn: busyTurn ?? this.busyTurn,
        since: since ?? this.since,
        committed: committed ?? this.committed,
        resolved: resolved ?? this.resolved,
        error: clearError ? null : (error ?? this.error),
        raw: raw,
      );

  static const EnginePolicyState unresolved = EnginePolicyState();

  /// Reads one payload — the `mode` method's answer, a `setEngine` answer's
  /// `mode`, or a `type: mode` event.
  ///
  /// The shape question is [ModePayload]'s, the same classifier the engine
  /// controller uses: both readback shapes are accepted (the method's answer
  /// carries **no** `type` marker), a foreign frame is not a readback, and a
  /// payload that does not carry **both** switches as booleans is unusable.
  /// A half-understood payload must never read as "both engines off", which
  /// would stop the app from dispatching anything for a reason nobody could see.
  static EnginePolicyState fromPayload(Object? payload, {bool committed = true}) {
    final ModePayloadKind kind = ModePayload.classify(payload);
    final Map<Object?, Object?> map = payload is Map ? payload : const <Object?, Object?>{};
    final Object? committedRaw = map['committed'];
    if (kind != ModePayloadKind.state) {
      return EnginePolicyState(
        error: switch (kind) {
          ModePayloadKind.foreign => 'mode payload is not a readback',
          _ => 'mode payload without both switches',
        },
        committed: committedRaw is bool ? committedRaw : committed,
      );
    }
    return EnginePolicyState(
      dshOn: map['dshOn'] as bool,
      piOn: map['piOn'] as bool,
      delegateAvailable: map['delegateAvailable'] == true,
      delegateReason: map['delegateReason'] as String?,
      dshPhase: map['dshPhase'] as String?,
      piPhase: map['piPhase'] as String?,
      busyTurn: map['busyTurn'] == true,
      since: (map['since'] as num?)?.toInt(),
      committed: committedRaw is bool ? committedRaw : committed,
      resolved: true,
      raw: Map<Object?, Object?>.from(map),
    );
  }

  Map<String, Object?> report() => <String, Object?>{
        'dshOn': dshOn,
        'piOn': piOn,
        'delegateAvailable': delegateAvailable,
        'delegateReason': delegateReason,
        'committed': committed,
        'resolved': resolved,
        'dispatchAllowed': dispatchAllowed,
        'error': error,
      };
}

/// The two native calls this watch needs, behind a seam so a test can drive
/// transitions without a channel.
abstract interface class EngineModeTransport {
  /// The `mode` method: the phone's current switches.
  Future<Object?> read();

  /// `type: mode` events only (already filtered), as raw payload maps.
  Stream<Object?> events();

  /// Whether an event stream can be held right now. True everywhere today: the
  /// mode channel is its own channel.
  bool get canListen;
}

/// The single source of truth for "what does the phone have on".
class EnginePolicyWatch extends Notifier<EnginePolicyState> {
  StreamSubscription<Object?>? _sub;
  EngineModeTransport? _transport;
  bool _started = false;

  /// Bumped by every accepted event. A `mode` read that was already in flight
  /// when an event arrived carries an older generation and is discarded: the
  /// event is newer than the request, so the request must not win.
  int _generation = 0;

  @override
  EnginePolicyState build() {
    ref.onDispose(() {
      unawaited(_sub?.cancel());
      _sub = null;
    });
    return EnginePolicyState.unresolved;
  }

  /// Starts the readback with [transport]. Idempotent: a second call is ignored,
  /// so no widget can open a second subscription.
  Future<void> start(EngineModeTransport transport) async {
    if (_started) return;
    _started = true;
    _transport = transport;
    // Subscribe first: a mode event that lands while the initial `mode` read is
    // in flight must be observed, otherwise the stale-read guard below could
    // never fire and a switch would be lost until the next launch.
    _syncSubscription();
    await refresh();
  }

  /// Re-reads `mode` once. Called on start and after a switch settles.
  Future<void> refresh() async {
    final EngineModeTransport? transport = _transport;
    if (transport == null) return;
    final int generation = _generation;
    try {
      final Object? payload = await transport.read();
      // An event landed while the read was in flight: it is newer, so this
      // answer is stale and is dropped instead of overwriting it.
      if (generation != _generation) return;
      _apply(EnginePolicyState.fromPayload(payload));
    } catch (error) {
      // A failed readback leaves the previous answer in place but never claims a
      // state it did not read: unresolved stays unresolved.
      state = state.resolved ? state.copyWith(error: '$error') : EnginePolicyState(error: '$error');
    }
  }

  /// Holds the event subscription. The mode channel is the watch's own, so this
  /// is a one-time subscribe; [canListen] is re-checked because a test seam may
  /// say no.
  void _syncSubscription() {
    final EngineModeTransport? transport = _transport;
    if (transport == null) return;
    final bool shouldListen = transport.canListen;
    if (shouldListen && _sub == null) {
      _sub = transport.events().listen(_onEvent, onError: (Object error) {
        state = state.copyWith(error: '$error');
      });
      return;
    }
    if (!shouldListen && _sub != null) {
      unawaited(_sub!.cancel());
      _sub = null;
    }
  }

  void _onEvent(Object? payload) {
    final EnginePolicyState next = EnginePolicyState.fromPayload(payload);
    // A payload without both switches is not a readback: the last good one
    // stands, and the reason is visible instead of silently swallowed.
    if (!next.resolved) {
      state = state.copyWith(error: 'mode event without both switches');
      return;
    }
    _generation++;
    _apply(next);
  }

  void _apply(EnginePolicyState next) {
    final bool wasResolved = state.resolved;
    final bool changed = next.dshOn != state.dshOn ||
        next.piOn != state.piOn ||
        next.delegateAvailable != state.delegateAvailable;
    state = next.copyWith(clearError: true);
    // The derived capability, for anything that reports it. It is not a gate:
    // there is no persisted policy left to enforce.
    PiPolicyRelay.delegateAvailable =
        ref.read(piModeAvailableProvider) && next.dispatchAllowed && next.delegateAvailable;
    // Publish when a switch moves, when the read is the baseline, and when a
    // switch was **refused**: a refusal keeps the same switches but carries the
    // reason, and dropping it would leave switchError empty.
    if (!wasResolved || changed || !next.committed) _onTransition?.call(next);
  }

  /// Told after every accepted transition, so the Pi side can follow it.
  void Function(EnginePolicyState next)? _onTransition;

  void onTransition(void Function(EnginePolicyState next) callback) => _onTransition = callback;
}

final enginePolicyWatchProvider =
    NotifierProvider<EnginePolicyWatch, EnginePolicyState>(EnginePolicyWatch.new);

/// The Pi controller the readback follows. Production is the app-wide
/// singleton; a test overrides it with a fresh controller (in-memory store), so
/// no test ever resets global state.
final piPolicyTargetProvider = Provider<PiModeController>((Ref ref) => piMode);

final enginePolicyBootstrapProvider = FutureProvider<void>((Ref ref) async {
  final EnginePolicyWatch watch = ref.read(enginePolicyWatchProvider.notifier);
  // `piOn` means "Pi is on", and Pi's process is this side's (the stdio bridge
  // owns it). So the switch has to be honoured in both directions: off closes the
  // child, and **on opens it** — otherwise a phone that restarted with the switch
  // on would show 「已开启」 over a `piPhase` of null, forever.
  //
  // Opened once per on-edge, never in a loop: a start that the person cancelled is
  // not retried behind their back (启动 Pi is one tap away), and a start that
  // failed keeps its failure card and 重启 (the controller holds `_open`, so
  // `isOpen` stays true and nothing here fights the card).
  bool autoOpenDone = false;
  bool sawPiOn = false;
  watch.onTransition((EnginePolicyState next) {
    // The engine state follows the same readback (surface + busy/refusal), then
    // Pi's own process follows the switch.
    final Map<Object?, Object?>? raw = next.raw;
    // `EngineSwitches.fromMap` is tolerant (defaults for every optional key), so
    // an exception here would be a real defect, not a shape mismatch: it is
    // deliberately not swallowed.
    if (raw != null) ref.read(piEngineProvider.notifier).applyModeEvent(raw);
    if (!ref.read(piModeAvailableProvider)) return;
    final PiModeController pi = ref.read(piPolicyTargetProvider);
    if (!next.piOn) {
      sawPiOn = false;
      if (pi.isOpen) unawaited(pi.close());
      return;
    }
    final bool coldStart = !autoOpenDone;
    final bool turnedOn = !sawPiOn;
    autoOpenDone = true;
    sawPiOn = true;
    if (!(coldStart || turnedOn)) return;
    if (pi.isOpen || pi.busy || pi.cancelling || pi.phase == PiModePhase.connecting) return;
    unawaited(pi.open());
  });
  // The single native readback: `mode` once, then `dsh/pi/mode` events.
  await watch.start(NativeEngineModeTransport());
});
