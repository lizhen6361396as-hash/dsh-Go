// The engine row where the device got stuck: the host's child is alive (`running: true`, no stderr
// at all) but the **session** never opened — `newSession` was refused, timed out or broke.
//
// Two separate facts have to survive that:
//
//  * the **process** is the host's, not the page's: `running` follows `status.state`, so 停止 stays
//    reachable and a failed session can never take away the only control that ends the child;
//  * the **session** failure keeps the host's own code and names the step, so the page says
//    「新建会话失败：…（agy_timeout）」 with the recovery that exists — 停止, or 重试 — instead of
//    claiming 「就绪」 on a page that has nothing to send to.
//
// The tests also pin the two stale answers that used to land on top of a newer act: a `status`
// read that reports `running` after the session failed, and a `newSession` failure that arrives
// after the person already stopped the child.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

AgyJson _newSessionFailure(String code) => <String, Object?>{
  'ok': false,
  'error': <String, Object?>{'code': code, 'message': '不在 Dart 侧复述的主机文案'},
};

/// A host whose child and session are two separate facts, like the real one: `start` raises the
/// child, `stop` lowers it, and `newSession` can fail while both stay exactly as they were.
class _FakeHost implements AgyTransport {
  final List<String> calls = <String>[];
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();

  bool running = false;
  String? hostSession;
  AgyJson newSessionReply = const <String, Object?>{'ok': true, 'sessionId': 's1'};
  Completer<AgyJson>? newSessionPending;
  AgyJson stopReply = const <String, Object?>{'ok': true};

  /// What `start` answers instead of `{ok:true}` — a refusal from another entry, or a slow spawn.
  AgyJson? startReply;
  Completer<AgyJson>? startPending;

  @override
  Stream<AgyJson> get events => _events.stream;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    calls.add(method);
    switch (method) {
      case 'caps':
        return <String, Object?>{'ok': true, 'loadSession': false};
      case 'status':
        return <String, Object?>{
          'ok': true,
          'state': running ? 'running' : 'stopped',
          if (running && hostSession != null) 'sessionId': hostSession,
        };
      case 'start':
        running = true;
        final Completer<AgyJson>? pending = startPending;
        if (pending != null) return pending.future;
        return startReply ?? <String, Object?>{'ok': true};
      case 'stop':
        if (stopReply['ok'] == true) {
          running = false;
          hostSession = null;
        }
        return stopReply;
      case 'newSession':
        final Completer<AgyJson>? pending = newSessionPending;
        if (pending != null) return pending.future;
        return newSessionReply;
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Future<void> dispose() async => _events.close();
}

/// The device's state: child up, no session, `newSession` refused by the host's own vocabulary.
Future<(AgyController, _FakeHost)> _stuck(_FakeHost transport) async {
  transport.newSessionReply = _newSessionFailure('agy_timeout');
  final AgyController controller = AgyController(transport: transport);
  await controller.start();
  return (controller, transport);
}

void main() {
  test('a failed newSession keeps the child up and never claims ready', () async {
    final (AgyController controller, _) = await _stuck(_FakeHost());

    expect(controller.phase, AgyPhase.failed, reason: 'no session, so the page is not usable');
    expect(controller.running, isTrue, reason: 'the host still has a child: 停止 has to be offered');
    expect(controller.processUp, isTrue);
    expect(controller.sessionFailed, isTrue);
    expect(controller.sessionId, isNull);
    expect(controller.canSend, isFalse);
  });

  test('the failure carries the native code and the step, not the generic body', () async {
    final (AgyController controller, _) = await _stuck(_FakeHost());

    expect(controller.error, contains('agy_timeout'));
    expect(controller.error, contains('新建会话失败'));
    expect(controller.error, contains('停止 agy'), reason: 'the recovery is the child the host has');
    expect(controller.error, isNot(AgyText.failedBody), reason: 'that sentence says the child is gone');
  });

  test('a status read after the failure does not turn the page ready', () async {
    final (AgyController controller, _FakeHost transport) = await _stuck(_FakeHost());

    // The engine row reads the host on appearing; the host answers `running` with no session.
    await controller.syncStatus();

    expect(transport.calls, contains('status'));
    expect(controller.phase, AgyPhase.failed, reason: '「就绪」 would be a claim with nothing to send to');
    expect(controller.sessionFailed, isTrue);
    expect(controller.running, isTrue);
    expect(controller.error, contains('agy_timeout'), reason: 'the code survives the read');
  });

  test('stopping still reaches the host after the session failed', () async {
    final (AgyController controller, _FakeHost transport) = await _stuck(_FakeHost());
    expect(controller.running, isTrue);

    await controller.shutdown();

    expect(transport.calls, contains('stop'));
    expect(controller.phase, AgyPhase.stopped);
    expect(controller.running, isFalse);
    expect(controller.sessionFailed, isFalse);
    expect(controller.sessionId, isNull);
    expect(controller.error, isNull);
  });

  test('the retry opens a session instead of starting a second child', () async {
    final (AgyController controller, _FakeHost transport) = await _stuck(_FakeHost());
    transport.newSessionReply = const <String, Object?>{'ok': true, 'sessionId': 's2'};

    await controller.refresh();

    expect(
      transport.calls.where((String m) => m == 'start'),
      hasLength(1),
      reason: 'a second start would be refused as agy_busy and change nothing',
    );
    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 's2');
    expect(controller.sessionFailed, isFalse);
    expect(controller.canSend, isTrue);
    expect(controller.error, isNull);
  });

  test('a start refused as agy_busy still opens the session it did not have', () async {
    // Another entry owns the child: `start` is refused, and the status says `running` with no
    // session. Attaching alone would leave the page on 「就绪」 with nothing to send to — the
    // refusal has to finish where the start would have: by opening a session.
    final _FakeHost transport = _FakeHost()
      ..running = true
      ..startReply = <String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_busy', 'message': 'agy 已经在运行'},
      };
    final AgyController controller = AgyController(transport: transport);

    await controller.start();

    expect(transport.calls.where((String m) => m == 'newSession'), hasLength(1));
    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 's1');
    expect(controller.canSend, isTrue);
  });

  test('a status read during a start does not drop its session half', () async {
    // The engine row reads the host whenever it appears. A read that took a newer token used to
    // cancel a start still inside spawn/handshake: the child came up, `newSession` was never sent,
    // and the row sat on a live child with no session and no stderr — the device's state.
    final _FakeHost transport = _FakeHost()..startPending = Completer<AgyJson>();
    final AgyController controller = AgyController(transport: transport);

    final Future<void> starting = controller.start();
    await Future<void>.delayed(Duration.zero);

    await controller.syncStatus();

    transport.startPending!.complete(<String, Object?>{'ok': true});
    await starting;

    expect(
      transport.calls.where((String m) => m == 'newSession'),
      hasLength(1),
      reason: 'the read must not cancel the act it merely observed',
    );
    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 's1');
    expect(controller.sessionFailed, isFalse);
  });

  test('a session failure that lands after a stop is dropped, not applied', () async {
    final _FakeHost transport = _FakeHost()..newSessionPending = Completer<AgyJson>();
    final AgyController controller = AgyController(transport: transport);

    final Future<void> starting = controller.start();
    await Future<void>.delayed(Duration.zero);
    expect(transport.calls, contains('newSession'));

    // The person stops while the host is still answering the session request.
    await controller.shutdown();
    expect(controller.phase, AgyPhase.stopped);

    transport.newSessionPending!.complete(_newSessionFailure('agy_timeout'));
    await starting;

    expect(controller.phase, AgyPhase.stopped, reason: 'the stop owns the page now');
    expect(controller.sessionFailed, isFalse);
    expect(controller.sessionId, isNull);
    expect(controller.error, isNull);
  });

  test('a stop the host refuses is reported, not swallowed', () async {
    final _FakeHost transport = _FakeHost()
      ..running = true
      ..stopReply = <String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_not_owner', 'message': '当前界面不持有 agy 会话'},
      };
    final AgyController controller = AgyController(transport: transport);
    await controller.syncStatus();
    expect(controller.running, isTrue);

    await controller.shutdown();

    expect(controller.running, isTrue, reason: 'the child is still there');
    expect(controller.phase, AgyPhase.failed);
    expect(controller.error, contains('agy_not_owner'));
  });

  testWidgets('the card and the row keep 停止 live for a failed session', (WidgetTester tester) async {
    usePhoneView(tester);
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _FakeHost transport = _FakeHost()..newSessionReply = _newSessionFailure('agy_timeout');
    await tester.pumpWidget(testApp(
      Scaffold(body: AgyChatPage(transport: transport, embedded: true)),
    ));
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    // The person starts: the child comes up, the session does not.
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    expect(tester.takeException(), isNull);
    expect(find.textContaining('agy_timeout'), findsWidgets, reason: 'the code is on screen');
    expect(find.textContaining('新建会话失败'), findsWidgets);

    // 停止 is the card's, and it is live: one tap, one native stop.
    expect(find.text(AgyText.stopAgy), findsOneWidget);
    await tester.tap(find.text(AgyText.stopAgy));
    await tester.pump();
    expect(transport.calls.where((String m) => m == 'stop'), hasLength(1));

    await tester.pumpWidget(const SizedBox());
  });
}
