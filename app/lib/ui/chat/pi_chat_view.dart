// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): Pi's conversation, drawn with the chat's own rows.
//
// The rows are the app's real ones — [UserBubble], [AssistantMessage] (markdown,
// thinking, streaming reveal, the copy/quote menu), [ToolRow] for tool calls and
// [NoticeRow] for turn notices. Only the list around them is Pi's own, because
// [ChatList] is built for a DSH session: it subscribes to `chatProvider`, pages
// older history in and answers approvals, none of which Pi has.
//
// So: the same widgets, no DSH subscription.
//
// Presentation is the chat page's, not Pi's: the welcome screen is the shared
// [ChatEmptyState] the page draws for a DSH conversation, and the composer,
// header and sidebar are the same ones. This file only adds what Pi alone can
// have — the one card that says a turn or a history could not be used, and the
// model pill fed by Pi's own list.
library;

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pi_core/chat/pi_models.dart';
import '../../pi_mode/pi_chat_state.dart';
import '../../pi_mode/pi_engine.dart';
import '../../pi_mode/pi_mode_controller.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'widgets/assistant_message.dart';
import 'widgets/notice_row.dart';
import 'widgets/tool_row.dart';
import 'widgets/user_bubble.dart';

class PiChatView extends ConsumerStatefulWidget {
  const PiChatView({
    super.key,
    required this.topInset,
    required this.bottomInset,
    this.onSetup,
    this.onReloadModels,
  });

  /// Opens the picker's setup card (what to configure inside Pi).
  final VoidCallback? onSetup;

  /// Reads Pi's model list again.
  final Future<void> Function()? onReloadModels;

  /// Height of the header the list scrolls under.
  final double topInset;

  /// Height the composer covers at the bottom.
  final double bottomInset;

  @override
  ConsumerState<PiChatView> createState() => _PiChatViewState();
}

class _PiChatViewState extends ConsumerState<PiChatView> {
  final ScrollController _scroll = ScrollController();
  int _count = 0;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Stays on the newest line while the person is reading the newest line.
  bool get _atBottom {
    if (!_scroll.hasClients) return true;
    final ScrollPosition position = _scroll.position;
    return position.maxScrollExtent - position.pixels <= 48;
  }

  void _follow() {
    if (!_scroll.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  /// Pi mode has no approval cards: a tool call either runs or does not.
  Future<void> _noApproval(ApprovalRequest request, ApprovalDecision decision) async {}

  @override
  Widget build(BuildContext context) {
    final PiChatSnapshot pi = ref.watch(piChatProvider);
    final List<ChatItem> items = pi.items;
    // New content: follow it when the person had not scrolled away.
    final bool pinned = _atBottom;
    if (items.length != _count) {
      _count = items.length;
      if (pinned) _follow();
    }
    final int lastAssistant = items.lastIndexWhere((ChatItem item) => item is AssistantChatItem);
    // A kept conversation can be on screen with Pi not running (a restart, or
    // the engine chosen at launch): that state gets its own card with the one
    // fix, instead of a history nobody can continue.
    final bool offline = pi.error == null && pi.phase == PiModePhase.closed && items.isNotEmpty;
    // Pi is up but does not hold these rows: they are this device's copy, and
    // the card says so plus the one retry.
    final bool notLoaded = pi.error == null && pi.historyOnly && items.isNotEmpty && !offline;
    // Nothing said yet, nothing wrong: the page draws its shared welcome (the
    // same one a DSH conversation gets). Pi adds no intro of its own. A session
    // whose native conversation cannot be vouched for keeps its card instead:
    // there is something to fix, and it must not look like a fresh chat.
    if (items.isEmpty && pi.error == null && !pi.connectedWithoutModels && !pi.diverged) {
      return const SizedBox.shrink();
    }
    final int trailing = pi.error != null || items.isEmpty || offline || notLoaded || pi.diverged ? 1 : 0;

    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.only(top: widget.topInset + AppSpace.sm, bottom: widget.bottomInset + AppSpace.md),
      itemCount: items.length + trailing,
      itemBuilder: (BuildContext context, int index) {
        if (index < items.length) {
          return _row(items[index], index, showActions: index == lastAssistant);
        }
        // These cards are **state**, not notices, and that is why none of them
        // carries a dismiss X: "Pi could not connect", "Pi has no model", "this
        // history is not loaded" stay true until the state changes, and hiding
        // them would hide why a send is refused. The one dismissible line is the
        // transient banner above the transcript (`piMode.banner`), and its X
        // belongs to Pi — see the notice slot in `chat_screen.dart`.
        if (pi.error case final String error) {
          return _PiFailure(error: error, detail: piMode.failureDetail, canRestart: piMode.canRestart);
        }
        // Connected but nothing to send with: its own card, not the intro and
        // not a failure — Pi answered, its config has no model.
        if (pi.connectedWithoutModels) {
          return _PiNoModels(
            modelsError: pi.modelsError,
            onSetup: widget.onSetup,
            onReload: widget.onReloadModels,
          );
        }
        // Fail-closed: Pi may be holding another conversation, so the one thing
        // on offer is the restart that makes its state known again.
        if (pi.diverged) return const _PiUnverified();
        if (offline) return const _PiOffline();
        if (notLoaded) return _PiHistoryNotLoaded(failure: pi.contextFailure);
        return const SizedBox.shrink();
      },
    );
  }

  Widget _row(ChatItem item, int index, {required bool showActions}) {
    final Widget child = switch (item) {
      UserChatItem() => UserBubble(text: item.text),
      AssistantChatItem() => AssistantMessage(
        item: item,
        // The copy/quote row belongs to the turn's last body, as in a DSH
        // conversation. Branching and regenerating are DSH session surgery:
        // Pi mode does not offer them.
        showActions: showActions && !item.streaming,
      ),
      ToolChatItem() => ToolRow(item: item, onRespond: _noApproval),
      NoticeChatItem() => NoticeRow(item: item),
      _ => const SizedBox.shrink(),
    };
    final bool tight = item is ToolChatItem;
    return Padding(
      key: ValueKey<String>(_keyOf(item, index)),
      padding: EdgeInsets.only(top: index == 0 ? 0 : (tight ? AppSpace.xs : AppSpace.sm)),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpace.readingWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }

  static String _keyOf(ChatItem item, int index) => switch (item) {
    AssistantChatItem(:final key) || ToolChatItem(:final key) => key,
    UserChatItem(:final seq) => 'u$seq',
    NoticeChatItem(:final seq) => 'n$seq',
    _ => 'row$index',
  };
}

/// Pi answered a switch it cannot vouch for (a timeout, or a success with
/// nothing loaded): say it in one line and offer the one fix — restart.
///
/// Nothing is sent from here until then (`PiSendBlock.unverified`): a prompt
/// would go into a conversation this app cannot name.
class _PiUnverified extends StatelessWidget {
  const _PiUnverified();

  Future<void> _restart(BuildContext context) =>
      ProviderScope.containerOf(context, listen: false).read(piEngineProvider.notifier).restartPi();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: colors.warning.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppShape.md),
          border: Border.all(color: colors.warning.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(AppIcons.error, size: 16, color: colors.warning),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(PiText.unverifiedTitle, style: theme.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: AppSpace.xs),
            Text(PiText.unverifiedBody, style: theme.textTheme.bodySmall),
            const SizedBox(height: AppSpace.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                onPressed: () => unawaited(_restart(context)),
                child: Text(PiText.restartPi),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Kept history on screen, Pi not running: say what these rows are and offer
/// the one thing that makes them live again.
class _PiOffline extends StatelessWidget {
  const _PiOffline();

  /// Starts Pi's own process; the DSH engine is not involved.
  Future<void> _start(BuildContext context) =>
      ProviderScope.containerOf(context, listen: false).read(piEngineProvider.notifier).startPi();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: theme.colorScheme.onSurface.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(AppShape.md),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(AppIcons.history, size: 16, color: colors.textTertiary),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(PiText.offlineHistoryTitle, style: theme.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                onPressed: () => unawaited(_start(context)),
                child: Text(PiText.startAndLoad),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pi is running but does not hold the rows above: they are this device's copy.
///
/// The retry is the same verified path as a resume (`bash` + `switch_session`);
/// sending without them stays possible, but only after the composer asks.
class _PiHistoryNotLoaded extends StatelessWidget {
  const _PiHistoryNotLoaded({this.failure});

  final String? failure;

  Future<void> _retry(BuildContext context) => piMode.retryHistoryInstall();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: colors.warning.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppShape.md),
          border: Border.all(color: colors.warning.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(AppIcons.error, size: 16, color: colors.warning),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(PiText.historyNotLoadedTitle, style: theme.textTheme.titleSmall)),
              ],
            ),
            if (failure case final String failure?) ...<Widget>[
              const SizedBox(height: AppSpace.xs),
              Text(failure, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
            ],
            const SizedBox(height: AppSpace.sm),
            Align(
              alignment: Alignment.centerLeft,
              child: FilledButton.tonal(
                onPressed: () => unawaited(_retry(context)),
                child: Text(PiText.retryLoad),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pi could not connect, or its process died: the reason, and the one fix.
class _PiFailure extends StatelessWidget {
  const _PiFailure({required this.error, this.detail, required this.canRestart});

  final String error;
  final String? detail;
  final bool canRestart;

  /// Restarts Pi only; the DSH engine is not involved.
  Future<void> _restart(BuildContext context) =>
      ProviderScope.containerOf(context, listen: false).read(piEngineProvider.notifier).restartPi();

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: colors.danger.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppShape.md),
          border: Border.all(color: colors.danger.withValues(alpha: 0.3)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(AppIcons.error, size: 16, color: colors.danger),
                const SizedBox(width: AppSpace.sm),
                Expanded(child: Text(PiText.failedTitle, style: theme.textTheme.titleSmall)),
              ],
            ),
            const SizedBox(height: AppSpace.xs),
            Text(error, style: theme.textTheme.bodySmall),
            if (detail case final String detail?) ...<Widget>[
              const SizedBox(height: AppSpace.xxs),
              Text(
                detail,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
            if (canRestart) ...<Widget>[
              const SizedBox(height: AppSpace.sm),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  onPressed: () => unawaited(_restart(context)),
                  child: Text(PiText.restartPi),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The header's model pill while Pi is the engine: which model the next prompt
/// goes out with, one tap from changing it.
///
/// It is the DSH header's own chip — the same glass stadium, the same chevron,
/// the same room rules — with Pi's label in it. Nothing is picked when Pi has
/// nothing to offer: the tap then opens the setup card instead.
class PiModelChip extends StatelessWidget {
  const PiModelChip({
    super.key,
    required this.model,
    required this.availability,
    required this.onTap,
    this.busy = false,
    this.grouped = false,
  });

  /// The model Pi reports, or null when none is selected.
  final PiModel? model;
  final PiModelAvailability availability;
  final VoidCallback? onTap;

  /// A `set_model` is in flight.
  final bool busy;

  /// Shares the header's one glass sample.
  final bool grouped;

  static const double _padStart = 12;
  static const double _padEnd = 8;
  static const double _chevron = 16;

  String get _label {
    final PiModel? current = model;
    if (current != null) return current.label;
    return switch (availability) {
      // Pi is not up (starting, closed, failed): nothing is being read, so the
      // pill says the kernel is offline instead of claiming a read that is not
      // happening.
      PiModelAvailability.offline => PiText.kernelOffline,
      PiModelAvailability.loading => PiText.modelsLoading,
      PiModelAvailability.ready => PiText.pickModel,
      PiModelAvailability.empty || PiModelAvailability.failed => PiText.noModel,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String label = _label;
    return GlassSurface(
      tier: GlassTier.chrome,
      style: DshThemeStyle.of(context).headerGlass(colors),
      stadium: true,
      grouped: grouped,
      onTap: onTap,
      child: Semantics(
        button: true,
        label: label,
        onTap: onTap,
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(_padStart, 0, _padEnd, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (busy) ...<Widget>[
                  const SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
                  const SizedBox(width: 6),
                ],
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 168),
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(fontSize: 13),
                  ),
                ),
                Icon(AppIcons.expand, size: _chevron, color: colors.onSurfaceVariant),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The model pill at the composer's foot while typing: the DSH composer pill's
/// shape (same height, same stadium, same words), fed by Pi's model.
class PiComposerModelPill extends StatelessWidget {
  const PiComposerModelPill({
    super.key,
    required this.model,
    required this.availability,
    required this.onTap,
    this.busy = false,
  });

  final PiModel? model;
  final PiModelAvailability availability;
  final VoidCallback? onTap;
  final bool busy;

  String get _label {
    final PiModel? current = model;
    if (current != null) return current.label;
    return switch (availability) {
      // Pi is not up (starting, closed, failed): nothing is being read, so the
      // pill says the kernel is offline instead of claiming a read that is not
      // happening.
      PiModelAvailability.offline => PiText.kernelOffline,
      PiModelAvailability.loading => PiText.modelsLoading,
      PiModelAvailability.ready => PiText.pickModel,
      PiModelAvailability.empty || PiModelAvailability.failed => PiText.noModel,
    };
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final String label = _label;
    return Semantics(
      button: true,
      label: label,
      onTap: onTap,
      excludeSemantics: true,
      child: InkResponse(
        onTap: onTap,
        highlightShape: BoxShape.rectangle,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36, maxWidth: 190),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: ShapeDecoration(color: colors.onSurface.withValues(alpha: 0.06), shape: const StadiumBorder()),
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (busy) ...<Widget>[
                  const SizedBox.square(dimension: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
                  const SizedBox(width: 6),
                ] else ...<Widget>[
                  Icon(AppIcons.model, size: 13, color: colors.onSurfaceVariant),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 12.5,
                      color: colors.onSurface,
                      fontWeight: FontWeight.w400,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Pi is online and its own config offers no model: say so, and say what to do
/// inside Pi. Not a failure — Pi answered — and never a silent composer.
class _PiNoModels extends StatelessWidget {
  const _PiNoModels({this.modelsError, this.onSetup, this.onReload});

  final String? modelsError;
  final VoidCallback? onSetup;
  final Future<void> Function()? onReload;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: colors.textTertiary.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(AppShape.md),
          border: Border.all(color: colors.textTertiary.withValues(alpha: 0.22)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(AppIcons.model, size: 16, color: colors.textTertiary),
                const SizedBox(width: AppSpace.sm),
                Expanded(
                  child: Text(
                    modelsError == null ? PiText.emptyTitle : PiText.modelsFailed,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (modelsError case final String error) ...<Widget>[
              const SizedBox(height: AppSpace.xs),
              Text(error, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
            ],
            const SizedBox(height: AppSpace.sm),
            Row(
              children: <Widget>[
                if (onSetup != null)
                  FilledButton.tonal(onPressed: onSetup, child: Text(PiText.setupTitle)),
                if (onReload != null) ...<Widget>[
                  const SizedBox(width: AppSpace.sm),
                  TextButton(onPressed: () => unawaited(onReload!()), child: Text(PiText.reloadModels)),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}
