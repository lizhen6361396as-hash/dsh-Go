// SPDX-License-Identifier: AGPL-3.0
// 对话引擎: DSH · agy in one row — and **no Pi at all**.
//
// Pi mode is not part of this build, so this file pins both halves of that:
//
//   1. the card holds exactly two cells (DSH and agy) on one line, inside the
//      对话引擎 section, and survives 320dp at 1.5× without an ellipsis;
//   2. there is no Pi cell, no Pi row, no Pi switch, no 「进入对话」 for a second
//      engine and no delegation line anywhere on the page;
//   3. tapping a cell is a **view** change: no `setEngine`, no runtime start, no
//      stop — DSH keeps its own switch and agy keeps its own lifecycle;
//   4. the DSH switch is the only thing that talks to the phone, and it says
//      `engine: 'dsh'` (never `'pi'`).
//
// Run inside the app tree: `flutter test test/engine/engine_triple_section_test.dart`
library;

import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart' show operatingSystemProvider;
import 'package:dsh_app/state/dsh_engine.dart';
import 'package:dsh_app/state/dsh_engine_text.dart';
import 'package:dsh_app/ui/engine/agy_engine_section.dart';
import 'package:dsh_app/ui/engine/engine_details.dart';
import 'package:dsh_app/ui/engine/engine_triple_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../safe_mode/support.dart';
import '../shell/golden_harness.dart';

/// The mocked `dsh/pi` channel: what it was asked, and nothing it did.
///
/// The Android side keeps this channel name; what it no longer has is a second
/// engine. `pi` is answered the way the phone answers it now — unavailable —
/// so a regression that started asking for it would fail here.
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
      if (engine != 'dsh') {
        return <String, Object?>{
          'result': <String, Object?>{'code': 'engine_unavailable', 'detail': 'Pi mode is not part of this build'},
          'mode': <String, Object?>{'dshOn': false, 'piOn': false},
        };
      }
      return <String, Object?>{
        'result': <String, Object?>{'code': on ? 'engine_started' : 'engine_stopped'},
        'mode': <String, Object?>{'dshOn': on, 'piOn': false},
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
    RuntimePhase phase = RuntimePhase.running,
    String os = 'android',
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
          operatingSystemProvider.overrideWithValue(os),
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
  ///
  /// `piOn` is still on the wire (the Android side keeps the key, always false)
  /// and is deliberately sent as `true` here: a frame that still claims a Pi
  /// engine must not turn one back on in this build.
  Future<void> mode(
    WidgetTester tester,
    ProviderContainer container, {
    required bool dshOn,
    bool piOn = false,
  }) async {
    container.read(dshEngineProvider.notifier).applyModeEvent(<Object?, Object?>{
      'type': 'mode',
      'dshOn': dshOn,
      'piOn': piOn,
      'delegateAvailable': piOn && dshOn,
    });
    await tester.pump();
  }

  /// One engine's header cell, by its key (`engine-cell-dsh|agy`): the detail
  /// block below repeats the same word, so a text finder would sometimes measure
  /// the row instead of the cell.
  Rect cell(WidgetTester tester, String engine) =>
      tester.getRect(find.byKey(ValueKey<String>('engine-cell-$engine')));

  /// Taps one engine's header cell.
  Future<void> pick(WidgetTester tester, String engine) async {
    await tester.tap(find.byKey(ValueKey<String>('engine-cell-$engine')));
    await tester.pump();
  }

  testWidgets('the card is DSH and agy, on one line, with no Pi anywhere', (WidgetTester tester) async {
    final h = await pump(tester);
    await mode(tester, h.container, dshOn: true);

    final Rect dsh = cell(tester, 'dsh');
    final Rect agy = cell(tester, 'agy');
    expect(agy.top, moreOrLessEquals(dsh.top, epsilon: 1), reason: 'DSH and agy share a line');
    expect(agy.left, greaterThan(dsh.left), reason: 'order: DSH · agy');

    // One card, one heading, one agy label.
    expect(find.text(DshEngineText.engineTitle), findsOneWidget);
    expect(find.text(AgyText.title), findsOneWidget, reason: 'one agy label: the cell, not a section + a row');

    // No Pi surface at all.
    expect(find.byKey(const ValueKey<String>('engine-cell-pi')), findsNothing);
    expect(find.text('Pi'), findsNothing);
    expect(find.textContaining('Pi'), findsNothing, reason: 'no Pi row, switch, label or delegation line');

    // The page opens on the engine the chat shows: DSH.
    expect(find.byType(DshEngineDetail), findsOneWidget);
    expect(find.byType(AgyEngineDetail), findsNothing);
    expect(find.byType(Switch), findsOneWidget, reason: 'one detail block at a time, so one switch');
  });

  for (final (double width, double scale) in <(double, double)>[
    (320, 1.0),
    (320, 1.3),
    (320, 1.5),
    (360, 1.5),
    (423, 1.0),
  ]) {
    testWidgets('two cells hold one line at ${width.toInt()}dp / ${scale}x', (WidgetTester tester) async {
      final h = await pump(tester, width: width, textScale: scale);
      await mode(tester, h.container, dshOn: true);

      expect(tester.takeException(), isNull, reason: 'no overflow at ${width.toInt()}dp / ${scale}x');
      final Rect dsh = cell(tester, 'dsh');
      final Rect agy = cell(tester, 'agy');
      expect(agy.top, moreOrLessEquals(dsh.top, epsilon: 1), reason: 'still one line');
      expect(agy.left, greaterThan(dsh.left), reason: 'still side by side, never wrapped');
      expect(dsh.width, moreOrLessEquals(agy.width, epsilon: 1), reason: 'equal cells');

      // No ellipsis anywhere in the header: the labels shrink (FittedBox) instead
      // of losing characters, so the paragraph is never truncated.
      for (final String label in <String>[DshEngineText.engineDsh, AgyText.title]) {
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
    final h = await pump(tester);
    await mode(tester, h.container, dshOn: true);

    await pick(tester, 'agy');
    expect(find.byType(AgyEngineDetail), findsOneWidget);
    await pick(tester, 'dsh');
    expect(find.byType(DshEngineDetail), findsOneWidget);

    expect(_Channel.calls, isEmpty, reason: 'choosing a cell never flips a switch');
    expect(h.runtime.starts, isEmpty);
    expect(h.runtime.stops, 0);
  });

  testWidgets('the DSH switch asks for the dsh engine, and never for pi', (WidgetTester tester) async {
    final h = await pump(tester);
    await mode(tester, h.container, dshOn: false);

    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();

    expect(_Channel.calls, <({String engine, bool on})>[(engine: 'dsh', on: true)]);
    expect(_Channel.calls.every((c) => c.engine == 'dsh'), isTrue);
  });

  testWidgets('a reachable engine is the DSH one, whatever the phone still says about Pi', (
    WidgetTester tester,
  ) async {
    final h = await pump(tester, phase: RuntimePhase.installed);
    // An old readback that still claims Pi is on: nothing on this page may grow a
    // Pi cell or row from it.
    await mode(tester, h.container, dshOn: false, piOn: true);

    expect(find.byKey(const ValueKey<String>('engine-cell-dsh')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-agy')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-pi')), findsNothing);
    expect(find.text(DshEngineText.engineOff), findsWidgets, reason: 'the state word says so on the cell');
  });

  testWidgets('agy keeps its own controls and no switch', (WidgetTester tester) async {
    final h = await pump(tester);
    await mode(tester, h.container, dshOn: true);

    await pick(tester, 'agy');
    expect(find.byType(Switch), findsNothing, reason: 'agy has no persisted on/off preference to flip');
    expect(find.text(AgyText.startAgy), findsOneWidget);
    expect(find.text(AgyText.stopAgy), findsOneWidget);
    expect(find.text(AgyText.diagnostics), findsOneWidget);
  });

  testWidgets('a phone without the engine switch still draws two cells, not a broken row', (
    WidgetTester tester,
  ) async {
    final h = await pump(tester, width: 320, os: 'ios');
    await mode(tester, h.container, dshOn: true);

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey<String>('engine-cell-dsh')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-agy')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('engine-cell-pi')), findsNothing);
  });
}
