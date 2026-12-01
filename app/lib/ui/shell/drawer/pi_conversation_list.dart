// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): its conversations, in the drawer's own list.
//
// Pi keeps its conversations on this device (`pi_conversation_store.dart`), and
// they are listed here — in the same sidebar, with the same rows, the same
// selection fill and the same 新对话 key the DSH conversations get. There is no
// second list for Pi: one drawer, one list, driven by whichever engine the page
// shows (`PiEngineState.shown`).
//
// The drawer lists **one** engine's conversations, never both, and it offers no
// way across: which engine the page shows is chosen on the engine page (the two
// switch rows), so the 「DSH 对话」 row that used to sit at the top of this list
// is gone.
//
// Nothing here reads or writes DSH state. Selecting a row restores *that Pi
// conversation* (`PiModeController.resumeConversation`): the DSH session
// selection, its drafts and its attachments are not touched, and Pi's own draft
// slot (`pi:<conversationId>`) follows the selection on its own.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n.dart';
import '../../../pi_mode/pi_conversation_store.dart';
import '../../../pi_mode/pi_engine.dart';
import '../../../pi_mode/pi_mode_controller.dart';
import '../../../pi_mode/pi_mode_strings.dart';
import '../../common/app_sheet.dart';
import '../../common/empty_view.dart';
import '../../common/sheet_title_bar.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'session_tile.dart';

/// The drawer's list while Pi is the engine: this device's Pi conversations.
///
/// Rows are the drawer's own [SessionTile], so a Pi conversation looks and
/// behaves like a DSH one: tap opens it, long press deletes it after asking.
class PiConversationList extends ConsumerWidget {
  const PiConversationList({super.key, required this.onClose});

  /// Closes the drawer once a conversation is open.
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The controller is a ChangeNotifier; this is its change stream.
    ref.watch(piModeUpdatesProvider);
    final List<PiConversationRecord> kept = piMode.conversations;
    final String current = piMode.conversationId;
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 2, 0, 16),
      children: <Widget>[
        if (kept.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: EmptyView(
              compact: true,
              icon: AppIcons.chat,
              title: context.l10n.shellNoChatsYet,
            ),
          )
        else
          for (final PiConversationRecord record in kept)
            SessionTile(
              key: ValueKey<String>('pi-${record.sessionId}'),
              title: record.title ?? PiText.untitledConversation,
              // A run in flight belongs to the conversation it is writing into —
              // and so does a handover, which is why the row shows it working.
              running: record.sessionId == current && (piMode.streaming || piMode.handoverRunning),
              current: record.sessionId == current,
              // A tap during a handover is refused (the row keeps its shape and
              // simply does nothing): the switch already running is the one that
              // decides where the page lands.
              onTap: () {
                if (piMode.handoverRunning) return;
                unawaited(_open(record));
              },
              onLongPress: () => unawaited(_forget(context, record)),
            ),
      ],
    );
  }

  /// Opens this Pi conversation. A refused handover (a turn is still running,
  /// or Pi would not take the history) keeps the drawer where it is: the chat
  /// page says why, and the selection has not moved.
  Future<void> _open(PiConversationRecord record) async {
    if (record.sessionId == piMode.conversationId) {
      onClose();
      return;
    }
    // One handover at a time: a second tap waits for the one running.
    if (piMode.handoverRunning) return;
    final bool opened = await piMode.resumeConversation(record.sessionId);
    if (opened) onClose();
  }

  /// Deleting a kept conversation is asked for, never a stray long press.
  Future<void> _forget(BuildContext context, PiConversationRecord record) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(PiText.forgetTitle),
        content: Text(PiText.forgetBody(record.title ?? PiText.untitledConversation)),
        actions: <Widget>[
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(PiText.consentCancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(PiText.forgetConversation)),
        ],
      ),
    );
    if (confirmed ?? false) await piMode.forgetConversation(record.sessionId);
  }
}

/// The drawer's search, over Pi's conversations instead of DSH sessions.
///
/// The drawer keeps one search bar either way; what it searches is the list
/// under it. Local filtering, because Pi's list is on this device.
Future<void> showPiConversationSearch(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _PiSearchSheet());

class _PiSearchSheet extends ConsumerStatefulWidget {
  const _PiSearchSheet();

  @override
  ConsumerState<_PiSearchSheet> createState() => _PiSearchSheetState();
}

class _PiSearchSheetState extends ConsumerState<_PiSearchSheet> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(piModeUpdatesProvider);
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final String needle = _query.text.trim().toLowerCase();
    final List<PiConversationRecord> kept = <PiConversationRecord>[
      for (final PiConversationRecord record in piMode.conversations)
        if (needle.isEmpty || (record.title ?? PiText.untitledConversation).toLowerCase().contains(needle)) record,
    ];
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitleBar(PiText.conversationsTitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.sm),
              child: TextField(
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: context.l10n.shellSearchChats,
                  prefixIcon: Icon(AppIcons.search, size: 20, color: colors.textTertiary),
                  isDense: true,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(0, 0, 0, AppSpace.md),
                children: <Widget>[
                  for (final PiConversationRecord record in kept)
                    SessionTile(
                      key: ValueKey<String>('pi-search-${record.sessionId}'),
                      title: record.title ?? PiText.untitledConversation,
                      running: record.sessionId == piMode.conversationId && piMode.streaming,
                      current: record.sessionId == piMode.conversationId,
                      onTap: () => unawaited(_open(record)),
                      onLongPress: null,
                    ),
                  if (kept.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.md, horizontal: kSheetGutter),
                      child: Text(
                        PiText.noConversations,
                        style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(PiConversationRecord record) async {
    final NavigatorState navigator = Navigator.of(context);
    if (record.sessionId != piMode.conversationId) {
      await piMode.resumeConversation(record.sessionId);
    }
    if (mounted) navigator.pop();
  }
}
