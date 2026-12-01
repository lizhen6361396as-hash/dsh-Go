// agy: putting a failed turn back in the composer.
//
// A turn that fails after the composer was cleared used to leave the person with a
// sentence and no words: the text was gone, the pictures were gone, and the only way
// to try again was to retype what they had already written. This file keeps that
// copy, and says exactly how much of it agy saw.
//
// Five rules shape it:
//
//  * **Nothing is sent again by itself.** A copy goes back into the composer, where
//    the person can read it, change it and press send. There is no retry anywhere in
//    this file, and a copy is used once: restoring it takes it out of the store.
//  * **Exact, or not kept at all.** The text is the text the person wrote and the
//    pictures are the bytes that were picked — no summary, no cut-down copy. Text
//    longer than [agyMaxTurnDraftChars] is not remembered instead of being kept
//    short, because a shortened message is a different message.
//  * **Scoped by (session, turn).** One copy per failed turn, keyed by the transcript
//    notice row that says it failed, and only offered while that same session is the
//    one on screen (`AgyController.draftForNotice`). A copy from another session is
//    never put in this conversation's composer.
//  * **Bounded and in memory.** Nothing here touches the disk or the history store:
//    the app's own rule for agy (`agy_conversations.dart` keeps the conversation, not
//    its attachments), and a reopened conversation has no pictures to put back.
//  * **Honest about delivery.** [AgyTurnDelivery] is what the host's own answer says
//    about how far the prompt got; the page turns it into one sentence, and the two
//    that matter are "agy never got it" and "agy already took this turn".
library;

import 'package:flutter/foundation.dart' show immutable;

import '../state/attachments.dart' show DraftAttachment;
import 'agy_attachments.dart' show agyDraftBytes, agyMaxImages, agyMaxPromptBytes, agyImageMimeTypes;

/// Most failed turns remembered at once — one per failed turn's row.
const int agyMaxTurnDrafts = 4;

/// Bytes all remembered copies may hold together. One turn's pictures are already
/// bounded by [agyMaxPromptBytes]; remembering much more than one such turn would be
/// keeping bytes the person can still re-pick from the album.
const int agyMaxTurnDraftBytes = agyMaxPromptBytes;

/// Longest text a copy keeps. Longer text is not remembered at all: see the library
/// comment — a shortened copy must never stand in for what the person wrote.
const int agyMaxTurnDraftChars = 8000;

/// How far agy got with a message that then failed.
///
/// Read from the host's own error code, never guessed: the Kotlin side refuses a
/// prompt it cannot carry before the agent sees it (`agy_not_running`,
/// `agy_invalid_argument`, …), and every other failure either proves the turn ran or
/// cannot say — and "cannot say" is its own answer here, not a yes or a no.
enum AgyTurnDelivery {
  /// The prompt never reached agy: sending it again repeats nothing.
  rejected,

  /// agy took the prompt and the turn ended badly. It may have answered, and tools it
  /// ran may have changed something the person cannot see from here.
  accepted,

  /// The call failed in a way that cannot say whether agy took it (a broken pipe, a
  /// timeout, `agy_state` from the ACP call itself). The copy is still worth keeping,
  /// and the sentence says so plainly instead of promising a safe resend.
  unknown,
}

/// The host codes that provably mean "the prompt never reached agy".
///
/// Every one of them is refused by `AgyAcpHost.prompt` before the ACP call is written:
/// the page does not own the child, the child is not running, the arguments (session id,
/// picture blocks) do not fit, a start or another turn owns it. `agy_state` is **not**
/// here: that code comes back from the prompt call itself and cannot say how far it got.
const Set<String> agyPreSendCodes = <String>{
  'agy_not_owner',
  'agy_not_running',
  'agy_not_foreground',
  'agy_invalid_argument',
  'agy_busy',
  'agy_starting',
  'agy_start_failed',
  'agy_not_installed',
  'agy_rootfs_unavailable',
  'agy_protocol_unavailable',
  'agy_unsupported_capability',
};

/// How far agy got with one failed prompt, from the host's own answer.
///
/// [ok] is the call's own verdict: a call that answered `ok` ran the turn, whatever it said
/// about how the turn ended. A refusal is then only [AgyTurnDelivery.rejected] when its code is
/// one of [agyPreSendCodes]; everything else is [AgyTurnDelivery.unknown], which is the answer
/// that keeps the page from promising a harmless resend it cannot promise.
AgyTurnDelivery agyDeliveryOf({required bool ok, String? code}) {
  if (ok) return AgyTurnDelivery.accepted;
  if (code != null && agyPreSendCodes.contains(code)) return AgyTurnDelivery.rejected;
  return AgyTurnDelivery.unknown;
}

/// One failed turn, as far as this app can still put it back.
@immutable
class AgyTurnDraft {
  AgyTurnDraft({
    required this.sessionId,
    required this.noticeSeq,
    required this.text,
    required List<DraftAttachment> images,
    required this.delivery,
    this.toolCalls = 0,
    this.code,
  }) : images = List<DraftAttachment>.unmodifiable(images);

  /// The session the turn belonged to. A copy is never used outside it.
  final String sessionId;

  /// The transcript row (`NoticeChatItem.seq`) of the failure this copy belongs to.
  ///
  /// Two failures in one session keep two copies, and each row offers only its own:
  /// the row is what the person taps, so the row is what the copy is keyed by.
  final int noticeSeq;

  /// Exactly what was sent: the trimmed text, as the controller accepted it.
  final String text;

  /// Exactly the pictures that went with it, from the bytes this app held — agy has no
  /// session store to read them back from.
  final List<DraftAttachment> images;

  final AgyTurnDelivery delivery;

  /// Tool calls this app saw during the turn: the side effects a resend could repeat.
  final int toolCalls;

  /// The host's own code, when it gave one (a fixed vocabulary, never content).
  final String? code;

  bool get hasText => text.trim().isNotEmpty;
  bool get hasImages => images.isNotEmpty;
  bool get isEmpty => !hasText && !hasImages;

  int get imageBytes => agyDraftBytes(images);

  /// The turn may already have done something outside this app.
  bool get mayHaveRunTools => delivery != AgyTurnDelivery.rejected && toolCalls > 0;
}

/// How a copy lands in the composer.
enum AgyRestoreMode {
  /// The composer's own words are replaced by the copy. Only ever chosen by the
  /// person, in the sheet that asks; nothing overwrites a draft on its own.
  replace,

  /// The copy goes after what is already typed, and its pictures after the ones the
  /// composer holds: nothing the person wrote is taken away.
  append,
}

/// What one restore would put in the composer.
@immutable
class AgyRestorePlan {
  const AgyRestorePlan({required this.text, required this.images, this.dropped = 0});

  final String text;
  final List<DraftAttachment> images;

  /// Pictures the copy carried that did not fit the composer's own budget. Said out
  /// loud by the page; never dropped silently.
  final int dropped;

  bool get lostPictures => dropped > 0;
}

/// [draft] merged into a composer that already holds [keptText] and [keptImages].
///
/// The append rule is the one the composer already uses for a share or a file opened
/// with the app (`mergeIntoDraft`): what is there stays, the new text goes below it,
/// and the new pictures go after it, up to the same limits. A picture that is already
/// in the tray is not added twice — a second restore of the same turn is exactly the
/// case that used to double it.
AgyRestorePlan planAgyRestore({
  required AgyTurnDraft draft,
  required String keptText,
  required List<DraftAttachment> keptImages,
  required AgyRestoreMode mode,
}) {
  if (mode == AgyRestoreMode.replace) {
    return AgyRestorePlan(text: draft.text, images: List<DraftAttachment>.unmodifiable(draft.images));
  }
  final String kept = keptText.trimRight();
  final String text = kept.isEmpty
      ? draft.text
      : draft.text.trim().isEmpty
      ? keptText
      : '$kept\n\n${draft.text.trim()}';
  final List<DraftAttachment> images = <DraftAttachment>[...keptImages];
  int held = agyDraftBytes(images);
  int dropped = 0;
  for (final DraftAttachment image in draft.images) {
    if (images.length >= agyMaxImages) {
      dropped++;
      continue;
    }
    // The same picture, byte for byte, is one picture: identity is the picker's own
    // id, which is stable for the app run the copy lives in.
    if (images.any((DraftAttachment existing) => existing.id == image.id)) continue;
    if (held + image.size > agyMaxPromptBytes) {
      dropped++;
      continue;
    }
    if (image.mediaType == null || !agyImageMimeTypes.contains(image.mediaType)) {
      dropped++;
      continue;
    }
    images.add(image);
    held += image.size;
  }
  return AgyRestorePlan(text: text, images: List<DraftAttachment>.unmodifiable(images), dropped: dropped);
}

/// The failed turns this page may still restore, newest kept, oldest evicted.
///
/// Deliberately not a provider: a copy belongs to the session that produced it, and
/// the controller is what knows which session that is. Nothing is written to disk.
class AgyTurnDrafts {
  final Map<int, AgyTurnDraft> _byNotice = <int, AgyTurnDraft>{};

  int get length => _byNotice.length;

  /// The copy behind one failure row, or null when there is none.
  AgyTurnDraft? of(int noticeSeq) => _byNotice[noticeSeq];

  /// Keeps [draft], evicting the oldest copies to stay inside [agyMaxTurnDrafts] and
  /// [agyMaxTurnDraftBytes]. The copy just kept is never the one evicted: it is the
  /// row the person is looking at.
  void keep(AgyTurnDraft draft) {
    if (draft.isEmpty) return;
    if (draft.text.length > agyMaxTurnDraftChars) return;
    final Map<int, AgyTurnDraft> next = <int, AgyTurnDraft>{..._byNotice, draft.noticeSeq: draft};
    int total = 0;
    for (final AgyTurnDraft kept in next.values) {
      total += kept.imageBytes;
    }
    final List<int> oldestFirst = next.keys.toList()..sort();
    for (final int key in oldestFirst) {
      if (next.length <= agyMaxTurnDrafts && total <= agyMaxTurnDraftBytes) break;
      if (key == draft.noticeSeq) continue;
      total -= next[key]!.imageBytes;
      next.remove(key);
    }
    _byNotice
      ..clear()
      ..addAll(next);
  }

  /// Removes and returns one copy: a restore happens once, so the key that offers it
  /// goes away with it and a second tap cannot put the same turn in twice.
  AgyTurnDraft? take(int noticeSeq) {
    final AgyTurnDraft? draft = _byNotice.remove(noticeSeq);
    return draft;
  }

  void clear() => _byNotice.clear();
}
