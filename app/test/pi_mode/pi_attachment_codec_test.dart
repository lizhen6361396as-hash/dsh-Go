// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: prompt attachments over the real wire shape.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_attachment_codec_test.dart`
// The attachment codec, checked without a device.
//
// Every rule here is a rule Pi 1.7.0 actually has (verified against the
// installed package: `prompt` takes `images` as `ImageContent`, unsupported
// media types are converted or dropped with a placeholder, a model without
// image input gets a placeholder) plus the one bound this app adds: a prompt is
// one record, and the bridge caps how many bytes one record may hold.
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/pi_core/attachments/pi_attachment.dart';
import 'package:dsh_app/pi_core/attachments/pi_attachment_host.dart';
import 'package:dsh_app/pi_core/pi_rpc/prompt_payload.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List pngBytes({int extra = 0}) => Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
  ...List<int>.filled(extra, 0x42),
]);

Uint8List jpegBytes() => Uint8List.fromList(<int>[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);

Uint8List textBytes(String text) => Uint8List.fromList(utf8.encode(text));

Uint8List binaryBytes() => Uint8List.fromList(<int>[0x00, 0x01, 0x02, 0xFF, 0xFE]);

const PiAttachmentLimits roomy = PiAttachmentLimits(
  maxCommandBytes: 256 * 1024,
  maxAttachmentBytes: 8 * 1024 * 1024,
  maxAttachments: 24,
);

void main() {
  group('sniffing', () {
    test('an image is recognised by its bytes, not its name', () {
      final PiAttachment attachment = PiAttachment.inspect(name: 'photo.bin', bytes: pngBytes());
      expect(attachment.kind, PiAttachmentKind.image);
      expect(attachment.mimeType, 'image/png');
      expect(PiAttachment.inspect(name: 'x.png', bytes: textBytes('hello')).kind, PiAttachmentKind.text);
    });

    test('jpeg, gif and webp are the inline types Pi keeps', () {
      expect(piImageMimeType(jpegBytes()), 'image/jpeg');
      expect(piImageMimeType(Uint8List.fromList(<int>[0x47, 0x49, 0x46, 0x38, 0x39, 0x61])), 'image/gif');
      expect(
        piImageMimeType(Uint8List.fromList(<int>[0x52, 0x49, 0x46, 0x46, 1, 2, 3, 4, 0x57, 0x45, 0x42, 0x50])),
        'image/webp',
      );
      expect(piInlineImageTypes, containsAll(<String>['image/png', 'image/jpeg', 'image/gif', 'image/webp']));
    });

    test('a binary file is neither text nor an image', () {
      final PiAttachment attachment = PiAttachment.inspect(name: 'app.apk', bytes: binaryBytes());
      expect(attachment.kind, PiAttachmentKind.unsupported);
      expect(attachment.mimeType, isNull);
    });
  });

  group('planning', () {
    test('a small image rides inline as Pi ImageContent', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'what is this?',
        attachments: <PiAttachment>[PiAttachment.inspect(name: 'a.png', bytes: pngBytes())],
        limits: roomy,
        modelAcceptsImages: true,
      );
      expect(plan.images, hasLength(1));
      expect(plan.toStage, isEmpty);
      expect(plan.problems, isEmpty);
      final Map<String, dynamic> wire = plan.images.single.toJson();
      expect(wire['type'], 'image');
      expect(wire['mimeType'], 'image/png');
      expect(base64Decode(wire['data'] as String), pngBytes());
    });

    test('the record never exceeds the bridge cap: the overflow image is staged', () {
      // Room for the text and roughly one image, not two.
      const PiAttachmentLimits tight = PiAttachmentLimits(
        maxCommandBytes: 900,
        maxAttachmentBytes: 8 * 1024 * 1024,
        maxAttachments: 24,
      );
      final PiPromptPlan plan = planPiPrompt(
        text: 'two pictures',
        attachments: <PiAttachment>[
          PiAttachment.inspect(name: 'one.png', bytes: pngBytes(extra: 400)),
          PiAttachment.inspect(name: 'two.png', bytes: pngBytes(extra: 400)),
        ],
        limits: tight,
        modelAcceptsImages: true,
      );
      expect(plan.images, hasLength(1));
      expect(plan.inlineNames, <String>['one.png']);
      expect(plan.toStage.map((PiAttachment a) => a.name), <String>['two.png']);
      expect(
        PiPromptPayload(message: 'two pictures', images: plan.images).wireBytes(),
        lessThanOrEqualTo(tight.maxCommandBytes),
      );
    });

    test('a model without image input refuses the image instead of sending it', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'look',
        attachments: <PiAttachment>[PiAttachment.inspect(name: 'a.png', bytes: pngBytes())],
        limits: roomy,
        modelAcceptsImages: false,
      );
      expect(plan.images, isEmpty);
      expect(plan.toStage, isEmpty);
      expect(plan.problems.single.reason, PiAttachmentRefusal.imageNotSupported);
    });

    test('text is staged, never inlined into the record', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'summarise this',
        attachments: <PiAttachment>[PiAttachment.inspect(name: 'notes.txt', bytes: textBytes('hello world'))],
        limits: roomy,
        modelAcceptsImages: false,
      );
      expect(plan.images, isEmpty);
      expect(plan.toStage.single.name, 'notes.txt');
    });

    test('empty, oversized, binary and surplus attachments are refused with a reason', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'x',
        attachments: <PiAttachment>[
          PiAttachment.inspect(name: 'empty.txt', bytes: Uint8List(0)),
          PiAttachment.inspect(name: 'big.bin', bytes: Uint8List(2048)),
          PiAttachment.inspect(name: 'blob.bin', bytes: binaryBytes()),
        ],
        limits: const PiAttachmentLimits(maxCommandBytes: 4096, maxAttachmentBytes: 1024, maxAttachments: 24),
        modelAcceptsImages: true,
      );
      expect(plan.problems.map((PiAttachmentProblem p) => p.reason), <PiAttachmentRefusal>[
        PiAttachmentRefusal.empty,
        PiAttachmentRefusal.tooLarge,
        PiAttachmentRefusal.unsupported,
      ]);
      expect(plan.images, isEmpty);
      expect(plan.toStage, isEmpty);
    });

    test('more attachments than the bridge accepts are refused, not truncated silently', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'x',
        attachments: <PiAttachment>[
          for (int i = 0; i < 3; i++) PiAttachment.inspect(name: 'n$i.txt', bytes: textBytes('t$i')),
        ],
        limits: const PiAttachmentLimits(maxCommandBytes: 4096, maxAttachmentBytes: 1024, maxAttachments: 2),
        modelAcceptsImages: true,
      );
      expect(plan.toStage, hasLength(2));
      expect(plan.problems.single.reason, PiAttachmentRefusal.tooMany);
      expect(plan.problems.single.name, 'n2.txt');
    });
  });

  group('staged notes', () {
    test('the prompt names the guest path Pi has to read', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'summarise',
        attachments: <PiAttachment>[PiAttachment.inspect(name: 'notes.txt', bytes: textBytes('hello'))],
        limits: roomy,
        modelAcceptsImages: true,
      );
      final ({PiPromptPayload payload, List<PiAttachmentProblem> problems}) built = buildPiPrompt(
        plan,
        stagedPaths: <String, String>{'notes.txt': '/root/pi-inbox/notes.txt'},
      );
      expect(built.problems, isEmpty);
      expect(built.payload.message, contains('/root/pi-inbox/notes.txt'));
      expect(built.payload.message, contains('read tool'));
      expect(built.payload.images, isEmpty);
      expect(piSentAttachmentNames(plan, <String, String>{'notes.txt': '/root/pi-inbox/notes.txt'}),
          <String>['notes.txt']);
    });

    test('a file that failed to stage is reported, and the prompt does not name it', () {
      final PiPromptPlan plan = planPiPrompt(
        text: 'summarise',
        attachments: <PiAttachment>[PiAttachment.inspect(name: 'notes.txt', bytes: textBytes('hello'))],
        limits: roomy,
        modelAcceptsImages: true,
      );
      final ({PiPromptPayload payload, List<PiAttachmentProblem> problems}) built =
          buildPiPrompt(plan, stagedPaths: const <String, String>{});
      expect(built.problems.single.reason, PiAttachmentRefusal.stageFailed);
      expect(built.payload.message, isNot(contains('pi-inbox')));
      expect(piSentAttachmentNames(plan, const <String, String>{}), isEmpty);
    });

    test('an image that was staged is described as an image', () {
      final String note = piStagedFileNote('shot.jpg', '/root/pi-inbox/shot.jpg', PiAttachmentKind.image, 2048);
      expect(note, contains('/root/pi-inbox/shot.jpg'));
      expect(note, contains('image'));
      expect(note, contains('read tool'));
    });
  });

  group('payload', () {
    test('images are only a field when there are any', () {
      expect(const PiPromptPayload(message: 'hi').toFields().containsKey('images'), isFalse);
      final PiPromptPayload withImage = PiPromptPayload(
        message: 'hi',
        images: <PiImageContent>[PiImageContent(mimeType: 'image/png', base64: base64Encode(pngBytes()))],
      );
      expect(withImage.toFields()['images'], hasLength(1));
      expect(withImage.hasImages, isTrue);
      // The wire cost is measured, and includes the id/envelope slack.
      expect(withImage.wireBytes(), greaterThan(utf8.encode(withImage.encode()).length));
    });

    test('caps from the native side are read, and a bad answer is refused', () {
      final PiAttachmentLimits? limits = PiAttachmentLimits.tryFromCaps(<String, Object?>{
        'maxCommandBytes': 262144,
        'maxAttachmentBytes': 8388608,
        'maxAttachments': 24,
        'inbox': '/root/pi-inbox',
      });
      expect(limits, isNotNull);
      expect(limits!.maxCommandBytes, 262144);
      expect(limits.inbox, '/root/pi-inbox');
      expect(PiAttachmentLimits.tryFromCaps(<String, Object?>{'maxCommandBytes': 0}), isNull);
      expect(PiAttachmentLimits.tryFromCaps(null), isNull);
    });

    test('a refusal has one line per reason, and never an empty name', () {
      for (final PiAttachmentRefusal reason in PiAttachmentRefusal.values) {
        final String text = piAttachmentRefusalText(reason, name: 'a.txt');
        expect(text, contains('a.txt'));
        expect(text, isNot(contains('null')));
      }
      expect(piAttachmentRefusalText(PiAttachmentRefusal.unsupported, count: 3), contains('3'));
    });
  });

  group('the host seam', () {
    test('a stage answer carries the path the prompt will name', () {
      const PiAttachmentStage stage = PiAttachmentStage(
        name: 'notes.txt',
        guestPath: '/root/pi-inbox/notes.txt',
        bytes: 5,
      );
      expect(stage.guestPath, '/root/pi-inbox/notes.txt');
    });
  });
}
