// Concurrent permission requests, on the controller: every id kept, every answer exact.
//
// The old contract was one card, so a second `permission` event replaced the first on
// screen while the agent kept waiting on both; a tap could then only answer the one that
// happened to be visible. These tests pin the replacement contract: a queue keyed by the
// host's request id, one answer per id, expiry and closure that take only what they name,
// and lifecycle acts (stop / new session / detach) that empty the queue and say so.
//
// They also pin what must NOT change: only one-time options are ever relayed, nothing is
// granted on its own, and a refusal for a fixable reason puts the request back where the
// person saw it — not at the end, and not silently.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_client/dsh_client.dart' show NoticeChatItem;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A host that answers what the test says and streams what the test emits.
class _Host implements AgyTransport {
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  final Map<String, AgyJson> replies = <String, AgyJson>{};

  bool running = false;
  String? hostSession;

  /// The turn's own call, left open: a pending approval always belongs to a turn in flight, so a
  /// test that drives the stop path has to have one open.
  Completer<AgyJson>? prompt;

  /// What the channel throws for `answer`, for the "not an approval" cases.
  PlatformException? failAnswer;

  /// Request ids whose cancel-answer the host refuses with a fixable code, so a test can make
  /// one cancellation land and another be refused.
  final Set<String> refuseAnswerFor = <String>{};

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  Iterable<({String method, AgyJson args})> get answers => calls.where((c) => c.method == 'answer');

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    calls.add((method: method, args: arguments));
    if (method == 'prompt') return (prompt = Completer<AgyJson>()).future;
    if (method == 'answer') {
      if (failAnswer != null) throw failAnswer!;
      if (refuseAnswerFor.contains(arguments['requestId'])) {
        return <String, Object?>{
          'ok': false,
          'error': <String, Object?>{'code': 'agy_io', 'message': 'busy'},
        };
      }
    }
    if (method == 'stop') {
      running = false;
      hostSession = null;
    }
    if (method == 'start') running = true;
    if (replies.containsKey(method)) return replies[method]!;
    if (method == 'status') {
      return <String, Object?>{
        'ok': true,
        'state': running ? 'running' : 'stopped',
        if (running && hostSession != null) 'sessionId': hostSession,
      };
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Future<void> dispose() async => _events.close();
}

AgyJson _permission(
  String id, {
  String title = 'bash',
  String? detail,
  String? toolCallId,
  List<AgyJson>? options,
  int? expiresAtMs,
}) => <String, Object?>{
  'type': 'permission',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
  'toolCall': <String, Object?>{'toolCallId': toolCallId, 'title': title},
  if (detail != null) 'detail': detail,
  'options':
      options ??
      <AgyJson>[
        <String, Object?>{'optionId': '$id-allow', 'kind': 'allow_once'},
        <String, Object?>{'optionId': '$id-deny', 'kind': 'reject_once'},
      ],
  if (expiresAtMs != null) 'expiresAtMs': expiresAtMs,
};

AgyJson _expired(String id) => <String, Object?>{
  'type': 'permission_expired',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
};

List<String> _ids(AgyController controller) =>
    controller.pendingPermissions.map((AgyPermissionEvent request) => request.requestId).toList();

List<String> _notices(AgyController controller) =>
    controller.transcript.items.whereType<NoticeChatItem>().map((NoticeChatItem item) => item.text).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<AgyController> started(_Host host) async {
    host.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1, 'loadSession': true},
      'newSession': <String, Object?>{'ok': true, 'sessionId': 's1'},
    });
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    await controller.start();
    return controller;
  }

  test('two requests are both kept, oldest first', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);

    host.emit(_permission('host:1:r1', toolCallId: 't1'));
    host.emit(_permission('host:1:r2', detail: 'git status', toolCallId: 't2'));
    await Future<void>.delayed(Duration.zero);

    expect(_ids(controller), <String>['host:1:r1', 'host:1:r2']);
    expect(controller.pendingPermissionCount, 2);
    expect(controller.hasPendingPermission, isTrue);
    expect(
      controller.permission?.requestId,
      'host:1:r1',
      reason: 'the legacy single card reads the request that has waited longest',
    );
    expect(host.answers, isEmpty, reason: 'nothing is answered, granted or cancelled on its own');
  });

  test('answering one request names that id and leaves the other alone', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2', detail: 'git status'));
    await Future<void>.delayed(Duration.zero);

    expect(await controller.answerRequest('host:1:r2', 'host:1:r2-allow'), isTrue);

    final ({String method, AgyJson args}) answer = host.answers.last;
    expect(answer.args['requestId'], 'host:1:r2');
    expect(answer.args['optionId'], 'host:1:r2-allow');
    expect(answer.args['generation'], 1);
    expect(_ids(controller), <String>['host:1:r1'], reason: 'exactly one request left the queue');
  });

  test('an expiry takes only the request it names, and says so once', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    host.emit(_expired('host:1:r0'));
    await Future<void>.delayed(Duration.zero);
    expect(_ids(controller), <String>['host:1:r1', 'host:1:r2'], reason: 'an id we never held changes nothing');
    expect(_notices(controller), isEmpty);

    host.emit(_expired('host:1:r1'));
    await Future<void>.delayed(Duration.zero);
    expect(_ids(controller), <String>['host:1:r2'], reason: 'the other one is still the person\'s to answer');
    expect(_notices(controller), <String>[AgyText.permissionExpiredNotice]);
  });

  test('a request whose deadline already passed is never shown', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);

    host.emit(_permission('host:1:r1', expiresAtMs: DateTime.now().millisecondsSinceEpoch - 1));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    expect(_ids(controller), <String>['host:1:r2']);
    expect(controller.transcript.items.whereType<NoticeChatItem>(), isEmpty);
  });

  test('a tap for an id that is no longer pending is not relayed', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    await Future<void>.delayed(Duration.zero);

    expect(await controller.answerRequest('host:1:gone', 'host:1:r1-allow'), isFalse);
    expect(await controller.answerRequest('host:1:r1', ''), isFalse);
    expect(host.answers, isEmpty);
    expect(_ids(controller), <String>['host:1:r1']);
  });

  test('allow_always is never relayed, and the request stays pending', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(
      _permission(
        'host:1:r1',
        options: <AgyJson>[
          <String, Object?>{'optionId': 'always', 'kind': 'allow_always'},
        ],
      ),
    );
    await Future<void>.delayed(Duration.zero);

    expect(await controller.answerRequest('host:1:r1', 'always'), isFalse);
    expect(host.answers, isEmpty, reason: 'a durable grant is a policy change this page never makes');
    expect(_ids(controller), <String>['host:1:r1']);
  });

  test('a fixable refusal puts that request back where it was', () async {
    final _Host host = _Host();
    host.replies['answer'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_io', 'message': 'busy'},
    };
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    host.emit(_permission('host:1:r3'));
    await Future<void>.delayed(Duration.zero);

    expect(await controller.answerRequest('host:1:r2', 'host:1:r2-allow'), isFalse);

    expect(_ids(controller), <String>[
      'host:1:r1',
      'host:1:r2',
      'host:1:r3',
    ], reason: 'the person still owns that prompt, and it keeps its place');
  });

  test('a terminal refusal drops that request for good', () async {
    final _Host host = _Host();
    host.replies['answer'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_permission_stale', 'message': 'stale'},
    };
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    expect(await controller.answerRequest('host:1:r1', 'host:1:r1-allow'), isFalse);

    expect(_ids(controller), <String>['host:1:r2'], reason: 'a dead request must not offer a dead button');
    expect(_notices(controller), contains(AgyText.permissionExpiredNotice));
  });

  test('an acknowledged stop then cancels each request, one acknowledgment at a time', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    expect(controller.beginSend('run it'), isTrue, reason: 'an approval only exists inside a turn');
    await Future<void>.delayed(Duration.zero);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    await controller.cancel();
    await pumpEventQueue();

    expect(controller.pendingPermissions, isEmpty);
    expect(host.answers.map((answer) => '${answer.args['requestId']}/${answer.args['optionId']}').toList(), <String>[
      'host:1:r1/null',
      'host:1:r2/null',
    ], reason: 'a null option id is the host local cancel, never an allow');
    expect(_notices(controller), contains(AgyText.permissionCancelledNotice));
  });

  test('a refused stop leaves the approvals alone and claims nothing', () async {
    final _Host host = _Host();
    host.replies['cancel'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_busy', 'message': 'busy'},
    };
    final AgyController controller = await started(host);
    expect(controller.beginSend('run it'), isTrue, reason: 'an approval only exists inside a turn');
    await Future<void>.delayed(Duration.zero);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    await controller.cancel();
    await pumpEventQueue();

    expect(_ids(controller), <String>['host:1:r1', 'host:1:r2'], reason: 'the turn is still running');
    expect(host.answers, isEmpty, reason: 'nothing was cancelled on the wire either');
    expect(
      _notices(controller),
      isNot(contains(AgyText.permissionCancelledNotice)),
      reason: 'a stop the host refused is not a stopped turn',
    );
  });

  test('a cancel-answer the host refuses keeps that card, and no notice is claimed', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    expect(controller.beginSend('run it'), isTrue, reason: 'an approval only exists inside a turn');
    await Future<void>.delayed(Duration.zero);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    // The stop is acknowledged, but the cancellation of r2 is refused: that card must survive.
    host.refuseAnswerFor.add('host:1:r2');
    await controller.cancel();
    await pumpEventQueue();

    expect(_ids(controller), <String>['host:1:r2'], reason: 'a refused cancellation hides nothing');
    expect(host.answers.length, 2, reason: 'both were tried, only the acknowledged one left');
    expect(
      _notices(controller),
      isNot(contains(AgyText.permissionCancelledNotice)),
      reason: 'not every card went, so the page must not say they did',
    );
  });

  test('a refused new session keeps the pending approvals', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    await Future<void>.delayed(Duration.zero);
    // Only the second switch is refused; the start above already opened `s1`.
    host.replies['newSession'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_io', 'message': 'busy'},
    };

    expect(await controller.newSession(), isFalse);

    expect(_ids(controller), <String>['host:1:r1'], reason: 'the old session is still the one on screen');
    expect(_notices(controller), isNot(contains(AgyText.permissionSessionChangedNotice)));
  });

  test('a stop the host refuses keeps the approvals', () async {
    final _Host host = _Host();
    host.replies['stop'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_not_owner', 'message': 'not owner'},
    };
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    await Future<void>.delayed(Duration.zero);

    await controller.shutdown();
    await pumpEventQueue();

    expect(_ids(controller), <String>['host:1:r1'], reason: 'a child that is still up still owns its prompt');
  });

  test('a new session starts with an empty queue and says why', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    await Future<void>.delayed(Duration.zero);

    await controller.newSession();

    expect(controller.pendingPermissions, isEmpty);
    expect(_notices(controller), contains(AgyText.permissionSessionChangedNotice));
    expect(host.answers, isEmpty, reason: 'the host cancels its own permission table on newSession');
  });

  test('a surface that is already gone drops its cards without claiming a cancellation', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    // The detached-page path, not the background one: a background trip keeps its cards.
    controller.dropPendingPermission();

    expect(controller.pendingPermissions, isEmpty);
    expect(host.answers, isEmpty, reason: 'a local drop writes nothing to the agent');
    expect(_notices(controller), contains(AgyText.permissionDropped));
    expect(
      _notices(controller),
      isNot(contains(AgyText.permissionCancelledNotice)),
      reason: 'nothing was cancelled on the wire, so nothing may say it was',
    );
  });

  test('leaving the page cancels every pending request on the wire', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    controller.cancelPendingPermission();
    await pumpEventQueue();

    expect(controller.pendingPermissions, isEmpty);
    expect(host.answers.length, 2);
    expect(host.answers.every((answer) => answer.args['optionId'] == null), isTrue);
  });

  test('a duplicate event for one id neither reorders the queue nor touches the other', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1', title: 'bash'));
    host.emit(_permission('host:1:r2', detail: 'git status'));
    await Future<void>.delayed(Duration.zero);

    // The host re-publishes r1 (a re-announcement, not a new request) with a longer title.
    host.emit(_permission('host:1:r1', title: 'bash with a longer label'));
    await Future<void>.delayed(Duration.zero);

    expect(_ids(controller), <String>['host:1:r1', 'host:1:r2'], reason: 'a duplicate may not jump the queue');
    expect(controller.pendingPermissionCount, 2, reason: 'the duplicate did not become a second card');
    expect(controller.pendingPermissions[1].detail, 'git status', reason: 'r2 was not overwritten');
    expect(controller.pendingPermissions[0].toolName, 'bash with a longer label');
  });

  test('a failure for A answers nothing and removes nothing', () async {
    final _Host host = _Host();
    host.replies['answer'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_not_foreground', 'message': 'not foreground'},
    };
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    await controller.answerRequest('host:1:r1', 'host:1:r1-allow');
    await Future<void>.delayed(Duration.zero);

    expect(host.answers.length, 1, reason: 'exactly one request was ever sent');
    expect(host.answers.single.args['requestId'], 'host:1:r1');
    // `agy_not_foreground` is **not** terminal: the host refuses that answer with its foreground
    // gate without writing anything to the agent, so A is neither answered nor cancelled and goes
    // back where the person saw it. Only a code that proves the request is gone may drop a card —
    // otherwise the page could say 「已取消」 about a prompt the agent is still blocked on.
    expect(_ids(controller), <String>[
      'host:1:r1',
      'host:1:r2',
    ], reason: 'a foreground refusal answers nothing and removes nothing');
    await controller.answerRequest('host:1:r1', 'host:1:r1-allow');
    await Future<void>.delayed(Duration.zero);
    expect(host.answers.length, 2, reason: 'the card is answerable again once the app is foregrounded');
  });

  test('an expiry for A leaves B answerable, and the answer names B', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    host.emit(_permission('host:1:r2'));
    await Future<void>.delayed(Duration.zero);

    host.emit(_expired('host:1:r1'));
    await Future<void>.delayed(Duration.zero);
    expect(host.answers, isEmpty, reason: 'an expiry cancels nothing else and answers nothing');

    expect(await controller.answerRequest('host:1:r2', 'host:1:r2-deny'), isTrue);
    expect(host.answers.single.args['requestId'], 'host:1:r2');
    expect(host.answers.single.args['optionId'], 'host:1:r2-deny');
    expect(controller.pendingPermissions, isEmpty);
  });

  test('the closed page leaves no timer behind', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1', expiresAtMs: DateTime.now().millisecondsSinceEpoch + 60000));
    await Future<void>.delayed(Duration.zero);

    await controller.close();

    // A timer that outlived close() would fire into a disposed controller; this test's
    // teardown fails the zone if one does.
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(controller.pendingPermissions, isEmpty);
  });

  test('a transport exception keeps the request and reports it', () async {
    final _Host host = _Host();
    final AgyController controller = await started(host);
    host.emit(_permission('host:1:r1'));
    await Future<void>.delayed(Duration.zero);
    host.failAnswer = PlatformException(code: 'agy_io', message: 'pipe closed');

    expect(await controller.answerRequest('host:1:r1', 'host:1:r1-allow'), isFalse);
    expect(_ids(controller), <String>['host:1:r1'], reason: 'a broken pipe is not an approval');
  });
}
