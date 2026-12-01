// The two races an acceptance review named, as regression tests:
//
//  1. a status read must not end a turn that is streaming (the page would lose the
//     stop key and re-open the composer mid-turn);
//  2. an answer that predates a start or a stop must be dropped, never applied on
//     top of it (a slow `status` landing after 停止 would otherwise bring the host
//     back to `ready`).
//
// Both are the controller's own rules (`_busyTurn`, `_beginOp`/`_staleOp`); these
// tests pin them so a later "simplification" cannot quietly drop them.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:flutter_test/flutter_test.dart';

/// A host the test drives: queued `status` answers, a prompt that can be held, and
/// every call recorded in order.
class _Host implements AgyTransport {
  final Map<String, AgyJson> replies = <String, AgyJson>{
    'caps': <String, Object?>{'ok': true, 'loadSession': false},
    'status': <String, Object?>{'ok': true, 'state': 'stopped'},
  };
  final List<String> calls = <String>[];
  final List<Future<AgyJson> Function()> queuedStatus = <Future<AgyJson> Function()>[];
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  Completer<AgyJson>? prompt;

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add(method);
    if (method == 'status' && queuedStatus.isNotEmpty) return queuedStatus.removeAt(0)();
    if (method == 'prompt' && prompt != null) return prompt!.future;
    return Future<AgyJson>.value(replies[method] ?? const <String, Object?>{'ok': true});
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

Future<void> _tick() => Future<void>.delayed(Duration.zero);

void main() {
  test('a status read leaves a turn in flight busy', () async {
    final _Host host = _Host();
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    expect(controller.phase, AgyPhase.stopped, reason: 'attaching reads the stopped host');

    host.replies['status'] = <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'};
    await controller.start();
    expect(controller.phase, AgyPhase.ready);

    host.prompt = Completer<AgyJson>();
    final Future<bool> sending = controller.send('你好');
    await _tick();
    expect(controller.phase, AgyPhase.busy, reason: 'a prompt in flight is a busy page');

    // The read that used to end the turn by adopting `running` → `ready`.
    await controller.syncStatus();
    expect(controller.phase, AgyPhase.busy, reason: 'a status read is not the end of a turn');
    expect(controller.streaming, isTrue);
    expect(controller.canSend, isFalse, reason: 'the composer stays closed while the turn runs');

    host.prompt!.complete(<String, Object?>{'ok': true, 'stopReason': 'end_turn'});
    expect(await sending, isTrue);
    expect(controller.phase, AgyPhase.ready);
  });

  test('a status answer older than a stop cannot bring the host back', () async {
    final _Host host = _Host();
    final AgyController controller = AgyController(transport: host);
    host.replies['status'] = <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'};
    await controller.open();
    expect(controller.phase, AgyPhase.ready);

    // A read whose `status` has not come back yet: the person presses 停止 meanwhile.
    final Completer<AgyJson> stale = Completer<AgyJson>();
    host.queuedStatus.add(() => stale.future);
    final Future<void> reading = controller.syncStatus();
    await _tick();

    host.replies['status'] = <String, Object?>{'ok': true, 'state': 'stopped'};
    await controller.shutdown();
    expect(controller.phase, AgyPhase.stopped);

    // The old snapshot arrives late with `running`: it describes a host that is gone.
    stale.complete(<String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'});
    await reading;
    expect(controller.phase, AgyPhase.stopped, reason: 'a reply older than the stop must be dropped');
    expect(controller.sessionId, isNull);
  });

  test('a status answer older than a start cannot undo it', () async {
    final _Host host = _Host();
    final AgyController controller = AgyController(transport: host);
    await controller.open();
    expect(controller.phase, AgyPhase.stopped);

    final Completer<AgyJson> stale = Completer<AgyJson>();
    host.queuedStatus.add(() => stale.future);
    final Future<void> reading = controller.syncStatus();
    await _tick();

    host.replies['status'] = <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'};
    await controller.start();
    expect(controller.phase, AgyPhase.ready);

    stale.complete(<String, Object?>{'ok': true, 'state': 'stopped'});
    await reading;
    expect(controller.phase, AgyPhase.ready, reason: 'a reply older than the start must be dropped');
    expect(controller.sessionId, 's1');
  });
}
