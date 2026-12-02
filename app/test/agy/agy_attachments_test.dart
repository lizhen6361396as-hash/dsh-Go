// agy's picture rules, without a page: what may be attached, what is refused and why, and the one
// wire shape the host reads.
//
// The interesting claims are all negative — a file that is not a picture, a picture bigger than the
// budget, one picture too many — because those are the ones that used to be silent. Each message
// here is a sentence a person reads on the composer, so it is pinned too.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/agy/agy_attachments.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';

/// 1×1 transparent PNG.
final Uint8List pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==',
);

DraftAttachment image(String name, int bytes) =>
    DraftAttachment(name: name, bytes: Uint8List(bytes), mediaType: 'image/png');

void main() {
  group('capability', () {
    test('an agent that said true may take pictures', () {
      const Map<String, Object?> caps = <String, Object?>{'ok': true, 'promptImages': true};
      expect(agyImageCapabilityOf(caps), AgyImageCapability.supported);
      expect(agyImageCapabilityOf(caps).canSend, isTrue);
    });

    test('false is not a permission', () {
      const Map<String, Object?> caps = <String, Object?>{'ok': true, 'promptImages': false};
      final AgyImageCapability capability = agyImageCapabilityOf(caps);
      expect(capability, AgyImageCapability.unsupported);
      expect(capability.canSend, isFalse);
    });

    test('an unanswered question is unknown, never a silent yes or no', () {
      // A host from before this capability existed, or one whose agent has not answered yet: the
      // person is told to start agy, and nothing is offered.
      expect(agyImageCapabilityOf(const <String, Object?>{'ok': true}), AgyImageCapability.unknown);
      expect(agyImageCapabilityOf(const <String, Object?>{'promptImages': 'true'}), AgyImageCapability.unknown);
      expect(agyImageCapabilityOf(const <String, Object?>{'promptImages': 1}), AgyImageCapability.unknown);
      expect(AgyImageCapability.unknown.canSend, isFalse);
    });

    test('the capability is asked of the host, and a missing host is unknown', () async {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[agyCapsReaderProvider.overrideWithValue(() async => throw StateError('no host'))],
      );
      addTearDown(container.dispose);
      expect(await container.read(agyImageCapabilityProvider.future), AgyImageCapability.unknown);
    });

    test('a host that answers is believed', () async {
      final ProviderContainer container = ProviderContainer(
        overrides: <Override>[
          agyCapsReaderProvider.overrideWithValue(() async => const <String, Object?>{'promptImages': true}),
        ],
      );
      addTearDown(container.dispose);
      expect(await container.read(agyImageCapabilityProvider.future), AgyImageCapability.supported);
    });
  });

  group('what may be attached', () {
    test('a picture inside the budget is fine', () {
      expect(agyImageProblem(image('a.png', 1024)), isNull);
    });

    test('a file that is not a picture is refused with its own name', () {
      final DraftAttachment pdf = DraftAttachment(name: '报告.pdf', bytes: Uint8List(16), mediaType: null);
      expect(agyImageProblem(pdf), AgyAttachmentText.notAnImage('报告.pdf'));
    });

    test('an empty file is refused before anything is encoded', () {
      expect(agyImageProblem(image('empty.png', 0)), AgyAttachmentText.empty('empty.png'));
    });

    test('one picture over the budget names the limit, not the file size', () {
      expect(agyImageProblem(image('big.png', agyMaxImageBytes + 1)), AgyAttachmentText.tooLarge('big.png'));
    });

    test('a full tray refuses one more picture', () {
      expect(agyImageProblem(image('a.png', 1024), heldBytes: agyMaxPromptBytes), AgyAttachmentText.totalTooLarge());
    });

    test('the budget is a sentence a person can act on', () {
      expect(AgyAttachmentText.tooLarge('x.png'), contains('${agyMaxImageBytes ~/ (1024 * 1024)} MB'));
      expect(AgyAttachmentText.tooMany(), contains('$agyMaxImages'));
      expect(AgyAttachmentText.unsupported, contains('image'));
    });
  });

  group('the wire shape', () {
    test('a picture becomes base64 data with the protocol field names', () {
      final DraftAttachment one = DraftAttachment(name: 'a.png', bytes: pngBytes, mediaType: 'image/png');
      final List<Map<String, Object?>> wire = agyPromptImages(<DraftAttachment>[one]);
      expect(wire, hasLength(1));
      expect(wire.single.keys.toSet(), <String>{'mimeType', 'data'});
      expect(wire.single['mimeType'], 'image/png');
      expect(wire.single['data'], base64Encode(pngBytes));
      expect((wire.single['data']! as String).contains('\n'), isFalse);
    });

    test('only pictures reach the prompt', () {
      final DraftAttachment pdf = DraftAttachment(name: 'a.pdf', bytes: Uint8List(8), mediaType: null);
      expect(agyPromptImages(<DraftAttachment>[pdf]), isEmpty);
    });
  });

  group('the draft tray', () {
    late ProviderContainer container;

    setUp(() => container = ProviderContainer());
    tearDown(() => container.dispose());

    AgyDraftImages draft() => container.read(agyDraftImagesProvider.notifier);
    List<DraftAttachment> items() => container.read(agyDraftImagesProvider);

    test('picked pictures are kept in order and counted', () {
      expect(draft().addAll(<DraftAttachment>[image('a.png', 1024), image('b.png', 2048)]), isNull);
      expect(items().map((DraftAttachment a) => a.name), <String>['a.png', 'b.png']);
      expect(draft().bytes, 3072);
    });

    test('a selection is checked as a whole: the batch that fits is kept, the rest is explained', () {
      final String? problem = draft().addAll(<DraftAttachment>[
        image('ok.png', 1024),
        image('huge.png', agyMaxImageBytes + 1),
      ]);
      expect(problem, AgyAttachmentText.tooLarge('huge.png'));
      expect(items().map((DraftAttachment a) => a.name), <String>['ok.png']);
    });

    test('the tray never exceeds its count', () {
      draft().addAll(List<DraftAttachment>.generate(agyMaxImages, (int i) => image('$i.png', 64)));
      expect(items(), hasLength(agyMaxImages));
      expect(draft().addAll(<DraftAttachment>[image('extra.png', 64)]), AgyAttachmentText.tooMany());
      expect(items(), hasLength(agyMaxImages));
    });

    test('removing one gives its bytes back, clearing gives all of them', () {
      final DraftAttachment a = image('a.png', 1024);
      draft().addAll(<DraftAttachment>[a, image('b.png', 1024)]);
      draft().remove(a);
      expect(items().map((DraftAttachment i) => i.name), <String>['b.png']);
      expect(draft().bytes, 1024);
      draft().clear();
      expect(items(), isEmpty);
      expect(draft().bytes, 0);
    });
  });

  group('pictures of turns already sent', () {
    test('a batch is remembered under its row and handed back', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final List<DraftAttachment> batch = <DraftAttachment>[image('a.png', 32)];
      container.read(agySentImagesProvider.notifier).remember(7, batch);
      // The same pictures come back in the same order (`DraftAttachment` has no value equality, so
      // the elements themselves are compared).
      expect(container.read(agySentImagesProvider)[7], equals(batch));
      expect(container.read(agySentImagesProvider.notifier).of(7).single.name, 'a.png');
      expect(container.read(agySentImagesProvider.notifier).of(8), isEmpty);
      // What was sent is a copy: emptying the tray list afterwards cannot rewrite the record.
      batch.clear();
      expect(container.read(agySentImagesProvider).keys, contains(7));
      expect(container.read(agySentImagesProvider.notifier).of(7), hasLength(1));
    });

    test('old batches are dropped so the page cannot grow without a bound', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      final AgySentImages store = container.read(agySentImagesProvider.notifier);
      // 20 batches of 4 MiB = 80 MiB against a 48 MiB budget.
      for (int seq = 0; seq < 20; seq++) {
        store.remember(seq, <DraftAttachment>[image('$seq.png', 4 * 1024 * 1024)]);
      }
      final Map<int, List<DraftAttachment>> kept = container.read(agySentImagesProvider);
      expect(kept.keys, isNotEmpty);
      int total = 0;
      for (final List<DraftAttachment> batch in kept.values) {
        total += agyDraftBytes(batch);
      }
      expect(total, lessThanOrEqualTo(AgySentImages.maxBytes));
      expect(kept.keys, contains(19));
      expect(kept.keys, isNot(contains(0)));
    });

    test('the batch just sent is never evicted by its own insertion', () {
      final ProviderContainer container = ProviderContainer();
      addTearDown(container.dispose);
      container.read(agySentImagesProvider.notifier).remember(1, <DraftAttachment>[image('a.png', 40 * 1024 * 1024)]);
      expect(container.read(agySentImagesProvider).keys, contains(1));
    });
  });
}
