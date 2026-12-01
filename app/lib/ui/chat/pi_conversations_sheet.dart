// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): the conversations this device kept.
//
// Pi runs with `--no-session`, so it remembers nothing once its process exits
// (Pi 1.7.0: an ephemeral session "cannot be resumed after Pi exits"). The rows
// the chat page rendered are kept by the app instead — see
// pi_mode/pi_conversation_store.dart — and this sheet is where the person picks
// one again, starts a new one, or forgets one.
//
// The sheet reads and writes only Pi's own state (`PiModeController`): no DSH
// session is listed, selected or deleted here.
library;

import 'package:flutter/material.dart';

import '../../pi_mode/pi_conversation_store.dart';
import '../../pi_mode/pi_mode_controller.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Opens the kept-conversation list.
Future<void> showPiConversationsSheet(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _PiConversationsSheet());

class _PiConversationsSheet extends StatefulWidget {
  const _PiConversationsSheet();

  @override
  State<_PiConversationsSheet> createState() => _PiConversationsSheetState();
}

class _PiConversationsSheetState extends State<_PiConversationsSheet> {
  bool _busy = false;

  Future<void> _run(Future<bool> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final List<PiConversationRecord> kept = piMode.conversations;
    final String current = piMode.conversationId;
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SheetTitleBar(PiText.conversationsTitle),
          Padding(
            padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.sm),
            child: Text(
              PiText.conversationsNote,
              style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
            ),
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.md),
              children: <Widget>[
                _row(
                  context,
                  title: PiText.newConversation,
                  subtitle: PiText.newConversationNote,
                  icon: AppIcons.newChat,
                  onTap: () => _run(piMode.newConversation),
                ),
                if (kept.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
                    child: Text(
                      PiText.noConversations,
                      style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                for (final PiConversationRecord record in kept)
                  _row(
                    context,
                    title: record.title ?? PiText.untitledConversation,
                    subtitle: record.truncated
                        ? PiText.conversationMetaTruncated(record.items.length, _when(record.updatedAt))
                        : PiText.conversationMeta(record.items.length, _when(record.updatedAt)),
                    icon: record.sessionId == current ? AppIcons.done : AppIcons.chat,
                    selected: record.sessionId == current,
                    onTap: record.sessionId == current
                        ? null
                        : () => _run(() => piMode.resumeConversation(record.sessionId)),
                    onForget: () => _run(() async {
                      final bool confirmed = await _confirmForget(record);
                      if (!confirmed) return false;
                      return piMode.forgetConversation(record.sessionId);
                    }),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// Deleting a kept conversation is asked for, never a stray tap — and when Pi
  /// is on it, the controller asks Pi for a fresh session first.
  Future<bool> _confirmForget(PiConversationRecord record) async {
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
    return confirmed ?? false;
  }

  /// `今天 14:20` / `11月27日`: enough to tell two conversations apart.
  static String _when(DateTime at) {
    final DateTime now = DateTime.now();
    final DateTime local = at.toLocal();
    final String hhmm =
        '${local.hour.toString().padLeft(2, '0')}:${local.minute.toString().padLeft(2, '0')}';
    final bool today = local.year == now.year && local.month == now.month && local.day == now.day;
    if (today) return '${PiText.today} $hhmm';
    return '${local.month}${PiText.monthDay}${local.day}${PiText.day}';
  }

  Widget _row(
    BuildContext context, {
    required String title,
    required String subtitle,
    required IconData icon,
    required VoidCallback? onTap,
    bool selected = false,
    VoidCallback? onForget,
  }) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.xs),
      child: Pressable(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
          decoration: BoxDecoration(
            color: selected ? scheme.primary.withValues(alpha: 0.10) : scheme.onSurface.withValues(alpha: 0.04),
            borderRadius: AppShape.radiusMd,
          ),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 20, color: selected ? scheme.primary : colors.textTertiary),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyLarge),
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ],
                ),
              ),
              if (onForget != null)
                IconButton(
                  tooltip: PiText.forgetConversation,
                  onPressed: onForget,
                  icon: Icon(AppIcons.delete, size: 20, color: colors.textTertiary),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
