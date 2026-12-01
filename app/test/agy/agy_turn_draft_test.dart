// Putting a failed agy turn back in the composer: the copy, its bounds, and the merge
// that must never overwrite what is being typed.
//
// What is pinned here is the part a screenshot cannot show:
//
//   * how far agy got is read from the host's own code, and a code that cannot say is
//     `unknown` — never "agy never saw it";
//   * the copy is exact (text and picture bytes), bounded, keyed by one failure row, and
//     used once — the second restore of the same turn must find nothing;
//   * a composer that already holds words or pictures keeps them: the copy goes below
//     the draft and after the pictures, and a picture that is already there is not
//     added twice.
//
// `flutter test test/agy/agy_turn_draft_test.dart`
library;

import 'dart:typed_data';

import 'package:dsh_app/agy/agy_attachments.dart' show agyMaxImages;
import 'package:dsh_app/agy/agy_turn_draft.dart';
import 'package:dsh_app/state/attachments.dart' show DraftAttachment;
import 'package:flutter_test/flutter_test.dart';

/// A real PNG header, so the attachment sniffer names it `image/png` like a picked photo.
DraftAttachment _picture({int pad = 0}) => DraftAttachment.sniff(
  'shot$pad.png',
  Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, // signature
    0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52, // IHDR
    for (int i = 0; i < pad; i++) i % 256,
  ]),
);

AgyTurnDraft _draft({
  String text = '帮我看下这个报错',
  List<DraftAttachment> images = const <DraftAttachment>[],
  AgyTurnDelivery delivery = AgyTurnDelivery.rejected,
  int toolCalls = 0,
  int noticeSeq = 7,
  String sessionId = 's1',
}) => AgyTurnDraft(
  sessionId: sessionId,
  noticeSeq: noticeSeq,
  text: text,
  images: images,
  delivery: delivery,
  toolCalls: toolCalls,
);

void main() {
  group('how far agy got', () {
    test('a code the host only sends before the prompt is a rejection', () {
      for (final String code in <String>[
        'agy_not_running',
        'agy_not_owner',
        'agy_invalid_argument',
        'agy_busy',
        'agy_not_foreground',
      ]) {
        expect(agyDeliveryOf(ok: false, code: code), AgyTurnDelivery.rejected, reason: code);
      }
    });

    test('a timeout, a broken pipe or no code at all is unknown, not a rejection', () {
      // The prompt may well have reached agy: a resend can repeat the turn, and the
      // sentence the page draws says so instead of promising otherwise.
      for (final String code in <String>['agy_timeout', 'agy_transport', 'agy_protocol', 'agy_state', '']) {
        expect(agyDeliveryOf(ok: false, code: code), AgyTurnDelivery.unknown, reason: code);
      }
      expect(agyDeliveryOf(ok: false), AgyTurnDelivery.unknown);
    });

    test('a call that answered ok ran the turn', () {
      expect(agyDeliveryOf(ok: true, code: null), AgyTurnDelivery.accepted);
      expect(agyDeliveryOf(ok: true, code: 'agy_timeout'), AgyTurnDelivery.accepted);
    });

    test('tool calls only count as side effects when agy may have received the turn', () {
      expect(_draft(toolCalls: 2).mayHaveRunTools, isFalse, reason: 'a rejection ran nothing');
      expect(_draft(delivery: AgyTurnDelivery.accepted, toolCalls: 0).mayHaveRunTools, isFalse);
      expect(_draft(delivery: AgyTurnDelivery.accepted, toolCalls: 2).mayHaveRunTools, isTrue);
      expect(_draft(delivery: AgyTurnDelivery.unknown, toolCalls: 1).mayHaveRunTools, isTrue);
    });
  });

  group('the copy', () {
    test('an empty turn is not a copy at all', () {
      expect(_draft(text: '   ').isEmpty, isTrue);
      expect(_draft(text: '').isEmpty, isTrue);
      expect(
        _draft(text: '', images: <DraftAttachment>[_picture()]).isEmpty,
        isFalse,
        reason: 'pictures are a turn',
      );
      expect(_draft().isEmpty, isFalse);
    });

    test('the store is bounded, newest kept, and the row just kept is never evicted', () {
      final AgyTurnDrafts store = AgyTurnDrafts();
      for (int i = 1; i <= agyMaxTurnDrafts + 2; i++) {
        store.keep(_draft(noticeSeq: i, text: 'turn $i'));
      }
      expect(store.length, agyMaxTurnDrafts);
      expect(store.of(agyMaxTurnDrafts + 2), isNotNull, reason: 'the newest copy stays');
      expect(store.of(1), isNull, reason: 'the oldest went first');
    });

    test('text longer than the bound is not kept at all — never a shortened copy', () {
      final AgyTurnDrafts store = AgyTurnDrafts();
      store.keep(_draft(text: 'x' * (agyMaxTurnDraftChars + 1)));
      expect(store.length, 0);
      expect(store.of(7), isNull);
    });

    test('one copy, one restore: taking it leaves nothing behind', () {
      final AgyTurnDrafts store = AgyTurnDrafts()..keep(_draft());
      expect(store.take(7), isNotNull);
      expect(store.of(7), isNull);
      expect(store.take(7), isNull, reason: 'a second tap has nothing to put in');
    });
  });

  group('merging into the composer', () {
    test('an empty composer gets the copy exactly', () {
      final AgyTurnDraft draft = _draft(text: '看这个\n第二行', images: <DraftAttachment>[_picture()]);
      final AgyRestorePlan plan = planAgyRestore(
        draft: draft,
        keptText: '',
        keptImages: const <DraftAttachment>[],
        mode: AgyRestoreMode.append,
      );
      expect(plan.text, '看这个\n第二行');
      expect(plan.images, hasLength(1));
      expect(plan.images.single.bytes, draft.images.single.bytes, reason: 'the same bytes went out');
      expect(plan.images.single.mediaType, 'image/png');
      expect(plan.dropped, 0);
    });

    test('what is being typed is never replaced by the append mode', () {
      final AgyRestorePlan plan = planAgyRestore(
        draft: _draft(text: '失败的那句'),
        keptText: '我正在写的',
        keptImages: const <DraftAttachment>[],
        mode: AgyRestoreMode.append,
      );
      expect(plan.text, '我正在写的\n\n失败的那句');
    });

    test('an image-only copy adds no stray newline to a draft', () {
      final AgyRestorePlan plan = planAgyRestore(
        draft: _draft(text: '', images: <DraftAttachment>[_picture()]),
        keptText: '我的问题',
        keptImages: const <DraftAttachment>[],
        mode: AgyRestoreMode.append,
      );
      expect(plan.text, '我的问题');
      expect(plan.images, hasLength(1));
    });

    test('replace is the person`s chosen mode, and it swaps both halves', () {
      final DraftAttachment kept = _picture(pad: 1);
      final AgyRestorePlan plan = planAgyRestore(
        draft: _draft(text: '失败的那句', images: <DraftAttachment>[_picture(pad: 2)]),
        keptText: '我正在写的',
        keptImages: <DraftAttachment>[kept],
        mode: AgyRestoreMode.replace,
      );
      expect(plan.text, '失败的那句');
      expect(plan.images, hasLength(1));
      expect(plan.images.single.name, 'shot2.png');
    });

    test('a picture already in the tray is not added twice', () {
      final DraftAttachment picture = _picture();
      final AgyRestorePlan plan = planAgyRestore(
        draft: _draft(text: '', images: <DraftAttachment>[picture]),
        keptText: '',
        keptImages: <DraftAttachment>[picture],
        mode: AgyRestoreMode.append,
      );
      expect(plan.images, hasLength(1));
      expect(plan.dropped, 0);
    });

    test('pictures that do not fit are counted, never dropped silently', () {
      final AgyTurnDraft draft = _draft(
        text: '',
        images: <DraftAttachment>[for (int i = 0; i < agyMaxImages + 2; i++) _picture(pad: i)],
      );
      final AgyRestorePlan plan = planAgyRestore(
        draft: draft,
        keptText: '',
        keptImages: const <DraftAttachment>[],
        mode: AgyRestoreMode.append,
      );
      expect(plan.images, hasLength(agyMaxImages));
      expect(plan.dropped, 2);
      expect(plan.lostPictures, isTrue);
    });
  });
}
