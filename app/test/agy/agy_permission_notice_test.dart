// The pinned approval notice above agy's composer, on the page.
//
// Two things this file has to prove, because both were real failures before:
//
//  * a request that arrives while the person is reading older rows must stay on screen.
//    The card used to be a row inside the ListView, so scrolling up — or a keyboard on a
//    short thread — could take it out of sight while the agent kept waiting;
//  * two requests must both be visible and each must be answered on its own. The page
//    used to keep one, so the second replaced the first on screen while both were still
//    pending inside the agent.
//
// It also proves the notices that make a deadline honest: a live countdown, and a row
// that says 「已过期」 instead of offering a key that can only fail.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/agy/agy_permission_notice.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A host that is already running a session, whose `prompt` the test completes itself,
/// and whose `answer` calls are recorded so the test can say which request was answered.
class _Host implements AgyTransport {
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  Completer<AgyJson>? prompt;

  Iterable<({String method, AgyJson args})> get answers => calls.where((c) => c.method == 'answer');

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add((method: method, args: arguments));
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'}),
      'prompt' => (prompt = Completer<AgyJson>()).future,
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async => _events.close();
}

AgyJson _permission(String id, {String title = 'bash', String? detail, int? expiresAtMs}) => <String, Object?>{
  'type': 'permission',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
  'toolCall': <String, Object?>{'toolCallId': '$id-call', 'title': title},
  if (detail != null) 'detail': detail,
  'options': <AgyJson>[
    <String, Object?>{'optionId': '$id-allow', 'kind': 'allow_once'},
    <String, Object?>{'optionId': '$id-deny', 'kind': 'reject_once'},
  ],
  if (expiresAtMs != null) 'expiresAtMs': expiresAtMs,
};

Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

/// A short phone: a few rows are enough to scroll, which is what "reading older rows"
/// means here.
void _shortPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 520 * 2);
  tester.view.padding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  addTearDown(tester.view.reset);
}

/// Opens the sheet and lets its animation finish.
///
/// Not `pumpAndSettle`: the notice keeps a one-second ticker while something is pending, so
/// "settle" would never come.
Future<void> _openSheet(WidgetTester tester) async {
  await tester.tap(find.text(AgyText.permissionReview));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

ScrollPosition _list(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position;

Future<void> _turn(WidgetTester tester, AgyController agy, _Host host, String text) async {
  agy.beginSend(text);
  await tester.pump();
  host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
  await _settle(tester);
}

/// 8 finished turns: the thread really scrolls, so "reading older rows" is a real state.
Future<void> _thread(WidgetTester tester, AgyController agy, _Host host) async {
  for (int i = 0; i < 8; i++) {
    await _turn(tester, agy, host, 'message $i');
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('a request arriving while reading older rows stays above the composer', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _thread(tester, agy, host);

    final ScrollPosition position = _list(tester);
    expect(position.maxScrollExtent, greaterThan(48), reason: 'the thread really scrolls');
    position.jumpTo(position.maxScrollExtent - 200);
    await tester.pump();
    final double reading = position.pixels;

    final int deadline = DateTime.now().millisecondsSinceEpoch + 120000;
    host.emit(_permission('host:1:r1', detail: 'git status', expiresAtMs: deadline));
    await _settle(tester);

    // The reading position is not touched: a prompt is not a new row.
    expect(
      _list(tester).pixels,
      moreOrLessEquals(reading, epsilon: 1),
      reason: 'a permission must not move the transcript under the reader',
    );

    // ...and the notice is on screen anyway, above the composer, because it is not in the
    // list at all.
    final Finder notice = find.text(AgyText.permissionWaitingOne('bash'));
    expect(notice, findsOneWidget);
    expect(find.text('git status'), findsOneWidget);
    final double noticeTop = tester.getTopLeft(notice).dy;
    final double composerTop = tester.getTopLeft(find.byType(Composer)).dy;
    expect(noticeTop, greaterThan(0), reason: 'on screen, not scrolled above it');
    expect(noticeTop, lessThan(composerTop), reason: 'pinned to the composer block');
    expect(find.text(AgyText.permissionLeft('2:00')), findsOneWidget, reason: 'the deadline is live');

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('two requests: the count, and the sheet answers exactly the row tapped', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _thread(tester, agy, host);

    final int deadline = DateTime.now().millisecondsSinceEpoch + 120000;
    host.emit(_permission('host:1:r1', expiresAtMs: deadline));
    host.emit(_permission('host:1:r2', detail: 'git status', expiresAtMs: deadline));
    await _settle(tester);

    expect(agy.pendingPermissionCount, 2);
    expect(find.text(AgyText.permissionWaitingMany(2, 'bash')), findsOneWidget, reason: 'the count is the queue');

    await _openSheet(tester);

    expect(find.text(AgyText.permissionSheetTitle), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r2')), findsOneWidget);

    // The key inside r2's own row answers r2 — and only r2.
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey<String>('agy-permission-host:1:r2')),
        matching: find.text(AgyText.permissionAllowOnce),
      ),
    );
    await _settle(tester);

    expect(host.answers.length, 1);
    expect(host.answers.single.args['requestId'], 'host:1:r2');
    expect(host.answers.single.args['optionId'], 'host:1:r2-allow');
    expect(agy.pendingPermissionCount, 1, reason: 'r1 is still the person to answer');
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r2')), findsNothing);

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('a deadline that passed says so and offers no key', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    final int deadline = DateTime.now().millisecondsSinceEpoch + 60000;
    final DateTime past = DateTime.fromMillisecondsSinceEpoch(deadline + 1);
    await tester.pumpWidget(
      testApp(
        Scaffold(
          body: Column(
            children: <Widget>[AgyPermissionNotice(controller: agy, clock: () => past)],
          ),
        ),
      ),
    );
    await _settle(tester);
    host.emit(_permission('host:1:r1', expiresAtMs: deadline));
    await _settle(tester);

    expect(find.text(AgyText.permissionOverdue), findsOneWidget, reason: 'the countdown became 「已过期」');

    await _openSheet(tester);

    // The row stays (the host has not said it expired yet) but it offers no key at all: a
    // key that can only fail is worse than no key, so the sentence replaces it.
    expect(
      find.widgetWithText(FilledButton, AgyText.permissionAllowOnce),
      findsNothing,
      reason: 'an expired request must not draw a live allow key',
    );
    expect(find.text(AgyText.permissionExpired), findsOneWidget);
    expect(host.answers, isEmpty, reason: 'an expired request is never answered');

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('the host expiry takes the row it names and leaves the reader where they were', (
    WidgetTester tester,
  ) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _thread(tester, agy, host);

    final ScrollPosition position = _list(tester);
    position.jumpTo(position.maxScrollExtent - 200);
    await tester.pump();
    final double reading = position.pixels;

    final int deadline = DateTime.now().millisecondsSinceEpoch + 120000;
    host.emit(_permission('host:1:r1', expiresAtMs: deadline));
    await _settle(tester);
    expect(find.text(AgyText.permissionReview), findsOneWidget);

    host.emit(<String, Object?>{
      'type': 'permission_expired',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'host:1:r1',
    });
    await _settle(tester);

    expect(find.text(AgyText.permissionReview), findsNothing, reason: 'the strip draws nothing with an empty queue');
    expect(agy.pendingPermissionCount, 0);
    expect(
      _list(tester).pixels,
      moreOrLessEquals(reading, epsilon: 1),
      reason: 'a prompt arriving or leaving never moves the reader',
    );

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });
}
