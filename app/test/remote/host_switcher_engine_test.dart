// SPDX-License-Identifier: AGPL-3.0
// 切换主机 → 本机 opens into its two engines: 本机 · DSH / 本机 · Pi.
//
// v31 put the engine switch on the engine page, which meant a detour for the one
// thing people do most: "show me the other engine's conversation". 本机 now folds
// out into its engines, and one tap does the whole thing — activate the host,
// switch the engine on when it is off, and make it the conversation the chat page
// shows.
//
// What this file pins:
//
//   * both sub-rows exist under 本机, and the one being shown is marked;
//   * tapping a sub-row enters that engine (and closes the sheet);
//   * an engine that is off is switched on first, and a failed switch says why;
//   * only 本机 grew this: SSH rows have no sub-rows and are not touched;
//   * a platform without Pi has no Pi sub-row.
//
// Run inside the app tree: `flutter test test/remote/host_switcher_engine_test.dart`
library;

import 'dart:ui' show Tristate;

import 'package:dsh_app/pi_mode/engine_mode.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_availability.dart';
import 'package:dsh_app/pi_mode/pi_mode_strings.dart';
import 'package:dsh_app/remote/ssh/ssh_host_config.dart';
import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/android_features.dart' show operatingSystemProvider;
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/agy/agy_mode.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/remote/host_switcher.dart';
import 'package:dsh_app/ui/settings/settings_widgets.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../safe_mode/support.dart';
import '../shell/golden_harness.dart';

/// The test shell: the open button, and the chat page's agy branch when agy is
/// the selected mode.
class _Home extends ConsumerWidget {
  const _Home();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final bool active = ref.watch(agyModeProvider);
    return Stack(
      children: <Widget>[
        if (active)
          AgyChatPage(controller: ref.read(agyModeProvider.notifier).controller, embedded: true)
        else
          const Scaffold(body: SizedBox.expand()),
        Align(
          alignment: Alignment.topRight,
          child: SafeArea(
            child: TextButton(
              onPressed: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => HostSheet(onManage: () {}))),
              child: const Text('open'),
            ),
          ),
        ),
      ],
    );
  }
}

/// The mocked `dsh/pi` channel: records `setEngine`, and refuses when asked.
class _Channel {
  static const MethodChannel channel = MethodChannel('dsh/pi');
  static final List<({String engine, bool on})> setEngine = <({String engine, bool on})>[];

  static void reset() => setEngine.clear();

  static void install(TestDefaultBinaryMessenger messenger) {
    // EventChannel's `listen` call goes through the same channel name.
    messenger.setMockMethodCallHandler(const MethodChannel('dsh/agy_acp/events'), (MethodCall call) async => null);
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      if (call.method != 'setEngine') {
        if (call.method == 'turn') return <String, Object?>{'busy': false};
        return null;
      }
      final Map<Object?, Object?> args = (call.arguments as Map).cast<Object?, Object?>();
      final String engine = args['engine']! as String;
      final bool on = args['on'] == true;
      setEngine.add((engine: engine, on: on));
      return <String, Object?>{
        'result': <String, Object?>{'code': on ? 'engine_started' : 'engine_stopped'},
        'mode': <String, Object?>{'dshOn': engine == 'dsh' ? on : false, 'piOn': engine == 'pi' ? on : false},
      };
    });
  }
}

/// The mocked `dsh/agy_acp` channel: a ready session, so opening the page does
/// not leave a MissingPluginException behind in the test log.
class _AgyChannel {
  static const MethodChannel channel = MethodChannel('dsh/agy_acp');

  static void install(TestDefaultBinaryMessenger messenger) {
    // EventChannel's `listen` call goes through the same channel name.
    messenger.setMockMethodCallHandler(const MethodChannel('dsh/agy_acp/events'), (MethodCall call) async => null);
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      switch (call.method) {
        case 'caps':
          return <String, Object?>{'ok': true, 'available': true};
        case 'start' || 'stop':
          return <String, Object?>{'ok': true};
        case 'status':
          return <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 'agy-test'};
        case 'newSession':
          return <String, Object?>{'ok': true, 'sessionId': 'agy-test'};
        default:
          return <String, Object?>{'ok': true};
      }
    });
  }
}

/// An engine controller with no process behind it.
///
/// The real `setEngine` starts Pi's child (`piMode.open()`) when a switch moves
/// to on, which would open a real connection and leave its timers behind — the
/// sheet only needs to be shown that the switch is asked for *before* the engine
/// is entered, so this records the requests and answers the way the phone would.
class _Engine extends PiEngineController {
  _Engine(this.initial, {this.failCode, this.failDetail});

  final PiEngineState initial;

  /// When set, `setEngine` answers with this failure instead of switching.
  final String? failCode;
  final String? failDetail;

  /// Every `setEngine` the sheet asked for, in order.
  final List<({EngineChoice engine, bool on})> calls = <({EngineChoice engine, bool on})>[];

  @override
  PiEngineState build() => initial;

  @override
  Future<EngineSetResult> setEngine(EngineChoice engine, bool on, {bool confirmBusy = false}) async {
    calls.add((engine: engine, on: on));
    final String? code = failCode;
    if (code != null) {
      // The real controller records the phone's reason and leaves the switches
      // where they were; nothing is entered.
      final String? detail = failDetail;
      if (detail != null) state = state.copyWith(switchError: detail);
      return EngineSetResult(code: code, switches: const EngineSwitches(dshOn: false, piOn: false), detail: detail);
    }
    final bool pi = engine == EngineChoice.pi;
    state = state.copyWith(dshOn: pi ? state.dshOn : on, piOn: pi ? on : state.piOn);
    return EngineSetResult(
      code: on ? EngineSetCode.started : EngineSetCode.stopped,
      switches: EngineSwitches(dshOn: state.dshOn, piOn: state.piOn),
    );
  }
}

/// One saved SSH host, so the remote rows are on screen too.
class _Hosts extends HostsController {
  @override
  HostsState build() => const HostsState(
    loaded: true,
    ssh: <SshHostConfig>[SshHostConfig(id: 'ssh-1', name: '书房', host: '10.0.0.5', user: 'me')],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _Channel.reset();
    _Channel.install(messenger);
    _AgyChannel.install(messenger);
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(_Channel.channel, null);
    messenger.setMockMethodCallHandler(_AgyChannel.channel, null);
  });

  /// Pushes the sheet as a real route (it pops itself when an engine is entered).
  Future<({ProviderContainer container, _Engine engine})> openSheet(
    WidgetTester tester, {
    PiEngineState engine = const PiEngineState(),
    String os = 'android',
    bool piAvailable = true,
    RuntimePhase phase = RuntimePhase.running,
    String? failCode,
    String? failDetail,
  }) async {
    final _Engine controller = _Engine(engine, failCode: failCode, failDetail: failDetail);
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        home: const _Home(),
        brightness: Brightness.light,
        overrides: <Override>[
          if (piAvailable) piModeAvailableProvider.overrideWithValue(true),
          operatingSystemProvider.overrideWithValue(os),
          piEngineProvider.overrideWith(() => controller),
          localRuntimeProvider.overrideWith(
            () => RecordingRuntime(LocalRuntimeState(loaded: true, status: RuntimeStatus(phase: phase))),
          ),
          runtimeBridgeProvider.overrideWithValue(FakeBridge()),
          hostsProvider.overrideWith(_Hosts.new),
        ],
      ),
    );
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    final ProviderContainer container = ProviderScope.containerOf(
      tester.element(find.byType(HostSheet)),
      listen: false,
    );
    return (container: container, engine: controller);
  }

  /// The tile of one engine sub-row.
  Finder engineTile(String label) => find.ancestor(of: find.text(label), matching: find.byType(SettingsTile)).first;

  /// The mark on one engine sub-row (or none).
  Finder engineMark(String label) => find.descendant(of: engineTile(label), matching: find.byIcon(AppIcons.selected));

  /// Every ✓ inside the sheet — the count is the thing that was wrong in 315029.
  Finder sheetMark() => find.descendant(of: find.byType(HostSheet), matching: find.byIcon(AppIcons.selected));

  /// The 本机 host row, by the key it puts on its Semantics.
  final Finder localRow = find.byKey(const ValueKey('host-row-local-local'));

  testWidgets('本机 opens into its two engines, with the one in use marked', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true),
    );
    final ProviderContainer container = h.container;

    expect(find.text('本机 · DSH'), findsOneWidget);
    expect(find.text('本机 · Pi'), findsOneWidget);
    // The mark means "this is what the chat page shows, on this host".
    expect(engineMark('本机 · DSH'), findsOneWidget);
    expect(engineMark('本机 · Pi'), findsNothing);
    expect(container.read(activeHostProvider).isLocal, isTrue);
    // …and it is the *only* mark: the unfolded 本机 row is a heading over its
    // engines, so it keeps its chevron and its live state but not a second ✓.
    expect(
      find.descendant(of: localRow, matching: find.byIcon(AppIcons.selected)),
      findsNothing,
      reason: 'the parent row must not repeat the child’s mark',
    );
    expect(sheetMark(), findsOneWidget, reason: 'one destination, one ✓');

    // agy is the third row of the same group, under Pi, and it never carries the
    // 「未开启」 badge: it has no switch to be off (its lifecycle is actions).
    expect(find.text('本机 · agy'), findsOneWidget);
    final double dshTop = tester.getRect(engineTile('本机 · DSH')).top;
    final double piTop = tester.getRect(engineTile('本机 · Pi')).top;
    final double agyTop = tester.getRect(engineTile('本机 · agy')).top;
    expect(piTop, greaterThan(dshTop));
    expect(agyTop, greaterThan(piTop), reason: 'one list of three engines, in order');
    expect(
      find.descendant(of: engineTile('本机 · agy'), matching: find.text(PiText.engineNotOn)),
      findsNothing,
      reason: 'agy is not an on/off engine',
    );
  });

  testWidgets('拿折叠的本机换一个勾：收回时主机行带勾，展开后勾回到引擎子行', (WidgetTester tester) async {
    final semantics = tester.ensureSemantics();
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true),
    );
    expect(h.container.read(activeHostProvider).isLocal, isTrue);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('engine-row-dsh'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    expect(tester.getSemantics(localRow).flagsCollection.isSelected, Tristate.isFalse);

    // Folded: 本机 itself is the destination, so it is the one mark.
    await tester.tap(find.text('本机'));
    await tester.pumpAndSettle();
    expect(find.text('本机 · DSH'), findsNothing, reason: 'the engines folded away');
    expect(find.descendant(of: localRow, matching: find.byIcon(AppIcons.selected)), findsOneWidget);
    expect(sheetMark(), findsOneWidget, reason: 'still exactly one');
    expect(tester.getSemantics(localRow).flagsCollection.isSelected, Tristate.isTrue);

    // Unfolded again: the mark belongs to the engine row, not to both.
    await tester.tap(find.text('本机'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: localRow, matching: find.byIcon(AppIcons.selected)), findsNothing);
    expect(engineMark('本机 · DSH'), findsOneWidget);
    expect(sheetMark(), findsOneWidget, reason: 'still exactly one');
    expect(tester.getSemantics(localRow).flagsCollection.isSelected, Tristate.isFalse);
    expect(
      tester.getSemantics(find.byKey(const ValueKey('engine-row-dsh'))).flagsCollection.isSelected,
      Tristate.isTrue,
    );
    // The host choice itself never changed.
    expect(h.container.read(activeHostProvider).isLocal, isTrue);
    semantics.dispose();
  });

  testWidgets('agy 页在前时只有 agy 带勾，DSH/Pi 的开关态和运行态照旧', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true),
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · agy'));
    await tester.pumpAndSettle();
    expect(container.read(agyModeProvider), isTrue);
    // agy is a view, not an engine switch: the chat page's engine is untouched.
    expect(container.read(piEngineProvider).shown, ChatEngine.dsh);

    // Reopen the sheet with the agy page behind it — the 315029 case.
    await tester.tap(find.text('open').first);
    await tester.pumpAndSettle();

    expect(sheetMark(), findsOneWidget, reason: 'agy on screen = one ✓, never two');
    expect(engineMark('本机 · agy'), findsOneWidget);
    expect(engineMark('本机 · DSH'), findsNothing, reason: 'DSH is not the page being shown');
    expect(engineMark('本机 · Pi'), findsNothing);
    expect(
      find.descendant(of: localRow, matching: find.byIcon(AppIcons.selected)),
      findsNothing,
      reason: 'the unfolded 本机 row never carries a second mark',
    );

    // Running state is what the phone reports, unchanged by any of this.
    expect(container.read(piEngineProvider).dshOn, isTrue);
    expect(container.read(piEngineProvider).piOn, isFalse);
    expect(find.descendant(of: engineTile('本机 · Pi'), matching: find.text(PiText.engineNotOn)), findsOneWidget);
    expect(_Channel.setEngine, isEmpty, reason: 'marking a page starts and stops nothing');
  });

  testWidgets('an engine that is off says so', (WidgetTester tester) async {
    await openSheet(tester, engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true));
    // Pi is off: its sub-row carries the badge, the DSH one does not.
    expect(find.descendant(of: engineTile('本机 · Pi'), matching: find.text(PiText.engineNotOn)), findsOneWidget);
    expect(find.descendant(of: engineTile('本机 · DSH'), matching: find.text(PiText.engineNotOn)), findsNothing);
  });

  testWidgets('本机 · Pi enters Pi and closes the sheet', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true, piOn: true),
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · Pi'));
    await tester.pumpAndSettle();

    expect(container.read(piEngineProvider).shown, ChatEngine.pi);
    expect(container.read(activeHostProvider).isLocal, isTrue);
    expect(find.byType(HostSheet), findsNothing, reason: 'entering an engine is the end of the sheet');
    // Pi was already on: entering it is a UI choice, not a switch.
    expect(_Channel.setEngine, isEmpty);
  });

  testWidgets('本机 · DSH enters DSH', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.pi, dshOn: true, piOn: true),
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · DSH'));
    await tester.pumpAndSettle();

    expect(container.read(piEngineProvider).shown, ChatEngine.dsh);
    expect(find.byType(HostSheet), findsNothing);
    expect(_Channel.setEngine, isEmpty);
  });

  testWidgets('an engine that is off is switched on before entering', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh),
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · Pi'));
    await tester.pumpAndSettle();

    // The switch comes first, then the engine is entered — and the sheet is done.
    expect(h.engine.calls, <({EngineChoice engine, bool on})>[(engine: EngineChoice.pi, on: true)]);
    expect(container.read(piEngineProvider).shown, ChatEngine.pi);
    expect(find.byType(HostSheet), findsNothing);
    // No real process was started: the switch is the sheet's whole business.
    expect(_Channel.setEngine, isEmpty);
  });

  testWidgets('a switch that fails says why and keeps the sheet open', (WidgetTester tester) async {
    const String reason = 'Pi 的进程起不来（exit 1）';
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh),
      failCode: EngineSetCode.startFailed,
      failDetail: reason,
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · Pi'));
    await tester.pumpAndSettle();

    expect(find.byType(HostSheet), findsOneWidget, reason: 'nothing was entered');
    expect(container.read(piEngineProvider).shown, ChatEngine.dsh);
    // The reason is *in the sheet*, under the two rows — not a SnackBar that
    // slides away while the person is still choosing. v31's rule holds: the
    // phone's own words, and nothing at all when it gave none.
    expect(find.text(reason), findsOneWidget);
  });

  testWidgets('the shipping Android host menu offers DSH and agy only', (WidgetTester tester) async {
    await openSheet(
      tester,
      piAvailable: false,
      engine: const PiEngineState(shown: ChatEngine.pi, dshOn: true, piOn: true),
    );
    expect(engineMark('本机 · DSH'), findsOneWidget);
    expect(find.text('本机 · agy'), findsOneWidget);
    expect(find.text('本机 · Pi'), findsNothing);
    expect(sheetMark(), findsOneWidget);
  });

  testWidgets('a platform without Pi has no Pi sub-row', (WidgetTester tester) async {
    await openSheet(
      tester,
      os: 'ios',
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true),
    );
    expect(find.text('本机 · DSH'), findsOneWidget);
    expect(find.text('本机 · Pi'), findsNothing);
  });

  testWidgets('本机 · agy becomes the shell mode, and choosing Pi leaves it', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true, piOn: true),
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · agy'));
    await tester.pumpAndSettle();

    expect(container.read(agyModeProvider), isTrue, reason: 'the row selects the mode, not a route');
    expect(find.byType(AgyChatPage), findsOneWidget);
    expect(find.byType(HostSheet), findsNothing);
    expect(container.read(piEngineProvider).shown, ChatEngine.dsh, reason: 'agy is not an engine switch');
    expect(h.engine.calls, isEmpty);

    // Leave through the same place: 切换主机 → 本机 · Pi.
    await tester.tap(find.text('open').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('本机 · Pi'));
    await tester.pumpAndSettle();

    expect(container.read(agyModeProvider), isFalse);
    expect(container.read(piEngineProvider).shown, ChatEngine.pi);
    expect(find.byType(AgyChatPage), findsNothing);
    expect(find.byType(HostSheet), findsNothing);
    expect(container.read(activeHostProvider).isLocal, isTrue);
  });

  testWidgets('leaving agy keeps the session and says so when the sheet reopens', (WidgetTester tester) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh, dshOn: true),
    );
    final ProviderContainer container = h.container;

    await tester.tap(find.text('本机 · agy'));
    await tester.pumpAndSettle();
    container.read(agyModeProvider.notifier).leave();
    await tester.pumpAndSettle();

    await tester.tap(find.text('open').first);
    await tester.pumpAndSettle();
    expect(find.text(AgyText.continued), findsOneWidget);
    // Selecting agy again reuses the same controller/session; no second start.
    await tester.tap(find.text('本机 · agy'));
    await tester.pumpAndSettle();
    expect(container.read(agyModeProvider), isTrue);
  });

  testWidgets('SSH rows are untouched: no sub-rows, and entering an engine leaves them alone', (
    WidgetTester tester,
  ) async {
    final ({ProviderContainer container, _Engine engine}) h = await openSheet(
      tester,
      engine: const PiEngineState(shown: ChatEngine.dsh),
    );
    final ProviderContainer container = h.container;
    expect(find.text('书房'), findsOneWidget, reason: 'the saved SSH host is still one plain row');
    // The engine sub-rows are separate tiles under 本机, never children of a
    // remote row: exactly three of them exist, and the SSH tile has none.
    final Finder sshTile = find.ancestor(of: find.text('书房'), matching: find.byType(SettingsTile)).first;
    expect(find.descendant(of: sshTile, matching: find.byType(SettingsTile)), findsNothing);
    expect(find.text('本机 · DSH'), findsOneWidget);
    expect(find.text('本机 · Pi'), findsOneWidget);
    expect(find.text('本机 · agy'), findsOneWidget);

    await tester.tap(find.text('本机 · Pi'));
    await tester.pumpAndSettle();

    expect(container.read(hostsProvider).ssh.map((SshHostConfig h) => h.id), <String>['ssh-1']);
    expect(container.read(activeHostProvider).isLocal, isTrue);
  });
}
