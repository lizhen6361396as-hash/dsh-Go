// agy's picture slot, driven through the app's **real** `Composer`.
//
// The composer is the one the page draws, with the same three sockets the page passes
// (`leading`, `tray`, `hasAttachments`), so these tests fail if the DSH sockets ever stop being
// what the page relies on. The host and the system picker are fakes: a test must not open a real
// gallery, and the capability answer is the test's to choose.
//
// What is pinned here is what a person sees and does: the ＋ key opens the app's own panel, picked
// pictures appear as removable thumbnails above the field, an empty field becomes sendable, the
// send carries `{mimeType, data}` and clears the tray — and when the agent did not advertise image
// prompts, the key explains that instead of opening a picker.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dsh_app/agy/agy_attachments.dart';
import 'package:dsh_app/state/attachments.dart';
import 'package:dsh_app/ui/agy/agy_attachment_strip.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:dsh_app/ui/chat/widgets/attachments.dart' show ComposerTray;
import 'package:dsh_app/ui/theme/app_icons.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import '../chat/support/harness.dart' show testApp;

final Uint8List pngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFAAH/q842iQAAAABJRU5ErkJggg==',
);

DraftAttachment picture(String name, {int bytes = 1024}) =>
    DraftAttachment(name: name, bytes: Uint8List(bytes)..setAll(0, pngBytes.take(8)), mediaType: 'image/png');

/// The app's picker seam, answering whatever the test says and recording that it was asked.
class _FakePicker implements AttachmentPicker {
  _FakePicker(this.images);

  List<DraftAttachment> images;
  int pickCalls = 0;
  int photoCalls = 0;

  @override
  Future<List<DraftAttachment>> pickImages({required int limit}) async {
    pickCalls++;
    return images.take(limit).toList();
  }

  @override
  Future<DraftAttachment?> takePhoto() async {
    photoCalls++;
    return images.isEmpty ? null : images.first;
  }

  @override
  Future<PickedAttachments> pickFiles({int limit = maxAttachments, int heldBytes = 0}) async =>
      PickedAttachments(const <DraftAttachment>[]);

  @override
  Future<String?> pickTextFile({int maxBytes = 64 * 1024}) async => null;
}

/// One send, as the page would hand it to the controller.
class _Sent {
  _Sent(this.text, this.images);
  final String text;
  final List<Map<String, Object?>> images;
}

/// The composer in the shape the agy page uses it: the three attachment sockets and a send that
/// clears the tray only after the (fake) controller accepted the turn.
class _ComposerHost extends ConsumerStatefulWidget {
  const _ComposerHost();

  @override
  ConsumerState<_ComposerHost> createState() => _ComposerHostState();
}

class _ComposerHostState extends ConsumerState<_ComposerHost> {
  final TextEditingController _input = TextEditingController();
  final List<_Sent> sent = <_Sent>[];

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _send() {
    final List<DraftAttachment> pictures = ref.read(agyDraftImagesProvider);
    sent.add(_Sent(_input.text, agyPromptImages(pictures)));
    _input.clear();
    ref.read(agyDraftImagesProvider.notifier).clear();
  }

  @override
  Widget build(BuildContext context) {
    final List<DraftAttachment> pictures = ref.watch(agyDraftImagesProvider);
    return Scaffold(
      body: Column(
        children: <Widget>[
          Expanded(child: Center(child: Text('sent=${sent.length}'))),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Composer(
              controller: _input,
              connected: true,
              running: false,
              sessionReady: true,
              keyboardInset: 0,
              placeholder: '给 agy 发消息',
              leading: const AgyAttachButton(),
              tray: pictures.isEmpty ? null : const AgyAttachmentStrip(),
              hasAttachments: pictures.isNotEmpty,
              onSend: _send,
              onStop: () {},
            ),
          ),
        ],
      ),
    );
  }
}

Widget _app({required AgyImageCapability capability, _FakePicker? picker}) => testApp(
  const _ComposerHost(),
  overrides: <Override>[
    agyCapsReaderProvider.overrideWithValue(
      () async => <String, Object?>{'ok': true, if (capability != AgyImageCapability.unknown) 'promptImages': capability == AgyImageCapability.supported},
    ),
    if (picker != null) attachmentPickerProvider.overrideWithValue(picker),
  ],
);

Future<void> _tapAdd(WidgetTester tester) async {
  await tester.tap(find.byTooltip('添加图片或文件'));
  await tester.pumpAndSettle();
}

Future<void> _pickFromGallery(WidgetTester tester) async {
  await _tapAdd(tester);
  expect(find.text('相册'), findsOneWidget, reason: 'the app\'s own ＋ panel, photo tiles only');
  await tester.tap(find.text('相册'));
  await tester.pumpAndSettle();
}

Future<void> _tapSend(WidgetTester tester) async {
  await tester.tap(find.bySemanticsLabel('发送'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('picked pictures become removable thumbnails above the field', (WidgetTester tester) async {
    final SemanticsHandle semantics = tester.ensureSemantics();
    addTearDown(semantics.dispose);
    final _FakePicker picker = _FakePicker(<DraftAttachment>[picture('a.png'), picture('b.png')]);
    await tester.pumpWidget(_app(capability: AgyImageCapability.supported, picker: picker));

    expect(find.byType(ComposerTray), findsNothing, reason: 'nothing picked yet: no tray at all');
    await _pickFromGallery(tester);
    expect(picker.pickCalls, 1);
    expect(find.byType(ComposerTray), findsOneWidget);
    expect(
      find.descendant(of: find.byType(ComposerTray), matching: find.byType(Image)),
      findsNWidgets(2),
      reason: 'one thumbnail per picture, from the bytes the picker returned',
    );
    // Accessible controls: each thumbnail and its remove badge say what they are.
    expect(find.bySemanticsLabel('移除「a.png」'), findsOneWidget);
    expect(find.bySemanticsLabel('移除「b.png」'), findsOneWidget);

    // Removing one leaves the other, and gives its bytes back.
    await tester.tap(find.bySemanticsLabel('移除「a.png」'));
    await tester.pumpAndSettle();
    expect(find.descendant(of: find.byType(ComposerTray), matching: find.byType(Image)), findsOneWidget);
    expect(find.bySemanticsLabel('移除「a.png」'), findsNothing);
  });

  testWidgets('pictures alone make an empty field sendable, and the send carries them', (WidgetTester tester) async {
    final _FakePicker picker = _FakePicker(<DraftAttachment>[picture('a.png')]);
    await tester.pumpWidget(_app(capability: AgyImageCapability.supported, picker: picker));

    await tester.pumpAndSettle();
    // Nothing typed and nothing picked: no send key that would post an empty turn.
    expect(find.bySemanticsLabel('发送'), findsNothing);

    await _pickFromGallery(tester);
    await _tapSend(tester);

    final _Sent sent = tester.state<_ComposerHostState>(find.byType(_ComposerHost)).sent.single;
    expect(sent.text, isEmpty, reason: 'a picture with no words is a whole prompt');
    expect(sent.images, hasLength(1));
    expect(sent.images.single['mimeType'], 'image/png');
    expect(base64Decode(sent.images.single['data']! as String), hasLength(1024));
    // Accepted: the tray empties, and the composer goes back to refusing an empty turn.
    expect(find.byType(ComposerTray), findsNothing);
    expect(find.bySemanticsLabel('发送'), findsNothing);
  });

  testWidgets('an agent that did not advertise image prompts explains instead of picking', (WidgetTester tester) async {
    final _FakePicker picker = _FakePicker(<DraftAttachment>[picture('a.png')]);
    await tester.pumpWidget(_app(capability: AgyImageCapability.unsupported, picker: picker));

    await _tapAdd(tester);
    expect(picker.pickCalls, 0, reason: 'nothing may be picked against an unadvertised capability');
    expect(find.text(AgyAttachmentText.unsupported), findsOneWidget);
    expect(find.byType(ComposerTray), findsNothing);
  });

  testWidgets('an unanswered capability asks the person to start agy', (WidgetTester tester) async {
    final _FakePicker picker = _FakePicker(<DraftAttachment>[picture('a.png')]);
    await tester.pumpWidget(_app(capability: AgyImageCapability.unknown, picker: picker));

    await _tapAdd(tester);
    expect(picker.pickCalls, 0);
    expect(find.text(AgyAttachmentText.unknown), findsOneWidget);
  });

  testWidgets('a picture over the budget is refused with a sentence, not silently', (WidgetTester tester) async {
    final _FakePicker picker = _FakePicker(<DraftAttachment>[picture('huge.png', bytes: agyMaxImageBytes + 1)]);
    await tester.pumpWidget(_app(capability: AgyImageCapability.supported, picker: picker));

    await _pickFromGallery(tester);
    expect(find.text(AgyAttachmentText.tooLarge('huge.png')), findsOneWidget);
    expect(find.byType(ComposerTray), findsNothing);
    expect(find.bySemanticsLabel('发送'), findsNothing, reason: 'an oversized pick leaves nothing to send');
  });

  testWidgets('the ＋ panel offers photos only: no file tile, no camera-only surprise', (WidgetTester tester) async {
    final _FakePicker picker = _FakePicker(<DraftAttachment>[picture('a.png')]);
    await tester.pumpWidget(_app(capability: AgyImageCapability.supported, picker: picker));

    await _tapAdd(tester);
    expect(find.text('相册'), findsOneWidget);
    expect(find.text('拍照'), findsOneWidget, reason: 'the camera is a DSH composer action too');
    expect(find.text('文件'), findsNothing, reason: 'agy\'s prompt here carries pictures and text');
    // The camera tile goes through takePhoto, not the gallery.
    await tester.tap(find.text('拍照'));
    await tester.pumpAndSettle();
    expect(picker.photoCalls, 1);
    expect(find.byType(ComposerTray), findsOneWidget);
    expect(find.byIcon(AppIcons.close), findsOneWidget);
  });
}
