// The three races a read-only review of the delivery candidate (`369ab7e`) found in the
// stop path, plus the one honesty fix in the cancellation notice. Each test is written
// against the controller alone: no widget, no channel, no phone.
//
//  F1  the stop's stamps must predate every await, or a stop accepted for the previous
//      turn cancels the approvals of the next one;
//  F2  a turn **adopted** from `status.turn` must be closed when the child dies, or the
//      composer stays shut for ever on a session that is gone;
//  F3  a stop that arrives before the prompt reaches the agent (host answers
//      `turn: "idle", cancelled: false`) must still be delivered once the turn starts;
//  F4  `agy_not_foreground` is not a cancellation: the host writes nothing to the agent,
//      so the page must not claim 「已取消」.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_client/dsh_client.dart' show NoticeChatItem;
import 'package:flutter_test/flutter_test.dart';

/// A host whose answers the test can hold: that is how the races become deterministic.
class _Host implements AgyTransport {
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  final Map<String, AgyJson> replies = <String, AgyJson>{};

  /// When set, `cancel` waits on this before answering: the window a race needs.
  Completer<AgyJson>? heldCancel;

  /// When set, `prompt` waits on this: the turn is in flight, the page owns it.
  Completer<AgyJson>? heldPrompt;

  /// What the host answers to a cancellation of one approval (the wire, `optionId: null`).
  AgyJson answerReply = <String, Object?>{'ok': true};

  bool running = false;
  String? hostSession;

  /// What `status` reports for the turn on this host (F2 drives a host that is mid-turn).
  String? hostTurn;
  int? hostTurnId;

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  Iterable<String> get methods => calls.map((({String method, AgyJson args}) c) => c.method);

  int count(String method) => methods.where((String m) => m == method).length;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    calls.add((method: method, args: arguments));
    if (method == 'cancel' && heldCancel != null) return heldCancel!.future;
    if (method == 'prompt' && heldPrompt != null) return heldPrompt!.future;
    if (method == 'answer' && arguments['optionId'] == null) return answerReply;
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
        if (hostTurn != null) 'turn': hostTurn,
        if (hostTurnId != null) 'turnId': hostTurnId,
      };
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Future<void> dispose() async => _events.close();
}

AgyJson _permission(String id) => <String, Object?>{
  'type': 'permission',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
  'toolCall': <String, Object?>{'toolCallId': 't-$id', 'title': 'bash'},
  'options': <AgyJson>[
    <String, Object?>{'optionId': '$id-allow', 'kind': 'allow_once'},
    <String, Object?>{'optionId': '$id-deny', 'kind': 'reject_once'},
  ],
};

AgyJson _turn(String state, {int turnId = 1, String? stopReason}) => <String, Object?>{
  'type': 'turn',
  'sessionId': 's1',
  'seq': _seq++,
  'state': state,
  'turnId': turnId,
  'stopReason': stopReason,
};

int _seq = 1;

List<String> _notices(AgyController controller) =>
    controller.transcript.items.whereType<NoticeChatItem>().map((NoticeChatItem item) => item.text).toList();

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_Host> started() async {
    final _Host host = _Host();
    host.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1, 'loadSession': true},
      'newSession': <String, Object?>{'ok': true, 'sessionId': 's1'},
    });
    host.running = true;
    host.hostSession = 's1';
    return host;
  }

  test('F1: a stop accepted for one turn never cancels the next turn approvals', () async {
    final _Host host = await started();
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    await controller.start();
    expect(controller.phase, AgyPhase.ready);

    // Turn 1 with a card of its own.
    host.heldPrompt = Completer<AgyJson>();
    expect(controller.beginSend('第一轮'), isTrue);
    await _tick();
    host.emit(_permission('r1'));
    await _tick();
    expect(controller.pendingPermissionCount, 1);

    // The person presses stop; the answer is held, which is the window the race lives in.
    host.heldCancel = Completer<AgyJson>();
    unawaited(controller.stopTurn());
    await _tick();
    expect(host.count('cancel'), 1);

    // Inside that window turn 1 settles and turn 2 is accepted — and it brings its own card.
    host.heldPrompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'cancelled'});
    await _tick();
    expect(controller.turnOpen, isFalse, reason: 'turn 1 is over, its answer arrived');
    host.heldPrompt = Completer<AgyJson>();
    expect(controller.beginSend('第二轮'), isTrue, reason: 'a settled turn no longer blocks a send');
    await _tick();
    host.emit(_permission('r2'));
    await _tick();
    // Two cards are queued: r1 still belongs to the stopped turn and is only cancelled when that
    // stop is *accepted* — which has not happened yet, because its answer is what this test holds.
    expect(controller.pendingPermissionCount, 2);

    // Now the old stop's answer lands. It belongs to turn 1, so it may touch nothing here.
    host.heldCancel!.complete(<String, Object?>{'ok': true, 'cancelled': false, 'turn': 'cancelling', 'turnId': 2});
    await _tick();

    expect(controller.pendingPermissions.map((AgyPermissionEvent r) => r.requestId), <String>[
      'r2',
    ], reason: 'the new turn keeps its own approval');
    // The wire saw exactly one cancellation, and it is turn 1's own card: r1 belonged to the turn
    // that stop was accepted for. r2 (the turn on screen) is not on that list and is untouched.
    expect(
      host.calls
          .where((({String method, AgyJson args}) c) => c.method == 'answer')
          .map((({String method, AgyJson args}) c) => c.args['requestId']),
      <Object?>['r1'],
      reason: 'only the stopped turn approvals are cancelled on the wire',
    );
    expect(_notices(controller), isNot(contains(AgyText.permissionCancelledNotice)));
    expect(controller.turnOpen, isTrue, reason: 'turn 2 was neither settled nor escalated');
    expect(controller.phase, AgyPhase.busy);
  });

  test('F2: a turn adopted from the host is closed when the child dies', () async {
    final _Host host = await started();
    host.hostTurn = 'prompting';
    host.hostTurnId = 4;
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    expect(controller.turnOpen, isTrue, reason: 'opening on a host mid-turn shows the turn');
    expect(controller.canSend, isFalse);

    // The child dies while this page holds no prompt call — only `status` can tell it.
    host.hostTurn = null;
    host.hostTurnId = null;
    host.running = false;
    await controller.syncStatus();
    expect(controller.turnOpen, isFalse, reason: 'no child, no turn: nothing could ever settle it');
    expect(controller.stopping, isFalse);

    // And the page is usable again once the engine comes back, on the same conversation.
    host.hostTurn = 'idle';
    await controller.start();
    expect(controller.phase, AgyPhase.ready, reason: 'a dead turn may not lock the composer for ever');
    host.heldPrompt = Completer<AgyJson>();
    expect(controller.beginSend('回来了'), isTrue);
    await _tick();
    host.heldPrompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    await _tick();
  });

  test('F3: a stop that arrives before the prompt starts is delivered once the turn runs', () async {
    final _Host host = await started();
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    await controller.start();

    host.heldPrompt = Completer<AgyJson>();
    expect(controller.beginSend('立刻停止'), isTrue);
    await _tick();

    // The host had no turn to stop yet: nothing was written on the wire and no answer is coming.
    host.replies['cancel'] = <String, Object?>{'ok': true, 'cancelled': false, 'turn': 'idle', 'turnId': 0};
    await controller.stopTurn();
    expect(controller.stopping, isTrue, reason: 'the person asked; the page keeps waiting');
    expect(controller.turnOpen, isTrue);
    expect(host.count('cancel'), 1);

    // The turn really starts now. The stop the person asked for still goes out — exactly once more.
    host.replies.remove('cancel');
    host.emit(_turn('prompting', turnId: 2));
    await _tick();
    expect(host.count('cancel'), 2, reason: 'the too-early stop is delivered when the turn exists');
    expect(controller.stopping, isTrue);

    // The agent honours the second instruction: the turn settles with its own word, once.
    host.heldPrompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'cancelled'});
    await _tick();
    expect(controller.turnOpen, isFalse);
    expect(controller.stopping, isFalse);
    expect(controller.phase, AgyPhase.ready);
    expect(host.count('cancel'), 2, reason: 'never more than one extra cancel for one turn');
    expect(_notices(controller), contains(AgyText.turnCancelled));
  });

  test('F4: a foreground refusal is not a cancellation, and never becomes a 「已取消」 claim', () async {
    final _Host host = await started();
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    await controller.start();
    host.emit(_permission('r1'));
    await _tick();
    expect(controller.pendingPermissionCount, 1);

    // The host refuses the cancellation with its foreground gate, writing nothing to the agent.
    host.answerReply = <String, Object?>{
      'ok': false,
      'error': <String, Object?>{'code': 'agy_not_foreground', 'message': 'not foreground'},
    };
    final List<AgyPermissionEvent> gone = await controller.cancelPendingPermissions(AgyText.permissionCancelledNotice);

    expect(gone, isEmpty, reason: 'nothing was cancelled, so nothing is reported as gone');
    expect(controller.pendingPermissionCount, 1, reason: 'the card stays: the agent may still be waiting');
    expect(
      _notices(controller),
      isNot(contains(AgyText.permissionCancelledNotice)),
      reason: 'the agent was never told, so the page must not claim it was cancelled',
    );

    // A real acknowledged cancellation does remove the card and say so.
    host.answerReply = <String, Object?>{'ok': true};
    final List<AgyPermissionEvent> cleared = await controller.cancelPendingPermissions(
      AgyText.permissionCancelledNotice,
    );
    expect(cleared, hasLength(1));
    expect(controller.pendingPermissionCount, 0);
    expect(_notices(controller), contains(AgyText.permissionCancelledNotice));
  });

  test('F3b: a prompting that lands before the idle answer still gets its one follow-up', () async {
    final _Host host = await started();
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    await controller.start();

    host.heldPrompt = Completer<AgyJson>();
    expect(controller.beginSend('先发后停'), isTrue);
    await _tick();

    // The person presses stop while the cancel answer is still out.
    host.heldCancel = Completer<AgyJson>();
    host.replies['cancel'] = <String, Object?>{'ok': true, 'cancelled': false, 'turn': 'idle', 'turnId': 0};
    final Future<void> stopping = controller.stopTurn();
    await _tick();
    expect(host.count('cancel'), 1);

    // The turn really starts **while that answer is held**: the event that would resend the stop
    // is already behind us by the time `idle` arrives.
    host.emit(_turn('prompting', turnId: 2));
    await _tick();
    expect(host.count('cancel'), 1, reason: 'the first stop is still on the wire');

    // Now the too-early answer lands. The turn is running, so one bounded follow-up goes out
    // immediately instead of waiting for a `prompting` that has already happened.
    host.heldCancel!.complete(<String, Object?>{'ok': true, 'cancelled': false, 'turn': 'idle', 'turnId': 0});
    await stopping;
    await _tick();
    expect(host.count('cancel'), 2, reason: 'exactly one follow-up, sent as soon as the race is seen');
    expect(controller.stopping, isTrue);
    expect(controller.turnOpen, isTrue, reason: 'nothing was settled: the agent has not answered');

    // A host that already says `cancelling` is a stop on its way: no third instruction.
    host.emit(_turn('cancelling', turnId: 2));
    await _tick();
    host.heldPrompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'cancelled'});
    await _tick();
    expect(host.count('cancel'), 2, reason: 'never more than one extra cancel for one turn');
    expect(controller.turnOpen, isFalse);
    expect(controller.stopping, isFalse);
  });
}
