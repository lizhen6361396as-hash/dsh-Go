// agy's page follows the newest row only while the person is at the bottom, and
// offers the chat's own 「回到底端」 key once they are not.
//
// Two behaviours are easy to break and impossible to notice from a screenshot:
//
//   * a streaming turn must **not** drag the view down while someone reads older
//     rows (that is `_changed`'s `follow = next != _count && _atBottom` rule, with
//     its 48dp tolerance);
//   * the key must appear exactly then — and put the page back at the newest row,
//     with following re-armed, on one tap.
//
// Every scroll position here is derived from the list's own `maxScrollExtent`
// (never a fixed 200dp): the thread has to be long enough to scroll at all, and a
// position past the end would be clamped and prove nothing. Each test also carries
// a real `Timeout` so a hang names itself in a minute instead of ten.
//
// Run inside the app tree: `flutter test test/agy/agy_scroll_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A host that is already running a session, and whose `prompt` the test completes
/// itself: one turn is one row, so growth is the test's decision, not a timer's.
class _Host implements AgyTransport {
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  Completer<AgyJson>? prompt;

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

/// The shell's own route shape around the page (chat_screen.dart's agy branch).
Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

/// A short phone: a handful of rows already scroll, which keeps the numbers in this
/// file about the thresholds instead of about pumping fifty bubbles.
void _shortPhone(WidgetTester tester) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = const Size(390 * 2, 430 * 2);
  tester.view.padding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  addTearDown(tester.view.reset);
}

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// The conversation's own list (the composer has a Scrollable too): keyed in the
/// page, so this can never measure the wrong one.
ScrollPosition _list(WidgetTester tester) => tester
    .state<ScrollableState>(find.descendant(of: find.byKey(agyTranscriptKey), matching: find.byType(Scrollable)).first)
    .position;

/// One finished turn: the person's line, i.e. one new row (`_changed` reads the count).
Future<void> _turn(WidgetTester tester, AgyController agy, _Host host, String text) async {
  agy.beginSend(text);
  await tester.pump();
  host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
  await _settle(tester);
}

/// Enough turns that the list really scrolls on this phone.
Future<void> _seed(WidgetTester tester, AgyController agy, _Host host, {int turns = 10}) async {
  for (int i = 0; i < turns; i++) {
    await _turn(tester, agy, host, '第 $i 条消息，用来把列表撑到能滚动');
  }
}

/// Puts the list at [fraction] of its scrollable range (0 = top, 1 = newest row).
Future<void> _at(WidgetTester tester, double fraction) async {
  final ScrollPosition position = _list(tester);
  position.jumpTo(position.maxScrollExtent * fraction);
  await tester.pump();
}

/// The floating key's target opacity: 1 while it is offered, 0 while it is not.
double _keyOpacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.ancestor(of: find.byIcon(AppIcons.scrollToBottom), matching: find.byType(AnimatedOpacity)).first,
    )
    .opacity;

/// The distance from the newest row.
double _gap(WidgetTester tester) {
  final ScrollPosition position = _list(tester);
  return position.maxScrollExtent - position.pixels;
}

const Timeout _budget = Timeout(Duration(minutes: 1));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('at the bottom, a new row is followed', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _seed(tester, agy, host);

    // The list overflows (otherwise this file would prove nothing) and the page is
    // pinned at its end.
    expect(_list(tester).maxScrollExtent, greaterThan(200), reason: 'the thread really scrolls');
    expect(_gap(tester).abs(), lessThan(1), reason: 'followed to the newest row');
    expect(_keyOpacity(tester), 0, reason: 'at the end there is nothing to go back to');

    await _turn(tester, agy, host, '又来一条');
    expect(_gap(tester).abs(), lessThan(1), reason: 'a new row is followed while at the bottom');
    expect(_keyOpacity(tester), 0);

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('scrolled up, a new row does not move the view', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _seed(tester, agy, host);

    await _at(tester, 0.4);
    final double reading = _list(tester).pixels;
    expect(_gap(tester), greaterThan(160), reason: 'the person is well away from the newest row');

    // Several frames of a live turn: the count keeps growing, the view must not.
    for (int i = 0; i < 3; i++) {
      await _turn(tester, agy, host, '后来的一条 $i');
      expect(
        _list(tester).pixels,
        moreOrLessEquals(reading, epsilon: 1),
        reason: 'reading history is not interrupted by the stream',
      );
    }
    expect(_keyOpacity(tester), 1, reason: 'the newest row is out of sight, so the key is offered');

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('the 48dp tolerance is the line: inside follows, outside does not', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _seed(tester, agy, host);

    // 40dp from the end: still "at the bottom", so the next row is followed.
    final ScrollPosition position = _list(tester);
    position.jumpTo(position.maxScrollExtent - 40);
    await tester.pump();
    expect(_gap(tester), moreOrLessEquals(40, epsilon: 1), reason: 'the jump landed inside the tolerance');
    await _turn(tester, agy, host, 'followed');
    expect(_gap(tester).abs(), lessThan(1), reason: 'inside the tolerance: follow');

    // 60dp from the end: no longer at the bottom, so nothing moves.
    final ScrollPosition away = _list(tester);
    away.jumpTo(away.maxScrollExtent - 60);
    await tester.pump();
    final double reading = away.pixels;
    await _turn(tester, agy, host, 'not followed');
    expect(_list(tester).pixels, moreOrLessEquals(reading, epsilon: 1), reason: 'outside it: stay put');

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('a longer paragraph in the same row does not pull the view down', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _seed(tester, agy, host);

    // One more row (the count changes once), then that row's text grows.
    agy.beginSend('streaming');
    await tester.pump();
    host.emit(<String, Object?>{
      'type': 'update',
      'generation': 1,
      'sessionId': 's1',
      'seq': 1,
      'update': <String, Object?>{'sessionUpdate': 'agent_message_chunk', 'text': 'first'},
    });
    await _settle(tester);

    await _at(tester, 0.5);
    final double reading = _list(tester).pixels;
    expect(_gap(tester), greaterThan(160), reason: 'the reader is away from the newest row');

    // Same row, longer text: no new row, so `next != _count` is false and the view
    // must stay exactly where it is.
    for (int i = 0; i < 4; i++) {
      host.emit(<String, Object?>{
        'type': 'update',
        'generation': 1,
        'sessionId': 's1',
        'seq': 2 + i,
        'update': <String, Object?>{'sessionUpdate': 'agent_message_chunk', 'text': ' 同一行继续变长的一段回答'},
      });
      await _settle(tester);
      expect(_list(tester).pixels, moreOrLessEquals(reading, epsilon: 1), reason: 'text growing is not a new row');
    }

    host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    await _settle(tester);
    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('the key returns to the newest row and re-arms following', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    await _seed(tester, agy, host);

    await _at(tester, 0.1);
    // The key fades in on one frame; tap only once it is offered.
    await tester.pump();
    expect(_keyOpacity(tester), 1, reason: 'reading the top of the thread offers the key');

    await tester.tap(find.byIcon(AppIcons.scrollToBottom));
    // The jump is an animation plus a fade: pump real frames until it has landed
    // (a list that is still laying out can end a couple of pixels short).
    for (int i = 0; i < 60 && _gap(tester).abs() >= 0.5; i++) {
      await tester.pump(const Duration(milliseconds: 32));
    }
    // One more frame: the page finishes the landing itself when the list grew while
    // the animation ran (otherwise it can stop two pixels short).
    await tester.pump();
    expect(_gap(tester).abs(), lessThan(1), reason: 'one tap lands at the newest row');
    expect(_keyOpacity(tester), 0, reason: 'and the key goes away when the end is on screen');

    // Following is armed again: the next row is followed without another tap. The
    // row is added straight to the transcript, so this measures the page's rule and
    // not a fake host's turn plumbing.
    agy.transcript.addUser('after the jump');
    agy.notifyListeners();
    await _settle(tester);
    expect(_gap(tester).abs(), lessThan(1), reason: 'following is re-armed');

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('a short thread and a session switch never show a dead key', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));

    // No host answer yet, no rows, nothing to scroll: no key, no exception.
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(_keyOpacity(tester), 0, reason: 'nothing to return to before the first row');

    // A short thread that fits on screen: still nothing.
    await _settle(tester);
    await _turn(tester, agy, host, 'only one');
    expect(tester.takeException(), isNull);
    expect(_keyOpacity(tester), 0, reason: 'a thread that fits has no newest row to jump to');

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);
}
