// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): Pi's transcript, in the chat page's own vocabulary.
//
// The chat page renders `List<ChatItem>` (dsh_client's view models) through the
// app's existing rows: markdown, thinking, tool cards, notices, turn gaps. Pi
// speaks a different protocol, so this file is the one translation step:
//
//   pi_core `ChatTranscript`  →  dsh `ChatItem`s
//
// It is a *projection*, not a client: no DshClient call, no session, no event
// is fabricated for the DSH engine. Nothing here can reach the Host — the
// values are built from Pi's own records and handed straight to widgets.
library;

import 'dart:convert';

import 'package:dsh_client/dsh_client.dart'
    show
        AssistantChatItem,
        ChatItem,
        NoticeChatItem,
        TextPart,
        ToolChatItem,
        ToolStatus,
        UserChatItem;

import '../pi_core/chat/chat_models.dart' as pi;

/// The user's text with the picked attachment names under it, so a sent
/// message always says what it carried.
String _withAttachments(String text, List<String> attachments) {
  if (attachments.isEmpty) return text;
  final String names = attachments.map((String name) => '📎 $name').join('  ');
  return text.trim().isEmpty ? names : '$text\n$names';
}

/// The projection of one Pi transcript snapshot.
class PiChatProjection {
  const PiChatProjection._();

  /// Chat items in Pi's own order.
  ///
  /// Keys are stable across snapshots so the list keeps its widgets (and the
  /// streaming row its state):
  ///  * a message keeps `rowKey` `pi-<pi id>` for both the streaming draft and
  ///    the committed item;
  ///  * `seq` only counts committed items, and only committed items carry one,
  ///    exactly like DSH's durable items and live drafts.
  static List<ChatItem> items(pi.ChatTranscript transcript) {
    final List<ChatItem> out = <ChatItem>[];
    var seq = 0;
    for (final pi.ChatItem item in transcript.items) {
      switch (item) {
        case pi.UserMessageItem():
          seq++;
          out.add(
            UserChatItem(
              seq: seq,
              time: DateTime.now(),
              text: _withAttachments(item.text, item.attachments),
              // Pi's own attachments are not DSH attachments: an inline image
              // lives inside the `prompt` record and a staged file lives in
              // Pi's inbox, so neither has an attachment id DSH could fetch.
              // They are shown as the picked names in the text instead of
              // pretending to be `session/attachment` rows.
              images: const [],
              files: const [],
            ),
          );
        case pi.AssistantTextItem():
          if (item.complete) {
            seq++;
            out.add(
              AssistantChatItem(
                id: 'a$seq',
                rowKey: 'pi-${item.id}',
                seq: seq,
                text: item.text,
                reasoning: '',
              ),
            );
          } else {
            out.add(
              AssistantChatItem(
                id: 'd${item.id}',
                rowKey: 'pi-${item.id}',
                text: item.text,
                reasoning: '',
                streaming: true,
              ),
            );
          }
        case pi.ThinkingItem():
          // DSH renders reasoning above the answer, collapsed: the same place
          // Pi's thinking belongs. A committed thought takes a seq of its own
          // so no two committed rows share one.
          if (item.complete) {
            seq++;
            out.add(
              AssistantChatItem(
                id: 'a$seq',
                rowKey: 'pi-${item.id}-think',
                seq: seq,
                text: '',
                reasoning: item.text,
              ),
            );
          } else {
            out.add(
              AssistantChatItem(
                id: 'd${item.id}t',
                rowKey: 'pi-${item.id}-think',
                text: '',
                reasoning: item.text,
                streaming: true,
              ),
            );
          }
        case pi.ToolCardItem():
          out.add(
            ToolChatItem(
              callId: 'pi-${item.id}',
              name: item.toolName,
              // Pi gives a compact preview; the card falls back to raw text
              // when it is not valid JSON (see tool_view.dart).
              arguments: _arguments(item.argsPreview),
              status: switch (item.status) {
                pi.ToolStatus.running => ToolStatus.running,
                pi.ToolStatus.ok => ToolStatus.succeeded,
                pi.ToolStatus.failed => ToolStatus.failed,
              },
              resultParts: item.output.isEmpty ? const [] : [TextPart(item.output)],
            ),
          );
        case pi.NoticeItem():
          seq++;
          out.add(
            // `pi` is not one of NoticeRow's DSH kinds, so the row shows Pi's
            // own sentence instead of mapping it onto a DSH failure code.
            // A Pi that is down is the failure card below the transcript, not
            // a turn notice.
            NoticeChatItem(seq: seq, kind: 'pi', text: item.text),
          );
      }
    }
    return out;
  }

  /// Pi's `arguments` preview as JSON text. A preview that is already JSON is
  /// kept as it is; anything else becomes a one-field object so the card can
  /// still show it verbatim.
  static String _arguments(String preview) {
    final String raw = preview.trim();
    if (raw.isEmpty) return '{}';
    try {
      final Object? decoded = jsonDecode(raw);
      if (decoded is Map) return raw;
    } on FormatException {
      // Not JSON: fall through.
    }
    return jsonEncode(<String, Object?>{'input': raw});
  }
}
