// A background trip must not answer for the person, and must not retire a live prompt either.
//
// The failure this pins down: leaving the app used to clear the host's option table and the page's
// card, so the request stayed alive inside the agent with a card nobody could tap, and its eventual
// 300-second deadline was reported back as "user denied". The two facts that make the fixed shape
// safe are asserted here:
//
//  * a pause keeps the request — same id, same card, same deadline — and sends nothing;
//  * the **host** refuses any approval while the app is not on screen, so keeping the card adds no
//    authority: a background approval attempt is refused and removes nothing (no hidden approval).
//
// The host side of that gate is `AgyAcpHost.answer()` (`if (!access.inForeground()) return
// notForeground()`); the fake below models exactly that refusal, so the test fails if this page ever
// starts treating "backgrounded" as "answerable" or "cancelled".
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_client/dsh_client.dart' show NoticeChatItem;
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A host that reports a live session and refuses every answer while it is not on screen.
class _Host implements AgyTransport {
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];

  /// The host's own foreground state (`AgyAcpHost.setForeground`), which the plugin drives.
  bool foreground = true;

  Iterable<({String method, AgyJson args})> get answers => calls.where((c) => c.method == 'answer');

  /// The option ids the host actually accepted: an approval that happened, never an attempt.
  final List<Object?> granted = <Object?>[];

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add((method: method, args: arguments));
    if (method == 'answer' && !foreground) {
      return Future<AgyJson>.value(<String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_not_foreground', 'message': 'App 不在前台，不能授权'},
      });
    }
    if (method == 'answer' && arguments['optionId'] != null) granted.add(arguments['optionId']);
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'}),
      'newSession' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'sessionId': 's2'}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async => _events.close();
}

AgyJson _permission(String id, {int expiresInMs = 120000}) => <String, Object?>{
  'type': 'permission',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
  'toolCall': <String, Object?>{'toolCallId': '$id-call', 'title': 'bash'},
  'options': <AgyJson>[
    <String, Object?>{'optionId': '$id-allow', 'kind': 'allow_once'},
    <String, Object?>{'optionId': '$id-deny', 'kind': 'reject_once'},
  ],
  'expiresAtMs': DateTime.now().millisecondsSinceEpoch + expiresInMs,
};

AgyJson _expired(String id) => <String, Object?>{
  'type': 'permission_expired',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
};

Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

void _phone(WidgetTester tester) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 844 * 2);
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// The chain Flutter itself walks, from the detached end to the paused end.
///
/// `handleAppLifecycleStateChanged` is not a free-form setter: Flutter's own `AppLifecycleListener`
/// asserts that a change moves **one step** along this chain, so a test that jumps straight from
/// `paused` to `resumed` fails with `Invalid state transition from AppLifecycleState.paused to
/// AppLifecycleState.resumed`. That is a defect in the test's driving, not in the page, so every
/// change here walks the chain and [_moveTo] is a no-op when it is already where it wants to be.
const List<AppLifecycleState> _lifecycleOrder = <AppLifecycleState>[
  AppLifecycleState.detached,
  AppLifecycleState.resumed,
  AppLifecycleState.inactive,
  AppLifecycleState.hidden,
  AppLifecycleState.paused,
];

void _moveTo(WidgetTester tester, AppLifecycleState target) {
  int from = _lifecycleOrder.indexOf(tester.binding.lifecycleState ?? AppLifecycleState.resumed);
  final int to = _lifecycleOrder.indexOf(target);
  if (from < 0 || to < 0) return;
  while (from != to) {
    from += to > from ? 1 : -1;
    tester.binding.handleAppLifecycleStateChanged(_lifecycleOrder[from]);
  }
}

/// Leaves the binding in the foreground, so a later test in this file does not inherit a paused app.
void _restoreForeground(WidgetTester tester) {
  addTearDown(() => _moveTo(tester, AppLifecycleState.resumed));
}

Future<void> _teardown(WidgetTester tester, AgyController agy) async {
  // Not `await close()`: it waits for a turn settle the fake host never sends.
  await tester.pumpWidget(const SizedBox());
  agy.dispose();
}

List<String> _notices(AgyController agy) =>
    agy.transcript.items.whereType<NoticeChatItem>().map((NoticeChatItem item) => item.text).toList();

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('a pause keeps the request, answers nothing, and it is answerable again on resume', (
    WidgetTester tester,
  ) async {
    _phone(tester);
    _restoreForeground(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    host.emit(_permission('host:1:r1'));
    await _settle(tester);
    expect(find.text(AgyText.permissionReview), findsOneWidget);

    // The app goes to the background: the host says so, and the page hears it.
    host.foreground = false;
    _moveTo(tester, AppLifecycleState.paused);
    await _settle(tester);

    expect(agy.pendingPermissionCount, 1, reason: 'a background trip does not retire the request');
    expect(host.answers, isEmpty, reason: 'nothing is answered on the way out, and nothing is cancelled');
    expect(
      _notices(agy),
      isNot(contains(AgyText.permissionDropped)),
      reason: 'a pause is not a withdrawal; the card leaves with the page, not with the foreground',
    );

    // Backstop: an approval attempted while backgrounded is refused by the host gate, and the
    // refusal removes nothing — the card is still the person's to answer.
    expect(await agy.answerRequest('host:1:r1', 'host:1:r1-allow'), isFalse);
    await _settle(tester);
    expect(agy.pendingPermissionCount, 1, reason: 'a refused background approval removes nothing');
    expect(host.granted, isEmpty, reason: 'nothing was granted behind the person\'s back');

    // The app comes back on screen, but the plugin has not told the host yet: the page is resumed
    // while the host is still backgrounded. Resuming is not permission — the answer is refused.
    _moveTo(tester, AppLifecycleState.resumed);
    await _settle(tester);
    expect(find.text(AgyText.permissionReview), findsOneWidget, reason: 'the strip comes back with it');
    expect(agy.pendingPermissionCount, 1);
    expect(
      await agy.answerRequest('host:1:r1', 'host:1:r1-allow'),
      isFalse,
      reason: 'a resumed page is not a permission; only the host foreground flag is',
    );
    expect(host.granted, isEmpty);

    // The host's foreground lands: now it really is answerable.
    host.foreground = true;
    expect(await agy.answerRequest('host:1:r1', 'host:1:r1-allow'), isTrue);
    expect(host.granted, <Object?>['host:1:r1-allow']);
    expect(agy.pendingPermissionCount, 0);

    await _teardown(tester, agy);
  });

  testWidgets('an expiry that lands after a resume takes its card and leaves no live key', (WidgetTester tester) async {
    _phone(tester);
    _restoreForeground(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    host.emit(_permission('host:1:r1'));
    await _settle(tester);

    // The host's own deadline fired while the app was away; the event reaches the page on resume.
    host.foreground = false;
    _moveTo(tester, AppLifecycleState.paused);
    await _settle(tester);
    host.foreground = true;
    _moveTo(tester, AppLifecycleState.resumed);
    host.emit(_expired('host:1:r1'));
    await _settle(tester);

    expect(agy.pendingPermissionCount, 0, reason: 'the deadline retires it, not the foreground');
    expect(find.text(AgyText.permissionReview), findsNothing);
    expect(_notices(agy), contains(AgyText.permissionExpiredNotice));
    expect(
      _notices(agy),
      isNot(contains(AgyText.permissionCancelledNotice)),
      reason: 'expiry is not a cancellation this app performed',
    );

    // An old id is never relayed, and an expired request is never answered.
    expect(await agy.answerRequest('host:1:r1', 'host:1:r1-allow'), isFalse);
    expect(host.answers, isEmpty, reason: 'a late tap on an expired request must not reach the agent');

    await _teardown(tester, agy);
  });

  testWidgets('a request from a replaced session is neither kept nor answerable', (WidgetTester tester) async {
    _phone(tester);
    _restoreForeground(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    host.emit(_permission('host:1:r1'));
    await _settle(tester);
    expect(agy.pendingPermissionCount, 1);

    expect(await agy.newSession(), isTrue);
    await _settle(tester);

    expect(agy.pendingPermissionCount, 0, reason: 'the old session took its approvals with it');
    expect(agy.sessionId, 's2');
    expect(
      await agy.answerRequest('host:1:r1', 'host:1:r1-allow'),
      isFalse,
      reason: 'an id from the previous session is never replayed into the new one',
    );
    expect(host.answers, isEmpty);

    await _teardown(tester, agy);
  });
}
