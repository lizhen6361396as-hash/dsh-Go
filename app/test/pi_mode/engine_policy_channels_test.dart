// SPDX-License-Identifier: AGPL-3.0
// The readback over the real channels, mocked: `mode` and `setEngine` on
// `dsh/pi`, events on `dsh/pi/mode`.
//
// What this pins down:
//   * the bootstrap provider is consumed at the app root and reads `mode` once;
//   * the initial read cannot overwrite a newer switch event (a slow answer is
//     discarded, not applied);
//   * an unresolved readback blocks the DSH side, and does **not** block Pi: the
//     delegation policy that used to gate Pi is gone;
//   * an accepted and a refused switch each apply the authoritative state once;
//   * there is exactly one sink on the mode channel;
//   * a cold Pi / cold DSH surface follows the readback, not a guess, and the
//     baseline answer (which carries no `type` marker) is applied;
//   * a switch that is on starts Pi's process once, and a switch that is off
//     closes it;
//   * a switch does not clear the model Pi is already using.
//
// Run inside the app tree: `flutter test test/pi_mode/engine_policy_channels_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/pi_core/chat/pi_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_mode/engine_mode.dart';
import 'package:dsh_app/pi_mode/engine_policy_watch.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_availability.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:dsh_app/state/dsh_scope_ownership.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Real async flush: these tests run as plain `test()` with the binding
/// initialised, so there is no fake clock to pump — a bounded delay is enough.
Future<void> _flush() => Future<void>.delayed(Duration.zero);

/// A container whose Pi target is a fresh controller over an in-memory store:
/// production keeps the app-wide singleton as the default, and no test resets or
/// awaits it.
/// How many times the injected Pi controller was asked to start.
int piStarts = 0;

ProviderContainer _container({bool piAvailable = true}) => ProviderContainer(
      overrides: [
        if (piAvailable) piModeAvailableProvider.overrideWithValue(true),
        piPolicyTargetProvider.overrideWith((Ref ref) {
          final PiModeController controller = PiModeController(
            store: PiConversationStore(backend: _MemoryBackend()),
            connector: ([PiStartCancellation? _]) async {
              piStarts++;
              return _Handle(await PiSession.connect(FakePiServer(streamScript: const <Map<String, dynamic>>[])));
            },
          );
          ref.onDispose(controller.dispose);
          return controller;
        }),
      ],
    );

/// A Pi runtime that answers `get_state` at once, so `open()` really settles.
class _Handle implements PiRuntimeHandle {
  _Handle(this.session);
  @override
  final PiSession session;
  @override
  Stream<PiProcessExit> get exits => const Stream<PiProcessExit>.empty();
  @override
  Stream<PiBridgeFault> get faults => const Stream<PiBridgeFault>.empty();
  @override
  bool get degraded => false;
  @override
  PiBridgeFault? get fault => null;
  @override
  PiStdioStatus get status => const PiStdioStatus(state: PiStdioProtocol.stateRunning);
  @override
  List<String> get notes => const <String>[];
  @override
  Future<void> shutdown() async {}
}

class _MemoryBackend implements PiConversationBackend {
  final Map<String, String> rows = <String, String>{};
  @override
  Future<String?> read(String key) async => rows[key];
  @override
  Future<void> write(String key, String value) async => rows[key] = value;
  @override
  Future<void> remove(String key) async => rows.remove(key);
}

/// The state map the mocked native side answers with.
Map<String, Object?> _mode({bool dshOn = true, bool piOn = false, bool delegateAvailable = false}) =>
    <String, Object?>{
      'dshOn': dshOn,
      'piOn': piOn,
      'delegateAvailable': delegateAvailable,
      'busyTurn': false,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel methods = MethodChannel('dsh/pi');
  const EventChannel modeChannel = EventChannel('dsh/pi/mode');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  /// What the mocked native side answers for `mode`, and what it does on a switch.
  late Map<String, Object?> nativeMode;
  late List<String> switchRequests;
  /// The next `setEngine` answers with this failure instead of switching.
  String? failCode;
  String? failDetail;
  MockStreamHandlerEventSink? sink;
  int listens = 0;

  setUp(() {
    // The relay is process state: clearing it makes the unresolved case measure
    // fail-closed instead of a leftover.
    PiPolicyRelay.delegateAvailable = false;
    // The Pi singleton's store is a real platform call; the neighbouring suites
    // mock it, and without it `_store.restore()` inside the singleton has no
    // backend at all. Set before anything touches the controller.
    SharedPreferences.setMockInitialValues(<String, Object>{});
    piStarts = 0;
    nativeMode = _mode();
    switchRequests = <String>[];
    failCode = null;
    failDetail = null;
    sink = null;
    listens = 0;

    messenger.setMockMethodCallHandler(methods, (MethodCall call) async {
      switch (call.method) {
        case 'mode':
          return Map<String, Object?>.from(nativeMode);
        case 'setEngine':
          final Map<Object?, Object?> args = (call.arguments as Map).cast<Object?, Object?>();
          final bool on = args['on'] == true;
          final bool confirmBusy = args['confirmBusy'] == true;
          switchRequests.add('${args['engine']}:$on');
          if (failCode case final String code?) {
            return <String, Object?>{
              'result': <String, Object?>{'code': code, if (failDetail != null) 'detail': failDetail},
              'mode': Map<String, Object?>.from(nativeMode),
            };
          }
          if (args['engine'] == 'pi' && on && !confirmBusy) {
            // A turn is running: the phone asks before it switches.
            return <String, Object?>{
              'result': <String, Object?>{'code': EngineSetCode.busy},
              'mode': Map<String, Object?>.from(nativeMode),
            };
          }
          nativeMode = _mode(dshOn: true, piOn: on && args['engine'] == 'pi');
          return <String, Object?>{
            'result': <String, Object?>{
              'code': on ? EngineSetCode.started : EngineSetCode.stopped,
              'steps': <Object?>['switch'],
            },
            'mode': Map<String, Object?>.from(nativeMode),
          };
        case 'turn':
          return <String, Object?>{'busy': false};
        default:
          return null;
      }
    });

    messenger.setMockStreamHandler(
      modeChannel,
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink events) {
          listens++;
          sink = events;
        },
        onCancel: (Object? arguments) {
          sink = null;
        },
      ),
    );
  });

  tearDown(() async {
    messenger.setMockMethodCallHandler(methods, null);
    // Quiet handler, not removal: a subscription cancelled during container
    // disposal may still deliver one frame, and a removed handler would fail.
    messenger.setMockStreamHandler(
      modeChannel,
      MockStreamHandler.inline(onListen: (Object? arguments, MockStreamHandlerEventSink events) {}),
    );
  });

  Future<void> settle({int times = 3}) async {
    for (int i = 0; i < times; i++) {
      await _flush();
    }
  }

  /// Waits (bounded) until the production EventChannel has a subscriber on the
  /// mock side.
  Future<void> ready() async {
    for (int i = 0; i < 20 && sink == null; i++) {
      await _flush();
    }
    expect(sink, isNotNull, reason: 'the mode channel was never subscribed');
  }

  /// Injects one switch frame and proves it was observed.
  Future<void> emit(ProviderContainer container, Map<String, Object?> frame) async {
    await ready();
    final EnginePolicyState before = container.read(enginePolicyWatchProvider);
    sink!.success(frame);
    await settle();
    final EnginePolicyState after = container.read(enginePolicyWatchProvider);
    final bool observed = after.dshOn == frame['dshOn'] && after.piOn == frame['piOn'];
    expect(observed, isTrue,
        reason: 'mode event not observed by the watch (subscription=$sink, '
            'before=${before.dshOn}/${before.piOn}, after=${after.dshOn}/${after.piOn})');
  }

  /// Starts the production bootstrap and pumps until the readback resolved.
  ///
  /// The provider future must not be awaited directly: its `mode` reply is
  /// delivered by the binding, which only advances when the test pumps.
  Future<ProviderContainer> boot({bool piAvailable = true}) async {
    final ProviderContainer container = _container(piAvailable: piAvailable);
    addTearDown(container.dispose);
    unawaited(container.read(enginePolicyBootstrapProvider.future));
    for (int i = 0; i < 20 && !container.read(enginePolicyWatchProvider).resolved; i++) {
      await _flush();
    }
    expect(container.read(enginePolicyWatchProvider).resolved, isTrue,
        reason: 'the bootstrap never resolved from the mocked mode channel');
    return container;
  }

  test('shipping mode ignores old Pi selections and never starts Pi', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      PiShownEngine.preferenceKey: 'pi',
      PiConversationStore.preferenceKey: 'kept history',
    });
    nativeMode = _mode(piOn: true, delegateAvailable: true);
    final ProviderContainer container = await boot(piAvailable: false);
    await ready();
    await emit(container, <String, Object?>{'type': 'mode', ...nativeMode});
    await settle();

    final PiEngineController controller = container.read(piEngineProvider.notifier);
    expect(container.read(piEngineProvider).shown, ChatEngine.dsh);
    expect(container.read(piEngineProvider).piOn, isFalse);
    expect(PiPolicyRelay.delegateAvailable, isFalse);
    expect(piStarts, 0);
    expect((await controller.startPi()).unavailable, isTrue);
    await controller.show(ChatEngine.pi);
    expect(container.read(piEngineProvider).shown, ChatEngine.dsh);
    expect(switchRequests, isEmpty);
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(PiShownEngine.preferenceKey), 'pi');
    expect(prefs.getString(PiConversationStore.preferenceKey), 'kept history');
  });

  test('the root bootstrap reads mode once and resolves the switches', () async {
    final ProviderContainer container = await boot();
    await ready();
    expect(container.read(enginePolicyWatchProvider).resolved, isTrue);
    expect(container.read(enginePolicyWatchProvider).dshOn, isTrue);
    expect(container.read(enginePolicyWatchProvider).piOn, isFalse);
    expect(container.read(dshPolicyWireProvider), 'independent', reason: 'one DSH space');
    expect(listens, 1, reason: 'one listener, opened by the bootstrap');
  });

  test('a slow initial read cannot overwrite a newer event', () async {
    // The read is held open until the event has landed.
    final Completer<void> release = Completer<void>();
    messenger.setMockMethodCallHandler(methods, (MethodCall call) async {
      if (call.method == 'mode') {
        await release.future;
        return _mode();
      }
      return null;
    });
    final ProviderContainer container = _container();
    addTearDown(container.dispose);
    final Future<void> started = container.read(enginePolicyBootstrapProvider.future);
    try {
      // The event arrives first: both engines are on now.
      await emit(container, <String, Object?>{'type': 'mode', ..._mode(piOn: true, delegateAvailable: true)});
      await settle();
    } finally {
      // Always release the held handler, even if an expectation above failed: a
      // Completer left pending is exactly what hangs the whole file.
      if (!release.isCompleted) release.complete();
      await settle();
    }
    unawaited(started);
    await settle();

    expect(container.read(enginePolicyWatchProvider).piOn, isTrue,
        reason: 'the stale read (piOn: false) was discarded');
    expect(container.read(enginePolicyWatchProvider).delegateAvailable, isTrue);
  });

  test('an unresolved readback blocks DSH and does not block Pi', () async {
    // A native side with no mode channel at all: the read throws.
    messenger.setMockMethodCallHandler(methods, (MethodCall call) async {
      if (call.method == 'mode') throw PlatformException(code: 'unavailable');
      return null;
    });
    final ProviderContainer container = _container();
    addTearDown(container.dispose);
    unawaited(container.read(enginePolicyBootstrapProvider.future));
    for (int i = 0; i < 20 && container.read(enginePolicyWatchProvider).error == null; i++) {
      await _flush();
    }

    expect(container.read(enginePolicyWatchProvider).error, isNotNull,
        reason: 'the failed readback must be visible, not pending');
    expect(container.read(dshPolicyWireProvider), isNull, reason: 'DSH create/select/send refuse');
    // Pi's space no longer depends on the readback: there is no policy authority
    // left to wait for, so the page may still be written to. (A prompt without a
    // running Pi is refused for its own reason, not this one.)
    final PiModeController pi = container.read(piPolicyTargetProvider);
    expect(pi.dispatchAllowed, isTrue);
    expect(await pi.send('hello'), isFalse, reason: 'no Pi process is running');
  });

  test('an accepted switch applies the authoritative state once', () async {
    final ProviderContainer container = await boot();
    await emit(container, <String, Object?>{'type': 'mode', ..._mode(piOn: true)});

    final PiEngineState state = container.read(piEngineProvider);
    expect(state.piOn, isTrue);
    expect(state.dshOn, isTrue, reason: 'the two switches are independent');
    expect(state.isPi, isTrue, reason: 'no explicit choice yet: the page follows the engine that is on');
    expect(container.read(enginePolicyWatchProvider).piOn, isTrue);
  });

  test('a refused switch keeps the switches and records why', () async {
    final ProviderContainer container = await boot();
    await emit(container, <String, Object?>{
      'type': 'mode',
      ..._mode(),
      'committed': false,
      'detail': 'engine is busy',
    });

    final PiEngineState state = container.read(piEngineProvider);
    expect(state.piOn, isFalse, reason: 'the phone still has only DSH on');
    expect(state.dshOn, isTrue);
    expect(state.switchError, 'engine is busy');
    expect(container.read(dshPolicyWireProvider), 'independent');
  });

  test('setEngine answers busy first, then switches with confirmBusy', () async {
    final ProviderContainer container = await boot();
    final PiEngineController controller = container.read(piEngineProvider.notifier);

    final EngineSetResult first = await controller.startPi();
    expect(first.code, EngineSetCode.busy);
    expect(switchRequests, <String>['pi:true']);
    expect(container.read(piEngineProvider).piOn, isFalse, reason: 'nothing moved yet');
    // `engine_busy` is a question ("a turn is running — switch anyway?"), so it
    // leaves no error behind: the dialog asks it, and declining is a normal
    // answer.
    expect(container.read(piEngineProvider).switchError, isNull);
    expect(container.read(piEngineProvider).pending, isNull,
        reason: 'a declined request must not be confirmed by a later readback');

    final EngineSetResult again = await controller.startPi(confirmBusy: true);
    expect(again.ok, isTrue);
    expect(switchRequests, <String>['pi:true', 'pi:true']);
    expect(container.read(piEngineProvider).piOn, isTrue);
    expect(container.read(piEngineProvider).switchError, isNull);
  });

  test('a cold readback with Pi on starts Pi once, and follows the switch', () async {
    // Cold start: the phone says Pi is on, so Pi's process must be running —
    // otherwise the page would show 「已开启」 over a `piPhase` of null forever.
    final ProviderContainer container = await boot();
    expect(container.read(piEngineProvider).isPi, isFalse, reason: 'the readback says DSH only');
    expect(piStarts, 0, reason: 'Pi is off: nothing is started');

    await emit(container, <String, Object?>{'type': 'mode', ..._mode(piOn: true)});
    await settle(times: 20);
    expect(container.read(piEngineProvider).isPi, isTrue, reason: 'the page follows the switch');
    expect(piStarts, 1, reason: 'the switch says Pi is on, and its process is this side\'s');
    expect(container.read(piPolicyTargetProvider).phase, isNot(PiModePhase.closed),
        reason: 'the start really ran (the fake answers get_state)');

    // The same readback again (a redundant frame) must not start a second child.
    await emit(container, <String, Object?>{'type': 'mode', ..._mode(piOn: true)});
    await settle(times: 20);
    expect(piStarts, 1, reason: 'one on-edge, one start');

    // Off closes it, and the surface goes back to DSH.
    await emit(container, <String, Object?>{'type': 'mode', ..._mode()});
    await settle(times: 20);
    expect(container.read(piEngineProvider).isPi, isFalse, reason: 'and back to DSH');
    expect(container.read(piPolicyTargetProvider).isOpen, isFalse, reason: 'the switch off closes the child');
  });

  test('the baseline answer carries no type marker and is not dropped', () async {
    // Exactly the shape the `mode` **method** answers with: a method result, no
    // `type` key. A gate that required `type == 'mode'` dropped this, so the
    // switches stayed at their default `false` until the event channel's first
    // frame arrived — a race that showed 「两个开关都是关的」 over a running Pi.
    messenger.setMockMethodCallHandler(methods, (MethodCall call) async {
      if (call.method == 'mode') {
        return <String, Object?>{'dshOn': true, 'piOn': true, 'delegateAvailable': true};
      }
      return null;
    });
    final ProviderContainer container = _container();
    addTearDown(container.dispose);
    unawaited(container.read(enginePolicyBootstrapProvider.future));
    for (int i = 0; i < 20 && !container.read(enginePolicyWatchProvider).resolved; i++) {
      await _flush();
    }
    await settle(times: 20);

    expect(container.read(enginePolicyWatchProvider).resolved, isTrue);
    expect(container.read(enginePolicyWatchProvider).dshOn, isTrue, reason: 'the baseline applied');
    expect(container.read(enginePolicyWatchProvider).piOn, isTrue);
    expect(container.read(piEngineProvider).dshOn, isTrue, reason: 'and the engine page follows it');
    expect(container.read(piEngineProvider).piOn, isTrue);
    expect(container.read(piEngineProvider).delegateAvailable, isTrue);

    // A frame with the same content (this one says `type: mode`) must not push
    // the surface back to "both off".
    await emit(container, <String, Object?>{
      'type': 'mode',
      'dshOn': true,
      'piOn': true,
      'delegateAvailable': true,
    });
    await settle(times: 20);
    expect(container.read(piEngineProvider).piOn, isTrue);
    expect(container.read(piEngineProvider).dshOn, isTrue);
  });

  test('a half payload on the channel is dropped, not read as "both off"', () async {
    final ProviderContainer container = await boot();
    expect(container.read(enginePolicyWatchProvider).dshOn, isTrue);
    expect(container.read(enginePolicyWatchProvider).piOn, isFalse);

    // A readback missing a switch. (A *foreign* `type` never gets here: the
    // transport keeps only `type: 'mode'` frames, and the controller's own
    // classifier is covered in engine_policy_watch_test.)
    await ready();
    sink!.success(<String, Object?>{'type': 'mode', 'dshOn': false});
    await settle(times: 6);
    expect(container.read(enginePolicyWatchProvider).dshOn, isTrue, reason: 'the last good readback stands');
    expect(container.read(enginePolicyWatchProvider).piOn, isFalse);
    expect(container.read(enginePolicyWatchProvider).error, isNotNull, reason: 'and it says why');
    expect(container.read(piEngineProvider).dshOn, isTrue, reason: 'the surface did not move either');
  });

  test('a cold start with Pi already off starts nothing', () async {
    final ProviderContainer container = await boot();
    expect(piStarts, 0);
    expect(container.read(piPolicyTargetProvider).phase, PiModePhase.closed);
  });

  test('a failed switch keeps the reason it was given, and a readback clears it', () async {
    final ProviderContainer container = await boot();
    final PiEngineController controller = container.read(piEngineProvider.notifier);

    failCode = EngineSetCode.stopFailed;
    failDetail = 'DSH 还在启动，停不下来';
    final EngineSetResult refused = await controller.stopDsh();
    expect(refused.ok, isFalse);
    expect(container.read(piEngineProvider).switchError, 'DSH 还在启动，停不下来',
        reason: 'the phone\'s own words, not a bare "could not switch"');
    expect(container.read(piEngineProvider).pending, (engine: EngineChoice.dsh, on: false),
        reason: 'the request stays recorded so a readback can confirm it');

    // The phone reports the state that was asked for.
    await emit(container, <String, Object?>{'type': 'mode', ..._mode(dshOn: false, piOn: false)});
    await settle(times: 6);
    expect(container.read(piEngineProvider).switchError, isNull, reason: 'the stale reason goes by itself');
    expect(container.read(piEngineProvider).pending, isNull);
    expect(container.read(piEngineProvider).dshOn, isFalse);
  });

  test('a failure with no reason records no error', () async {
    final ProviderContainer container = await boot();
    failCode = EngineSetCode.startFailed;
    final EngineSetResult refused = await container.read(piEngineProvider.notifier).startDsh();
    expect(refused.ok, isFalse);
    expect(container.read(piEngineProvider).switchError, isNull,
        reason: 'nothing to say: no bare 「没能切换这个引擎」');
  });

  test('a switch does not clear the model Pi is already using', () async {
    // Pi is on from the start, so the cold-start readback starts it and it loads
    // the model its own config names. That load is not a "clear" — it is Pi
    // coming up — so the model is read *after* it, and the switch under test is
    // one that does not touch Pi at all.
    nativeMode = _mode(piOn: true);
    final ProviderContainer container = await boot();
    final PiModeController pi = container.read(piPolicyTargetProvider);
    await settle(times: 20);
    final PiModel? before = pi.currentModel;
    expect(before, isNotNull, reason: 'the cold start brought Pi up with its own model');
    expect(pi.isReady, isTrue);

    // A switch on the other engine: Pi keeps running, so its model stays.
    await emit(container, <String, Object?>{'type': 'mode', ..._mode(dshOn: false, piOn: true)});
    await settle(times: 20);
    expect(pi.isReady, isTrue, reason: 'the switch did not stop Pi');
    expect(pi.currentModel, before, reason: 'the model Pi is using is not a switch\'s business');

    // And a refused switch changes nothing either.
    await emit(container, <String, Object?>{
      'type': 'mode',
      ..._mode(dshOn: true, piOn: true),
      'committed': false,
      'detail': 'engine is busy',
    });
    await settle(times: 20);
    expect(pi.currentModel, before);
  });
}
