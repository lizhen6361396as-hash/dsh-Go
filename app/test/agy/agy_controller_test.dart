// The agy controller: one session, direct prompts, one explicit permission,
// and no default authorisation.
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
  int statusCalls = 0;
  bool throwMissingPlugin = false;

  /// What the host reports in `status.agent` once a session started. A cold
  /// host has nothing to report, which is the case the caps lookup must survive.
  AgyJson? agent;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    if (throwMissingPlugin) throw MissingPluginException('no agy channel');
    calls.add((method: method, args: arguments));
    if (method == 'stop') log.add('stop');
    if (method == 'prompt' && prompt != null) return prompt!.future;
    if (method == 'status' && !replies.containsKey('status')) {
      statusCalls++;
      // First read: the host is stopped. After `start`: one session, no id yet
      // (newSession creates it).
      return statusCalls == 1
          ? <String, Object?>{'ok': true, 'state': 'stopped'}
          : <String, Object?>{
              'ok': true,
              'state': 'running',
              if (agent != null) 'agent': agent!,
            };
    }
    return replies[method] ?? <String, Object?>{'ok': true};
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

  test('open: caps → start → status → newSession, then ready', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.ready);
    expect(controller.sessionId, 's1');
    expect(transport.calls.map((c) => c.method), <String>[
      'caps',
      'status',
      'start',
      'status',
      'newSession',
    ]);
  });

  test('a cold host learns session/load from status, without a second open', () async {
    // The first `caps` of a cold process is honest about knowing no agent yet;
    // the capability arrives with the status of the session that just started.
    final _FakeTransport transport = _FakeTransport();
    transport.agent = <String, Object?>{'loadSession': true};
    transport.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1, 'loadSession': false},
      'newSession': <String, Object?>{'ok': true, 'sessionId': 's1'},
    });
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

    expect(controller.phase, AgyPhase.ready);
    expect(controller.canLoadSession, isTrue);
    expect(transport.calls.where((c) => c.method == 'caps').length, 1);
  });

  test('loadSession is official session/load, explicit, and never a prompt', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
  });

  test('updates from an older generation are dropped', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
    await controller.close();

    expect(transport.log, <String>['stop', 'unsubscribe', 'dispose']);
  });

  test('an already-expired permission card is cleared at once', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();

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
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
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
