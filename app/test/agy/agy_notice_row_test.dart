// An agy turn's failure must say what happened, not 「本轮出错了」.
//
// The shared `NoticeRow` renders a DSH turn's `failure` object. agy's notices are
// `NoticeChatItem(kind: 'error', text: <safe sentence>)` with no failure, so the
// shared row fell through to its generic line and dropped the sentence — which is
// what the 315028 screenshot showed. This file pins the agy renderer:
//
//   1. the sentence the controller produced is on screen (and the generic one is not);
//   2. 「诊断」 is reachable from the row, and it shows the fixed vocabulary —
//      counts and booleans, never a raw stderr line;
//   3. a row with an empty sentence still says something true.
//
// Run inside the app tree: `flutter test test/agy/agy_notice_row_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/chat/widgets/turn_failure_text.dart' show turnFailureText;
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/agy/agy_notice_row.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A stopped host: sending is refused by the controller itself, which is a real
/// path (a page whose session is gone still lets you type), so the notice it
/// records is the one the person really sees.
class _Host implements AgyTransport {
  _Host({this.status = const <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'}});

  final AgyJson status;
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();

  @override
  Stream<AgyJson> get events => _events.stream;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(status),
      // The turn itself is refused: that is the notice under test.
      'prompt' => Future<AgyJson>.value(const <String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_rejected', 'message': 'agy 拒绝了这次请求'},
      }),
      'diagnostics' => Future<AgyJson>.value(const <String, Object?>{
        'ok': true,
        'agentInstalled': true,
        'running': false,
        'exitCode': 3,
        'stopReason': 'agy_rejected',
      }),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async => _events.close();
}

Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

const Timeout _budget = Timeout(Duration(minutes: 1));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('a refused turn says why, and the generic line is gone', (WidgetTester tester) async {
    usePhoneView(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);

    // The host refuses the turn: the controller records a notice carrying the
    // sentence it decided was safe (never a stderr line). `beginSend` is the page's
    // own path and does not wait for a turn-end event a fake host never sends.
    agy.beginSend('hello');
    await _settle(tester);

    expect(find.byType(AgyErrorNotice), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AgyErrorNotice), matching: find.text('agy 拒绝了这次请求')),
      findsOneWidget,
      reason: 'the sentence the controller produced is drawn on the notice itself',
    );
    expect(
      find.text(turnFailureText(null)),
      findsNothing,
      reason: 'the shared row\'s generic 「本轮出错了」 is exactly what this replaces',
    );

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('the row reaches the fixed-code details, never the raw log', (WidgetTester tester) async {
    usePhoneView(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);
    agy.beginSend('hello');
    await _settle(tester);

    // 「诊断」 sits on the row itself: one tap, and the host's own answer is there.
    await tester.tap(find.descendant(of: find.byType(AgyErrorNotice), matching: find.text(AgyText.diagnostics)));
    await tester.pumpAndSettle();

    expect(find.textContaining('agentInstalled: true'), findsOneWidget);
    expect(find.textContaining('exitCode: 3'), findsOneWidget);
    expect(find.textContaining('stopReason: agy_rejected'), findsOneWidget);
    // A count, not lines: the fixed vocabulary is the whole point.
    expect(find.textContaining('stderr'), findsOneWidget);
    expect(find.textContaining(AgyText.engineAgentPath), findsNothing, reason: 'no argv dump in the sheet');

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);

  testWidgets('an empty sentence still says something true', (WidgetTester tester) async {
    usePhoneView(tester);
    final _Host host = _Host();
    final AgyController agy = AgyController(transport: host);
    await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
    await _settle(tester);

    // The controller's own notice texts are never empty; the renderer still has to
    // handle the case without printing a blank row (`turnFailed` is the fallback).
    agy.transcript.addNotice('error', '');
    agy.notifyListeners();
    await tester.pump();

    expect(find.byType(AgyErrorNotice), findsOneWidget);
    expect(find.text(AgyText.turnFailed), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  }, timeout: _budget);
}
