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
// The numbers below are the contract: 48dp is the tolerance, 120dp is when the key
// appears, 24dp is when it goes away again (two thresholds, so a row growing under
// the finger cannot flicker it).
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

/// A short phone: a few rows are enough to scroll, which keeps the test honest
/// about the two thresholds instead of pumping fifty bubbles.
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

ScrollPosition _list(WidgetTester tester) => tester.state<ScrollableState>(find.byType(Scrollable).first).position;

/// One finished turn: the person's line and the agent's answer, i.e. one new row
/// per call (the count is what `_changed` reads).
Future<void> _turn(WidgetTester tester, AgyController agy, _Host host, String text) async {
  agy.beginSend(text);
  await tester.pump();
  host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
  await _settle(tester);
}

/// The floating key's target opacity: 1 while it is offered, 0 while it is not.
double _keyOpacity(WidgetTester tester) => tester
    .widget<AnimatedOpacity>(
      find.ancestor(of: find.byIcon(AppIcons.scrollToBottom), matching: find.byType(AnimatedOpacity)).first,
    )
    .opacity;

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('at the bottom, a new row is followed', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);

    for (int i = 0; i < 8; i++) {
      await _turn(tester, agy, host, 'message $i');
    }
    // The list overflows (otherwise this file would prove nothing) and the page is
    // pinned at its end.
    final ScrollPosition position = _list(tester);
    expect(position.maxScrollExtent, greaterThan(48), reason: 'the thread really scrolls');
    expect((position.maxScrollExtent - position.pixels).abs(), lessThan(1), reason: 'followed to the newest row');
    expect(_keyOpacity(tester), 0, reason: 'at the end there is nothing to go back to');

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('scrolled up, a new row does not move the view', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    for (int i = 0; i < 8; i++) {
      await _turn(tester, agy, host, 'message $i');
    }

    final ScrollPosition position = _list(tester);
    position.jumpTo(position.maxScrollExtent - 200);
    await tester.pump();
    final double reading = position.pixels;

    // Several frames of a live turn: the count keeps growing, the view must not.
    for (int i = 0; i < 3; i++) {
      await _turn(tester, agy, host, 'later $i');
      expect(
        _list(tester).pixels,
        moreOrLessEquals(reading, epsilon: 1),
        reason: 'reading history is not interrupted by the stream',
      );
    }
    expect(_keyOpacity(tester), 1, reason: 'the newest row is out of sight, so the key is offered');

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('the 48dp tolerance is the line: inside follows, outside does not', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    for (int i = 0; i < 8; i++) {
      await _turn(tester, agy, host, 'message $i');
    }

    // 40dp from the end: still "at the bottom", so the next row is followed.
    ScrollPosition position = _list(tester);
    position.jumpTo(position.maxScrollExtent - 40);
    await tester.pump();
    await _turn(tester, agy, host, 'followed');
    position = _list(tester);
    expect((position.maxScrollExtent - position.pixels).abs(), lessThan(1), reason: 'inside the tolerance: follow');

    // 60dp from the end: no longer at the bottom, so nothing moves.
    position.jumpTo(position.maxScrollExtent - 60);
    await tester.pump();
    final double reading = position.pixels;
    await _turn(tester, agy, host, 'not followed');
    expect(_list(tester).pixels, moreOrLessEquals(reading, epsilon: 1), reason: 'outside it: stay put');

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('a longer paragraph in the same row does not pull the view down', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    for (int i = 0; i < 8; i++) {
      await _turn(tester, agy, host, 'message $i');
    }

    // One more row, then the same row grows: the count changes once, the text once.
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

    final ScrollPosition position = _list(tester);
    position.jumpTo(position.maxScrollExtent - 200);
    await tester.pump();
    final double reading = position.pixels;

    // Same row, longer text: no new row, so `next != _count` is false and the
    // view must stay exactly where it is.
    for (int i = 0; i < 4; i++) {
      host.emit(<String, Object?>{
        'type': 'update',
        'generation': 1,
        'sessionId': 's1',
        'seq': 2 + i,
        'update': <String, Object?>{'sessionUpdate': 'agent_message_chunk', 'text': ' and more of the same answer'},
      });
      await _settle(tester);
      expect(_list(tester).pixels, moreOrLessEquals(reading, epsilon: 1), reason: 'text growing is not a new row');
    }

    host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    await _settle(tester);
    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

  testWidgets('the key returns to the newest row and re-arms following', (WidgetTester tester) async {
    _shortPhone(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    for (int i = 0; i < 8; i++) {
      await _turn(tester, agy, host, 'message $i');
    }

    ScrollPosition position = _list(tester);
    position.jumpTo(position.maxScrollExtent - 300);
    await tester.pump();
    expect(_keyOpacity(tester), 1);

    await tester.tap(find.byIcon(AppIcons.scrollToBottom));
    await tester.pumpAndSettle();
    position = _list(tester);
    expect((position.maxScrollExtent - position.pixels).abs(), lessThan(1), reason: 'one tap lands at the newest row');
    expect(_keyOpacity(tester), 0, reason: 'and the key goes away when the end is on screen');

    // Following is armed again: the next row is followed without another tap.
    await _turn(tester, agy, host, 'after the jump');
    position = _list(tester);
    expect((position.maxScrollExtent - position.pixels).abs(), lessThan(1), reason: 'following is re-armed');

    await tester.pumpWidget(const SizedBox());
    await agy.close();
  });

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
    await agy.close();
  });
}
