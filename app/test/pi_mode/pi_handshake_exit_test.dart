// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: when the child dies *during* the `get_state` handshake, the card must
// say why — not just that nothing answered.
//
// The shipped symptom was 「Pi 已启动，但握手没有回应」 with a detail of
// "transport closed before the response arrived": true, and useless. The exit
// record that carries the code (`exit 127` = the guest could not exec the
// command at all) arrives *before* the teardown, and `close()` then marks the
// host exited, so anything read after it is gone by design. These tests pin
// that it is read first, and that what reaches the detail is metadata only:
// the child's own stderr never becomes engine-visible text.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_handshake_exit_test.dart`
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('piExitSummary', () {
    test('a guest that could not exec the command says exit 127', () {
      final PiProcessExit exit = PiProcessExit.fromMap(<dynamic, dynamic>{
        'code': 127,
        'expected': false,
        'killedBy': 'unknown',
      });
      expect(piExitSummary(exit: exit), 'exit 127 · killedBy=unknown');
    });

    test('the child\'s own stderr never reaches the summary', () {
      // The native `reason` is a stderr line after one credential regex, and a
      // fault's `detail` is free text too: both can carry paths, model names and
      // tokens that regex misses, so neither may become a line the app renders.
      final PiProcessExit exit = PiProcessExit.fromMap(<dynamic, dynamic>{
        'code': 127,
        'killedBy': 'unknown',
        'reason': '/root/.pi/agent/auth.json token=sk-live-abc123 boom',
      });
      final String summary = piExitSummary(exit: exit)!;
      expect(summary, 'exit 127 · killedBy=unknown');
      expect(summary, isNot(contains('auth.json')));
      expect(summary, isNot(contains('sk-live')));
      expect(summary, isNot(contains('boom')));
      // The field itself is still parsed for the app's own diagnostics screen.
      expect(exit.reason, contains('boom'));
    });

    test('a fault is named by its code, not by its text', () {
      const PiBridgeFault fault = PiBridgeFault(
        code: 'event_overflow',
        detail: 'queue full at /root/opt/dsh-go/pi/secret.log',
      );
      expect(piExitSummary(fault: fault), 'fault=event_overflow');
    });

    test('the summary stays one bounded line', () {
      final PiProcessExit exit = PiProcessExit.fromMap(<dynamic, dynamic>{
        'code': 127,
        'killedBy': 'k' * (piExitSummaryLimit + 80),
        'launch': 'proot',
      });
      final String summary = piExitSummary(exit: exit)!;
      expect(summary.length, lessThanOrEqualTo(piExitSummaryLimit + 1));
      expect(summary, endsWith('…'));
    });

    test('no exit and no fault is null, not an empty line', () {
      expect(piExitSummary(), isNull);
    });

    test(
      'the launcher and stage travel too, so a report says which one ran',
      () {
        final PiProcessExit exit = PiProcessExit.fromMap(<dynamic, dynamic>{
          'code': 127,
          'killedBy': 'unknown',
          'stage': 'exited',
          'launch': 'proot',
        });
        expect(exit.stage, 'exited');
        expect(exit.launch, 'proot');
        expect(
          piExitSummary(exit: exit),
          'exit 127 · killedBy=unknown · launch=proot',
        );
      },
    );

    test('a stage other than the plain exit is named', () {
      final PiProcessExit exit = PiProcessExit.fromMap(<dynamic, dynamic>{
        'code': 1,
        'killedBy': 'stray',
        'stage': 'spawn',
      });
      expect(
        piExitSummary(exit: exit),
        'exit 1 · killedBy=stray · stage=spawn',
      );
    });

    test('both together keep the order: exit first, fault second', () {
      final PiProcessExit exit = PiProcessExit.fromMap(<dynamic, dynamic>{
        'code': 137,
        'killedBy': 'stray',
      });
      const PiBridgeFault fault = PiBridgeFault(code: 'stdout_overflow');
      expect(
        piExitSummary(exit: exit, fault: fault),
        'exit 137 · killedBy=stray · fault=stdout_overflow',
      );
    });
  });

  group('a child that dies mid-handshake', () {
    const MethodChannel methods = MethodChannel('dsh/pi');
    const EventChannel events = EventChannel('dsh/pi/events');
    late MockStreamHandlerEventSink sink;
    bool listened = false;

    setUp(() {
      listened = false;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methods, (MethodCall call) async {
            switch (call.method) {
              case 'start':
                return <String, Object?>{
                  'state': 'running',
                  'executable': '/opt/dsh-go/pi/node_modules/.bin/pi',
                  'pid': 4242,
                  'session': 'ephemeral',
                  'stderrLines': 0,
                };
              case 'send':
                return <String, Object?>{'accepted': true, 'queued': 0};
              case 'stop':
                return null;
              default:
                return null;
            }
          });
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(
            events,
            MockStreamHandler.inline(
              onListen: (Object? arguments, MockStreamHandlerEventSink events) {
                listened = true;
                sink = events;
              },
            ),
          );
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(methods, null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockStreamHandler(events, null);
    });

    test(
      'the exit code reaches the failure detail, not just "no answer"',
      () async {
        final Future<NativePiRuntime> connecting = NativePiRuntime.connect(
          connectTimeout: const Duration(seconds: 5),
        );
        // `get_state` goes out; the guest command never ran (127), so the child ends.
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(listened, isTrue);
        sink.success(<Object?, Object?>{
          'type': 'exit',
          'code': 127,
          'expected': false,
          'killedBy': 'unknown',
          'stage': 'exited',
          'launch': 'proot',
        });
        await expectLater(
          connecting,
          throwsA(
            isA<PiBridgeUnavailable>()
                .having(
                  (PiBridgeUnavailable e) => e.stage,
                  'stage',
                  PiStage.failedHandshake,
                )
                .having(
                  (PiBridgeUnavailable e) => e.detail,
                  'detail',
                  contains('exit 127'),
                )
                .having(
                  (PiBridgeUnavailable e) => e.detail,
                  'detail',
                  contains('launch=proot'),
                ),
          ),
        );
      },
    );

    test('a fatal fault before the exit is named too', () async {
      final Future<NativePiRuntime> connecting = NativePiRuntime.connect(
        connectTimeout: const Duration(seconds: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));
      sink.success(<Object?, Object?>{
        'type': 'error',
        'code': 'stdout_overflow',
        'message': 'a record exceeded the limit',
        'restartable': true,
      });
      sink.success(<Object?, Object?>{
        'type': 'exit',
        'code': 137,
        'expected': false,
        'killedBy': 'overflow',
      });
      await expectLater(
        connecting,
        throwsA(
          isA<PiBridgeUnavailable>()
              .having(
                (PiBridgeUnavailable e) => e.detail,
                'detail',
                contains('fault=stdout_overflow'),
              )
              .having(
                (PiBridgeUnavailable e) => e.detail,
                'detail',
                contains('killedBy=overflow'),
              ),
        ),
      );
    });
  });
}
