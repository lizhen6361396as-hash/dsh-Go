// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): moves v4's single Pi draft into the v5 conversation slot.
//
// Runs once per app start, after the saved drafts and the kept Pi conversations
// are both in memory. The target is the Pi conversation the app opens on
// ([piDraftTargetProvider]) — the "first matching" conversation for this
// person. The rule itself lives in `pi_legacy_draft.dart` (pure, tested).
//
// Nothing here touches a DSH draft slot: the legacy key is Pi's own, and the
// target is `pi:<conversationId>`.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../state/attachments.dart';
import '../state/draft_store.dart';
import 'pi_legacy_draft.dart';
import 'pi_mode_controller.dart';

/// Where the legacy draft goes: the Pi conversation the app opens on.
///
/// A provider so a test can name the target without a live Pi conversation.
final piDraftTargetProvider = Provider<String>((ref) => piMode.composerDraftKey);

/// The one move. Safe to read any number of times: with nothing to move it
/// does nothing.
final piDraftMigrationProvider = FutureProvider<void>((ref) async {
  final DraftStore drafts = ref.read(draftStoreProvider.notifier);
  // Waits for the saved drafts to arrive; writes nothing meanwhile.
  await drafts.flush();
  // Waits for the *restored* conversation, not the placeholder id the
  // controller is built with: moving a draft into a transient slot would leave
  // it where the page never looks.
  await piMode.conversationSettled;
  final Map<String, ChatDraft> current = ref.read(draftStoreProvider).drafts;
  final String targetKey = ref.read(piDraftTargetProvider);
  if (targetKey == PiLegacyDraft.legacyKey) return;
  // The v4 slot belongs to the one Pi space (`pi_space.dart`): there is no
  // second space it could vanish into any more, so this only guards a future
  // restriction.
  if (!piMode.space.acceptsLegacyDraft) return;
  final String? move = PiLegacyDraft.textToMove(
    legacy: current[PiLegacyDraft.legacyKey]?.text,
    target: current[targetKey]?.text,
  );
  if (move == null) return;
  drafts.save(targetKey, move, current[targetKey]?.attachments ?? const <DraftAttachment>[]);
  drafts.clear(PiLegacyDraft.legacyKey);
  await drafts.flush();
});
