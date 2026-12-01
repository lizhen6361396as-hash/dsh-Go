// Staging a kept conversation as a Pi session file: the safety rules, alone.
//
// Everything here is pure: no Pi, no shell. The rules under test are the ones
// that make a `bash` write acceptable at all — a confined id, an app-owned path,
// chunks under Pi's 256 KiB command limit, and a byte-counted rename.

import 'dart:convert';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_history_stage.dart';
import 'package:flutter_test/flutter_test.dart';

/// CJK text: 3 bytes per character, so a character count is never a byte count.
List<ChatItem> cjkTurn(int index, {int chars = 3000}) => <ChatItem>[
  UserMessageItem(id: 'user-$index', text: '问$index：${'甲' * chars}'),
  AssistantTextItem(id: 'assistant-$index', text: '答$index：${'乙' * chars}', complete: true),
];

/// The whole JSON record the bridge would write for one `bash` command.
int recordBytes(String command) =>
    utf8.encode(jsonEncode(<String, dynamic>{'id': 'req-1', 'type': 'bash', 'command': command})).length;

void main() {
  group('conversation id confinement', () {
    test('app ids are accepted, anything path-shaped is not', () {
      expect(PiHistoryStage.validId('pi-1700000000000-1'), isTrue);
      expect(PiHistoryStage.validId('abc_1.2-3'), isTrue);
      expect(PiHistoryStage.validId('../etc/passwd'), isFalse);
      expect(PiHistoryStage.validId('a/b'), isFalse);
      expect(PiHistoryStage.validId('..'), isFalse);
      expect(PiHistoryStage.validId(''), isFalse);
      expect(PiHistoryStage.validId('a b'), isFalse);
      expect(PiHistoryStage.validId('x' * 65), isFalse);
      expect(PiHistoryStage.validId('pi-1\nrm -rf /'), isFalse);
    });

    test('a home with quotes, spaces or .. is refused, so no path is spelled', () {
      expect(PiHistoryStage.validHome('/root'), '/root');
      expect(PiHistoryStage.validHome('/root/'), '/root');
      expect(PiHistoryStage.validHome('/home/pi'), '/home/pi');
      expect(PiHistoryStage.validHome('/root/../etc'), isNull);
      expect(PiHistoryStage.validHome('/root"/x'), isNull);
      expect(PiHistoryStage.validHome('/root /x'), isNull);
      expect(PiHistoryStage.validHome('relative'), isNull);
      expect(PiHistoryStage.validHome(''), isNull);
    });

    test('the path is always the app-owned one under Pi home', () {
      expect(
        PiHistoryStage.pathFor('pi-1', home: '/root'),
        '/root/.pi/agent/dsh-go-history/pi-1.jsonl',
      );
      expect(PiHistoryStage.pathFor('../x', home: '/root'), isNull);
      expect(PiHistoryStage.pathFor('pi-1', home: '/root/../etc'), isNull);
    });
  });

  group('chunking under Pi command limit', () {
    test('long CJK history is written in chunks that each fit a command', () {
      // 20 turns × 2 × 3000 CJK chars ≈ 360 KB of UTF-8: big enough to need
      // several commands, small enough to stay under the staged ceiling.
      final List<ChatItem> items = <ChatItem>[for (int i = 0; i < 20; i++) ...cjkTurn(i)];
      final PiHistoryPlan plan = PiHistoryStage.plan(items: items, home: '/root', id: 'pi-long')!;
      expect(plan.truncated, isFalse);
      expect(plan.messages, 40);
      expect(plan.bytes, greaterThan(200 * 1024), reason: 'this is genuinely a big file');
      final List<String> writes =
          plan.commands.where((String c) => c.contains('base64 -d >>')).toList();
      expect(writes.length, greaterThan(1), reason: 'one command could not carry it');
      for (final String command in plan.commands) {
        expect(
          recordBytes(command),
          lessThanOrEqualTo(PiHistoryStage.maxCommandBytes),
          reason: 'a command over PiWire.MAX_COMMAND_BYTES is refused as too_long',
        );
        expect(
          utf8.encode(command).length,
          lessThan(PiHistoryStage.maxArgBytes),
          reason: 'a single argv over MAX_ARG_STRLEN fails the spawn with E2BIG (measured)',
        );
      }
      // The chunks, concatenated, decode back to exactly the staged file.
      // (A chunk may split a multi-byte character — it is appended as bytes, so
      // only the whole stream is UTF-8.)
      final StringBuffer base64Stream = StringBuffer();
      for (final String command in writes) {
        final RegExpMatch match =
            RegExp(r'''printf '%s' '([A-Za-z0-9+/=]+)' \| base64 -d''').firstMatch(command)!;
        base64Stream.write(match.group(1)!);
      }
      expect(utf8.decode(base64Decode(base64Stream.toString())), plan.jsonl);
    });

    test('the write is atomic: chunks go to .part, one verified rename publishes it', () {
      final PiHistoryPlan plan = PiHistoryStage.plan(items: cjkTurn(0), home: '/root', id: 'pi-atomic')!;
      expect(plan.commands.first, contains('mkdir -p "/root/.pi/agent/dsh-go-history"'));
      expect(plan.commands.first, contains('rm -f "${plan.path}.part"'));
      for (final String command in plan.commands.skip(1).take(plan.commands.length - 2)) {
        expect(command, contains('>> "${plan.path}.part"'));
      }
      final String last = plan.commands.last;
      expect(last, contains('wc -c < "${plan.path}.part"'));
      expect(last, contains('"${plan.bytes}"'), reason: 'the expected byte count is in the check');
      expect(last, contains('mv -f "${plan.path}.part" "${plan.path}"'));
      expect(last, contains('false'), reason: 'a short write must fail, not publish');
    });
  });

  group('bounds', () {
    test('a conversation past the byte ceiling is staged from its newest turns, and says so', () {
      final List<ChatItem> items = <ChatItem>[for (int i = 0; i < 60; i++) ...cjkTurn(i)];
      final PiHistoryPlan plan = PiHistoryStage.plan(items: items, home: '/root', id: 'pi-big')!;
      expect(plan.truncated, isTrue);
      expect(plan.droppedMessages, greaterThan(0));
      expect(plan.bytes, lessThanOrEqualTo(PiHistoryStage.maxStagedBytes));
      expect(plan.messages + plan.droppedMessages, 120);
      // The tail of the conversation survives: the last turn is in the file.
      expect(plan.jsonl, contains('问59'));
      expect(plan.jsonl, isNot(contains('问0：')));
      // Dropped in pairs, so a question never loses its answer.
      expect(plan.droppedMessages.isEven, isTrue);
    });

    test('tool cards and notices never enter the staged context', () {
      final List<ChatItem> items = <ChatItem>[
        const UserMessageItem(id: 'u', text: '跑一下'),
        const ToolCardItem(id: 't', toolName: 'bash', output: 'SECRET-TOOL-OUTPUT'),
        const NoticeItem(id: 'n', text: 'NOTICE-TEXT'),
        const AssistantTextItem(id: 'a', text: '好了', complete: true),
      ];
      final PiHistoryPlan plan = PiHistoryStage.plan(items: items, home: '/root', id: 'pi-text')!;
      expect(plan.messages, 2);
      expect(plan.jsonl, isNot(contains('SECRET-TOOL-OUTPUT')));
      expect(plan.jsonl, isNot(contains('NOTICE-TEXT')));
    });

    test('nothing to stage → no plan at all', () {
      expect(PiHistoryStage.plan(items: const <ChatItem>[], home: '/root', id: 'pi-x'), isNull);
      expect(
        PiHistoryStage.plan(
          items: const <ChatItem>[NoticeItem(id: 'n', text: '只是提示')],
          home: '/root',
          id: 'pi-x',
        ),
        isNull,
      );
    });
  });
}
