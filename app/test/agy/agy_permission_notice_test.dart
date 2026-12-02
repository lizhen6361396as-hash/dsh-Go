// The pinned approval notice above agy's composer, on the page and on its own.
//
// Three things this file has to prove, because all three were real failures before:
//
//  * a request that arrives while the person is reading older rows must stay on screen. The card
//    used to be a row inside the ListView, so scrolling up — or a keyboard on a short thread —
//    could take it out of sight while the agent kept waiting;
//  * two requests must both be counted and each must be answered on its own: the page used to keep
//    one, so the second replaced the first on screen while both were pending inside the agent;
//  * the deadline must be visible (a live countdown, then 「已过期」 with no key), and an expiry
//    must take only the request it names.
//
// Two testing rules learned the hard way on CI, both about not hanging:
//
//  * **no `pumpAndSettle`** — the notice keeps a one-second ticker while something is pending, so
//    "settle" would never come; every wait here is an explicit `pump`;
//  * **no `await close()` in teardown** — the close path waits on a turn settle the fake host never
//    sends, so a teardown would turn an assertion failure into a ten-minute timeout. The controller
//    is disposed instead, which cancels its timers.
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

/// A host that is already running a session, whose `prompt` the test completes itself, and whose
/// `answer` calls are recorded so the test can say which request was answered.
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

/// The notice on its own, with no page under it: for the cases that are about the strip and its
/// sheet rather than about the transcript.
Widget _standalone(AgyController agy, {DateTime Function()? clock}) => testApp(
  Scaffold(
    body: Column(
      children: <Widget>[AgyPermissionNotice(controller: agy, clock: clock)],
    ),
  ),
);

/// A short phone: a few rows are enough to scroll, which is what "reading older rows" means here.
void _shortPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 520 * 2);
  tester.view.padding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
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

/// Tears the tree down without awaiting a stop.
///
/// `close()` waits for the host to settle the turn, which a fake host in these tests never does; a
/// teardown hang would hide the assertion that actually failed.
Future<void> _teardown(WidgetTester tester, AgyController agy) async {
  await tester.pumpWidget(const SizedBox());
  agy.dispose();
}

/// The transcript's own scroll position, by the page's stable key.
///
/// Not `Scrollable.first`: the sheet has a list of its own, and the composer keeps one behind its
/// text field, so "the first scrollable in the tree" is a guess that only holds by accident.
ScrollPosition _list(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: find.byKey(agyTranscriptKey), matching: find.byType(Scrollable)))
    .position;

Future<void> _turn(WidgetTester tester, AgyController agy, _Host host, String text) async {
  agy.beginSend(text);
  await tester.pump();
  host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
  await _settle(tester);
}

/// A thread long enough that the view can sit **inside** its scroll range while reading back.
///
/// The count matters: CI's font metrics make each row shorter than a phone's, and a position derived
/// from a short list (`maxScrollExtent - 200`) goes negative — an out-of-range position is clamped
/// on the next layout, which reads as "the view moved" even though nothing followed the stream.
Future<void> _thread(WidgetTester tester, AgyController agy, _Host host) async {
  for (int i = 0; i < 20; i++) {
    await _turn(tester, agy, host, 'message $i');
  }
}

/// Puts the reader in the middle of the thread and proves the position is real, so the assertions
/// afterwards are about following, not about clamping.
double _readFromMiddle(WidgetTester tester) {
  final ScrollPosition position = _list(tester);
  expect(position.maxScrollExtent, greaterThan(300), reason: 'the thread really scrolls on this viewport');
  final double reading = position.maxScrollExtent / 2;
  position.jumpTo(reading);
  expect(
    position.maxScrollExtent - reading,
    greaterThan(120),
    reason: 'the reader sits inside the range, not past its end',
  );
  return reading;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('two requests arriving while reading older rows stay above the composer', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _thread(tester, agy, host);
    final double reading = _readFromMiddle(tester);

    final int deadline = DateTime.now().millisecondsSinceEpoch + 120000;
    host.emit(_permission('host:1:r1', detail: 'git status', expiresAtMs: deadline));
    host.emit(_permission('host:1:r2', expiresAtMs: deadline));
    await _settle(tester);

    // A prompt is not a new row: the person reading history is not moved.
    expect(
      _list(tester).pixels,
      moreOrLessEquals(reading, epsilon: 1),
      reason: 'a permission must not move the transcript under the reader',
    );

    // ...and the notice is on screen anyway, above the composer, because it is not in the list.
    final Finder label = find.text(AgyText.permissionWaitingMany(2, 'bash'));
    expect(label, findsOneWidget, reason: 'the count is the queue, not the newest request');
    expect(find.text('git status'), findsOneWidget);
    final double noticeTop = tester.getTopLeft(label).dy;
    final double composerTop = tester.getTopLeft(find.byType(Composer)).dy;
    expect(noticeTop, greaterThan(0), reason: 'on screen, not scrolled above it');
    expect(noticeTop, lessThan(composerTop), reason: 'pinned to the composer block');
    // A live countdown, not a frozen one: the exact minute may tick over on a slow runner, so the
    // shape (m:ss) is what is asserted, and only one place draws it.
    final Finder clock = find.byWidgetPredicate(
      (Widget widget) => widget is Text && (widget.data ?? '').contains(RegExp(r'\d+:\d\d')),
    );
    expect(clock, findsOneWidget, reason: 'the deadline is live');
    expect(find.text(AgyText.permissionOverdue), findsNothing, reason: 'a deadline two minutes out is not overdue');

    await _teardown(tester, agy);
  });

  testWidgets('the sheet answers exactly the row tapped, and only that one', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await agy.open();
    await tester.pumpWidget(_standalone(agy));
    final int deadline = DateTime.now().millisecondsSinceEpoch + 120000;
    host.emit(_permission('host:1:r1', expiresAtMs: deadline));
    host.emit(_permission('host:1:r2', detail: 'git status', expiresAtMs: deadline));
    await _settle(tester);

    expect(agy.pendingPermissionCount, 2);
    expect(find.text(AgyText.permissionWaitingMany(2, 'bash')), findsOneWidget);

    await _openSheet(tester);

    expect(find.text(AgyText.permissionSheetTitle), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r2')), findsOneWidget);

    // The key inside r2's own row answers r2 — and only r2.
    final Finder allow = find.descendant(
      of: find.byKey(const ValueKey<String>('agy-permission-host:1:r2')),
      matching: find.text(AgyText.permissionAllowOnce),
    );
    await tester.ensureVisible(allow);
    await tester.pump();
    await tester.tap(allow);
    await _settle(tester);

    expect(host.answers.length, 1);
    expect(host.answers.single.args['requestId'], 'host:1:r2');
    expect(host.answers.single.args['optionId'], 'host:1:r2-allow');
    expect(agy.pendingPermissionCount, 1, reason: 'r1 is still the person to answer');
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r1')), findsOneWidget);
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r2')), findsNothing);

    await _teardown(tester, agy);
  });

  testWidgets('operation review expands only the selected request without answering it', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await agy.open();
    await tester.pumpWidget(_standalone(agy));

    const String command = 'git status --short\ngit diff --stat';
    const String tail = '/some-target-beyond-the-display-limit';
    final String longTitle = 'Inspect ${List<String>.filled(1100, 'a').join()}$tail';
    final AgyJson second = _permission('host:1:r2', title: longTitle, detail: command);
    (second['toolCall'] as AgyJson)['rawInput'] = <String, Object?>{'command': 'raw-input-marker'};
    (second['toolCall'] as AgyJson)['rawOutput'] = 'raw-output-marker';
    (second['options'] as List<AgyJson>).add(
      <String, Object?>{'optionId': 'r2-always', 'kind': 'allow_always', 'label': 'always-option-marker'},
    );
    host.emit(_permission('host:1:r1', title: 'Read file'));
    host.emit(second);
    await _settle(tester);
    expect(find.byType(Dialog), findsNothing);
    await _openSheet(tester);

    final Finder first = find.byKey(const ValueKey<String>('agy-permission-host:1:r1'));
    final Finder row = find.byKey(const ValueKey<String>('agy-permission-host:1:r2'));
    Finder toggle(Finder parent) => find.descendant(
      of: parent,
      matching: find.byWidgetPredicate((Widget widget) => widget is TextButton),
    );
    final Finder multiline = find.descendant(of: row, matching: find.text(command));
    expect(multiline, findsNothing);
    await tester.ensureVisible(toggle(row));
    await tester.pump();
    await tester.tap(toggle(row));
    await tester.pump();

    expect(multiline, findsOneWidget);
    expect(find.descendant(of: first, matching: find.text('Read file')), findsOneWidget);
    expect(find.text('${longTitle.substring(0, 1024)}…'), findsOneWidget);
    expect(find.textContaining(tail), findsNothing);
    expect(find.textContaining('raw-input-marker'), findsNothing);
    expect(find.textContaining('raw-output-marker'), findsNothing);
    expect(find.text('always-option-marker'), findsNothing);
    expect(host.answers, isEmpty);

    await tester.ensureVisible(toggle(row));
    await tester.pump();
    await tester.tap(toggle(row));
    await tester.pump();
    expect(multiline, findsNothing);
    expect(host.answers, isEmpty);

    await tester.ensureVisible(toggle(first));
    await tester.pump();
    await tester.tap(toggle(first));
    await tester.pump();
    expect(find.descendant(of: first, matching: find.text('Read file')), findsNWidgets(2));
    expect(multiline, findsNothing);
    expect(host.answers, isEmpty);

    await _teardown(tester, agy);
  });

  testWidgets('a native title-only request previews its operation before approval', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await agy.open();
    await tester.pumpWidget(_standalone(agy));

    const String title = 'git diff --stat -- packages/app/lib/ui/agy/approval.dart';
    const String id = 'host:1:native';
    final AgyJson event = _permission(id, title: title);
    (event['toolCall'] as AgyJson)['kind'] = 'execute';
    host.emit(event);
    await _settle(tester);
    await _openSheet(tester);

    final Finder row = find.byKey(const ValueKey<String>('agy-permission-host:1:native'));
    final Finder preview = find.descendant(of: row, matching: find.text(title));
    final Finder allow = find.descendant(of: row, matching: find.text(AgyText.permissionAllowOnce));
    expect(preview.hitTestable(), findsOneWidget);
    expect(tester.widget<Text>(preview).maxLines, 2);
    expect(tester.getTopLeft(preview).dy, lessThan(tester.getTopLeft(allow).dy));
    expect(host.answers, isEmpty);

    await _teardown(tester, agy);
  });

  testWidgets('a deadline that passed says so and offers no key', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await agy.open();
    // The host published a deadline a minute out; this view's clock is already past it — the case
    // where the app's own timer has not fired yet but a key would already be a false promise.
    final int deadline = DateTime.now().millisecondsSinceEpoch + 60000;
    final DateTime past = DateTime.fromMillisecondsSinceEpoch(deadline + 1);
    await tester.pumpWidget(_standalone(agy, clock: () => past));
    host.emit(_permission('host:1:r1', expiresAtMs: deadline));
    await _settle(tester);

    expect(find.text(AgyText.permissionOverdue), findsOneWidget, reason: 'the countdown became 「已过期」');

    await _openSheet(tester);

    // The row stays (the host has not said it expired yet) but it offers no key at all: a key that
    // can only fail is worse than no key, so the sentence replaces it.
    expect(
      find.widgetWithText(FilledButton, AgyText.permissionAllowOnce),
      findsNothing,
      reason: 'an expired request must not draw a live allow key',
    );
    expect(find.text(AgyText.permissionExpired), findsOneWidget);
    expect(host.answers, isEmpty, reason: 'an expired request is never answered');

    await _teardown(tester, agy);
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
    final double reading = _readFromMiddle(tester);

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

    await _teardown(tester, agy);
  });
}
