// SPDX-License-Identifier: AGPL-3.0
// One authoritative readback of the two engine switches.
//
// The rules under test: an unresolved readback dispatches nothing, a payload
// without both switches never becomes "both off", a refused switch still
// describes the phone, and the derived delegation capability follows the
// native answer instead of a persisted policy.
//
// It also pins the shape question, which is what broke cold start once: the
// `mode` **method's** answer carries no `type` marker, so a gate that required
// one dropped the baseline and the app booted showing two engines off over a
// phone that had Pi running. `ModePayload` is the one classifier for both
// consumers (this watch and `PiEngineController.applyModeEvent`).
//
// Run inside the app tree: `flutter test test/pi_mode/engine_policy_watch_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/pi_mode/engine_mode.dart';
import 'package:dsh_app/pi_mode/engine_policy_watch.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_availability.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/state/dsh_scope_ownership.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Transport implements EngineModeTransport {
  _Transport({this.initial, this.failRead = false});

  Object? initial;
  bool failRead;
  bool canListenNow = true;
  bool get canListen => canListenNow;
  int reads = 0;

  final StreamController<Object?> eventsOut = StreamController<Object?>.broadcast();

  @override
  Future<Object?> read() async {
    reads++;
    if (failRead) throw StateError('mode readback failed');
    return initial;
  }

  @override
  Stream<Object?> events() => eventsOut.stream;
}

/// The state map the native side answers with.
Map<String, Object?> _switches({bool dshOn = true, bool piOn = false, bool delegateAvailable = false}) =>
    <String, Object?>{
      'dshOn': dshOn,
      'piOn': piOn,
      'delegateAvailable': delegateAvailable,
      'busyTurn': false,
      'since': 1700000000000,
    };

void main() {
  group('the readback', () {
    test('unresolved until a read succeeds, and it dispatches nothing', () async {
      final _Transport transport = _Transport(initial: _switches());
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final EnginePolicyWatch watch = container.read(enginePolicyWatchProvider.notifier);
      expect(container.read(enginePolicyWatchProvider).dispatchAllowed, isFalse, reason: 'nothing was read yet');

      await watch.start(transport);
      final EnginePolicyState state = container.read(enginePolicyWatchProvider);
      expect(state.resolved, isTrue);
      expect(state.dshOn, isTrue);
      expect(state.piOn, isFalse);
      expect(state.dispatchAllowed, isTrue);
    });

    test('a failed read stays unresolved instead of guessing', () async {
      final _Transport transport = _Transport(failRead: true);
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(enginePolicyWatchProvider.notifier).start(transport);
      final EnginePolicyState state = container.read(enginePolicyWatchProvider);
      expect(state.resolved, isFalse);
      expect(state.dshOn, isFalse);
      expect(state.piOn, isFalse);
      expect(state.dispatchAllowed, isFalse);
      expect(state.error, isNotNull);
    });

    test('a payload without both switches is dropped, never read as "both off"', () {
      for (final Object? payload in <Object?>[
        null,
        'pi',
        <String, Object?>{'dshOn': true},
        <String, Object?>{'piOn': false},
        <String, Object?>{'dshOn': 'yes', 'piOn': false},
        <String, Object?>{'dshOn': 1, 'piOn': 0},
        <String, Object?>{'mode': 'dsh', 'policy': 'independent'},
      ]) {
        final EnginePolicyState state = EnginePolicyState.fromPayload(payload);
        expect(state.resolved, isFalse, reason: '$payload');
        expect(state.dispatchAllowed, isFalse, reason: '$payload');
      }
    });

    test('both switches on at once is a valid answer', () {
      final EnginePolicyState state = EnginePolicyState.fromPayload(
        _switches(dshOn: true, piOn: true, delegateAvailable: true),
      );
      expect(state.resolved, isTrue);
      expect(state.bothOn, isTrue);
      expect(state.delegateAvailable, isTrue);
    });

    test('a refused switch still describes the phone', () {
      final EnginePolicyState state = EnginePolicyState.fromPayload(
        <String, Object?>{..._switches(dshOn: true, piOn: true), 'committed': false},
      );
      expect(state.committed, isFalse);
      expect(state.dshOn, isTrue);
      expect(state.piOn, isTrue);
      expect(state.dispatchAllowed, isTrue, reason: 'the phone still has both on');
    });
  });

  group('transitions', () {
    test('an event moves the state and tells the listener once while Pi is enabled', () async {
      final _Transport transport = _Transport(initial: _switches());
      final ProviderContainer container = ProviderContainer(
        overrides: [piModeAvailableProvider.overrideWithValue(true)],
      );
      addTearDown(container.dispose);
      final EnginePolicyWatch watch = container.read(enginePolicyWatchProvider.notifier);
      final List<EnginePolicyState> seen = <EnginePolicyState>[];
      watch.onTransition(seen.add);
      await watch.start(transport);
      expect(seen, hasLength(1),
          reason: 'the first read is the baseline, published once so the app-wide controller learns it');

      transport.eventsOut.add(<String, Object?>{'type': 'mode', ..._switches(piOn: true, delegateAvailable: true)});
      await pumpEventQueue();
      expect(seen, hasLength(2));
      expect(seen.last.piOn, isTrue);
      expect(container.read(enginePolicyWatchProvider).delegateAvailable, isTrue);
      expect(PiPolicyRelay.delegateAvailable, isTrue, reason: 'the derived capability follows the readback');

      // The same value again is not a transition.
      transport.eventsOut.add(<String, Object?>{'type': 'mode', ..._switches(piOn: true, delegateAvailable: true)});
      await pumpEventQueue();
      expect(seen, hasLength(2), reason: 'the same value again is not a transition');
    });

    test('a refused switch is published even when nothing moved', () async {
      final _Transport transport = _Transport(initial: _switches());
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final EnginePolicyWatch watch = container.read(enginePolicyWatchProvider.notifier);
      final List<EnginePolicyState> seen = <EnginePolicyState>[];
      watch.onTransition(seen.add);
      await watch.start(transport);
      transport.eventsOut.add(<String, Object?>{
        'type': 'mode',
        ..._switches(),
        'committed': false,
        'detail': 'engine is busy',
      });
      await pumpEventQueue();
      expect(seen, hasLength(2), reason: 'a rollback keeps the same switches but carries the reason');
      expect(seen.last.committed, isFalse);
    });

    test('a garbage event does not move the state', () async {
      final _Transport transport = _Transport(initial: _switches());
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(enginePolicyWatchProvider.notifier).start(transport);
      transport.eventsOut.add(<String, Object?>{'type': 'mode'});
      await pumpEventQueue();
      final EnginePolicyState state = container.read(enginePolicyWatchProvider);
      expect(state.dshOn, isTrue, reason: 'the last good readback stands');
      expect(state.piOn, isFalse);
      expect(state.error, isNotNull);
    });
  });

  group('the event channel', () {
    test('no subscription while the seam says the channel is taken', () async {
      final _Transport transport = _Transport(initial: _switches(piOn: true))..canListenNow = false;
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(enginePolicyWatchProvider.notifier).start(transport);
      expect(transport.eventsOut.hasListener, isFalse);
    });

    test('subscribes by default: `dsh/pi/mode` is its own channel', () async {
      final _Transport transport = _Transport(initial: _switches());
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      await container.read(enginePolicyWatchProvider.notifier).start(transport);
      expect(transport.eventsOut.hasListener, isTrue, reason: 'a switch must arrive whatever Pi is doing');
    });

    test('starting twice never opens a second subscription', () async {
      final _Transport transport = _Transport(initial: _switches());
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final EnginePolicyWatch watch = container.read(enginePolicyWatchProvider.notifier);
      await watch.start(transport);
      await watch.start(transport);
      expect(transport.reads, 1, reason: 'idempotent start');
    });
  });

  group('the payload classifier', () {
    test('both readback shapes are the state, and nothing else is', () {
      // The `mode` method's answer: a method result, no `type` marker.
      expect(ModePayload.isState(<Object?, Object?>{'dshOn': true, 'piOn': false}), isTrue);
      // The event channel's frame, and an empty marker.
      expect(ModePayload.isState(<Object?, Object?>{'type': 'mode', 'dshOn': false, 'piOn': true}), isTrue);
      expect(ModePayload.isState(<Object?, Object?>{'type': '', 'dshOn': true, 'piOn': true}), isTrue);
      // A foreign frame on the same channel is never a readback.
      for (final Object? type in <Object?>['stdio', 'started', 'error', 'exit', 7]) {
        expect(ModePayload.isState(<Object?, Object?>{'type': type, 'dshOn': true, 'piOn': true}), isFalse,
            reason: 'type: $type');
        expect(ModePayload.classify(<Object?, Object?>{'type': type, 'dshOn': true, 'piOn': true}),
            ModePayloadKind.foreign, reason: 'type: $type');
      }
      // Half an answer is dropped, never read as "both off".
      for (final Object? payload in <Object?>[
        <Object?, Object?>{'type': 'mode', 'dshOn': true},
        <Object?, Object?>{'type': 'mode', 'piOn': false},
        <Object?, Object?>{'dshOn': 'yes', 'piOn': false},
        <Object?, Object?>{'dshOn': 1, 'piOn': 0},
        <Object?, Object?>{'type': 'mode'},
        <Object?, Object?>{},
        null,
        'mode',
        <Object?>[],
      ]) {
        expect(ModePayload.isState(payload), isFalse, reason: '$payload');
        expect(ModePayload.classify(payload), isNot(ModePayloadKind.state), reason: '$payload');
      }
    });

    test('the typeless baseline applies, and a foreign frame never moves the surface', () {
      final ProviderContainer container = ProviderContainer(
        overrides: [piModeAvailableProvider.overrideWithValue(true)],
      );
      addTearDown(container.dispose);
      final PiEngineController engine = container.read(piEngineProvider.notifier);

      // Exactly what the bootstrap hands over for the `mode` method's answer.
      engine.applyModeEvent(<Object?, Object?>{'dshOn': true, 'piOn': true, 'delegateAvailable': true});
      expect(container.read(piEngineProvider).dshOn, isTrue, reason: 'the baseline is not dropped');
      expect(container.read(piEngineProvider).piOn, isTrue);
      expect(container.read(piEngineProvider).delegateAvailable, isTrue);

      // The same content again as an event frame must not push it back to false.
      engine.applyModeEvent(<Object?, Object?>{
        'type': 'mode',
        'dshOn': true,
        'piOn': true,
        'delegateAvailable': true,
      });
      expect(container.read(piEngineProvider).piOn, isTrue);
      expect(container.read(piEngineProvider).dshOn, isTrue);

      // A foreign frame and a half answer are ignored, not guessed.
      engine.applyModeEvent(<Object?, Object?>{'type': 'stdio', 'dshOn': false, 'piOn': false});
      engine.applyModeEvent(<Object?, Object?>{'type': 'mode', 'dshOn': false});
      engine.applyModeEvent(<Object?, Object?>{'type': 'mode'});
      engine.applyModeEvent(<Object?, Object?>{});
      expect(container.read(piEngineProvider).dshOn, isTrue, reason: 'nothing moved it');
      expect(container.read(piEngineProvider).piOn, isTrue);
    });

    test('the watch reads both shapes the same way', () {
      final EnginePolicyState fromMethod = EnginePolicyState.fromPayload(
        <String, Object?>{'dshOn': true, 'piOn': true},
      );
      expect(fromMethod.resolved, isTrue, reason: 'no type marker, still the phone state');
      expect(fromMethod.piOn, isTrue);

      final EnginePolicyState fromEvent = EnginePolicyState.fromPayload(
        <String, Object?>{'type': 'mode', 'dshOn': true, 'piOn': true},
      );
      expect(fromEvent.resolved, isTrue);
      expect(fromEvent.piOn, isTrue);

      for (final Object? payload in <Object?>[
        <String, Object?>{'type': 'stdio', 'dshOn': true, 'piOn': true},
        <String, Object?>{'type': 'mode', 'dshOn': true},
        <String, Object?>{'type': 'mode'},
        null,
      ]) {
        final EnginePolicyState state = EnginePolicyState.fromPayload(payload);
        expect(state.resolved, isFalse, reason: '$payload');
        expect(state.dispatchAllowed, isFalse, reason: '$payload');
        expect(state.error, isNotNull, reason: '$payload');
      }
    });
  });

  group('the DSH session scope follows the readback', () {
    test('an unresolved readback leaves DSH policy null (fail closed)', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      expect(container.read(dshPolicyWireProvider), isNull);
    });

    test('a resolved readback is the one space, whatever the switches are', () async {
      for (final Map<String, Object?> payload in <Map<String, Object?>>[
        _switches(),
        _switches(dshOn: false, piOn: true),
        _switches(dshOn: true, piOn: true, delegateAvailable: true),
      ]) {
        final ProviderContainer container = ProviderContainer();
        addTearDown(container.dispose);
        await container.read(enginePolicyWatchProvider.notifier).start(_Transport(initial: payload));
        expect(container.read(dshPolicyWireProvider), 'independent',
            reason: 'there is one DSH space now: $payload');
      }
    });
  });
}
