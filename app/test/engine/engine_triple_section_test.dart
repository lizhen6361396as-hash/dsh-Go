// SPDX-License-Identifier: AGPL-3.0
// 对话引擎: DSH · Pi · agy in one row.
//
// The user's complaint was placement: 「DSH/Pi/agy 要并排,不要 agy 单独一行」. Two
// separate cards — 「对话引擎」 with DSH and Pi, then an 「agy」 card of its own — is
// exactly the arrangement that was rejected, so this file pins the new one with
// geometry instead of prose:
//
//   1. the three names share one line: same top (≤1dp), increasing left, and the
//      row is inside the 对话引擎 card (no second 「agy」 section heading);
//   2. it survives the narrowest phone and the largest type: 320dp at 1.3× and
//      1.5× must not overflow and must not ellipsize — the labels use
//      `FittedBox(scaleDown)`, never `TextOverflow.ellipsis`;
//   3. tapping a cell is a **view** change: no `setEngine`, no runtime start, no
//      stop — DSH and Pi keep their own switches and agy keeps its own lifecycle;
//   4. the chosen engine's own controls are the ones on screen, and they are the
//      same widgets the page always used (DSH capsules, Pi capsules, agy actions).
//
// Run inside the app tree: `flutter test test/engine/engine_triple_section_test.dart`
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
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../safe_mode/support.dart';
import '../shell/golden_harness.dart';

/// The mocked `dsh/pi` channel: what it was asked, and nothing it did.
class _Channel {
  static const MethodChannel channel = MethodChannel('dsh/pi');
  static final List<({String engine, bool on})> calls = <({String engine, bool on})>[];

  static void reset() => calls.clear();

  static void install(TestDefaultBinaryMessenger messenger) {
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      if (call.method != 'setEngine') return null;
      final Map<Object?, Object?> args = (call.arguments as Map).cast<Object?, Object?>();
      final String engine = args['engine']! as String;
      final bool on = args['on'] == true;
      calls.add((engine: engine, on: on));
      return <String, Object?>{
        'result': <String, Object?>{'code': on ? 'engine_started' : 'engine_stopped'},
        'mode': <String, Object?>{'dshOn': engine == 'dsh' ? on : true, 'piOn': engine == 'pi' ? on : false},
      };
    });
  }
}

/// A phone surface of [width] logical pixels, with the system text scale set the
/// way Android's own setting does it.
void _phone(WidgetTester tester, {double width = 390, double textScale = 1.0}) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, 844 * 2);
  tester.view.padding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _Channel.reset();
    _Channel.install(messenger);
  });

  tearDown(() => messenger.setMockMethodCallHandler(_Channel.channel, null));

  /// Pumps the card on a phone of [width] logical pixels at [textScale].
  Future<({ProviderContainer container, RecordingRuntime runtime})> pump(
    WidgetTester tester, {
    double width = 390,
    double textScale = 1.0,
    bool piAvailable = true,
    RuntimePhase phase = RuntimePhase.running,
  }) async {
    _phone(tester, width: width, textScale: textScale);
    final RecordingRuntime runtime = RecordingRuntime(
      LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: phase)),
    );
    await tester.pumpWidget(
      goldenApp(
        home: const Scaffold(body: SingleChildScrollView(child: EngineTripleSection())),
        brightness: Brightness.light,
        overrides: [
          if (piAvailable) piModeAvailableProvider.overrideWithValue(true),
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
  Future<void> mode(WidgetTester tester, ProviderContainer container, {required bool dshOn, required bool piOn}) async {
    container.read(piEngineProvider.notifier).applyModeEvent(<Object?, Object?>{
      'type': 'mode',
      'dshOn': dshOn,
      'piOn': piOn,
    });
    await tester.pump();
  }

  /// One engine's cell: the row that carries its name.
  /// One engine's header cell, by its key (`engine-cell-dsh|pi|agy`): the detail
  /// block below repeats the same word, so a text finder would sometimes measure
  /// the row instead of the cell.
  Rect cell(WidgetTester tester, String engine) => tester.getRect(find.byKey(ValueKey<String>('engine-cell-$engine')));

  /// Taps one engine's header cell.
  Future<void> pick(WidgetTester tester, String engine) async {
    await tester.tap(find.byKey(ValueKey<String>('engine-cell-$engine')));
    await tester.pump();
  }

  testWidgets('the three engines are one row in one card', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: true);

    final Rect dsh = cell(tester, 'dsh');
    final Rect pi = cell(tester, 'pi');
    final Rect agy = cell(tester, 'agy');

    expect(pi.top, moreOrLessEquals(dsh.top, epsilon: 1), reason: 'DSH and Pi share a line');
    expect(agy.top, moreOrLessEquals(dsh.top, epsilon: 1), reason: 'agy shares it too');
    expect(pi.left, greaterThan(dsh.left));
    expect(agy.left, greaterThan(pi.left), reason: 'order: DSH · Pi · agy');

    // One card: the second 「agy」 section heading the old page drew is gone, and
    // the three cells live under the one 「对话引擎」 title.
    expect(find.text(PiText.engineTitle), findsOneWidget);
    expect(find.text(AgyText.title), findsOneWidget, reason: 'one agy label: the cell, not a section + a row');

    // The chosen cell owns the detail block underneath. The page opens on the
    // engine the chat shows (Pi wins the tie on Android), so DSH's is one tap away.
    await pick(tester, 'dsh');
    expect(find.byType(DshEngineDetail), findsOneWidget);

    // Equal cells: the header is a Row of Expanded cells, so all three are the
    // same width to within a pixel.
    final Rect rowBox = tester.getRect(find.byType(EngineTripleSection));
    expect(agy.right, lessThan(rowBox.right), reason: 'the row keeps the card gutter');
    expect(dsh.left, greaterThan(rowBox.left));
  });

  for (final (double width, double scale) in <(double, double)>[
    (320, 1.0),
    (320, 1.3),
    (320, 1.5),
    (360, 1.5),
    (423, 1.0),
  ]) {
    testWidgets('three cells hold one line at ${width.toInt()}dp / ${scale}x', (WidgetTester tester) async {
      final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(
        tester,
        width: width,
        textScale: scale,
      );
      await mode(tester, h.container, dshOn: true, piOn: true);

      expect(tester.takeException(), isNull, reason: 'no overflow at ${width.toInt()}dp / ${scale}x');
      final Rect dsh = cell(tester, 'dsh');
      final Rect pi = cell(tester, 'pi');
      final Rect agy = cell(tester, 'agy');
      expect(pi.top, moreOrLessEquals(dsh.top, epsilon: 1), reason: 'still one line');
      expect(agy.top, moreOrLessEquals(dsh.top, epsilon: 1), reason: 'still one line');
      expect(agy.left, greaterThan(pi.left), reason: 'still side by side, never wrapped');

      // No ellipsis anywhere in the header: the labels shrink (FittedBox) instead
      // of losing characters, so the paragraph is never truncated.
      for (final String label in <String>[PiText.engineDsh, PiText.enginePi, AgyText.title]) {
        final RenderParagraph paragraph = tester.renderObject<RenderParagraph>(find.text(label).first);
        expect(
          paragraph.didExceedMaxLines,
          isFalse,
          reason: '「$label」 must not be cut at ${width.toInt()}dp / ${scale}x',
        );
      }
    });
  }

  testWidgets('a cell is a view switch: no engine is started, stopped or flipped', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: true);

    await pick(tester, 'pi');
    expect(find.byType(PiEngineDetail), findsOneWidget);
    await pick(tester, 'agy');
    expect(find.byType(AgyEngineDetail), findsOneWidget);
    await pick(tester, 'dsh');
    expect(find.byType(DshEngineDetail), findsOneWidget);

    expect(_Channel.calls, isEmpty, reason: 'choosing a cell never flips a switch');
    expect(h.runtime.starts, isEmpty);
    expect(h.runtime.stops, 0);
  });

  testWidgets('each engine keeps its own independent controls', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(tester);
    await mode(tester, h.container, dshOn: true, piOn: true);

    // DSH: its own switch and its own capsules, both live from its own state.
    await pick(tester, 'dsh');
    expect(find.byType(Switch), findsOneWidget, reason: 'one detail block at a time, so one switch');
    expect(find.text('启动'), findsOneWidget);

    // Pi: its own switch, its own capsules.
    await pick(tester, 'pi');
    expect(find.byType(Switch), findsOneWidget);
    expect(find.text(PiText.startPi), findsOneWidget);

    // agy: no switch at all — its lifecycle is actions, and both directions stay
    // drawn so a running child can always be stopped.
    await pick(tester, 'agy');
    expect(find.byType(Switch), findsNothing, reason: 'agy has no persisted on/off preference to flip');
    expect(find.text(AgyText.startAgy), findsOneWidget);
    expect(find.text(AgyText.stopAgy), findsOneWidget);
    expect(find.text(AgyText.diagnostics), findsOneWidget);
  });

  testWidgets('an engine that is off keeps its cell instead of moving the row', (WidgetTester tester) async {
    final ({ProviderContainer container, RecordingRuntime runtime}) h = await pump(
      tester,
      phase: RuntimePhase.notInstalled,
    );
    await mode(tester, h.container, dshOn: false, piOn: false);

    // All three cells are still there, greyed by their own state word.
    expect(find.byKey(const ValueKey<String>('engine-cell-dsh')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-pi')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-agy')), findsOneWidget);
    expect(find.text(PiText.engineOff), findsWidgets, reason: 'the state word says so on the cell');
  });

  testWidgets('the shipping Android card shows DSH and agy only', (WidgetTester tester) async {
    final h = await pump(tester, width: 320, piAvailable: false);
    await mode(tester, h.container, dshOn: true, piOn: true);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey<String>('engine-cell-dsh')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-agy')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-pi')), findsNothing);
    expect(find.byType(EngineDelegateNote), findsNothing);
  });

  testWidgets('a narrow phone without Pi (iOS/OHOS) has two cells, not a broken row', (WidgetTester tester) async {
    _phone(tester, width: 320);
    await tester.pumpWidget(
      goldenApp(
        home: const Scaffold(body: SingleChildScrollView(child: EngineTripleSection())),
        brightness: Brightness.light,
        overrides: [
          operatingSystemProvider.overrideWithValue('ios'),
          localRuntimeProvider.overrideWith(
            () => RecordingRuntime(
              LocalRuntimeState(loaded: true, status: const RuntimeStatus(phase: RuntimePhase.running)),
            ),
          ),
          runtimeBridgeProvider.overrideWithValue(FakeBridge()),
        ],
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey<String>('engine-cell-dsh')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-agy')), findsOneWidget);
    expect(
      find.byKey(const ValueKey<String>('engine-cell-pi')),
      findsNothing,
      reason: 'no Pi cell where there is no Pi channel',
    );
  });
}
