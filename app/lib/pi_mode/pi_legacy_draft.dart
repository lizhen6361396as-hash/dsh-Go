// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): the one Pi draft slot v4 had, and how it moves.
//
// v4 kept a single Pi draft under `pi:local` (one Pi conversation, one slot).
// v5 keeps a slot per conversation (`pi:<conversationId>`), and v4 is already
// installed, so a draft typed before the update would sit where nothing reads
// it any more.
//
// The rule is deliberately conservative and pure (no widget tree, no store):
//
//   * a non-empty target slot always wins — a draft typed after the update is
//     never overwritten;
//   * an empty or missing target takes the legacy text as it stands;
//   * an empty legacy draft is not moved at all.
//
// `pi_draft_migration.dart` applies this to the real DraftStore once per start.
library;

abstract final class PiLegacyDraft {
  /// The single Pi draft slot v4 wrote.
  static const String legacyKey = 'pi:local';

  /// The text to put into the target slot, or null when nothing moves.
  static String? textToMove({required String? legacy, required String? target}) {
    if (legacy == null || legacy.trim().isEmpty) return null;
    if (target != null && target.trim().isNotEmpty) return null;
    return legacy;
  }
}
