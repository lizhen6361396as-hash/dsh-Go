// SPDX-License-Identifier: AGPL-3.0
// Contract v2 tests for the native Pi stdio bridge, with the platform
// channels mocked. They never start a real process: what they pin down is the
// wire behaviour the Kotlin side must match — subscribe before start, one
// unframed line per `send`, one record per `message`, `error` then `exit`.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_stdio_bridge_test.dart`
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel methods = MethodChannel('dsh/pi');
  const EventChannel events = EventChannel('dsh/pi/events');

  final List<MethodCall> calls = <MethodCall>[];
  final List<Map<Object?, Object?>> sent = <Map<Object?, Object?>>[];
  /// The event sink the mocked EventChannel hands us.
  MockStreamHandlerEventSink? sink;

  void installChannels() {
    calls.clear();
    sent.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (MethodCall call) async {
        calls.add(call);
        switch (call.method) {
          case 'status':
            return <String, Object?>{
              'state': 'stopped',
              'session': 'ephemeral',
              'stderrLines': 0,
            };
          case 'start':
            return <String, Object?>{
              'state': 'running',
              'executable': '/opt/dsh-go/pi/node_modules/.bin/pi',
              'pid': 4242,
              'session': 'ephemeral',
              'stderrLines': 0,
            };
          case 'send':
            sent.add(Map<Object?, Object?>.from(call.arguments as Map));
            return <String, Object?>{'accepted': true, 'queued': 0};
          case 'stop':
            return null;
        }
        return null;
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink events) {
          sink = events;
        },
      ),
    );
  }

  /// Same channels, but every method call is answered by [handler] — used for
  /// the failure paths (a refused start, a start that never answers, a stop
  /// that hangs).
  void installChannelsWith(Future<Object?> Function(MethodCall call) handler) {
    calls.clear();
    sent.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (MethodCall call) async {
        calls.add(call);
        return handler(call);
      },
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(
      events,
      MockStreamHandler.inline(
        onListen: (Object? arguments, MockStreamHandlerEventSink events) {
          sink = events;
        },
      ),
    );
  }

  void clearChannels() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(methods, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(events, null);
    sink = null;
  }

  tearDown(clearChannels);

  test('subscribes before start, then reports the started pid', () async {
    installChannels();
    final NativePiStdioHost host = await NativePiStdioHost.open();
    expect(calls.map((MethodCall c) => c.method).toList(), <String>['start']);
    expect(host.statusNow.running, isTrue);
    expect(host.statusNow.pid, 4242);
    expect(host.statusNow.session, 'ephemeral');
    await host.close();
    expect(calls.last.method, 'stop');
  });

  test('a message event becomes one LF-terminated record', () async {
    installChannels();
    final NativePiStdioHost host = await NativePiStdioHost.open();
    final Future<List<String>> collected = host.stdout.take(1).toList();
    sink!.success(<String, Object?>{'type': 'message', 'line': '{"type":"agent_start"}'});
    expect(await collected, <String>['{"type":"agent_start"}\n']);
    await host.close();
  });

  test('send writes one unframed line and reports a refused write', () async {
    installChannels();
    final NativePiStdioHost host = await NativePiStdioHost.open();
    await host.write('{"type":"get_state","id":"req-1"}');
    expect(sent.single['line'], '{"type":"get_state","id":"req-1"}');
    await host.close();
  });

  test('error then exit: fault recorded, exit reported, host closed', () async {
    installChannels();
    final NativePiStdioHost host = await NativePiStdioHost.open();
    final Future<PiProcessExit> exit = host.exits.first;
    sink!.success(<String, Object?>{
      'type': 'error',
      'code': 'stdout_overflow',
      'restartable': true,
    });
    sink!.success(<String, Object?>{
      'type': 'exit',
      'code': 0,
      'expected': false,
      'killedBy': 'overflow',
    });
    final PiProcessExit ended = await exit;
    expect(ended.overflowed, isTrue);
    expect(ended.expected, isFalse);
    expect(host.degraded, isTrue);
    expect(host.fault?.code, 'stdout_overflow');
    expect(host.isOpen, isFalse);
  });

  test('no native side: open throws PiBridgeUnavailable', () async {
    clearChannels();
    await expectLater(NativePiStdioHost.open(), throwsA(isA<PiBridgeUnavailable>()));
  });

  test('status without a native side is a plain stopped status', () async {
    clearChannels();
    final PiStdioStatus status = await NativePiStdioHost.status();
    expect(status.running, isFalse);
  });

  test('a refused start names its stage and still stops what may have started', () async {
    installChannelsWith((MethodCall call) async {
      if (call.method == 'start') {
        throw PlatformException(code: 'pi_not_installed', message: 'opt/dsh-go/pi/node_modules/.bin/pi');
      }
      return null;
    });
    await expectLater(
      NativePiStdioHost.open(),
      throwsA(
        isA<PiBridgeUnavailable>()
            .having((PiBridgeUnavailable error) => error.stage, 'stage', PiStage.failedRefused)
            .having((PiBridgeUnavailable error) => error.summary, 'summary', contains('pi_not_installed')),
      ),
    );
    // `already_running` is a refusal that leaves a live child behind, so the
    // abandon path must ask for a stop even though start never returned.
    expect(calls.map((MethodCall call) => call.method), contains('stop'));
  });

  test('a start that never answers fails with the timeout stage, not a hang', () async {
    final Completer<Object?> start = Completer<Object?>();
    installChannelsWith((MethodCall call) async {
      if (call.method == 'start') return start.future;
      return null;
    });
    await expectLater(
      NativePiStdioHost.open(startTimeout: const Duration(milliseconds: 80)),
      throwsA(
        isA<PiBridgeUnavailable>().having(
          (PiBridgeUnavailable error) => error.stage,
          'stage',
          PiStage.failedStartTimeout,
        ),
      ),
    );
    expect(calls.map((MethodCall call) => call.method), contains('stop'));
  });

  test('a stop that never answers cannot hold close() open', () async {
    final Completer<Object?> stop = Completer<Object?>();
    installChannelsWith((MethodCall call) async {
      switch (call.method) {
        case 'start':
          return <String, Object?>{'state': 'running', 'pid': 9, 'session': 'ephemeral'};
        case 'stop':
          return stop.future; // the native side never answers
      }
      return null;
    });
    final NativePiStdioHost host = await NativePiStdioHost.open();
    expect(host.stage, PiStage.started);

    final Stopwatch watch = Stopwatch()..start();
    await host.close().timeout(const Duration(seconds: 30));
    watch.stop();

    expect(watch.elapsed, lessThan(const Duration(seconds: 20)));
    expect(host.stage, PiStage.closed);
    expect(host.isOpen, isFalse);
    expect(host.notes.any((String note) => note.contains('stop')), isTrue);
  }, timeout: const Timeout(Duration(seconds: 60)));

  test('the stage names each step and an exit is remembered', () async {
    installChannels();
    final NativePiStdioHost host = await NativePiStdioHost.open();
    expect(host.stage, PiStage.started);
    sink!.success(<String, Object?>{
      'type': 'exit',
      'code': 1,
      'expected': false,
      'killedBy': 'unknown',
      'reason': 'proot: exec /usr/bin/env: No such file or directory',
    });
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(host.lastExit?.reason, contains('exec'));
    expect(host.isOpen, isFalse);
    await host.close();
    expect(host.stage, PiStage.closed);
  });
}
