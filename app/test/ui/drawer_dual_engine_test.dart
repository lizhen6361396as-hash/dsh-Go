// SPDX-License-Identifier: AGPL-3.0
// The drawer lists **one** engine's conversations, and offers no way across.
//
// v29 put a 「DSH 对话」 row at the top of Pi's list, because the drawer was where
// the engine was switched. v30 switches the shown engine on the engine page (the
// two switch rows), so that row is gone: while the page shows Pi the drawer lists
// Pi's conversations, while it shows DSH it lists the DSH ones — never both, and
// never a cross-engine entry.
//
// Run inside the app tree: `flutter test test/ui/drawer_dual_engine_test.dart`
library;

import 'dart:convert';
import 'dart:io';

import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_app/pi_mode/pi_mode_availability.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/ui/shell/drawer/pi_conversation_list.dart';
import 'package:dsh_app/ui/shell/drawer/session_tile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../shell/golden_harness.dart';

/// What v30 writes: one space, two kept conversations, the newer one selected.
String _keptDocument() => jsonEncode(<String, Object?>{
      'v': 1,
      'selected': <String, Object?>{PiMaster.local: 'pi-b'},
      'conversations': <String, Object?>{
        'local/pi-a': <String, Object?>{
          'at': 1000,
          'items': <Object?>[
            <String, Object?>{'t': 'u', 'id': 'u-a', 'text': 'older question'},
          ],
        },
        'local/pi-b': <String, Object?>{
          'at': 2000,
          'items': <Object?>[
            <String, Object?>{'t': 'u', 'id': 'u-b', 'text': 'newer question'},
          ],
        },
      },
    });

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{PiConversationStore.preferenceKey: _keptDocument()});
  });

  testWidgets('the Pi list shows the kept conversations and no way back to DSH', (WidgetTester tester) async {
    usePhoneSurface(tester);
    // The list reads the app-wide controller, which restores from the seeded
    // document.
    await piMode.storeReady;
    await tester.pumpWidget(goldenApp(
      home: Scaffold(body: PiConversationList(onClose: () {})),
      brightness: Brightness.light,
    ));
    await tester.pump();

    expect(find.text('newer question'), findsOneWidget);
    expect(find.text('older question'), findsOneWidget);
    expect(find.byType(SessionTile), findsNWidgets(2), reason: 'one row per kept conversation, nothing else');
    // The v29 「DSH 对话」 row is gone: the engine is chosen on the engine page.
    expect(find.text('DSH 对话'), findsNothing);
    expect(find.text('DSH chats'), findsNothing);
  });

  test('the drawer follows the shown engine, not the running one', () async {
    final ProviderContainer container = ProviderContainer(
      overrides: [piModeAvailableProvider.overrideWithValue(true)],
    );
    addTearDown(container.dispose);
    final PiEngineController engine = container.read(piEngineProvider.notifier);
    // Nothing is running, and the page still shows DSH: the drawer lists DSH.
    expect(container.read(piEngineActiveProvider), isFalse);
    expect(container.read(chatViewKeyProvider), isNull);

    // The engine page's Pi row: pure UI, nothing started.
    await engine.show(ChatEngine.pi);
    expect(container.read(piEngineActiveProvider), isTrue);
    expect(container.read(chatViewKeyProvider), piChatKey);
    expect(container.read(piEngineProvider).piOn, isFalse, reason: 'showing Pi does not turn it on');

    await engine.show(ChatEngine.dsh);
    expect(container.read(piEngineActiveProvider), isFalse);
    expect(container.read(chatViewKeyProvider), isNull);
  });

  test('the drawer has no cross-engine entry in code either', () {
    // The row that was removed must not come back as a different widget: nothing
    // under the drawer may switch the shown engine.
    final String list = File('lib/ui/shell/drawer/pi_conversation_list.dart').readAsStringSync();
    for (final String gone in <String>['_DshRow', 'selectDsh', 'selectPi', 'dshChats']) {
      expect(list.contains(gone), isFalse, reason: 'pi_conversation_list.dart still mentions $gone');
    }
    final String drawer = File('lib/ui/shell/sessions_drawer.dart').readAsStringSync();
    expect(drawer.contains('PiConversationList('), isTrue);
    expect(drawer.contains('piEngineActiveProvider'), isTrue, reason: 'the list is chosen by the shown engine');
  });
}
