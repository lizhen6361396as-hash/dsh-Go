// The agy tool row: one ACP tool call, drawn as a line a person can read.
//
// What the 315028 screenshot showed, and what this file pins:
//
//   * agy's `tool_call.title` is English prose the agent wrote. The shared
//     `ToolRow` printed the whole title in its verb slot (「File ../opt/…」) and,
//     because the ACP host forwards only `{title, kind, status}`, opened every
//     completed call onto an empty 「结果 / 没有输出」 block.
//   * A row now: localized verb from the ACP `kind` + the agent's own detail;
//     nothing to show ⇒ one quiet line (no empty result block, no repeated
//     「完成」); real output / diff / error ⇒ kept, expandable; running / waiting
//     / failed / cancelled still say so.
//   * The assistant's prose is never touched by a tool update.
//
// The rows are built the way the app builds them: an ACP `session/update` JSON →
// `AgyUpdate.parse` → `AgyTranscript.upsertTool` → a real `ToolChatItem`, then the
// widget is pumped. Run inside the app tree: `flutter test test/agy/agy_tool_row_test.dart`
library;

import 'package:dsh_app/agy/agy_transcript.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/ui/agy/agy_tool_label.dart';
import 'package:dsh_app/ui/agy/agy_tool_row.dart';
import 'package:dsh_app/ui/chat/render/diff_view.dart';
import 'package:dsh_app/ui/common/expand_reveal.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// The fold the controller performs for one `tool_call` update (see
/// `AgyController._applyUpdate`): the same three fields, nothing invented.
ToolStatus _status(String? raw) => switch (raw) {
  'pending' || 'in_progress' || 'running' => ToolStatus.running,
  'completed' || 'success' || 'succeeded' => ToolStatus.succeeded,
  'failed' || 'error' => ToolStatus.failed,
  'cancelled' || 'canceled' => ToolStatus.cancelled,
  _ => ToolStatus.running,
};

/// ACP `session/update` → the row the page would draw, through the real parser
/// and the real fold.
ToolChatItem _fold(AgyJson update) {
  final AgyUpdate? parsed = AgyUpdate.parse(update);
  expect(parsed, isA<AgyToolCallUpdate>(), reason: 'a tool_call update must reach the fold');
  final AgyToolCallUpdate tool = parsed! as AgyToolCallUpdate;
  // Exactly what `AgyController._applyUpdate` does with the bounded content the
  // host forwarded: text is the row's output, a diff is its `diffs` metadata.
  final String text = tool.content.whereType<AgyToolText>().map((AgyToolText piece) => piece.text).join('\n');
  final List<Map<String, Object?>> diffs = tool.content
      .whereType<AgyToolDiff>()
      .map(
        (AgyToolDiff diff) => <String, Object?>{
          if (diff.path.isNotEmpty) 'path': diff.path,
          'oldText': diff.oldText,
          'newText': diff.newText,
          if (diff.truncated) 'truncated': true,
        },
      )
      .toList(growable: false);
  final AgyTranscript transcript = AgyTranscript();
  transcript.upsertTool(
    callId: tool.toolCallId,
    name: tool.title,
    arguments: tool.rawInput,
    output: text.isNotEmpty ? text : tool.rawOutput,
    status: _status(tool.status),
    kind: tool.toolKind,
    diffs: diffs,
  );
  return transcript.items.whereType<ToolChatItem>().single;
}

Future<void> _noop(ApprovalRequest request, ApprovalDecision decision) async {}

Widget _row(ToolChatItem item) => testApp(
  Scaffold(
    backgroundColor: Colors.transparent,
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: AgyToolRow(item: item, onRespond: _noop),
    ),
  ),
);

/// Nothing here settles: a running call draws a live orb, so the row is pumped
/// frame by frame (the app's own tests do the same).
Future<void> _pump(WidgetTester tester, ToolChatItem item) async {
  usePhoneView(tester);
  await tester.pumpWidget(_row(item));
  await _frames(tester);
}

Future<void> _frames(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 320));
  await _frames(tester);
}

/// The one text that is the row's own target (its detail), not a label.
Finder _target(String value) => find.text(value);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the label of one call', () {
    test('a protocol kind is the verb; the title stays the detail', () {
      final AgyToolLine line = agyToolLine(title: 'File ../opt/app/package.json', kind: 'read');
      expect(line.verb, appL10n.botsGlyphRead);
      expect(line.target, '../opt/app/package.json');
      expect(line.kind, AgyToolKind.read);
    });

    test('with no kind, a recognizable tool word still names the action', () {
      expect(agyToolLine(title: 'Update file ../a/b.dart').verb, appL10n.commonEdit);
      expect(agyToolLine(title: 'Update file ../a/b.dart').target, '../a/b.dart');
      expect(agyToolLine(title: 'view_file ../a/b.dart').verb, appL10n.botsGlyphRead);
      expect(agyToolLine(title: 'run_command: npm test').verb, appL10n.botsGlyphRun);
    });

    test('an unreadable English title is kept whole, never guessed at', () {
      final AgyToolLine line = agyToolLine(title: 'Deploy the staging cluster now');
      expect(line.verb, appL10n.activityToolCall, reason: 'no kind, no recognizable tool word');
      expect(line.target, 'Deploy the staging cluster now', reason: 'the agent\'s own words survive');
      expect(line.kind, AgyToolKind.other);
    });

    test('a placeholder title is not printed as if it were a detail', () {
      // The transcript falls back to the name `tool` when agy sent no title, and
      // an English `update` is a verb, not a path: neither may reach the row.
      expect(agyToolLine(title: 'tool', kind: 'read').target, isNull);
      expect(agyToolLine(title: 'update', kind: 'edit').target, isNull);
      expect(agyToolLine(title: 'tool', kind: 'read').verb, appL10n.botsGlyphRead);
    });

    test('no title at all is an empty detail, not a fabricated one', () {
      final AgyToolLine line = agyToolLine(kind: 'execute');
      expect(line.verb, appL10n.botsGlyphRun);
      expect(line.target, isNull);
    });
  });

  testWidgets('completed without output: one quiet line, no empty 结果 block', (WidgetTester tester) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-1',
      'title': 'File ../opt/app/package.json',
      'kind': 'read',
      'status': 'completed',
    });
    await _pump(tester, item);

    expect(item.name, 'File ../opt/app/package.json', reason: 'the agent\'s title is the row\'s detail');
    expect(item.status, ToolStatus.succeeded);
    expect(find.text(appL10n.botsGlyphRead), findsOneWidget, reason: 'the verb is the localized kind');
    expect(_target('../opt/app/package.json'), findsOneWidget);

    // The two things the screenshot complained about.
    expect(find.text(appL10n.chatResult), findsNothing, reason: 'no 「结果」 section for a call with no result');
    expect(find.text(appL10n.chatNoOutput), findsNothing, reason: 'no 「没有输出」 placeholder');
    expect(find.text('完成'), findsNothing, reason: 'a finished call does not repeat its status');

    // Nothing to open: no chevron, and a tap changes nothing.
    expect(find.byType(ExpandReveal), findsNothing);
    await _tap(tester, find.text(appL10n.botsGlyphRead));
    expect(find.text(appL10n.chatNoOutput), findsNothing);
  });

  testWidgets('completed with real text: the output is there, expandable', (WidgetTester tester) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-2',
      'title': 'Run command npm test',
      'kind': 'execute',
      'status': 'completed',
      'rawOutput': 'Tests: 12 passed',
    });
    expect(item.resultText, 'Tests: 12 passed', reason: 'real output from the update is kept');
    await _pump(tester, item);

    expect(find.text(appL10n.botsGlyphRun), findsOneWidget);
    expect(_target('npm test'), findsOneWidget);
    expect(find.textContaining('Tests: 12 passed'), findsNothing, reason: 'collapsed by default');

    await _tap(tester, find.text(appL10n.botsGlyphRun));
    expect(find.textContaining('Tests: 12 passed'), findsOneWidget, reason: 'real output stays readable');
  });

  testWidgets('completed with a rich result: a diff is drawn, not flattened', (WidgetTester tester) async {
    final ToolChatItem item = ToolChatItem(
      callId: 'call-3',
      name: 'Update file ../a/b.dart',
      arguments: '',
      status: ToolStatus.succeeded,
      meta: <String, Object?>{
        'agyKind': 'edit',
        'diffs': <Object?>[
          <String, Object?>{'path': '../a/b.dart', 'oldText': 'a\n', 'newText': 'b\n'},
        ],
      },
    );
    await _pump(tester, item);

    expect(find.text(appL10n.commonEdit), findsOneWidget);
    expect(find.text(appL10n.chatChanges), findsOneWidget);
    expect(find.byTooltip(appL10n.commonDetails), findsOneWidget);
    expect(find.byType(DiffView), findsNothing);
    await _tap(tester, find.text(appL10n.commonEdit));
    expect(find.byType(DiffView), findsOneWidget, reason: 'the shared diff renderer draws the change');
    expect(find.byTooltip(appL10n.commonCollapse), findsOneWidget);
    expect(find.text(appL10n.chatNoOutput), findsNothing);
    await _tap(tester, find.text(appL10n.commonEdit));
    await tester.pump(const Duration(milliseconds: 320));
    expect(find.byType(DiffView), findsNothing);
  });

  testWidgets('a partial ACP diff gives a missing target and labels the preview', (WidgetTester tester) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-partial-diff',
      'title': 'tool',
      'kind': 'edit',
      'status': 'completed',
      'content': <Object?>[
        <String, Object?>{
          'kind': 'diff',
          'path': '../lib/auth.dart',
          'oldText': 'a\n',
          'newText': 'b\n',
          'truncated': true,
        },
      ],
    });
    final Finder previewLabel = find.text('差异预览仅包含部分内容。');
    await _pump(tester, item);
    expect(_target('../lib/auth.dart'), findsOneWidget);
    expect(previewLabel, findsNothing);
    await _tap(tester, _target('../lib/auth.dart'));
    expect(previewLabel, findsOneWidget);
    final DiffView diffView = tester.widget<DiffView>(find.byType(DiffView));
    expect(diffView.maxHeight, 280);
  });

  testWidgets('completed with ACP content text: the agent\'s own output is the row\'s result', (
    WidgetTester tester,
  ) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-10',
      'title': 'Run command npm test',
      'kind': 'execute',
      'status': 'completed',
      'content': <Object?>[
        <String, Object?>{'kind': 'text', 'text': 'Tests: 12 passed'},
      ],
    });
    expect(item.resultText, 'Tests: 12 passed', reason: 'the bounded content becomes the row output');
    await _pump(tester, item);
    await _tap(tester, find.text(appL10n.botsGlyphRun));
    expect(find.textContaining('Tests: 12 passed'), findsOneWidget);
    expect(find.text(appL10n.chatNoOutput), findsNothing);
  });

  testWidgets('completed with ACP content diff: the diff reaches the shared renderer', (WidgetTester tester) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-11',
      'title': 'Update file ../lib/auth.dart',
      'kind': 'edit',
      'status': 'completed',
      'content': <Object?>[
        <String, Object?>{'kind': 'text', 'text': 'Replaced 2 occurrences'},
        <String, Object?>{'kind': 'diff', 'path': '../lib/auth.dart', 'oldText': 'a\n', 'newText': 'b\n'},
      ],
    });
    // The text is kept on the row even though the shared detail prefers the diff.
    expect(item.resultText, 'Replaced 2 occurrences');
    final Object? meta = item.meta;
    expect(meta is Map && (meta['diffs'] as List?)?.isNotEmpty == true, isTrue);
    await _pump(tester, item);
    await _tap(tester, find.text(appL10n.commonEdit));
    expect(find.byType(DiffView), findsOneWidget);
    expect(find.text(appL10n.chatNoOutput), findsNothing);
  });

  testWidgets('failed without output: the failure shows, no empty block', (WidgetTester tester) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-4',
      'title': 'Run command flutter test',
      'kind': 'execute',
      'status': 'failed',
    });
    await _pump(tester, item);

    expect(item.status, ToolStatus.failed);
    expect(find.text(appL10n.commonFailed), findsOneWidget);
    expect(find.text(appL10n.chatNoOutput), findsNothing);

    await _tap(tester, find.text(appL10n.botsGlyphRun));
    expect(
      find.text('agy 没有给这次调用附详情。'),
      findsOneWidget,
      reason: 'whose silence it is, said plainly — not 「没有输出」, which claims the tool ran',
    );
  });

  testWidgets('failed with a real error: the error is the row\'s detail', (WidgetTester tester) async {
    final ToolChatItem item = ToolChatItem(
      callId: 'call-5',
      name: 'Run command flutter build',
      arguments: '',
      status: ToolStatus.failed,
      resultParts: const <Part>[TextPart('error: target file does not exist')],
      meta: const <String, Object?>{'agyKind': 'execute'},
    );
    await _pump(tester, item);

    await _tap(tester, find.text(appL10n.botsGlyphRun));
    expect(find.textContaining('target file does not exist'), findsOneWidget);
    expect(find.text(appL10n.chatNoOutput), findsNothing);
  });

  testWidgets('running and waiting still say so', (WidgetTester tester) async {
    await _pump(
      tester,
      ToolChatItem(
        callId: 'call-6',
        name: 'Run command sleep 30',
        arguments: '',
        status: ToolStatus.running,
        meta: const <String, Object?>{'agyKind': 'execute'},
      ),
    );
    expect(find.text(appL10n.botsGlyphRun), findsOneWidget);
    expect(find.text(appL10n.commonRunning), findsOneWidget);
    expect(find.text(appL10n.chatNoOutput), findsNothing);

    await tester.pumpWidget(
      _row(
        ToolChatItem(
          callId: 'call-7',
          name: 'File ../a/b.dart',
          arguments: '',
          status: ToolStatus.awaitingApproval,
          meta: const <String, Object?>{'agyKind': 'read'},
        ),
      ),
    );
    await _frames(tester);
    expect(find.text(appL10n.commonWaitingApproval), findsOneWidget);
  });

  testWidgets('a narrow row keeps its target and disclosure at large text scale', (WidgetTester tester) async {
    usePhoneView(tester);
    tester.view.physicalSize = const Size(480, 1688);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final ToolChatItem item = ToolChatItem(
      callId: 'call-narrow',
      name: 'Switch prepare a long named task',
      arguments: '{"mode":"plan"}',
      status: ToolStatus.awaitingApproval,
      meta: const <String, Object?>{'agyKind': 'switch_mode'},
    );
    await tester.pumpWidget(_row(item));
    await _frames(tester);

    expect(tester.takeException(), isNull);
    expect(tester.getSize(_target('prepare a long named task')).width, greaterThan(0));
    expect(find.byTooltip(appL10n.commonDetails), findsOneWidget);
    await _tap(tester, find.byTooltip(appL10n.commonDetails));
    expect(find.byTooltip(appL10n.commonCollapse), findsOneWidget);
  });

  testWidgets('a tool update never rewrites the assistant body', (WidgetTester tester) async {
    final AgyTranscript transcript = AgyTranscript();
    transcript.appendText('First, let me look at the package. ');
    transcript.upsertTool(
      callId: 'call-8',
      name: 'File ../opt/app/package.json',
      status: ToolStatus.succeeded,
      kind: 'read',
    );
    transcript.appendText('Now the bridge modules.');
    transcript.finish();

    final List<AssistantChatItem> assistant = transcript.items.whereType<AssistantChatItem>().toList();
    expect(assistant, hasLength(1));
    expect(
      assistant.single.text,
      'First, let me look at the package. Now the bridge modules.',
      reason: 'prose is preserved across a tool call; the fold only appends deltas',
    );

    final ToolChatItem tool = transcript.items.whereType<ToolChatItem>().single;
    await _pump(tester, tool);
    expect(find.text(appL10n.chatNoOutput), findsNothing);
  });

  testWidgets('the fold keeps the ACP kind, and the row uses it', (WidgetTester tester) async {
    final ToolChatItem item = _fold(<String, Object?>{
      'sessionUpdate': 'tool_call',
      'toolCallId': 'call-9',
      'title': '../lib/main.dart',
      'kind': 'edit',
      'status': 'completed',
    });
    expect(item.meta, <String, Object?>{'agyKind': 'edit'}, reason: 'the page reads the kind from meta');
    await _pump(tester, item);
    expect(find.text(appL10n.commonEdit), findsOneWidget);
    expect(_target('../lib/main.dart'), findsOneWidget);
  });
}
