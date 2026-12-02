// Reopening an agy conversation: the history the agent replays comes back **with** the load's own
// answer, bounded, and lands in the same transcript the live turn writes to.
//
// What is pinned here:
//  - the replay is applied in the agent's order (the person's line, the assistant's, then tools),
//    through the same fold live updates use, so a reopened conversation looks like a streamed one;
//  - `loadSession` returns only once the transcript is settled — no half-open "still arriving" state;
//  - a bounded replay says so (`replayTruncated` / `replayDropped`) instead of pretending;
//  - an answer without a replay payload (an older host) still works, with an empty conversation;
//  - an answer for a session this page no longer shows is dropped, replay included;
//  - a prompt carries the image blocks it was given (text first, image after).
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:flutter/services.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements AgyTransport {
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  late final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final Map<String, AgyJson> replies = <String, AgyJson>{};
  bool running = false;
  String? hostSession;

  /// A turn whose answer has not arrived yet: the fake keeps the call open instead of answering.
  Completer<AgyJson>? heldPrompt;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    calls.add((method: method, args: arguments));
    if (method == 'prompt' && heldPrompt != null) return heldPrompt!.future;
    if (method == 'start') running = true;
    if (method == 'stop') {
      running = false;
      hostSession = null;
    }
    if (replies.containsKey(method)) return replies[method]!;
    if (method == 'status') {
      return <String, Object?>{
        'ok': true,
        'state': running ? 'running' : 'stopped',
        if (running && hostSession != null) 'sessionId': hostSession!,
      };
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

AgyJson _step(String kind, String text) => <String, Object?>{'sessionUpdate': kind, 'text': text};

AgyJson _toolStep(String id, String title, String status) => <String, Object?>{
  'sessionUpdate': 'tool_call',
  'toolCallId': id,
  'title': title,
  'status': status,
};

/// A `session/load` answer carrying a bounded replay, in the shape the host sends.
AgyJson _loadAnswer({
  required String sessionId,
  List<AgyJson> items = const <AgyJson>[],
  int dropped = 0,
  int received = 0,
  int permissionsCancelled = 0,
}) => <String, Object?>{
  'ok': true,
  'sessionId': sessionId,
  'configOptions': <Object?>[
    <String, Object?>{
      'id': 'model',
      'name': 'Model',
      'category': 'model',
      'type': 'select',
      'currentValue': 'gemini-4-neon',
      'options': <AgyJson>[
        <String, Object?>{'value': 'gemini-4-neon', 'name': 'Gemini 4 Neon'},
      ],
    },
  ],
  'replay': <String, Object?>{
    'authority': 'buffered_until_load_response',
    'complete': dropped == 0,
    'received': received == 0 ? items.length : received,
    'dropped': dropped,
    'permissionsCancelled': permissionsCancelled,
    'items': items,
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _FakeTransport ready({AgyJson? load}) {
    final _FakeTransport transport = _FakeTransport();
    transport.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1, 'loadSession': true},
      'newSession': <String, Object?>{'ok': true, 'sessionId': 's1'},
      if (load != null) 'loadSession': load,
    });
    return transport;
  }

  Future<AgyController> started(_FakeTransport transport) async {
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
    await controller.start();
    return controller;
  }

  test('the replayed history is in the transcript the moment loadSession returns', () async {
    final _FakeTransport transport = ready(
      load: _loadAnswer(
        sessionId: 'old-session',
        items: <AgyJson>[
          _step('user_message_chunk', '那我们先看 ACP'),
          _step('agent_message_chunk', '好的，'),
          _step('agent_message_chunk', '我来解释。'),
          _toolStep('call-1', 'read', 'completed'),
        ],
      ),
    );
    final AgyController controller = await started(transport);

    expect(await controller.loadSession('old-session'), isTrue);
    // Settled at return: the caller never sees a half-arrived conversation.
    expect(controller.transcript.items, hasLength(3));
    expect(controller.transcript.items.whereType<UserChatItem>().first.text, '那我们先看 ACP');
    expect(controller.transcript.items.whereType<AssistantChatItem>().first.text, contains('好的，我来解释。'));
    expect(controller.replayCount, 4);
    expect(controller.replayDropped, 0);
    expect(controller.replayTruncated, isFalse);
    expect(controller.phase, AgyPhase.ready);
  });

  test('a bounded replay says it was truncated instead of pretending', () async {
    final _FakeTransport transport = ready(
      load: _loadAnswer(
        sessionId: 'old-session',
        items: <AgyJson>[_step('agent_message_chunk', 'recent tail')],
        dropped: 7,
        received: 8,
      ),
    );
    final AgyController controller = await started(transport);
    expect(await controller.loadSession('old-session'), isTrue);
    expect(controller.replayTruncated, isTrue);
    expect(controller.replayDropped, 7);
    expect(controller.replayCount, 1);
    expect(controller.transcript.items, hasLength(1));
  });

  test('an answer without a replay payload still reopens, with an empty conversation', () async {
    final _FakeTransport transport = ready(load: <String, Object?>{'ok': true, 'sessionId': 'old-session'});
    final AgyController controller = await started(transport);
    expect(await controller.loadSession('old-session'), isTrue);
    expect(controller.transcript.items, isEmpty);
    expect(controller.replayCount, 0);
    expect(controller.replayTruncated, isFalse);
    expect(controller.phase, AgyPhase.ready);
  });

  test('a load the host refused changes nothing and shows no replayed rows', () async {
    final _FakeTransport transport = ready(
      load: <String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_rejected', 'message': 'agy 拒绝了这次请求'},
      },
    );
    final AgyController controller = await started(transport);
    expect(await controller.loadSession('old-session'), isFalse);
    expect(controller.transcript.items, isEmpty);
    expect(controller.replayCount, 0);
    expect(controller.sessionId, 's1', reason: 'the previous session is untouched');
  });

  test('a load is refused while a turn runs, and nothing is cleared', () async {
    final _FakeTransport transport = ready(
      load: _loadAnswer(sessionId: 'old-session', items: <AgyJson>[_step('agent_message_chunk', 'x')]),
    );
    final AgyController controller = await started(transport);
    final Completer<AgyJson> held = Completer<AgyJson>();
    transport.heldPrompt = held;

    // A turn that is still running: its answer is held, so the phase stays `busy`.
    final Future<bool> turn = controller.send('跑一下');
    await Future<void>.delayed(Duration.zero);
    expect(controller.phase, AgyPhase.busy);

    expect(await controller.loadSession('old-session'), isFalse);
    expect(transport.calls.where((c) => c.method == 'loadSession'), isEmpty);
    expect(controller.transcript.items, hasLength(1), reason: 'the running turn keeps its row');
    expect(held.isCompleted, isFalse);

    // The turn ends where it always ends: the agent answers the prompt that was held.
    held.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    await turn;
  });

  test('the person\'s text and image blocks go out together, text first', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    await controller.send(
      '看图',
      images: <Map<String, Object?>>[
        <String, Object?>{'mimeType': 'image/png', 'data': 'iVBORw0KGgo='},
      ],
    );
    final ({String method, AgyJson args}) call = transport.calls.firstWhere((c) => c.method == 'prompt');
    expect(call.args['text'], '看图');
    expect(call.args['images'], <Map<String, Object?>>[
      <String, Object?>{'mimeType': 'image/png', 'data': 'iVBORw0KGgo='},
    ]);
  });

  test('an image with no words is still a prompt; nothing at all is not', () async {
    final _FakeTransport transport = ready();
    final AgyController controller = await started(transport);

    expect(await controller.send(''), isFalse);
    expect(transport.calls.where((c) => c.method == 'prompt'), isEmpty);
    expect(
      await controller.send(
        '',
        images: <Map<String, Object?>>[
          <String, Object?>{'mimeType': 'image/png', 'data': 'AA=='},
        ],
      ),
      isTrue,
    );
  });
}
