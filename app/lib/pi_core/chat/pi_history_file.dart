// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): a kept conversation, encoded as a session Pi can load.
//
// Why this file exists
// --------------------
// Pi is started here as `pi --mode rpc --no-session`, so it keeps nothing by
// itself. But Pi 1.7.0 can still *load* a session from a file at runtime:
// `switch_session {sessionPath}` (`docs/rpc-commands.md`). Measured on the
// installed 1.7.0 with `--no-session`:
//
//   switch_session → {"success": true, "data": {"cancelled": false}}
//   get_state      → sessionFile: <path>, sessionId: <header id>, messageCount: 2
//   get_messages   → the two messages that were in the file
//
// So a conversation this app kept can be handed back to Pi as real context —
// no launch-argument change, no DSH involvement, no credential touched.
//
// Format (Pi 1.7.0 `docs/session-format.md`, version 3): a `session` header
// line, then one `message` entry per message, linked by `id`/`parentId`.
//
// What is encoded: the user's words and Pi's answers, in order. Tool cards and
// notices are not: a tool call without its matching tool result is not a valid
// context, and Pi's own tool blocks are already gone from this app's copy.
//
// This file only encodes. Writing it safely — the app-owned path, the confined
// conversation id, chunking under the command limits, the atomic rename — lives
// in `pi_history_stage.dart`, which is the single place that spells a shell
// command. Pure Dart either way: the exact bytes this produces were fed to the
// installed Pi to check that it loads them.
library;

import 'dart:convert';

import 'chat_models.dart';

/// One message of the kept conversation, as Pi will see it again.
class PiHistoryMessage {
  const PiHistoryMessage.user(this.text) : role = 'user';

  const PiHistoryMessage.assistant(this.text) : role = 'assistant';

  final String role;
  final String text;
}

/// Encodes a kept transcript as a Pi 1.7.0 session file (JSONL, version 3).
abstract final class PiSessionFile {
  /// Session format version this encoder writes (`docs/session-format.md`).
  static const int version = 3;

  /// Rows of [items] that become context: user and assistant text, in order.
  static List<PiHistoryMessage> messages(List<ChatItem> items) {
    final List<PiHistoryMessage> out = <PiHistoryMessage>[];
    for (final ChatItem item in items) {
      switch (item) {
        case UserMessageItem(:final String text):
          if (text.trim().isNotEmpty) out.add(PiHistoryMessage.user(text));
        case AssistantTextItem(:final String text):
          if (text.trim().isNotEmpty) out.add(PiHistoryMessage.assistant(text));
        default:
          // Thinking, tool cards and notices are not a valid Pi context on
          // their own: a tool call would need its matching tool result.
          break;
      }
    }
    return out;
  }

  /// The session file for [items], or null when there is nothing Pi could load.
  ///
  /// [sessionId] becomes the file's own id (Pi reports it as `sessionId`), so
  /// the app's conversation id travels with the history.
  static String? encode(
    List<ChatItem> items, {
    required String sessionId,
    String cwd = '/root',
    DateTime? now,
  }) {
    final List<PiHistoryMessage> messages = PiSessionFile.messages(items);
    if (messages.isEmpty) return null;
    return encodeMessages(messages, sessionId: sessionId, cwd: cwd, now: now);
  }

  /// The session file for messages that were already picked (staging may drop
  /// older ones to stay inside its byte ceiling).
  static String encodeMessages(
    List<PiHistoryMessage> messages, {
    required String sessionId,
    String cwd = '/root',
    DateTime? now,
  }) {
    final DateTime stamp = (now ?? DateTime.now()).toUtc();
    final StringBuffer buffer = StringBuffer()
      ..writeln(
        jsonEncode(<String, Object?>{
          'type': 'session',
          'version': version,
          'id': sessionId,
          'timestamp': stamp.toIso8601String(),
          'cwd': cwd,
        }),
      );
    String? parent;
    for (int i = 0; i < messages.length; i++) {
      final PiHistoryMessage message = messages[i];
      final String id = _entryId(i);
      final DateTime at = stamp.add(Duration(milliseconds: i));
      buffer.writeln(
        jsonEncode(<String, Object?>{
          'type': 'message',
          'id': id,
          'parentId': parent,
          'timestamp': at.toIso8601String(),
          'message': message.role == 'user'
              ? <String, Object?>{
                  'role': 'user',
                  'content': message.text,
                  'timestamp': at.millisecondsSinceEpoch,
                }
              : <String, Object?>{
                  'role': 'assistant',
                  'content': <Object?>[
                    <String, Object?>{'type': 'text', 'text': message.text},
                  ],
                  // The model that answered is not part of what this app keeps;
                  // Pi reads the content, not the attribution.
                  'api': 'unknown',
                  'provider': 'unknown',
                  'model': 'unknown',
                  'usage': <String, Object?>{
                    'input': 0,
                    'output': 0,
                    'cacheRead': 0,
                    'cacheWrite': 0,
                    'totalTokens': 0,
                    'cost': <String, Object?>{
                      'input': 0,
                      'output': 0,
                      'cacheRead': 0,
                      'cacheWrite': 0,
                      'total': 0,
                    },
                  },
                  'stopReason': 'stop',
                  'timestamp': at.millisecondsSinceEpoch,
                },
        }),
      );
      parent = id;
    }
    return buffer.toString();
  }

  static String _entryId(int index) => index.toRadixString(16).padLeft(8, '0');
}
