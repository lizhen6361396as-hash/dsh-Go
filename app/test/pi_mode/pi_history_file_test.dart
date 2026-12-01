// The kept conversation, encoded as a Pi 1.7.0 session file.
//
// The bytes this produces were fed to the installed `pi` (1.7.0) through its
// own `bash` + `switch_session`: `get_state` reported messageCount 4 and
// `get_messages` returned exactly the user/assistant rows — so this is the
// format Pi really loads, not a guess at it.

import 'dart:convert';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_history_file.dart';
import 'package:flutter_test/flutter_test.dart';

const List<ChatItem> _rows = <ChatItem>[
  UserMessageItem(id: 'user-1', text: '第一个问题'),
  ThinkingItem(id: 'think-1', text: '想一想', complete: true),
  AssistantTextItem(id: 'assistant-1', text: '第一个回答', complete: true),
  ToolCardItem(id: 'tool-1', toolName: 'bash', argsPreview: 'ls', output: 'a.txt', status: ToolStatus.ok),
  NoticeItem(id: 'notice-1', text: '一条提示'),
  UserMessageItem(id: 'user-2', text: '第二个问题'),
  AssistantTextItem(id: 'assistant-2', text: '第二个回答', complete: true),
];

void main() {
  test('only user and assistant text become context, in order', () {
    final List<PiHistoryMessage> messages = PiSessionFile.messages(_rows);
    expect(messages.map((PiHistoryMessage m) => '${m.role}:${m.text}').toList(), <String>[
      'user:第一个问题',
      'assistant:第一个回答',
      'user:第二个问题',
      'assistant:第二个回答',
    ]);
  });

  test('the file is a version-3 session header plus a linked message chain', () {
    final String jsonl = PiSessionFile.encode(_rows, sessionId: 'pi-conv-1')!;
    final List<Map<String, dynamic>> lines = const LineSplitter()
        .convert(jsonl)
        .where((String line) => line.trim().isNotEmpty)
        .map((String line) => jsonDecode(line) as Map<String, dynamic>)
        .toList();
    expect(lines.length, 5, reason: 'header + 4 messages');
    expect(lines.first['type'], 'session');
    expect(lines.first['version'], PiSessionFile.version);
    expect(lines.first['id'], 'pi-conv-1');
    expect(lines.first['cwd'], '/root');
    String? parent;
    for (final Map<String, dynamic> entry in lines.skip(1)) {
      expect(entry['type'], 'message');
      expect(entry['parentId'], parent, reason: 'a linear chain, as Pi writes it');
      parent = entry['id'] as String?;
    }
    final Map<String, dynamic> assistant = (lines[2]['message'] as Map<String, dynamic>);
    expect(assistant['role'], 'assistant');
    expect((assistant['content'] as List<Object?>).first, <String, Object?>{'type': 'text', 'text': '第一个回答'});
  });

  test('nothing worth loading → no file', () {
    expect(PiSessionFile.encode(const <ChatItem>[], sessionId: 'x'), isNull);
    expect(
      PiSessionFile.encode(const <ChatItem>[NoticeItem(id: 'n', text: '只是提示')], sessionId: 'x'),
      isNull,
    );
  });

  test('nothing worth loading → no file', () {
    expect(PiSessionFile.encode(const <ChatItem>[], sessionId: 'x'), isNull);
    expect(
      PiSessionFile.encode(const <ChatItem>[NoticeItem(id: 'n', text: '只是提示')], sessionId: 'x'),
      isNull,
    );
  });
}
