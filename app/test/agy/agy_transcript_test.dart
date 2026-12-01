// The agy transcript fold: streaming text, tool rows, and how a turn ends.
library;

import 'package:dsh_app/agy/agy_transcript.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('streamed deltas grow one assistant row and finish stops it', () {
    final AgyTranscript transcript = AgyTranscript();
    transcript.addUser('你好');
    transcript.appendText('你');
    transcript.appendText('好');

    final List<AssistantChatItem> assistants = transcript.items.whereType<AssistantChatItem>().toList();
    expect(assistants, hasLength(1));
    expect(assistants.single.text, '你好');
    expect(assistants.single.streaming, isTrue);
    expect(transcript.items.whereType<UserChatItem>().single.text, '你好');

    transcript.finish(stopReason: 'end_turn');
    expect(transcript.items.whereType<AssistantChatItem>().single.streaming, isFalse);
    expect(transcript.streaming, isFalse);
  });

  test('a cancelled turn keeps its text and adds one notice', () {
    final AgyTranscript transcript = AgyTranscript();
    transcript.appendText('半句');
    transcript.finish(stopReason: 'cancelled');

    expect(transcript.items.whereType<AssistantChatItem>().single.text, '半句');
    expect(transcript.items.whereType<NoticeChatItem>().single.kind, 'aborted');
  });

  test('tool calls update in place by callId', () {
    final AgyTranscript transcript = AgyTranscript();
    transcript.upsertTool(callId: 't1', name: 'bash', arguments: '{"command":"ls"}');
    transcript.upsertTool(callId: 't1', status: ToolStatus.succeeded, output: 'a.txt');

    final ToolChatItem tool = transcript.items.whereType<ToolChatItem>().single;
    expect(tool.name, 'bash');
    expect(tool.status, ToolStatus.succeeded);
    expect(tool.resultText, 'a.txt');
  });

  test('a permission marks its tool as waiting, not as approved', () {
    final AgyTranscript transcript = AgyTranscript();
    transcript.upsertTool(callId: 't1', name: 'bash', status: ToolStatus.running);
    transcript.markToolAwaiting('t1');
    expect(transcript.items.whereType<ToolChatItem>().single.status, ToolStatus.awaitingApproval);
    // Only an explicit answer moves it back to running.
    transcript.markToolRunning('t1');
    expect(transcript.items.whereType<ToolChatItem>().single.status, ToolStatus.running);
  });
}
