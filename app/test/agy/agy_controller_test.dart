// The agy controller: one session, direct prompts, one explicit permission,
// no default authorisation — and a lifecycle the person owns.
//
// The lifecycle is the part these tests pin down: opening a page attaches to the host and starts
// nothing (Pi's rule, and what "navigating in must not launch an engine" means), starting and
// stopping are explicit acts, and a child that died by itself reads `failed` with its exit code
// instead of looking merely offline.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_client/dsh_client.dart' show UserChatItem;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements AgyTransport {
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  // `late` so the initializer may read `log`: a field initializer otherwise cannot touch `this`.
  late final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast(
    onCancel: () => log.add('unsubscribe'),
  );
  final Map<String, AgyJson> replies = <String, AgyJson>{};
  final List<String> log = <String>[];
  Completer<AgyJson>? prompt;

  /// Holds the `start` answer so a test can land a stop in the middle of a start.
  Completer<AgyJson>? startReply;
  int statusCalls = 0;
  bool throwMissingPlugin = false;

  /// The host's own state: `start` sets it, `stop` clears it, and `status` reports it.
  bool running = false;

  /// What a running host reports as its session, and what a dead one leaves behind.
  String? hostSession;
  int? exitCode;

  /// The content-free digest the host reports: `{lines, kinds, lastKind}`.
  AgyJson? stderr;

  /// A forced status answer, for the states a flag cannot express (auth, a first death).
  AgyJson? statusOverride;

  /// What the host reports in `status.agent` once a session started. A cold
  /// host has nothing to report, which is the case the caps lookup must survive.
  AgyJson? agent;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    if (throwMissingPlugin) throw MissingPluginException('no agy channel');
    calls.add((method: method, args: arguments));
    if (method == 'stop') {
      log.add('stop');
      running = false;
      hostSession = null;
    }
    if (method == 'start') running = true;
    if (method == 'prompt' && prompt != null) return prompt!.future;
    if (method == 'start' && startReply != null) return startReply!.future;
    if (replies.containsKey(method)) return replies[method]!;
    if (method == 'status') {
      statusCalls++;
      final AgyJson? forced = statusOverride;
      if (forced != null) return forced;
      return <String, Object?>{
        'ok': true,
        'state': running ? 'running' : (exitCode == null ? 'stopped' : 'failed'),
        if (running && hostSession != null) 'sessionId': hostSession!,
        if (exitCode != null) 'exitCode': exitCode,
        if (stderr != null) 'stderr': stderr!,
        if (agent != null) 'agent': agent!,
      };
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<void> dispose() async {
    log.add('dispose');
    await _events.close();
  }
}

/// The methods a transport was asked for, in order: the whole lifecycle proof.
List<String> _methods(_FakeTransport transport) => transport.calls.map((c) => c.method).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _FakeTransport ready() {
    final _FakeTransport transport = _FakeTransport();
    transport.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1, 'loadSession': true},
      'newSession': <String, Object?>{'ok': true, 'sessionId': 's1'},
      'loadSession': <String, Object?>{'ok': true, 'sessionId': 'old-session'},
    });
    return transport;
  }

  /// Open (attach) and then start, which is what a person's two steps look like.
  Future<AgyController> started(_FakeTransport transport) async {
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
    await controller.start();
    return controller;
  }

  test('open attaches: caps and status, and not one start', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(_methods(transport), <String>['caps', 'status']);
    expect(transport.calls.where((c) => c.method == 'start'), isEmpty);
    expect(controller.phase, AgyPhase.stopped);
    expect(controller.sessionId, isNull);
  });

  test('start is the explicit act: start → status → newSession, then ready', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
    await controller.start();

    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 's1');
    expect(_methods(transport), <String>['caps', 'status', 'start', 'status', 'newSession']);
  });

  test('a host that is already running is attached, never stopped', () async {
    final _FakeTransport transport = ready();
    transport
      ..running = true
      ..hostSession = 'live-session';
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 'live-session');
    expect(_methods(transport), <String>['caps', 'status']);
    expect(transport.calls.where((c) => c.method == 'stop'), isEmpty);
    expect(transport.calls.where((c) => c.method == 'newSession'), isEmpty);
  });

  test('stop while running ends the child and drops the session', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);
    expect(controller.phase, AgyPhase.ready);

    await controller.shutdown();

    expect(transport.calls.where((c) => c.method == 'stop'), isNotEmpty);
    expect(controller.phase, AgyPhase.stopped);
    expect(controller.sessionId, isNull);
  });

  test('a slow start that lands after a stop is dropped, not applied', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    transport.startReply = Completer<AgyJson>();
    final Future<void> starting = controller.start();
    await Future<void>.delayed(Duration.zero);

    // The person presses 停止 while the host is still answering the start.
    await controller.shutdown();
    expect(controller.phase, AgyPhase.stopped);

    transport.running = true;
    transport.startReply!.complete(<String, Object?>{'ok': true});
    await starting;

    expect(controller.phase, AgyPhase.stopped, reason: 'the stop owns the page now');
    expect(controller.sessionId, isNull);
    expect(
      transport.calls.where((c) => c.method == 'newSession'),
      isEmpty,
      reason: 'a start that lost the race creates no session behind the stop',
    );
  });

  test('start attaches a session another surface already opened', () async {
    final _FakeTransport transport = ready();
    transport.hostSession = 'other-surface';
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    await controller.start();

    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 'other-surface');
    expect(
      transport.calls.where((c) => c.method == 'newSession'),
      isEmpty,
      reason: 'an existing session is attached, never replaced',
    );
  });

  test('a status read during a turn keeps the page busy', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);
    transport.prompt = Completer<AgyJson>();
    final Future<bool> sending = controller.send('你好');
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, AgyPhase.busy);

    // The engine page's row reading the host must not turn a live turn into 「正在启动」.
    await controller.syncStatus();

    expect(controller.phase, AgyPhase.busy, reason: 'the turn owns the page');
    expect(controller.running, isTrue, reason: 'the stop key stays reachable');
    transport.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    expect(await sending, isTrue);
    expect(controller.phase, AgyPhase.ready);
  });

  test('a status read on a running host stays ready and starts nothing', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);
    final int before = transport.calls.length;

    await controller.syncStatus();

    expect(controller.phase, AgyPhase.ready);
    expect(
      transport.calls.skip(before).map((c) => c.method),
      <String>['caps', 'status'],
      reason: 'a read is caps + status and nothing else',
    );
  });

  test('a child that died by itself reads failed, with its exit code', () async {
    final _FakeTransport transport = ready();
    transport.statusOverride = <String, Object?>{
      'ok': true,
      'state': 'failed',
      'exitCode': 3,
      'diedAtMs': 1700000000000,
      'stopReason': 'DISCONNECTED',
      'stderr': <String, Object?>{
        'lines': 3,
        'kept': 3,
        'kinds': <String, Object?>{'loader': 2, 'proot': 1},
        'lastKind': 'loader',
      },
    };
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.failed);
    expect(controller.exitCode, 3);
    expect(controller.error, contains('3'));
    expect(controller.stderrLines, 3);
    expect(controller.stderrKinds, <String, int>{'loader': 2, 'proot': 1});
    expect(controller.lastStderrKind, 'loader');
  });

  test('a cold host learns session/load from status, without a second open', () async {
    // The first `caps` of a cold process is honest about knowing no agent yet;
    // the capability arrives with the status of the session that is attached to.
    final _FakeTransport transport = ready();
    transport
      ..running = true
      ..hostSession = 's1'
      ..agent = <String, Object?>{'loadSession': true};
    transport.replies['caps'] = <String, Object?>{'protocol': 1, 'loadSession': false};
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.ready);
    expect(controller.canLoadSession, isTrue);
    expect(transport.calls.where((c) => c.method == 'caps').length, 1);
  });

  test('loadSession is official session/load, explicit, and never a prompt', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    final bool loaded = await controller.loadSession('old-session');
    expect(loaded, isTrue);
    final ({String method, AgyJson args}) call = transport.calls.last;
    expect(call.method, 'loadSession');
    expect(call.args['sessionId'], 'old-session');
    expect(transport.calls.where((c) => c.method == 'prompt'), isEmpty);
    expect(controller.phase, AgyPhase.ready);
  });

  test('send goes straight to this session and streamed text becomes a row', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);
    transport.prompt = Completer<AgyJson>();

    final Future<bool> sending = controller.send('你好');
    await Future<void>.delayed(Duration.zero);

    final ({String method, AgyJson args}) prompt = transport.calls.last;
    expect(prompt.method, 'prompt');
    expect(prompt.args['sessionId'], 's1');
    expect(prompt.args['text'], '你好');
    expect(controller.phase, AgyPhase.busy);

    transport.emit(<String, Object?>{
      'type': 'update',
      'generation': 1,
      'sessionId': 's1',
      'seq': 1,
      'update': <String, Object?>{
        'sessionUpdate': 'agent_message_chunk',
        'text': '回答',
      },
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.transcript.items.length, 2);

    transport.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    expect(await sending, isTrue);
    expect(controller.phase, AgyPhase.ready);
    expect(controller.streaming, isFalse);
  });

  test('answer sends the exact one-time optionId, request and generation', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    transport.emit(<String, Object?>{
      'type': 'permission',
      'generation': 2,
      'sessionId': 's1',
      'requestId': 'r1',
      'toolCall': <String, Object?>{'toolCallId': 't1', 'title': 'bash'},
      'options': <Object?>[
        <String, Object?>{'optionId': 'allow-1', 'kind': 'allow_once'},
        <String, Object?>{'optionId': 'deny-1', 'kind': 'reject_once'},
        <String, Object?>{'optionId': 'always-1', 'kind': 'allow_always'},
      ],
    });
    await Future<void>.delayed(Duration.zero);

    final AgyPermissionEvent permission = controller.permission!;
    expect(permission.allowOnce?.optionId, 'allow-1');
    expect(permission.rejectOnce?.optionId, 'deny-1');

    await controller.answer('allow-1');
    final ({String method, AgyJson args}) answer = transport.calls.last;
    expect(answer.method, 'answer');
    expect(answer.args['requestId'], 'r1');
    expect(answer.args['optionId'], 'allow-1');
    expect(answer.args['generation'], 2);
    expect(controller.permission, isNull);
  });

  test('an allow_always-only request is never answered by itself', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    transport.emit(<String, Object?>{
      'type': 'permission',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'r1',
      'options': <Object?>[
        <String, Object?>{'optionId': 'always-1', 'kind': 'allow_always'},
      ],
    });
    await Future<void>.delayed(Duration.zero);

    expect(controller.permission?.hasOneTimeChoice, isFalse);
    expect(transport.calls.where((c) => c.method == 'answer'), isEmpty);
  });

  test('an auth failure is guidance, not a prompt', () async {
    final _FakeTransport transport = _FakeTransport();
    transport.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1},
      'status': <String, Object?>{'ok': true, 'state': 'auth_required'},
    });
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.authRequired);
    expect(transport.calls.where((c) => c.method == 'prompt'), isEmpty);
    expect(transport.calls.where((c) => c.method == 'start'), isEmpty);
  });

  test('updates from an older generation are dropped', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    transport.emit(<String, Object?>{
      'type': 'permission',
      'generation': 3,
      'sessionId': 's1',
      'requestId': 'r1',
      'options': <Object?>[
        <String, Object?>{'optionId': 'a', 'kind': 'allow_once'},
      ],
    });
    await Future<void>.delayed(Duration.zero);
    final int before = controller.transcript.items.length;

    transport.emit(<String, Object?>{
      'type': 'update',
      'generation': 2,
      'sessionId': 's1',
      'seq': 99,
      'update': <String, Object?>{
        'sessionUpdate': 'agent_message_chunk',
        'text': '旧',
      },
    });
    await Future<void>.delayed(Duration.zero);

    expect(controller.transcript.items.length, before);
  });

  test('close stops the host before unsubscribing and disposing', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);
    await controller.close();

    expect(transport.log, <String>['stop', 'unsubscribe', 'dispose']);
  });

  test('an already-expired permission card is cleared at once', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    transport.emit(<String, Object?>{
      'type': 'permission',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'r1',
      'options': <Object?>[
        <String, Object?>{'optionId': 'a', 'kind': 'allow_once'},
      ],
      'expiresAtMs': DateTime.now().millisecondsSinceEpoch - 1,
    });
    await Future<void>.delayed(Duration.zero);

    expect(controller.permission, isNull, reason: 'a deadline already past leaves no clickable card');
  });

  test('an expiry clears only the card it names', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    transport.emit(<String, Object?>{
      'type': 'permission',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'host:1:r1',
      'options': <Object?>[
        <String, Object?>{'optionId': 'a', 'kind': 'allow_once'},
      ],
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.permission?.requestId, 'host:1:r1');

    // A notice about another request is not about the card on screen.
    transport.emit(<String, Object?>{
      'type': 'permission_expired',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'host:1:r0',
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.permission?.requestId, 'host:1:r1');

    // The host repeats the id the card was created with, so this one does clear it.
    transport.emit(<String, Object?>{
      'type': 'permission_expired',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'host:1:r1',
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.permission, isNull, reason: 'the card it names must not outlive its request');
  });

  test('a stale answer clears the card instead of re-showing a dead button', () async {
    final _FakeTransport transport = ready();
    transport.replies['answer'] = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_permission_stale', 'message': 'stale'},
    };
    final AgyController controller = await started(transport);

    transport.emit(<String, Object?>{
      'type': 'permission',
      'generation': 1,
      'sessionId': 's1',
      'requestId': 'r1',
      'options': <Object?>[
        <String, Object?>{'optionId': 'a', 'kind': 'allow_once'},
      ],
    });
    await Future<void>.delayed(Duration.zero);
    expect(controller.permission, isNotNull);

    await controller.answer('a');
    expect(controller.permission, isNull);
  });

  test('beginSend accepts synchronously so the page clears only a sent draft', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);
    transport.prompt = Completer<AgyJson>();

    expect(controller.beginSend('hi'), isTrue);
    expect(controller.transcript.items.whereType<UserChatItem>().single.text, 'hi');

    final AgyController closed = AgyController(transport: ready());
    expect(closed.beginSend('hi'), isFalse, reason: 'nothing is accepted before a session exists');
    expect(closed.transcript.items, isEmpty);
  });

  test('a missing channel is unavailable, not a failed session', () async {
    final _FakeTransport transport = ready()..throwMissingPlugin = true;
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.unavailable);
  });
}
