// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: the projection is pure, and the Pi path never talks to the engine.
//
// Two things are pinned here, both from the session audit:
//  1. Pi's transcript becomes the chat's own row models, in order, with stable
//     keys (a streaming draft keeps its row when it commits).
//  2. Nothing on the Pi path (its providers, its view, the engine page's
//     selector) can reach the DSH engine: no `EngineControl`, no
//     `activeConnectionProvider`, no `chatProvider`, no `DshClient`. The check
//     reads the sources, so a later edit that adds one fails here instead of
//     on a phone.
import 'dart:io';

import 'package:dsh_app/pi_core/chat/chat_models.dart' as pi;
import 'package:dsh_app/pi_mode/pi_chat_projection.dart';
import 'package:dsh_app/pi_mode/pi_engine.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('PiChatProjection', () {
    test('maps every Pi item onto the chat rows, in order', () {
      const pi.ChatTranscript transcript = pi.ChatTranscript(
        items: <pi.ChatItem>[
          pi.UserMessageItem(id: 'u1', text: 'hello'),
          pi.ThinkingItem(id: 't1', text: 'thinking…', complete: true),
          pi.AssistantTextItem(id: 'a1', text: 'hi there', complete: true),
          pi.ToolCardItem(id: 'c1', toolName: 'bash', argsPreview: '{"command":"ls"}', output: 'a.txt', status: pi.ToolStatus.ok),
          pi.NoticeItem(id: 'n1', text: 'note'),
        ],
      );

      final List<ChatItem> items = PiChatProjection.items(transcript);
      expect(items.length, 5);
      expect(items[0], isA<UserChatItem>());
      expect((items[0] as UserChatItem).text, 'hello');
      expect((items[1] as AssistantChatItem).reasoning, 'thinking…');
      expect((items[2] as AssistantChatItem).text, 'hi there');
      expect((items[2] as AssistantChatItem).streaming, isFalse);
      final ToolChatItem tool = items[3] as ToolChatItem;
      expect(tool.name, 'bash');
      expect(tool.status, ToolStatus.succeeded);
      expect(tool.arguments, '{"command":"ls"}');
      expect(tool.resultText, 'a.txt');
      expect(items[4], isA<NoticeChatItem>());
    });

    test('a streaming answer keeps its row key when it commits', () {
      const pi.ChatTranscript draft = pi.ChatTranscript(
        items: <pi.ChatItem>[pi.AssistantTextItem(id: 'a7', text: 'partial')],
        streaming: true,
      );
      const pi.ChatTranscript done = pi.ChatTranscript(
        items: <pi.ChatItem>[pi.AssistantTextItem(id: 'a7', text: 'complete', complete: true)],
      );

      final AssistantChatItem before = PiChatProjection.items(draft).single as AssistantChatItem;
      final AssistantChatItem after = PiChatProjection.items(done).single as AssistantChatItem;
      expect(before.streaming, isTrue);
      expect(before.seq, isNull);
      expect(after.seq, isNotNull);
      expect(before.key, after.key, reason: 'the row must not be rebuilt on commit');
    });

    test('a message sent mid-answer keeps every row, in the order it was sent', () {
      // 插话: the second user row is appended while the first answer still
      // streams. The projection must not drop it, reorder it, or lose the
      // streaming row it was appended after.
      const pi.ChatTranscript transcript = pi.ChatTranscript(
        streaming: true,
        items: <pi.ChatItem>[
          pi.UserMessageItem(id: 'u1', text: 'first'),
          pi.AssistantTextItem(id: 'a1', text: 'still writing', complete: false),
          pi.UserMessageItem(id: 'u2', text: 'second'),
        ],
      );

      final List<ChatItem> items = PiChatProjection.items(transcript);
      expect(items, hasLength(3));
      expect(items[0], isA<UserChatItem>());
      expect((items[0] as UserChatItem).text, 'first');
      expect(items[1], isA<AssistantChatItem>());
      expect((items[1] as AssistantChatItem).streaming, isTrue);
      expect(items[2], isA<UserChatItem>());
      expect((items[2] as UserChatItem).text, 'second');
      // A streaming row has no seq; the committed user rows keep theirs, in
      // order, so the list is stable across the next frame.
      expect((items[2] as UserChatItem).seq, greaterThan((items[0] as UserChatItem).seq));
    });

    test('arguments that are not JSON stay visible', () {
      const pi.ChatTranscript transcript = pi.ChatTranscript(
        items: <pi.ChatItem>[pi.ToolCardItem(id: 'c1', toolName: 'read', argsPreview: 'src/main.dart (truncated')],
      );
      final ToolChatItem tool = PiChatProjection.items(transcript).single as ToolChatItem;
      expect(tool.arguments, contains('src/main.dart'));
    });
  });

  group('Pi never reaches the DSH engine', () {
    // Files that make up the Pi path: providers, view, projection, controller.
    //
    // `lib/ui/engine/pi_engine_section.dart` used to be on this list. It is not
    // any more, on purpose: v31 gives every engine its own row with its own
    // 启动 · 停止 · 重启, so the engine page renders the DSH capsules
    // (`EngineActions`, `localRuntimeProvider`) next to Pi's. The rule that still
    // holds — and the one that matters — is that nothing under `lib/pi_mode/`
    // touches the DSH engine: `pi_engine_buttons_test` scans that directory for
    // it, and this list still covers every Pi-mode file.
    const List<String> piPath = <String>[
      'lib/pi_mode/pi_engine.dart',
      'lib/pi_mode/pi_chat_state.dart',
      'lib/pi_mode/pi_chat_projection.dart',
      'lib/ui/chat/pi_chat_view.dart',
      'lib/ui/chat/pi_model_sheet.dart',
    ];

    // Symbols that would put a DSH call on the Pi path.
    const List<String> forbidden = <String>[
      'EngineControl',
      'activeConnectionProvider',
      'chatProvider',
      'DshClient',
      'sessionsProvider',
      'currentSessionProvider.notifier',
    ];

    test('the synthetic key is not a DSH session id', () {
      expect(piChatKey, 'pi:local');
      expect(isPiChatKey(piChatKey), isTrue);
      expect(isPiChatKey('01J8Z0M8V6Q8R2T4Y6B8N0P2Q4'), isFalse);
      expect(isPiChatKey(null), isFalse);
    });

    test('the Pi path does not reference the engine, a connection or a session store', () {
      for (final String path in piPath) {
        final File file = File(path);
        expect(file.existsSync(), isTrue, reason: '$path is missing');
        // Comments are prose (they say what is *not* used): only code counts.
        final String code = file
            .readAsLinesSync()
            .where((String line) => !line.trimLeft().startsWith('//'))
            .join('\n');
        for (final String symbol in forbidden) {
          final RegExp word = RegExp('(^|[^A-Za-z0-9_\$])${RegExp.escape(symbol)}([^A-Za-z0-9_\$]|\$)');
          expect(
            word.hasMatch(code),
            isFalse,
            reason: '$path must not reference $symbol in code: the Pi path is local only',
          );
        }
      }
    });

    test('the Pi path imports no engine, connection or session controller', () {
      for (final String path in piPath) {
        final String imports = File(path)
            .readAsLinesSync()
            .where((String line) => line.trimLeft().startsWith('import '))
            .join('\n');
        for (final String file in <String>[
          'state/engine_control.dart',
          'state/connection_state.dart',
          'state/chat_state.dart',
          'runtime/runtime_state.dart',
        ]) {
          expect(imports.contains(file), isFalse, reason: '$path must not import $file');
        }
      }
    });
  });
}
