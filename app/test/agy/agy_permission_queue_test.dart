// The agy permission queue, on its own: ids, order, deadlines.
//
// ACP never promised one prompt at a time. The host does not assume it either — every
// `session/request_permission` gets its own entry in `AgyAcpClient.pendingPermissions`
// and its own scheduled expiry — so the only thing that used to be single was this app's
// page, which kept one request and silently dropped every other one it was handed.
//
// These tests pin the four properties that make a queue usable instead of a slot:
// arrival order (not map order, not the newest), one id one place, a deadline that is
// each request's own, and a re-add that cannot reorder what the person is reading.
library;

import 'package:dsh_app/agy/agy_permission_queue.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:flutter_test/flutter_test.dart';

const List<AgyPermissionOption> _both = <AgyPermissionOption>[
  AgyPermissionOption(optionId: 'allow', kind: AgyPermissionKind.allowOnce),
  AgyPermissionOption(optionId: 'deny', kind: AgyPermissionKind.rejectOnce),
];

AgyPermissionEvent _request(
  String id, {
  String title = 'bash',
  String? detail,
  String? toolCallId,
  List<AgyPermissionOption> options = _both,
  int? expiresAtMs,
}) => AgyPermissionEvent(
  generation: 1,
  seq: null,
  sessionId: 's1',
  requestId: id,
  toolName: title,
  options: options,
  toolCallId: toolCallId,
  detail: detail,
  expiresAtMs: expiresAtMs,
);

List<String> _ids(AgyPermissionQueue queue) =>
    queue.pending.map((AgyPermissionEvent request) => request.requestId).toList();

void main() {
  test('arrival order, not map order and not the newest first', () {
    final AgyPermissionQueue queue = AgyPermissionQueue();
    queue.add(_request('host:1:r3'));
    queue.add(_request('host:1:r1'));
    queue.add(_request('host:1:r2'));

    expect(_ids(queue), <String>['host:1:r3', 'host:1:r1', 'host:1:r2']);
    expect(queue.length, 3);
    expect(queue.oldest?.requestId, 'host:1:r3', reason: 'the first one is the one waiting longest');
  });

  test('the same id twice keeps its place and takes the newer copy', () {
    final AgyPermissionQueue queue = AgyPermissionQueue();
    queue.add(_request('host:1:r1', detail: 'first'));
    queue.add(_request('host:1:r2'));

    queue.add(_request('host:1:r1', detail: 'again'));

    expect(_ids(queue), <String>['host:1:r1', 'host:1:r2'], reason: 'a re-announcement is not a new request');
    expect(queue.entry('host:1:r1')?.request.detail, 'again');
    expect(queue.length, 2);
  });

  test('a request with no id is never queued: nothing could answer it', () {
    final AgyPermissionQueue queue = AgyPermissionQueue();

    expect(queue.add(_request('')), isNull);
    expect(queue.add(_request('   ')), isNull);
    expect(queue.isEmpty, isTrue);
  });

  test('a deadline already past is never queued', () {
    final AgyPermissionQueue queue = AgyPermissionQueue(clockMs: () => 1000);

    expect(queue.add(_request('r1', expiresAtMs: 1000)), isNull);
    expect(queue.add(_request('r2', expiresAtMs: 1001)), isNotNull);
    expect(_ids(queue), <String>['r2']);
  });

  test('pruneExpired drops only what is due and hands it back', () {
    int now = 0;
    final AgyPermissionQueue queue = AgyPermissionQueue(clockMs: () => now);
    queue.add(_request('r1', expiresAtMs: 1000));
    queue.add(_request('r2', expiresAtMs: 5000));
    queue.add(_request('r3'));

    now = 1500;
    final List<AgyPendingPermission> gone = queue.pruneExpired();

    expect(gone.map((AgyPendingPermission entry) => entry.requestId), <String>['r1']);
    expect(_ids(queue), <String>['r2', 'r3'], reason: 'a request with no deadline is never expired here');
  });

  test('the earliest deadline is the one the timer arms for', () {
    // The clock is the queue's own: a deadline is an epoch millisecond, and a test that used the
    // real clock would be handing it timestamps in 1970 — refused as already past, so nothing
    // would ever be armed.
    final AgyPermissionQueue queue = AgyPermissionQueue(clockMs: () => 1000);
    expect(queue.nextDeadlineMs, isNull, reason: 'nothing pending, nothing to arm');

    queue.add(_request('r1', expiresAtMs: 9000));
    queue.add(_request('r2', expiresAtMs: 3000));
    expect(queue.nextDeadlineMs, 3000);

    queue.remove('r2');
    expect(queue.nextDeadlineMs, 9000);

    queue.clear();
    expect(queue.nextDeadlineMs, isNull);
  });

  test('remainingMs is this request its own number', () {
    final AgyPermissionQueue queue = AgyPermissionQueue(clockMs: () => 1000);
    queue.add(_request('r1', expiresAtMs: 4000));

    expect(queue.remainingMs('r1'), 3000);
    expect(queue.remainingMs('gone'), isNull);
  });

  test('a restored request is put back where it was, not at the end', () {
    final AgyPermissionQueue queue = AgyPermissionQueue();
    queue.add(_request('r1'));
    queue.add(_request('r2'));
    queue.add(_request('r3'));

    final AgyPendingPermission? r2 = queue.remove('r2');
    expect(_ids(queue), <String>['r1', 'r3']);

    queue.restore(r2!);
    expect(_ids(queue), <String>['r1', 'r2', 'r3'], reason: 'a refused answer must not move the card');

    // A request that arrives afterwards is still last.
    queue.add(_request('r4'));
    expect(_ids(queue), <String>['r1', 'r2', 'r3', 'r4']);
  });

  test('clear returns everything, oldest first, and leaves nothing armed', () {
    final AgyPermissionQueue queue = AgyPermissionQueue();
    queue.add(_request('r2'));
    queue.add(_request('r1'));

    final List<AgyPendingPermission> gone = queue.clear();

    expect(gone.map((AgyPendingPermission entry) => entry.requestId), <String>['r2', 'r1']);
    expect(queue.isEmpty, isTrue);
    expect(queue.oldest, isNull);
    expect(queue.entries, isEmpty);
  });

  group('the words the notice shows', () {
    test('an action is one collapsed, bounded line', () {
      expect(agyPermissionAction(_request('r1', title: '  run\n\n  bash   ')), 'run bash');
      final String long = 'x' * 200;
      final String action = agyPermissionAction(_request('r2', title: long));
      expect(action.runes.length, 48);
      expect(action.endsWith('…'), isTrue);
      expect(agyPermissionAction(_request('r3', title: '   ')), 'tool', reason: 'never an empty label');
    });

    test('a target is the host detail, and never the action said twice', () {
      expect(agyPermissionTarget(_request('r1', title: 'bash', detail: 'git status')), 'git status');
      expect(agyPermissionTarget(_request('r2', title: 'bash', detail: ' BASH ')), isNull);
      expect(agyPermissionTarget(_request('r3', title: 'bash')), isNull);
      expect(agyPermissionTarget(_request('r4', title: 'bash', detail: '   ')), isNull);

      final String long = 'y' * 200;
      expect(agyPermissionTarget(_request('r5', title: 'bash', detail: long))?.runes.length, 64);
    });
  });
}
