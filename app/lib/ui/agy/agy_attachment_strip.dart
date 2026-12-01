// agy: the composer's picture slot — the DSH ＋ key, the DSH tray, the DSH pictures.
//
// The page already has a real [Composer] with three sockets that were built for exactly this
// (chat_screen.dart uses all three): `leading` is the 40 dp ＋ at the field's left edge, `tray` is
// the strip that unfolds above the field, and `hasAttachments` is what lets an empty field send.
// Nothing new is invented here: the key is DSH's [AttachButton], the strip is DSH's [ComposerTray]
// (thumbnails, remove badges, tap-to-fullscreen, accessible labels) and the picker is DSH's own
// `AttachmentPicker` behind DSH's ＋ panel. What this file adds is agy's one rule — pictures only,
// only while the agent says its prompts may carry them — and the sentence a person gets when it
// says no.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agy/agy_attachments.dart';
import '../../state/attachments.dart';
import '../chat/widgets/attachments.dart'
    show AttachSource, AttachButton, ComposerTray, SentAttachments, showAttachMenu;

/// The ＋ key of agy's composer.
///
/// Constructed `const` so the page can name it without owning any state. The key is never dead: a
/// tap always answers something — the picker when the agent allows pictures, and the reason when it
/// does not (a disabled key would silently swallow the question).
class AgyAttachButton extends ConsumerWidget {
  const AgyAttachButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) =>
      AttachButton(onPressed: () => unawaited(showAgyAttachmentPicker(context, ref)));
}

/// The pictures picked and not sent yet: DSH's tray, with DSH's remove badges.
///
/// Empty draws nothing, so a page that always passes it (`tray: const AgyAttachmentStrip()`) does
/// not reserve height. The page that wants the tray to fold away instead passes null while the list
/// is empty, exactly as the DSH chat does.
class AgyAttachmentStrip extends ConsumerWidget {
  const AgyAttachmentStrip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<DraftAttachment> items = ref.watch(agyDraftImagesProvider);
    if (items.isEmpty) return const SizedBox.shrink();
    return ComposerTray(items: items, onRemove: ref.read(agyDraftImagesProvider.notifier).remove);
  }
}

/// The pictures of one already-sent turn, above its bubble: local bytes, because agy has no session
/// store to fetch an echo from (see [AgySentImages] in `agy_attachments.dart`).
class AgySentPictures extends ConsumerWidget {
  const AgySentPictures({super.key, required this.seq});

  /// The transcript row's `seq` — what the page recorded when the turn was accepted.
  final int seq;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final List<DraftAttachment>? images = ref.watch(
      agySentImagesProvider.select((Map<int, List<DraftAttachment>> sent) => sent[seq]),
    );
    if (images == null || images.isEmpty) return const SizedBox.shrink();
    return SentAttachments.pending(images);
  }
}

/// True when the field may send with no words: the composer's `hasAttachments`.
bool agyHasDraftPictures(WidgetRef ref) => ref.read(agyDraftImagesProvider).isNotEmpty;

/// The whole ＋ gesture: ask the agent, offer DSH's panel, keep what the picker returned.
///
/// The capability is asked **at the tap**, not cached at build time: agy can be started, stopped or
/// replaced while this page is open, and the answer is the live agent's own claim. `caps` is a
/// question about the host — it starts nothing.
Future<void> showAgyAttachmentPicker(BuildContext context, WidgetRef ref) async {
  final AgyImageCapability capability = await ref.read(agyImageCapabilityProvider.future);
  if (!context.mounted) return;
  if (!capability.canSend) {
    _toast(context, switch (capability) {
      AgyImageCapability.unsupported => AgyAttachmentText.unsupported,
      AgyImageCapability.unknown => AgyAttachmentText.unknown,
      AgyImageCapability.supported => AgyAttachmentText.unsupported,
    });
    return;
  }

  final int room = agyMaxImages - ref.read(agyDraftImagesProvider).length;
  if (room <= 0) {
    _toast(context, AgyAttachmentText.tooMany());
    return;
  }

  final AttachSource? source = await showAttachMenu(context, files: false);
  if (source == null || !context.mounted) return;

  final AttachmentPicker picker = ref.read(attachmentPickerProvider);
  final List<DraftAttachment> picked;
  try {
    switch (source) {
      case AttachSource.gallery:
        picked = await picker.pickImages(limit: room);
      case AttachSource.camera:
        final DraftAttachment? photo = await picker.takePhoto();
        picked = photo == null ? const <DraftAttachment>[] : <DraftAttachment>[photo];
      case AttachSource.files:
        // The panel is opened with `files: false`: agy's prompt here carries pictures and text.
        return;
    }
  } catch (_) {
    if (context.mounted) _toast(context, AgyAttachmentText.pickerFailed);
    return;
  }
  if (picked.isEmpty) return;

  final String? problem = ref.read(agyDraftImagesProvider.notifier).addAll(picked);
  if (problem != null && context.mounted) _toast(context, problem);
}

void _toast(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
