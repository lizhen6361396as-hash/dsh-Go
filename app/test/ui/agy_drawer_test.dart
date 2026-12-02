// The drawer's agy list, entered the way a person enters it: the shell's own
// drawer, open, with agy selected as the shown engine.
//
// What this pins, and why each one can break silently:
//  * **one engine per drawer** — with agy shown, the drawer lists agy's
//    conversations and not one DSH row (and offers no way across, because the
//    engine is chosen on the engine page);
//  * **the active row** — the conversation the page is actually on is the one
//    marked current, and it is the only one that shows a running dot;
//  * **reopen** — a row is a real `session/load` on the host, only when the host
//    advertises it and the page is ready; while a turn streams, the switch is
//    refused instead of quietly dropping the turn;
//  * **read-only** — a conversation that cannot be resumed is shown from this
//    device's own copy, under a title that says it cannot be continued. Nothing
//    is started to look at it.
//
//   flutter test test/ui/agy_drawer_test.dart
library;

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_mode.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/connection_state.dart' show activeConnectionProvider;
import 'package:dsh_app/state/drawer_view_state.dart' show DrawerView;
import 'package:dsh_app/state/session_attention_state.dart';
import 'package:dsh_app/state/sessions_state.dart';
import 'package:dsh_app/state/workspaces_state.dart' show WorkspacePrefs;
import 'package:dsh_app/ui/shell/drawer/agy_conversation_list.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:dsh_app/ui/shell/home_shell.dart';
import 'package:dsh_client/dsh_client.dart' show SessionSummary;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart' show ProviderContainer, ProviderScope;
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';
import '../workspace/support.dart' show FakeWorkspaceHost, workspaceOverrides;

/// The list the chat page writes: `[{id, title}]`, newest first.
String _sessionsDoc() => jsonEncode(<Object?>[
  <String, Object?>{'id': 'agy-b', 'title': 'newer question'},
  <String, Object?>{'id': 'agy-a', 'title': 'older question'},
]);

/// The device's copy of what was said, for the read-only view.
String _historyDoc() => jsonEncode(<String, Object?>{
  'v': 1,
  'sessions': <String, Object?>{
    'agy-b': <String, Object?>{
      'title': 'newer question',
      'at': 2000,
      'rows': <Object?>[
        <String, Object?>{'k': 'u', 't': 'newer question'},
        <String, Object?>{'k': 'a', 't': 'newer answer'},
      ],
    },
    'agy-a': <String, Object?>{
      'title': 'older question',
      'at': 1000,
      'rows': <String, Object?>[
        <String, Object?>{'k': 'u', 't': 'older question'},
        <String, Object?>{'k': 'a', 't': 'older answer'},
      ],
    },
  },
});

/// A host that answers what the test says and records every method it is asked
/// for: the drawer's whole contract is "which host call did that press make".
class _Host implements AgyTransport {
  _Host({this.loadSession = true, this.state = 'running', this.sessionId = 'agy-b'});

  final bool loadSession;
  final String state;
  final String sessionId;

  final List<String> calls = <String>[];
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();

  @override
  Stream<AgyJson> get events => _events.stream;

  /// The host's own event stream, for the states a status read does not reach.
  void emit(AgyJson json) {
    if (!_events.isClosed) _events.add(json);
  }

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add(method);
    return switch (method) {
      'caps' => Future<AgyJson>.value(<String, Object?>{'ok': true, 'loadSession': loadSession}),
      'status' => Future<AgyJson>.value(<String, Object?>{
        'ok': true,
        'state': state,
        if (state == 'running') 'sessionId': sessionId,
      }),
      'loadSession' => Future<AgyJson>.value(<String, Object?>{
        'ok': loadSession,
        'sessionId': arguments['sessionId'],
      }),
      'newSession' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'sessionId': 'agy-new'}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async {
    if (!_events.isClosed) await _events.close();
  }

  /// Nothing the drawer does may start, stop or prompt the child.
  void expectNoLifecycle() {
    expect(
      calls.where((String call) => call == 'start' || call == 'stop' || call == 'prompt'),
      isEmpty,
      reason: 'the drawer only opens sessions: ${calls.join(', ')}',
    );
  }
}

/// The shell's agy mode over a controller the test owns — the seam
/// `AgyModeController.controller` opens (`agy_entry_test.dart` uses it too).
class _AgyMode extends AgyModeController {
  _AgyMode(this.injected);

  final AgyController injected;

  @override
  AgyController get controller => injected;

  @override
  bool build() => true;
}

class _FixedPending extends PendingInteractionsController {
  @override
  Map<String, PendingKind> build() => const <String, PendingKind>{};
}

Future<AgyController> _controller(_Host host) async {
  final AgyController controller = AgyController(transport: host);
  await controller.open();
  return controller;
}

/// What this device holds before the drawer opens: agy's own two keys, plus the
/// drawer's view for the local host.
///
/// The drawer view is not decoration: without it the DSH list is still waiting on
/// preferences, and it draws its loading/empty body instead of rows (which is how
/// this test first failed in CI). `drawer_geometry_test.dart` seeds it the same
/// way, and draws its rows from [sampleSessions].
Map<String, Object> _seed() => <String, Object>{
  'agy.sessions': _sessionsDoc(),
  'agy.history.v1': _historyDoc(),
  'drawer.view.local.local': jsonEncode(const DrawerView(loaded: true).toJson()),
};

/// The real drawer, open, over the shell that owns it.
Future<void> _pumpDrawer(
  WidgetTester tester, {
  AgyController? agy,
  List<SessionSummary>? sessions,
  String? current = 's2',
}) async {
  SharedPreferences.setMockInitialValues(_seed());
  usePhoneSurface(tester);
  final List<Override> overrides = <Override>[
    localRuntimeProvider.overrideWith(() => FakeRuntime(const LocalRuntimeState(loaded: true, status: runningStatus))),
    // Real summaries (they carry `updatedAt`, the projection title and the run
    // state the DSH rows draw from), not a hand-built minimum.
    sessionsProvider.overrideWith(() => FakeSessions(sessions ?? sampleSessions())),
    currentSessionProvider.overrideWith(() => FakeCurrentSession(current)),
    pendingInteractionsProvider.overrideWith(_FixedPending.new),
    unreadSessionIdsProvider.overrideWithValue(const <String>{}),
    if (agy != null) agyModeProvider.overrideWith(() => _AgyMode(agy)),
  ];
  await tester.pumpWidget(
    goldenApp(
      brightness: Brightness.light,
      home: HomeShell(chatBuilder: (_) => const SizedBox.expand(), initiallyOpen: true),
      overrides: overrides,
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 600));
}

SessionTile _tile(WidgetTester tester, String id) =>
    tester.widget<SessionTile>(find.byKey(ValueKey<String>('agy-$id')));

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(_seed());
  });

  testWidgets('agy shown: the drawer lists its conversations and no DSH row', (WidgetTester tester) async {
    final _Host host = _Host();
    await _pumpDrawer(tester, agy: await _controller(host));

    expect(find.byType(AgyConversationList), findsOneWidget);
    expect(find.text('newer question'), findsOneWidget);
    expect(find.text('older question'), findsOneWidget);
    // One engine, one list: the DSH conversations are not drawn beside agy's, and
    // there is no row that would switch the shown engine from here.
    expect(find.text('修复登录按钮重复提交'), findsNothing);
    expect(find.text('DSH 对话'), findsNothing);

    // The conversation the page is on is the marked one, and only it.
    expect(_tile(tester, 'agy-b').current, isTrue);
    expect(_tile(tester, 'agy-a').current, isFalse);
    expect(_tile(tester, 'agy-b').running, isFalse, reason: 'ready, not answering');

    host.expectNoLifecycle();
  });

  testWidgets('DSH shown: the drawer is the DSH list, with no agy row', (WidgetTester tester) async {
    // The DSH list is the shell's real one, so this case is drawn against the
    // shell's real fixture: a connected local host that answers `sessions/list`.
    // A hand-built minimum (`sessionsProvider` alone, no drawer view in
    // preferences) does not reach it — the drawer keeps its loading body and the
    // rows never appear, which is how this test failed in CI.
    final FakeWorkspaceHost host = FakeWorkspaceHost();
    for (final SessionSummary session in sampleSessions()) {
      host.seedSession(session.sessionId, session.title ?? '', session.updatedAt, running: session.running);
    }
    host.seedWorkspace('/root/workspace', title: 'default-workspace');
    usePhoneSurface(tester);
    await tester.pumpWidget(
      goldenApp(
        brightness: Brightness.light,
        home: HomeShell(chatBuilder: (_) => const SizedBox.expand(), initiallyOpen: true),
        overrides: <Override>[
          ...workspaceOverrides(host, prefs: const WorkspacePrefs(loaded: true)),
          pendingInteractionsProvider.overrideWith(_FixedPending.new),
          unreadSessionIdsProvider.overrideWithValue(const <String>{}),
        ],
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    final ProviderContainer container = ProviderScope.containerOf(tester.element(find.byType(HomeShell)));
    addTearDown(container.read(activeConnectionProvider).value!.client.close);

    expect(find.byType(AgyConversationList), findsNothing);
    expect(find.text('修复登录按钮重复提交'), findsOneWidget);
    expect(find.text('newer question'), findsNothing);
    expect(find.text('older question'), findsNothing);
  });

  testWidgets('a row is the host session/load — and this device\'s copy when no lines come back', (
    WidgetTester tester,
  ) async {
    final _Host host = _Host();
    final AgyController agy = await _controller(host);
    await _pumpDrawer(tester, agy: agy);

    expect(agy.sessionId, 'agy-b');
    await tester.tap(find.text('older question'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(host.calls, contains('loadSession'));
    expect(agy.sessionId, 'agy-a');
    // Reopening is the official session/load only: no prompt is replayed, and
    // nothing is started or stopped on the way.
    expect(host.calls, isNot(contains('prompt')));
    host.expectNoLifecycle();

    // This host answers `session/load` without replaying the conversation (what
    // the app does today), so the page would land on an empty transcript. The
    // drawer must not let that read as an empty conversation: it says the lines
    // did not come back and shows this device's copy.
    final Finder sheet = find.byKey(const ValueKey<String>('agy-local-record'));
    expect(sheet, findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(AgyText.localRecordReopened)), findsOneWidget);
    expect(find.text('older answer'), findsOneWidget);
  });

  testWidgets('no session/load advertised: the row opens this device\'s copy, read-only', (WidgetTester tester) async {
    final _Host host = _Host(loadSession: false, state: 'stopped');
    final AgyController agy = await _controller(host);
    expect(agy.canLoadSession, isFalse);
    await _pumpDrawer(tester, agy: agy);

    // A stopped agy still lists what this device remembers.
    expect(find.text('older question'), findsOneWidget);
    expect(find.text(AgyText.statusStopped), findsOneWidget);

    await tester.tap(find.text('older question'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final Finder sheet = find.byKey(const ValueKey<String>('agy-local-record'));
    expect(sheet, findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text(AgyText.localRecordTitle)), findsOneWidget);
    // The stored lines are what the person came for...
    expect(find.text('older answer'), findsOneWidget);
    // ...and the sheet says it cannot be continued, and why.
    expect(find.descendant(of: sheet, matching: find.text(AgyText.localRecordNote)), findsOneWidget);
    // Looking at a conversation starts nothing and opens no session.
    expect(host.calls, isNot(contains('loadSession')));
    host.expectNoLifecycle();
  });

  testWidgets('while agy answers, a row refuses the switch instead of dropping the turn', (WidgetTester tester) async {
    final _Host host = _Host();
    final AgyController agy = await _controller(host);
    await _pumpDrawer(tester, agy: agy);

    host.emit(<String, Object?>{'type': 'state', 'state': 'busy', 'sessionId': 'agy-b'});
    await tester.pump();
    await tester.pump();
    expect(agy.phase, AgyPhase.busy);
    // The conversation being answered is the one that shows it is working.
    expect(_tile(tester, 'agy-b').running, isTrue);

    await tester.tap(find.text('older question'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(host.calls, isNot(contains('loadSession')));
    expect(find.text(AgyText.switchWhileBusy), findsOneWidget);
    expect(agy.sessionId, 'agy-b');
    host.expectNoLifecycle();
  });
}
