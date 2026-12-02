// SPDX-License-Identifier: AGPL-3.0
// The engine page's two rows: one switch, one set of actions and one
// 「进入对话」 per engine — and an error line that is honest and clears itself.
//
// v30 put the DSH capsules at the bottom of the page and offered no visible way
// to choose which engine the chat page shows; a switch that failed without a
// reason hung a bare 「没能切换这个引擎」 over the card. v31 fixes all three, and
// this file pins them:
//
//   1. each row carries its own actions, and the two rows' enablement is
//      independent (a DSH state cannot grey out Pi's buttons, or the reverse);
//   2. 「进入对话」 switches the shown engine and starts/stops nothing;
//   3. an error with no reason is not rendered at all;
//   4. `engine_busy` is a question: declining it leaves no red line;
//   5. a committed readback clears the error it left behind.
//
// Run inside the app tree: `flutter test test/engine/pi_engine_section_test.dart`
library;

import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_availability.dart';
import 'package:dsh_app/pi_mode/pi_mode_strings.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart' show operatingSystemProvider;
import 'package:dsh_app/ui/engine/agy_engine_section.dart';
import 'package:dsh_app/ui/engine/engine_triple_section.dart';
import 'package:dsh_app/ui/engine/pi_engine_section.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../safe_mode/support.dart';
import '../shell/golden_harness.dart';

/// What the mocked `dsh/pi` channel answers, and what it was asked.
class _Channel {
  static const MethodChannel channel = MethodChannel('dsh/pi');
  static final List<({String engine, bool on})> setEngine = <({String engine, bool on})>[];

  /// `engine_busy` until the request carries `confirmBusy`.
  static bool busyFirst = false;

  static void reset() {
    setEngine.clear();
    busyFirst = false;
  }

  static void install(TestDefaultBinaryMessenger messenger) {
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'setEngine':
          final Map<Object?, Object?> args = (call.arguments as Map).cast<Object?, Object?>();
          final String engine = args['engine']! as String;
          final bool on = args['on'] == true;
          setEngine.add((engine: engine, on: on));
          if (busyFirst && args['confirmBusy'] != true) {
            return <String, Object?>{
              'result': <String, Object?>{'code': 'engine_busy'},
            };
          }
          return <String, Object?>{
            'result': <String, Object?>{'code': on ? 'engine_started' : 'engine_stopped'},
            'mode': <String, Object?>{'dshOn': engine == 'dsh' ? on : true, 'piOn': engine == 'pi' ? on : false},
          };
        case 'turn':
          return <String, Object?>{'busy': false};
        default:
          return null;
      }
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _Channel.reset();
    _Channel.install(messenger);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_Channel.channel, null);
  });

  /// Pumps the section with a DSH runtime in [phase] and returns its container.
  Future<({ProviderContainer container, RecordingRuntime runtime})> pump(
    WidgetTester tester, {
    RuntimePhase phase = RuntimePhase.running,
  }) async {
    usePhoneSurface(tester);
    final RecordingRuntime runtime = RecordingRuntime(
      LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: phase)),
    );
    await tester.pumpWidget(
      goldenApp(
        home: const Scaffold(body: SingleChildScrollView(child: EngineTripleSection())),
        brightness: Brightness.light,
        overrides: [
          piModeAvailableProvider.overrideWithValue(true),
          operatingSystemProvider.overrideWithValue('android'),
          localRuntimeProvider.overrideWith(() => runtime),
          runtimeBridgeProvider.overrideWithValue(FakeBridge()),
        ],
      ),
    );
    await tester.pump();
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(EngineTripleSection)),
      listen: false,
    );
    return (container: container, runtime: runtime);
  }

  /// Sets the phone's state the way the readback would.
  Future<void> mode(
    WidgetTester tester,
    ProviderContainer container, {
    required bool dshOn,
    required bool piOn,
    bool committed = true,
    String? detail,
  }) async {
    container.read(piEngineProvider.notifier).applyModeEvent(<Object?, Object?>{
      'type': 'mode',
      'dshOn': dshOn,
      'piOn': piOn,
      if (!committed) 'committed': false,
      if (detail != null) 'detail': detail,
    });
    await tester.pump();
  }

  /// The tap target of one labelled capsule: its nearest [InkWell].
  InkWell capsule(WidgetTester tester, String label) =>
      tester.widget<InkWell>(find.ancestor(of: find.text(label), matching: find.byType(InkWell)).first);

  /// One engine's cell in the triple's header: the tap target of its name.
  Future<void> select(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).first);
    await tester.pump();
  }

  testWidgets('the three engines sit side by side, and each keeps its own controls', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: true);

    // One row, three cells: agy is not on a line of its own any more.
    final Rect dshCell = tester.getRect(find.text(PiText.engineDsh).first);
    final Rect piCell = tester.getRect(find.text(PiText.enginePi).first);
    final Rect agyCell = tester.getRect(find.text(AgyText.title).first);
    expect(piCell.top, moreOrLessEquals(dshCell.top, epsilon: 1), reason: 'one line, not stacked rows');
    expect(agyCell.top, moreOrLessEquals(dshCell.top, epsilon: 1), reason: 'agy is a cell, not a second section');
    expect(piCell.left, greaterThan(dshCell.left));
    expect(agyCell.left, greaterThan(piCell.left), reason: 'the order is DSH · Pi · agy');

    // The chosen cell owns the detail block underneath. The card opens on the engine
    // the chat shows (Pi wins the tie on Android), so DSH's is one tap away.
    await select(tester, PiText.engineDsh);
    expect(find.byType(DshEngineDetail), findsOneWidget);
    expect(find.byType(PiEngineDetail), findsNothing);
    expect(find.text('启动'), findsOneWidget, reason: 'the DSH start');

    await select(tester, PiText.enginePi);
    expect(find.byType(PiEngineDetail), findsOneWidget);
    expect(find.byType(DshEngineDetail), findsNothing);
    expect(find.text(PiText.startPi), findsOneWidget, reason: 'Pi has its own start');

    await select(tester, AgyText.title);
    expect(find.byType(AgyEngineDetail), findsOneWidget, reason: 'agy keeps its own actions-based row');
    expect(find.text(AgyText.startAgy), findsOneWidget);
    expect(find.text(AgyText.stopAgy), findsOneWidget);
    expect(find.text(AgyText.diagnostics), findsOneWidget);

    // Picking a cell is a view change: no engine was started, stopped or switched.
    expect(_Channel.setEngine, isEmpty);
    expect(h.runtime.starts, isEmpty);
    expect(h.runtime.stops, 0);
  });

  testWidgets('a stopped DSH engine does not grey out Pi\'s buttons', (WidgetTester tester) async {
    // DSH down (installed, not running), Pi on: each engine keeps its own rules.
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(
      tester,
      phase: RuntimePhase.installed,
    );
    await mode(tester, h.container, dshOn: false, piOn: true);
    await select(tester, PiText.engineDsh);

    expect(capsule(tester, '启动').onTap, isNotNull, reason: 'the DSH start is live: the DSH engine is down');
    expect(capsule(tester, '停止').onTap, isNull, reason: 'nothing to stop on the DSH side');

    await select(tester, PiText.enginePi);
    expect(capsule(tester, PiText.startPi).onTap, isNotNull, reason: 'and Pi\'s row is not affected by that');
  });

  testWidgets('a running DSH engine does not resurrect Pi\'s row', (WidgetTester tester) async {
    // DSH running, Pi off: the DSH capsules follow their own phase, and Pi's row
    // is gone (a switch that is off needs no capsules).
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: false);
    await select(tester, PiText.engineDsh);

    expect(capsule(tester, '停止').onTap, isNotNull, reason: 'the DSH engine is running');
    expect(capsule(tester, '启动').onTap, isNull, reason: 'a running engine has nothing to start');

    await select(tester, PiText.enginePi);
    expect(find.text(PiText.startPi), findsNothing, reason: 'Pi is off: its capsules step aside');
  });

  testWidgets('「进入对话」 shows that engine and starts nothing', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: true);
    // No explicit choice yet: the page follows the phone, and Pi wins the tie.
    expect(h.container.read(piEngineProvider).shown, ChatEngine.pi);

    // The chosen cell follows the shown engine: Pi's detail is the one drawn.
    expect(find.byType(PiEngineDetail), findsOneWidget);
    expect(find.text(PiText.inConversation), findsOneWidget, reason: "Pi's own chip marks it");

    // DSH's chip is one cell away, and it is the visible way across.
    await select(tester, PiText.engineDsh);
    expect(find.text(PiText.enterConversation), findsOneWidget);
    await tester.tap(find.text(PiText.enterConversation));
    await tester.pump();

    expect(h.container.read(piEngineProvider).shown, ChatEngine.dsh);
    expect(find.text(PiText.inConversation), findsOneWidget, reason: 'the chip follows the choice');
    // A UI choice is not a switch: nothing was started, stopped or toggled.
    expect(_Channel.setEngine, isEmpty);
    expect(h.runtime.starts, isEmpty);
    expect(h.runtime.stops, 0);
  });

  testWidgets('「进入对话」 is unavailable while that engine is off', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(
      tester,
      phase: RuntimePhase.installed,
    );
    await mode(tester, h.container, dshOn: false, piOn: true);
    // The DSH chip is there but dead: tapping it changes nothing.
    await select(tester, PiText.engineDsh);
    final Finder dshChip = find.text(PiText.enterConversation);
    expect(dshChip, findsOneWidget);
    await tester.tap(dshChip, warnIfMissed: false);
    await tester.pump();
    expect(h.container.read(piEngineProvider).shown, ChatEngine.pi, reason: 'an engine that is off is not enterable');
  });

  testWidgets('a failure with no reason renders nothing', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    // A refused frame that does not say why.
    await mode(tester, h.container, dshOn: true, piOn: false, committed: false);
    expect(h.container.read(piEngineProvider).switchError, isNull);
    // The bare 「没能切换这个引擎」 line is gone from the catalogue entirely.
    expect(find.textContaining('没能切换这个引擎'), findsNothing);
    expect(find.textContaining('Could not switch'), findsNothing);
  });

  testWidgets('a failure with a reason shows that reason, and a clean readback clears it', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: false, committed: false, detail: 'Pi 正在生成，先停一下');
    expect(find.text('Pi 正在生成，先停一下'), findsOneWidget);

    // A clean answer has **no `committed` key at all** — that is the shape of the
    // `mode` method's reply (only a refusal or a rollback carries `committed`).
    // Reading "not true" as "refused" is what made this line stick forever.
    h.container.read(piEngineProvider.notifier).applyModeEvent(<Object?, Object?>{'dshOn': true, 'piOn': true});
    await tester.pump();

    expect(find.text('Pi 正在生成，先停一下'), findsNothing, reason: 'the phone is fine: the stale line goes');
    expect(h.container.read(piEngineProvider).switchError, isNull);
  });

  testWidgets('the error line can be dismissed', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: false, committed: false, detail: '引擎正在启动');
    expect(find.text('引擎正在启动'), findsOneWidget);
    await tester.tap(find.text('引擎正在启动'));
    await tester.pump();
    expect(find.text('引擎正在启动'), findsNothing);
    expect(h.container.read(piEngineProvider).switchError, isNull);
  });

  testWidgets('engine_busy is a question: declining it leaves no red line', (WidgetTester tester) async {
    _Channel.busyFirst = true;
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);

    // Flip the DSH switch: the phone answers "a turn is running".
    await tester.tap(find.byType(Switch).first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 10));
    expect(find.text(PiText.engineBusyTitle), findsOneWidget, reason: 'the question is asked in a dialog');

    await tester.tap(find.text(PiText.consentCancel));
    await tester.pumpAndSettle();

    expect(h.container.read(piEngineProvider).switchError, isNull, reason: 'declining is a normal answer');
    expect(h.container.read(piEngineProvider).pending, isNull, reason: 'and no request is left to confirm');
    expect(find.text(PiText.engineBusyTitle), findsNothing);
  });
}
