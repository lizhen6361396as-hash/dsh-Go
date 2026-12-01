// SPDX-License-Identifier: AGPL-3.0
// The engine page's Pi row is drawn from the controller: every state change
// must reach the page as a distinct provider value, and the row's text and its
// three capsules must follow the controller's own rules.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';

/// Lets the stream provider deliver: riverpod's own `pump()` only advances one
/// microtask round, and an `async*` provider needs the event loop to resume.
Future<void> _settle() => Future<void>.delayed(const Duration(milliseconds: 20));

/// An in-memory store backend, so a controller built inside a test does not
/// depend on the platform preferences round-trip.
class _MemoryBackend implements PiConversationBackend {
  final Map<String, String> shared = <String, String>{};

  @override
  Future<String?> read(String key) async => shared[key];

  @override
  Future<void> write(String key, String value) async => shared[key] = value;

  @override
  Future<void> remove(String key) async => shared.remove(key);
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    // One Pi space, no policy gate: only the derived delegation capability is
    // process state here.
    PiPolicyRelay.delegateAvailable = false;
  });

  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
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
    // Its own controller inside the test zone, its own in-memory store, and the
    // handshake as an explicit gate. The shared singleton cannot be used here:
    // its `storeReady` is created at launch, outside this test's FakeAsync, and
    // `_openOwned` awaits it (storeBound) before it publishes `connecting`.
    final Completer<PiRuntimeHandle> handshake = Completer<PiRuntimeHandle>();
    final PiModeController controller = PiModeController(
      connector: ([PiStartCancellation? cancellation]) => handshake.future,
      store: PiConversationStore(backend: _MemoryBackend()),
    );

    // Every await below is a pump: a fake-clock timer only fires when the test
    // advances the clock, so nothing here can wait on a timer nobody pumps.
    try {
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: _PiRowProbe(controller))));

      unawaited(controller.open());
      // Past the store bound on purpose: the start reads the store before it
      // publishes `connecting`, and that read is bounded by the product's own
      // `storeBound`, so this is the code's deadline — not a guessed frame count.
      await tester.pump();
      await tester.pump(const Duration(seconds: 4));

      expect(controller.phase, PiModePhase.connecting,
          reason: 'the row is drawn from this state (busy=${controller.busy}, '
              'startAllowed=${controller.startAllowed}, banner=${controller.banner})');
      expect(controller.busy, isTrue);

      // What the person sees: the row is mid-start, 启动 and 重启 are off, and
      // 停止 / 取消 stay live so a handshake can always be escaped.
      expect(find.text('connecting'), findsOneWidget);
      expect(find.text('busy:true'), findsOneWidget);
      expect(find.text('start:false'), findsOneWidget);
      expect(find.text('restart:false'), findsOneWidget);
      expect(find.text('stop:true'), findsOneWidget);
      expect(find.text('cancel:true'), findsOneWidget);

      // The native side refuses the start (the phone's real failure mode).
      handshake.completeError(PiBridgeUnavailable('本机 Pi 拒绝了启动', stage: PiStage.failedRefused));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 20));

      expect(controller.phase, PiModePhase.failed,
          reason: 'a refused start must leave the failed row (banner=${controller.banner})');
      expect(find.text('failed'), findsOneWidget);
      expect(find.text('busy:false'), findsOneWidget);
      expect(find.text('start:true'), findsOneWidget);
      expect(find.text('restart:true'), findsOneWidget);
      expect(find.text('cancel:false'), findsOneWidget);
      expect(controller.failure, isNotNull);
      expect(controller.failureDetail, contains('failed:refused'));
    } finally {
      // Inside the test zone, and never awaited: `close()` reaches the store's
      // debounced write, and waiting for that from here would wait on a timer.
      unawaited(controller.close());
      await tester.pump(const Duration(seconds: 2));
    }
  });
}

/// The engine page's Pi row, reduced to what decides its text and its three
/// capsules. It reads the controller's own rules — `startAllowed`,
/// `stopAllowed`, `restartAllowed`, `cancelAllowed` — because that is what
/// PiEngineSection does; nothing here re-derives a rule from `busy`.
class _PiRowProbe extends StatelessWidget {
  const _PiRowProbe(this.controller);

  final PiModeController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: controller,
        builder: (BuildContext context, Widget? _) => Column(
          children: <Widget>[
            Text(controller.phase.name),
            Text('busy:${controller.busy}'),
            Text('start:${controller.startAllowed}'),
            Text('stop:${controller.stopAllowed}'),
            Text('restart:${controller.restartAllowed}'),
            Text('cancel:${controller.cancelAllowed}'),
          ],
        ),
      );
}
