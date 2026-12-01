// SPDX-License-Identifier: AGPL-3.0
// Regression: every Pi phase change must reach every view.
//
// The bug this pins down (v2, build 5902ca0): `piModeUpdatesProvider` was a
// `StreamProvider<void>` over a `Stream<void>` of `null`s. Riverpod only
// notifies when the new state differs from the previous one
// (`ProviderElement.defaultUpdateShouldNotify` is `previous != next`) and
// `AsyncValue.==` compares the carried value, so `AsyncData<void>(null)` was
// equal to itself and every notification after the first was dropped. The
// engine page therefore stayed on 「正在启动本机 Pi…」 with 启动/停止/重启 all
// disabled — for a start that had failed seconds ago, and for one that had
// succeeded. The fix carries a revision, so each change is a distinct value.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_phase_updates_test.dart`
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';

/// Lets the stream provider deliver: riverpod's own `pump()` only advances one
/// microtask round, and an `async*` provider needs the event loop to resume.
Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel methods = MethodChannel('dsh/pi');
  const EventChannel events = EventChannel('dsh/pi/events');

  MockStreamHandlerEventSink? sink;

  /// Holds `start` open, so a test can observe the connecting phase.
  Completer<Object?>? startGate;

  void installChannels({bool holdStart = false}) {
    startGate = holdStart ? Completer<Object?>() : null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      methods,
      (MethodCall call) async {
        switch (call.method) {
          case 'start':
            if (startGate != null) return startGate!.future;
            return <String, Object?>{'state': 'running', 'pid': 11, 'session': 'ephemeral'};
          case 'status':
            return <String, Object?>{'state': 'stopped', 'session': 'ephemeral'};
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

  void clearChannels() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(methods, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockStreamHandler(events, null);
    sink = null;
    startGate = null;
  }

  tearDown(() async {
    clearChannels();
    if (piMode.isOpen) await piMode.close();
  });

  test('every controller change is a distinct provider value', () async {
    // No native side at all: `open()` fails fast and deterministically.
    final ProviderContainer container = ProviderContainer();
    addTearDown(container.dispose);
    final List<int> revisions = <int>[];
    final ProviderSubscription<AsyncValue<int>> subscription = container.listen<AsyncValue<int>>(
      piModeUpdatesProvider,
      (AsyncValue<int>? previous, AsyncValue<int> next) {
        final int? value = next.value;
        if (value != null) revisions.add(value);
      },
      fireImmediately: true,
    );
    addTearDown(subscription.close);
    await _settle();

    await piMode.open();
    await _settle();

    expect(piMode.phase, PiModePhase.failed);
    expect(piMode.busy, isFalse);
    // 0 (initial), then one per notification: connecting, failed.
    expect(revisions.length, greaterThanOrEqualTo(3), reason: 'revisions: $revisions');
    expect(revisions.toSet().length, revisions.length, reason: 'a repeated value would be dropped: $revisions');
    expect(revisions, orderedEquals(<int>[...revisions]..sort()));

    // A failed connection is retryable: 「启动 Pi」 must not be a silent no-op.
    final int before = revisions.length;
    await piMode.open();
    await _settle();
    expect(revisions.length, greaterThan(before), reason: 'the retry did not notify: $revisions');
  });

  testWidgets('the engine page row leaves 正在启动本机 Pi… and re-enables its buttons', (WidgetTester tester) async {
    installChannels(holdStart: true);
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: _PiRowProbe())));

    unawaited(piMode.open());
    for (int i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }
    expect(find.text('connecting'), findsOneWidget);
    expect(find.text('busy:true'), findsOneWidget);
    // Exactly the three enable rules of PiEngineSection while a start is in flight.
    expect(find.text('start:false'), findsOneWidget);
    expect(find.text('stop:false'), findsOneWidget);
    expect(find.text('restart:false'), findsOneWidget);

    // The native side refuses the start (the phone's real failure mode).
    startGate!.completeError(PlatformException(code: 'pi_not_installed', message: 'opt/dsh-go/pi/...'));
    for (int i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 1));
    }

    expect(find.text('failed'), findsOneWidget);
    expect(find.text('busy:false'), findsOneWidget);
    expect(find.text('start:true'), findsOneWidget);
    expect(find.text('restart:true'), findsOneWidget);
    expect(piMode.failure, isNotNull);
    expect(piMode.failureDetail, contains('failed:refused'));
  });
}

/// The engine page's Pi row, reduced to what decides its text and its three
/// buttons (PiEngineSection reads `piModeUpdatesProvider`, then `piMode.busy`
/// and `piMode.phase`). Kept minimal so the test needs no app theme or l10n.
class _PiRowProbe extends ConsumerWidget {
  const _PiRowProbe();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(piModeUpdatesProvider);
    final bool busy = piMode.busy;
    final PiModePhase phase = piMode.phase;
    final bool running = phase == PiModePhase.ready;
    final bool failed = phase == PiModePhase.failed;
    final bool startEnabled = !(busy || running || phase == PiModePhase.connecting);
    final bool stopEnabled = !(busy || (!running && !failed && phase == PiModePhase.closed));
    final bool restartEnabled = !busy;
    return Column(
      children: <Widget>[
        Text(phase.name),
        Text('busy:$busy'),
        Text('start:$startEnabled'),
        Text('stop:$stopEnabled'),
        Text('restart:$restartEnabled'),
      ],
    );
  }
}
