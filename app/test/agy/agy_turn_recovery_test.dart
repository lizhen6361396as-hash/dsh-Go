// The turn-recovery contract, as regressions:
//
//  1. the stop key answers the finger, and the page stays busy until the agent really settles;
//  2. a prompt that ran past the host's window is **not** the end of the turn — it asks for one stop
//     and keeps the page busy, so a second prompt can never overlap the first;
//  3. a completion that arrives late is applied to the turn it belongs to and settles nothing else;
//  4. a cancel the agent ignores escalates, after a bounded wait, to an **offered** process stop —
//     nothing is killed automatically and nothing is re-sent;
//  5. a normal cancel leaves the process and the session alone, so the next message is safe.
//
// All five are the controller's own rules (`_turnOpen`, `_stopping`, `_settleTurn`, `_requestStop`);
// the fake host below only carries the wire shapes the Kotlin host publishes.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_client/dsh_client.dart' show NoticeChatItem;
import 'package:flutter_test/flutter_test.dart';

/// A host the test drives: a queued prompt, a turn state it can publish, and every call recorded.
class _Host implements AgyTransport {
  final Map<String, AgyJson> replies = <String, AgyJson>{
    'caps': <String, Object?>{'ok': true, 'loadSession': false},
    'status': <String, Object?>{'ok': true, 'state': 'stopped'},
    'cancel': <String, Object?>{'ok': true, 'cancelled': true, 'turn': 'cancelling', 'turnId': 1},
  };

  final List<String> calls = <String>[];
  final List<AgyJson> cancelArguments = <AgyJson>[];
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  Completer<AgyJson>? prompt;

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  /// One `turn` event, exactly as the Kotlin host publishes it.
  void turn(String state, {int turnId = 1, String? stopReason}) => emit(<String, Object?>{
    'type': 'turn',
    'sessionId': 's1',
    'seq': _seq++,
    'state': state,
    'turnId': turnId,
    'stopReason': stopReason,
  });

  int _seq = 1;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add(method);
    if (method == 'cancel') cancelArguments.add(arguments);
    if (method == 'prompt' && prompt != null) return prompt!.future;
    return Future<AgyJson>.value(replies[method] ?? const <String, Object?>{'ok': true});
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }

  int count(String method) => calls.where((String call) => call == method).length;
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

/// A page attached to a host that already holds one ready session.
Future<(_Host, AgyController)> _ready() async {
  final _Host host = _Host();
  host.replies['status'] = <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'};
  final AgyController controller = AgyController(transport: host);
  await controller.open();
  expect(controller.phase, AgyPhase.ready);
  return (host, controller);
}

void main() {
  test('the stop key answers immediately and the page stays busy until the agent settles', () async {
    final (_Host host, AgyController controller) = await _ready();
    host.prompt = Completer<AgyJson>();
    expect(controller.beginSend('写个总结'), isTrue);
    await _tick();
    expect(controller.phase, AgyPhase.busy);

    // The finger, not the wire: `stopping` is true before the answer to `cancel` exists.
    await controller.stopTurn();
    expect(controller.stopping, isTrue, reason: 'the key answers immediately');
    expect(controller.phase, AgyPhase.busy, reason: 'a stop is not the end of the turn');
    expect(controller.canSend, isFalse, reason: 'the composer stays shut until the turn settles');
    expect(host.count('cancel'), 1);

    // A second press is not a second instruction.
    await controller.stopTurn();
    expect(host.count('cancel'), 1, reason: 'one turn, one stop');

    // And no second turn can start while the first one is unsettled.
    expect(controller.beginSend('再说一句'), isFalse, reason: 'no overlapping turns');
    expect(host.count('prompt'), 1);

    // The agent answers the cancelled turn: that — not the cancel — is what settles the page.
    host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'cancelled'});
    await _tick();
    expect(controller.stopping, isFalse);
    expect(controller.turnOpen, isFalse);
    expect(controller.phase, AgyPhase.ready);
    expect(controller.canSend, isTrue);
    expect(host.count('stop'), 0, reason: 'a stopped turn keeps the process');
    expect(
      controller.transcript.items.whereType<NoticeChatItem>().map((NoticeChatItem row) => row.text),
      contains(AgyText.turnCancelled),
    );

    // Safe afterwards, on the same session and the same child.
    host.prompt = Completer<AgyJson>();
    expect(controller.beginSend('继续'), isTrue);
    await _tick();
    host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    await _tick();
    expect(controller.phase, AgyPhase.ready);
    expect(host.count('prompt'), 2);
    expect(host.count('newSession'), 0);
  });

  test('a cancel the agent ignores escalates to an offered process stop, once, and nothing is killed', () async {
    final (_Host host, AgyController controller) = await _ready();
    host.prompt = Completer<AgyJson>();
    controller.beginSend('跑个长任务');
    await _tick();

    await controller.stopTurn();
    expect(host.replies['cancel']!['turn'], 'cancelling');

    // The host reports the bounded wait expired: the agent kept working.
    host.turn('stuck');
    await _tick();
    expect(controller.stopEscalated, isTrue);
    expect(controller.stopping, isTrue, reason: 'the turn is still not over');
    expect(controller.phase, AgyPhase.busy);
    expect(controller.canSend, isFalse);
    expect(host.count('stop'), 0, reason: 'nothing is killed automatically');

    // An `idle` that arrives while our own prompt call is still out is not the end of the turn:
    // that call's return is. The offered process stop therefore stands until then — it is not the
    // page's place to withdraw it on a state event alone.
    host.turn('idle', stopReason: 'cancelled');
    await _tick();
    expect(controller.stopEscalated, isTrue, reason: 'the escalation goes with the turn, not the event');

    host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'cancelled'});
    await _tick();
    expect(controller.phase, AgyPhase.ready);
    expect(controller.stopEscalated, isFalse);
    expect(controller.stopping, isFalse);
  });

  test('a timed-out prompt keeps the page busy, asks for one stop, and settles on the late answer', () async {
    final (_Host host, AgyController controller) = await _ready();
    host.prompt = Completer<AgyJson>();
    controller.beginSend('写个很长的回答');
    await _tick();

    // The host's turn window closed. The agent may still be generating: this is not `ready`.
    host.prompt!.complete(<String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_timeout', 'message': 'timeout'},
    });
    await _tick();
    expect(controller.phase, AgyPhase.busy, reason: 'a timeout is not the end of a turn');
    expect(controller.stopping, isTrue);
    expect(controller.turnOpen, isTrue);
    expect(controller.canSend, isFalse);
    expect(host.count('cancel'), 1, reason: 'one safe session/cancel, once');
    expect(host.cancelArguments.single['sessionId'], 's1');
    expect(controller.beginSend('第二句'), isFalse, reason: 'no overlapping turns after a timeout');
    expect(host.count('prompt'), 1);
    expect(
      controller.transcript.items.whereType<NoticeChatItem>().map((NoticeChatItem row) => row.text),
      contains(AgyText.turnTimeoutStopping),
    );

    // The agent finally answers the turn nobody is waiting on any more.
    host.turn('idle', stopReason: 'cancelled');
    await _tick();
    expect(controller.turnOpen, isFalse);
    expect(controller.stopping, isFalse);
    expect(controller.phase, AgyPhase.ready, reason: 'now, and only now, the page is ready again');
    expect(controller.canSend, isTrue);
    expect(host.count('stop'), 0);
    expect(host.count('newSession'), 0, reason: 'the session was kept, not rebuilt');
  });

  test('a late completion for an older turn does not settle the newer one', () async {
    final (_Host host, AgyController controller) = await _ready();

    // Turn 1: timed out, then settled by the host.
    host.prompt = Completer<AgyJson>();
    controller.beginSend('第一轮');
    await _tick();
    host.prompt!.complete(<String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_timeout'},
    });
    await _tick();
    host.turn('idle', turnId: 1, stopReason: 'cancelled');
    await _tick();
    expect(controller.phase, AgyPhase.ready);

    // Turn 2: the host names it, then it times out too.
    host.prompt = Completer<AgyJson>();
    controller.beginSend('第二轮');
    await _tick();
    host.turn('prompting', turnId: 2);
    await _tick();
    host.prompt!.complete(<String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_timeout'},
    });
    await _tick();
    expect(controller.turnOpen, isTrue);

    // Turn 1's settle, arriving late, is about a turn the page is not on any more.
    host.turn('idle', turnId: 1, stopReason: 'cancelled');
    await _tick();
    expect(controller.turnOpen, isTrue, reason: 'a stale completion settles nothing');
    expect(controller.phase, AgyPhase.busy);

    host.turn('idle', turnId: 2, stopReason: 'cancelled');
    await _tick();
    expect(controller.turnOpen, isFalse);
    expect(controller.phase, AgyPhase.ready);
  });

  test('attaching to a host that is already stopping reads the turn, not 「就绪」', () async {
    final _Host host = _Host();
    host.replies['status'] = <String, Object?>{
      'ok': true,
      'state': 'running',
      'sessionId': 's1',
      'turn': 'cancelling',
      'turnId': 3,
    };
    final AgyController controller = AgyController(transport: host);
    await controller.open();

    // The source of truth on attach: the host says a turn is being stopped.
    expect(controller.phase, AgyPhase.busy);
    expect(controller.turnOpen, isTrue);
    expect(controller.stopping, isTrue);
    expect(controller.canSend, isFalse, reason: 'nothing can be sent into a turn that is still open');

    // It settles where it always settles: the host's own event.
    host.turn('idle', turnId: 3, stopReason: 'cancelled');
    await _tick();
    expect(controller.turnOpen, isFalse);
    expect(controller.stopping, isFalse);
    expect(controller.phase, AgyPhase.ready);
    expect(host.count('stop'), 0);
  });
}
