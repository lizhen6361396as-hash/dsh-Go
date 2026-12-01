// The real entry: not a canvas built for the test, but the shell's own
// `ChatScreen` — the widget lib/ui/chat/chat_screen.dart hands to the app — with
// agy selected as the mode.
//
// Two things this pins:
//  * the agy branch in `ChatScreen.build()` exists and draws `AgyChatPage` inside
//    the shell's Scaffold (a TextField without a Material ancestor is an assertion,
//    not a style choice);
//  * opening the page is a view change: nothing is started, stopped or created on
//    the host by the route entry.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_mode.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/agy/agy_engine_strip.dart';
import 'package:dsh_app/ui/chat/chat_screen.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A stopped host that records every method it is asked for.
class _Host implements AgyTransport {
  final List<String> calls = <String>[];
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();

  @override
  Stream<AgyJson> get events => _events.stream;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add(method);
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'state': 'stopped'}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

/// The shell's agy mode, holding a controller over the fake host: exactly the seam
/// `AgyModeController.controller` opens for a test.
class _Mode extends AgyModeController {
  _Mode(this._injected);

  final AgyController _injected;

  @override
  AgyController get controller => _injected;

  /// agy is already the selected mode: the provider's own `build()` would start
  /// from `false` and `enter()` cannot set state before the notifier is built.
  @override
  bool build() {
    ref.onDispose(() => unawaited(_injected.close()));
    return true;
  }
}

void main() {
  testWidgets('the real ChatScreen draws agy when the mode is on, and starts nothing', (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    final _Host host = _Host();
    final AgyController controller = AgyController(transport: host);
    final ChatHarness harness = ChatHarness();
    final Override agyOn = agyModeProvider.overrideWith(() => _Mode(controller));

    usePhoneView(tester);
    await tester.pumpWidget(
      testApp(
        Scaffold(body: ChatScreen(onOpenDrawer: () {})),
        overrides: <Override>[...harness.overrides, agyOn],
      ),
    );
    for (int i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }

    // The shell's own branch (chat_screen.dart: `final bool agyActive = ref.watch(agyModeProvider)`).
    expect(tester.takeException(), isNull, reason: 'no assertion from drawing agy inside the shell');
    expect(find.byType(AgyChatPage), findsOneWidget);
    expect(find.byType(AgyEngineBar), findsOneWidget, reason: 'the compact engine line, not the old card');
    expect(find.byType(Composer), findsOneWidget, reason: "agy's page uses the real composer");
    // The 72dp opaque card under the header is gone: what is left of the engine
    // surface is a single line (or nothing at all while agy is healthy).
    expect(
      tester.getSize(find.byType(AgyEngineBar)).height,
      lessThan(64),
      reason: 'the engine surface is a line above the composer, never a block',
    );
    expect(find.text(AgyText.statusStopped), findsWidgets, reason: 'a stopped host is stated, not blank');

    // Route entry is a view change: the host was read, never started.
    expect(host.calls, containsAll(<String>['caps', 'status']));
    expect(
      host.calls.where((String m) => m == 'start' || m == 'stop' || m == 'newSession'),
      isEmpty,
      reason: 'entering agy must not touch the child',
    );

    await tester.pumpWidget(const SizedBox());
  });
}
