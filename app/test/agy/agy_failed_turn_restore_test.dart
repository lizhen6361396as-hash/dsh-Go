// A failed agy turn, and the one explicit way back: 「恢复到输入框」.
//
// The four things this file refuses to let regress:
//
//   * a failure keeps the exact words and the pictures that went with them — including a
//     turn that was only pictures;
//   * nothing is retried on its own, and a restore never becomes a second prompt: the
//     prompt call count is the proof;
//   * the copy is scoped by session and by its own row, so another conversation's words
//     can never land in this composer, and one failure offers one restore;
//   * a composer that already holds a draft is never overwritten — the person chooses,
//     and the append mode keeps what they were typing.
//
// `flutter test test/agy/agy_failed_turn_restore_test.dart`
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_turn_draft.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/state/attachments.dart' show DraftAttachment;
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_client/dsh_client.dart' show ChatItem, NoticeChatItem;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A host that is already running one session, and whose `prompt` answers what the test
/// says — at once, or when the test completes it.
class _Host implements AgyTransport {
  _Host({this.failWith});

  /// The `prompt` answer for a failing turn. Null means "the turn ran and answered".
  final AgyJson? failWith;

  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];

  /// Held instead of answered, so a test can stream updates into a live turn first.
  Completer<AgyJson>? hold;

  /// What a `newSession` / `status` reports.
  String session = 's1';

  int get prompts => calls.where((c) => c.method == 'prompt').length;

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add((method: method, args: arguments));
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'protocol': 1, 'loadSession': true}),
      'status' => Future<AgyJson>.value(<String, Object?>{'ok': true, 'state': 'running', 'sessionId': session}),
      'newSession' => Future<AgyJson>.value(<String, Object?>{'ok': true, 'sessionId': session}),
      'prompt' =>
        hold?.future ??
            Future<AgyJson>.value(failWith ?? const <String, Object?>{'ok': true, 'stopReason': 'end_turn'}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async {
    await _events.close();
  }
}

/// The controller attached to a running host with a live session: ready to send.
Future<AgyController> _ready(_Host host) async {
  final AgyController controller = AgyController(transport: host);
  await controller.open();
  await controller.start();
  return controller;
}

/// A real PNG header, so the attachment sniffer names it `image/png` like a picked photo.
DraftAttachment _picture({int pad = 0}) => DraftAttachment.sniff(
  'shot$pad.png',
  Uint8List.fromList(<int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
    0x00,
    0x00,
    0x00,
    0x0D,
    0x49,
    0x48,
    0x44,
    0x52,
    for (int i = 0; i < pad; i++) i % 256,
  ]),
);

/// The seq of the newest row, which a failure always ends with.
int _lastSeq(AgyController controller) {
  final List<ChatItem> items = controller.transcript.items;
  final ChatItem last = items.last;
  return last is NoticeChatItem ? last.seq : -1;
}

/// A tool call arriving inside the turn: the side effect a resend could repeat.
AgyJson _toolCall(String session, int seq) => <String, Object?>{
  'type': 'update',
  'generation': 1,
  'sessionId': session,
  'seq': seq,
  'update': <String, Object?>{
    'sessionUpdate': 'tool_call',
    'toolCallId': 't$seq',
    'title': 'bash',
    'kind': 'execute',
    'status': 'completed',
  },
};

/// The answer every page test gives a prompt: the host refuses it before agy is reached.
/// A page test that hangs is a failure, not a ten-minute wait: the sheet, the send key and
/// the notice row are all widgets this file drives by hand.
const Timeout _budget = Timeout(Duration(minutes: 1));

const AgyJson failed = <String, Object?>{
  'ok': false,
  'error': <String, Object?>{'code': 'agy_busy'},
};

Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

String _composerText(WidgetTester tester) => tester.widget<TextField>(find.byType(TextField)).controller?.text ?? '';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('the copy a failure keeps', () {
    test('a refused prompt keeps its exact words, on its own row, and sends nothing more', () async {
      final _Host host = _Host(
        failWith: <String, Object?>{
          'ok': false,
          'error': <String, Object?>{'code': 'agy_invalid_argument', 'message': 'agy 不接受这个会话参数'},
        },
      );
      final AgyController controller = await _ready(host);

      expect(await controller.send('帮我看下这个报错'), isFalse);
      expect(host.prompts, 1, reason: 'one send, one prompt: a failure is not retried by itself');

      final int seq = _lastSeq(controller);
      final AgyTurnDraft? draft = controller.draftForNotice(seq);
      expect(draft, isNotNull);
      expect(draft!.text, '帮我看下这个报错', reason: 'the exact words, trimmed the way they were sent');
      expect(draft.delivery, AgyTurnDelivery.rejected, reason: 'the host refused it before agy saw it');
      expect(draft.images, isEmpty);
      expect(draft.sessionId, 's1');
      expect(controller.failedTurnCount, 1);
    });

    test('a turn that was only pictures comes back as those pictures', () async {
      final _Host host = _Host(
        failWith: <String, Object?>{
          'ok': false,
          'error': <String, Object?>{'code': 'agy_busy'},
        },
      );
      final AgyController controller = await _ready(host);
      final DraftAttachment picture = _picture();

      // The wire blocks and the local bytes travel together from the page; the copy keeps
      // the bytes, which is what a restore can put back.
      expect(
        await controller.send(
          '',
          images: <Map<String, Object?>>[
            <String, Object?>{'mimeType': 'image/png', 'data': 'AAAA'},
          ],
          pictures: <DraftAttachment>[picture],
        ),
        isFalse,
      );

      final AgyTurnDraft? draft = controller.draftForNotice(_lastSeq(controller));
      expect(draft, isNotNull);
      expect(draft!.hasText, isFalse, reason: 'no words were typed, and none are invented');
      expect(draft.hasImages, isTrue);
      expect(draft.images.single.bytes, picture.bytes);
    });

    test('a broken pipe is unknown, keeps the words, and names the tool call it ran', () async {
      final _Host host = _Host();
      final AgyController controller = await _ready(host);
      host.hold = Completer<AgyJson>();

      final Future<bool> sending = controller.send('git status 看下');
      await Future<void>.delayed(Duration.zero);
      host.emit(_toolCall('s1', 1));
      await Future<void>.delayed(Duration.zero);
      host.hold!.complete(<String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_transport', 'message': '和 agy 的管道断开了'},
      });
      expect(await sending, isFalse);

      final AgyTurnDraft? draft = controller.draftForNotice(_lastSeq(controller));
      expect(draft, isNotNull);
      expect(draft!.delivery, AgyTurnDelivery.unknown, reason: 'the prompt may well have reached agy');
      expect(draft.text, 'git status 看下');
      expect(draft.toolCalls, 1);
      expect(draft.mayHaveRunTools, isTrue, reason: 'the page warns that a resend could repeat this');
    });

    test('a timeout keeps no copy: the turn is not settled, so nothing may be offered', () async {
      // The lifecycle owns this: a timed-out turn stays open until it is stopped or its
      // answer lands (`turnOpen`). A copy with no row to offer it would only look like a
      // promise the page cannot keep.
      final _Host host = _Host(
        failWith: <String, Object?>{
          'ok': false,
          'error': <String, Object?>{'code': 'agy_timeout', 'message': 'agy 没有在超时前应答'},
        },
      );
      final AgyController controller = await _ready(host);

      expect(await controller.send('超时的那句'), isFalse);
      expect(controller.failedTurnCount, 0);
      expect(controller.draftForNotice(_lastSeq(controller)), isNull);
    });

    test('a turn agy declined keeps its words as an accepted, answered turn', () async {
      final _Host host = _Host(failWith: const <String, Object?>{'ok': true, 'stopReason': 'refusal'});
      final AgyController controller = await _ready(host);

      expect(await controller.send('帮我删掉整个目录'), isTrue);
      final AgyTurnDraft? draft = controller.draftForNotice(_lastSeq(controller));
      expect(draft, isNotNull);
      expect(draft!.delivery, AgyTurnDelivery.accepted);
      expect(draft.text, '帮我删掉整个目录');
    });
  });

  group('one failure, one restore', () {
    test('taking the copy leaves nothing to take again, and posts no prompt', () async {
      final _Host host = _Host(
        failWith: <String, Object?>{
          'ok': false,
          'error': <String, Object?>{'code': 'agy_busy'},
        },
      );
      final AgyController controller = await _ready(host);
      await controller.send('再试一次这个');
      final int seq = _lastSeq(controller);

      expect(controller.takeDraftForNotice(seq), isNotNull);
      expect(controller.takeDraftForNotice(seq), isNull, reason: 'a second tap cannot put the same turn in');
      expect(controller.failedTurnCount, 0);
      expect(host.prompts, 1, reason: 'restoring is not sending');
    });

    test('another session is never handed this session`s copy', () async {
      final _Host host = _Host(
        failWith: <String, Object?>{
          'ok': false,
          'error': <String, Object?>{'code': 'agy_busy'},
        },
      );
      final AgyController controller = await _ready(host);
      await controller.send('第一个会话里的话');
      final int seq = _lastSeq(controller);
      expect(controller.draftForNotice(seq), isNotNull);

      host.session = 's2';
      expect(await controller.newSession(), isTrue);
      expect(controller.sessionId, 's2');

      expect(controller.draftForNotice(seq), isNull, reason: 'the copy belongs to s1, and s1 is no longer on screen');
    });

    test('a turn that has not finished yet offers nothing', () async {
      final _Host host = _Host();
      final AgyController controller = await _ready(host);
      host.hold = Completer<AgyJson>();

      final Future<bool> sending = controller.send('还在跑的回合');
      await Future<void>.delayed(Duration.zero);
      expect(controller.phase, AgyPhase.busy);
      expect(controller.draftForNotice(1), isNull, reason: 'a running turn has not failed, and has no row');

      host.hold!.complete(const <String, Object?>{'ok': true, 'stopReason': 'end_turn'});
      expect(await sending, isTrue);
      expect(controller.failedTurnCount, 0, reason: 'a clean turn keeps no copy');
    });
  });

  group('the page', () {
    testWidgets('a failed turn comes back into the composer, and is not sent again', (WidgetTester tester) async {
      final _Host host = _Host(failWith: failed);
      final AgyController controller = AgyController(transport: host);
      await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: controller, embedded: true)));
      await _settle(tester);
      expect(controller.phase, AgyPhase.ready, reason: 'the page attached to the running host');

      // The turn itself is driven through the controller — what `_send` does once it has a
      // draft — and fails: the words leave the composer with it.
      expect(controller.beginSend('帮我把这个错误贴出来'), isTrue);
      await _settle(tester);
      expect(host.prompts, 1, reason: 'one send, one prompt');

      expect(find.text(AgyText.restoreToComposer), findsOneWidget, reason: 'the failure row offers it');
      await tester.tap(find.text(AgyText.restoreToComposer));
      await _settle(tester);

      expect(_composerText(tester), '帮我把这个错误贴出来', reason: 'exactly what was sent, back where it was typed');
      expect(host.prompts, 1, reason: 'restoring must never post a prompt');
      expect(find.text(AgyText.restoreToComposer), findsNothing, reason: 'one copy, one restore');

      // The toast's own timer: letting it run keeps the test free of a pending timer.
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
    }, timeout: _budget);

    testWidgets('a composer that already holds a copy asks first, and the append mode keeps both', (
      WidgetTester tester,
    ) async {
      final _Host host = _Host(failWith: failed);
      final AgyController controller = AgyController(transport: host);
      await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: controller, embedded: true)));
      await _settle(tester);
      expect(controller.phase, AgyPhase.ready);

      // Two failures in one session: two rows, each with its own copy.
      expect(controller.beginSend('第一句'), isTrue);
      await _settle(tester);
      expect(controller.beginSend('第二句'), isTrue);
      await _settle(tester);
      expect(host.prompts, 2);
      expect(find.text(AgyText.restoreToComposer), findsNWidgets(2));

      await tester.tap(find.text(AgyText.restoreToComposer).first);
      await _settle(tester);
      expect(_composerText(tester), '第一句');
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();

      // The composer holds something now: the second copy must ask, never overwrite.
      await tester.tap(find.text(AgyText.restoreToComposer).last);
      // The sheet's own opening/closing motion, pumped by hand: `pumpAndSettle` would loop
      // forever on any animation this page keeps alive, and a loop is a timeout, not a failure.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text(AgyText.restoreConflictTitle), findsOneWidget, reason: 'nothing is overwritten silently');
      expect(_composerText(tester), '第一句', reason: 'the draft is untouched while the sheet is open');

      await tester.tap(find.text(AgyText.restoreAppend));
      // The sheet's own opening/closing motion, pumped by hand: `pumpAndSettle` would loop
      // forever on any animation this page keeps alive, and a loop is a timeout, not a failure.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(_composerText(tester), '第一句\n\n第二句', reason: 'the copy goes below, and nothing is lost');
      expect(host.prompts, 2, reason: 'restoring is not sending');

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
    }, timeout: _budget);

    testWidgets('cancelling the sheet leaves the draft and the copy exactly as they were', (WidgetTester tester) async {
      final _Host host = _Host(failWith: failed);
      final AgyController controller = AgyController(transport: host);
      await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: controller, embedded: true)));
      await _settle(tester);
      expect(controller.phase, AgyPhase.ready);

      expect(controller.beginSend('第一句'), isTrue);
      await _settle(tester);
      expect(controller.beginSend('第二句'), isTrue);
      await _settle(tester);
      expect(host.prompts, 2);

      await tester.tap(find.text(AgyText.restoreToComposer).first);
      await _settle(tester);
      expect(_composerText(tester), '第一句');
      await tester.pump(const Duration(seconds: 5));
      await tester.pump();

      await tester.tap(find.text(AgyText.restoreToComposer).last);
      // The sheet's own opening/closing motion, pumped by hand: `pumpAndSettle` would loop
      // forever on any animation this page keeps alive, and a loop is a timeout, not a failure.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text(AgyText.restoreCancel));
      // The sheet's own opening/closing motion, pumped by hand: `pumpAndSettle` would loop
      // forever on any animation this page keeps alive, and a loop is a timeout, not a failure.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(_composerText(tester), '第一句', reason: '取消 leaves both sides exactly as they were');
      expect(find.text(AgyText.restoreToComposer), findsOneWidget, reason: 'the copy is still on its row');
      expect(host.prompts, 2);

      await tester.pump(const Duration(seconds: 5));
      await tester.pumpWidget(const SizedBox());
    }, timeout: _budget);
  });
}
