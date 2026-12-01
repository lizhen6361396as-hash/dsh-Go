// agy's page at the two moments it used to be an empty body: the first frame,
// while the host has not answered yet, and the stopped state, when agy is not
// running at all.
//
// The route shape under test is the shell's own (lib/ui/chat/chat_screen.dart,
// the `agyActive` branch): a Scaffold holding the embedded page. The host is a
// fake transport, so the delay is the test's, not the phone's — a slow PRoot
// start is exactly the case that must stay readable.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/agy/agy_engine_strip.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A host that answers what the test says and hangs on one method, which is how
/// "the bridge is still starting" looks from the page.
class _FakeTransport implements AgyTransport {
  _FakeTransport({this.status = const <String, Object?>{'ok': true, 'state': 'stopped'}, this.hangOn});

  final AgyJson status;
  final String? hangOn;

  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final Completer<AgyJson> _hangs = Completer<AgyJson>();

  /// Every method the page asked the host for, in order. The point of the
  /// assertions below: entering the page must never *start* the child, and the
  /// stop key must reach the host as `stop`.
  final List<String> calls = <String>[];

  @override
  Stream<AgyJson> get events => _events.stream;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add(method);
    if (method == hangOn) return _hangs.future;
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(status),
      'newSession' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'sessionId': 'agy-new'}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

/// The shell's container for the page, byte for byte the one chat_screen.dart
/// puts around `AgyChatPage(embedded: true)`.
Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

/// The page's own async start-up (prefs, then `open()`) runs on microtasks.
Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 5; i++) {
    await tester.pump(const Duration(milliseconds: 10));
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the first frame is readable while the host has not answered', (WidgetTester tester) async {
    usePhoneView(tester);
    final _FakeTransport transport = _FakeTransport(hangOn: 'caps');
    await tester.pumpWidget(_shell(AgyChatPage(transport: transport, embedded: true)));
    await _settle(tester);

    // The page is drawn, and says it is waiting: no empty body, no bare backdrop.
    expect(tester.takeException(), isNull);
    expect(find.byType(AgyEngineBar), findsOneWidget, reason: 'one compact line above the composer');
    expect(find.text(AgyText.statusConnecting), findsWidgets, reason: 'header and body both name the wait');
    // Two: the body's own wait spinner and the composer's, which is locked while
    // the host has not answered. Both are the page being honest, so count neither.
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
    expect(find.byType(Composer), findsOneWidget);

    // Attaching reads the host; it never starts it. A page entry that started the
    // child natively would show up here as `start` before the person asked.
    expect(transport.calls.where((String m) => m == 'start'), isEmpty, reason: 'route entry must not start agy');

    // While the child is coming up the live key is 停止: a start in flight that
    // cannot be stopped is the bug this covers.
    expect(find.text(AgyText.stopAgy), findsOneWidget);
    await tester.tap(find.text(AgyText.stopAgy));
    await tester.pump();
    expect(transport.calls, contains('stop'), reason: '停止 reaches the host while connecting');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('agy not running is stated, with the start key in the body', (WidgetTester tester) async {
    usePhoneView(tester);
    // A host that is stopped: attaching reads that state and never starts it.
    final _FakeTransport transport = _FakeTransport(status: const <String, Object?>{'ok': true, 'state': 'stopped'});
    await tester.pumpWidget(_shell(AgyChatPage(transport: transport, embedded: true)));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text(AgyText.statusStopped), findsWidgets, reason: 'header and body');
    expect(find.text(AgyText.emptyTranscript), findsNothing, reason: 'not the "no messages yet" line');
    expect(find.byType(FilledButton), findsOneWidget, reason: "the body's own 启动 agy");
    expect(find.byType(Composer), findsOneWidget);

    // Attach-only: the state came from `caps` + `status`, and nothing was started,
    // stopped or created just by opening the page.
    expect(transport.calls, containsAll(<String>['caps', 'status']));
    expect(
      transport.calls.where((String m) => m == 'start' || m == 'stop' || m == 'newSession'),
      isEmpty,
      reason: 'opening the page changes nothing on the host',
    );

    // The visible 启动 is the person's action, and it is the one that starts.
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(transport.calls, contains('start'), reason: 'the start key is the only path to a native start');

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a healthy page draws no card, and 停止 is still reachable', (WidgetTester tester) async {
    usePhoneView(tester);
    final _FakeTransport transport = _FakeTransport(
      status: const <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 'agy-old'},
    );
    await tester.pumpWidget(_shell(AgyChatPage(transport: transport, embedded: true)));
    await _settle(tester);

    expect(tester.takeException(), isNull);
    expect(find.text(AgyText.statusReady), findsWidgets);
    // The 72dp opaque block is gone: while agy is healthy the engine line draws
    // nothing at all, so the page is the chat's own chrome (header, rows, composer).
    expect(
      tester.getSize(find.byType(AgyEngineBar)).height,
      0,
      reason: 'healthy: no strip between the transcript and the composer',
    );
    expect(find.text(AgyText.diagnostics), findsNothing, reason: 'no controls floating over the chat');

    // Reachable, not merely present: the status pill opens the sheet that owns
    // the session, and 停止 is live there while agy runs.
    await tester.tap(find.text(AgyText.title).first);
    await tester.pumpAndSettle();
    expect(find.text(AgyText.stopAgy), findsOneWidget);
    await tester.tap(find.text(AgyText.stopAgy));
    await tester.pump();
    expect(transport.calls.where((String m) => m == 'stop'), hasLength(1), reason: 'one tap, one stop');
    expect(transport.calls.where((String m) => m == 'start'), isEmpty, reason: 'a running agy is not started again');

    await tester.pumpWidget(const SizedBox());
  });
}
