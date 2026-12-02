// agy's engine controls on the chat page: one compact line above the composer,
// never a card.
//
// Until v32 the page drew a full-width status block under the header — a tall
// opaque panel carrying 「agy 就绪 · pid …」 and four equal capsules. It sat
// between two pieces of DSH chat chrome that the page otherwise reuses exactly
// (`ChatHeader`-style pill, `Composer`), and it was the first thing on screen:
// the transcript started below it. The user's words: 「上面那块黑色的大框去掉,
// 跟 DSH 原生的对话界面一致」.
//
// What that block said is now split by where the person is looking:
//
//  * **healthy** (`ready` / `busy`, session open): nothing at all. The header's
//    own status line already says 「agy 就绪」, and the sheet behind that line
//    carries 启动 · 停止 · 诊断, so a permanent strip would only repeat it;
//  * **connecting / stopped**: one quiet line with the one live key (停止 while a
//    start is in flight, 启动 when the child is gone);
//  * **failed / auth / unavailable / a session that would not open**: the app's
//    own [ErrorBanner] — the same inline banner a DSH turn failure draws — with
//    the key that acts and 「诊断」 beside it.
//
// What does not change, because it is not a presentation detail: this widget only
// reads the controller (nothing here starts agy), and 停止 is reachable while the
// child runs **or a start is in flight** — "a start that cannot be cancelled is
// the same bug as a run that cannot be stopped".
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_text.dart';
import '../../agy/agy_wire.dart';
import '../common/status_dot.dart';
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import '../theme/theme.dart';

/// The state sentence inside the strip: keyed so a test measures *this* paragraph
/// (and its `maxLines`) instead of whichever `RichText` happens to come first.
const Key agyEngineMessageKey = ValueKey<String>('agy-engine-message');

/// agy's engine line for the chat page.
class AgyEngineBar extends StatelessWidget {
  const AgyEngineBar({super.key, required this.controller, this.sparse = false});

  final AgyController controller;

  /// The body already says the same sentence (an empty transcript draws its own
  /// state card): the bar then carries its keys only, so the page does not say
  /// one thing twice.
  final bool sparse;

  /// The child exists: `ready`, `busy`, or a start in flight.
  static bool _live(AgyController agy) => agy.running || agy.starting;

  static bool _danger(AgyController agy) => switch (agy.phase) {
    AgyPhase.failed || AgyPhase.authRequired || AgyPhase.unavailable => true,
    AgyPhase.ready || AgyPhase.busy => agy.sessionFailed,
    AgyPhase.connecting || AgyPhase.stopped => false,
  };

  /// Whether the bar draws anything at all: the same rule [build] uses, so the page
  /// can place its own gap exactly when there is a bar to separate the composer
  /// from (and never leave 8dp of blank space on a healthy page).
  static bool neededFor(AgyController agy) => _needed(agy);

  static bool _needed(AgyController agy) =>
      _danger(agy) ||
      switch (agy.phase) {
        AgyPhase.ready || AgyPhase.busy => false,
        _ => true,
      };

  static String? _message(AgyController agy) {
    final String? error = agy.error;
    return switch (agy.phase) {
      AgyPhase.connecting => AgyText.statusConnecting,
      AgyPhase.stopped => AgyText.statusStopped,
      AgyPhase.authRequired => error ?? AgyText.authBody,
      AgyPhase.unavailable => error ?? AgyText.unavailableBody,
      AgyPhase.failed => error ?? (agy.running ? AgyText.statusFailedRunning : AgyText.failedBody),
      // A session that would not open under a live child: 「就绪」 would be a lie
      // and 「启动」 would be refused, so the bar carries the retry instead.
      AgyPhase.ready || AgyPhase.busy => agy.sessionFailed ? (error ?? AgyText.sessionMissingBody) : null,
    };
  }

  /// The status dot's tone for this state (the header pill and the sheet use the
  /// same map, so the two can never disagree about the colour of "ready").
  static StatusTone _toneOf(AgyController agy) => switch (agy.phase) {
    AgyPhase.connecting => StatusTone.busy,
    AgyPhase.ready => StatusTone.ok,
    AgyPhase.busy => StatusTone.busy,
    AgyPhase.authRequired => StatusTone.warn,
    AgyPhase.unavailable => StatusTone.error,
    AgyPhase.failed => StatusTone.error,
    AgyPhase.stopped => StatusTone.idle,
  };

  /// The sentence the sheet shows: never empty, even while agy is healthy.
  static String _summaryOf(AgyController agy) =>
      _message(agy) ?? (agy.phase == AgyPhase.busy ? AgyText.statusBusy : AgyText.statusReady);

  /// The one key that acts in this state. Both directions are always drawn (see
  /// the library comment): the disabled one is a state, not a missing control.
  static String _primaryLabel(AgyController agy) {
    if (_live(agy)) return AgyText.stopAgy;
    if (agy.phase == AgyPhase.stopped) return AgyText.startAgy;
    return AgyText.retry;
  }

  static VoidCallback _primaryAction(AgyController agy) {
    if (_live(agy)) return () => unawaited(agy.shutdown());
    // `refresh` is the host's own start-or-retry: it starts a child that is gone
    // and opens a session on one that is already up.
    return () => unawaited(agy.refresh());
  }

  /// Space between the strip and the composer: the page inserts it, so the two
  /// boxes are genuinely apart (a gap inside the bar would measure as zero).
  static const double gap = 8;

  @override
  Widget build(BuildContext context) {
    final AgyController agy = controller;
    if (!_needed(agy)) return const SizedBox.shrink();
    final String? message = sparse ? null : _message(agy);
    final bool danger = _danger(agy);
    final String label = _primaryLabel(agy);
    final VoidCallback act = _primaryAction(agy);

    return _Bar(
      message: message,
      label: label,
      onAct: act,
      onDiagnostics: () => unawaited(showAgyDiagnostics(context, agy)),
      tone: _toneOf(agy),
      danger: danger,
    );
  }
}

/// The quiet line: a dot, the state, and the two keys. Same tokens as
/// [ErrorBanner], without the danger tint — a stopped agy is a state, not a fault.
class _Bar extends StatelessWidget {
  const _Bar({
    required this.message,
    required this.label,
    required this.onAct,
    required this.onDiagnostics,
    required this.tone,
    required this.danger,
  });

  final String? message;
  final String label;
  final VoidCallback onAct;
  final VoidCallback onDiagnostics;
  final StatusTone tone;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors dsh = DshColors.of(context);
    final String? message = this.message;
    return Semantics(
      liveRegion: true,
      container: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          color: danger
              ? Color.alphaBlend(dsh.dangerContainer.withValues(alpha: 0.9), theme.colorScheme.surface)
              : theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
          shape: Squircle.border(
            AppShape.md,
            side: BorderSide(color: (danger ? dsh.danger : dsh.textTertiary).withValues(alpha: 0.22), width: 0.5),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 2, 4, 2),
          child: Row(
            children: <Widget>[
              if (message != null) ...<Widget>[
                if (tone == StatusTone.busy)
                  const SizedBox.square(dimension: 14, child: CircularProgressIndicator(strokeWidth: 2))
                else
                  StatusDot(tone: tone, size: 7),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    message,
                    key: agyEngineMessageKey,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: danger ? dsh.onDangerContainer : dsh.textTertiary,
                    ),
                  ),
                ),
              ] else
                const Spacer(),
              _StripKey(label: label, onPressed: onAct, strong: !danger),
              _StripKey(label: AgyText.diagnostics, onPressed: onDiagnostics, strong: false),
            ],
          ),
        ),
      ),
    );
  }
}

/// A compact key: 40dp tall (a padded 48dp tap target), one line, never wraps.
class _StripKey extends StatelessWidget {
  const _StripKey({required this.label, required this.onPressed, required this.strong, this.tooltip});

  final String label;
  final VoidCallback? onPressed;
  final bool strong;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Widget key = TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        minimumSize: const Size(44, 40),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.padded,
        visualDensity: VisualDensity.compact,
        shape: const StadiumBorder(),
        textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: strong ? FontWeight.w600 : FontWeight.w500),
      ),
      child: Text(label, maxLines: 1),
    );
    final String? tooltip = this.tooltip;
    return tooltip == null ? key : Tooltip(message: tooltip, child: key);
  }
}

/// Execution modes are advertised per session, and are picked inside the engine sheet.
class AgyExecutionModeRow extends StatelessWidget {
  const AgyExecutionModeRow({super.key, required this.controller});

  final AgyController controller;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (BuildContext context, Widget? child) {
      final AgyConfigOption? offered = controller.executionModeOption;
      if (offered == null) return const SizedBox.shrink();
      final String current = offered.currentValue!;
      final String? error = controller.executionModeError;
      final ThemeData theme = Theme.of(context);
      return ExpansionTile(
        key: const ValueKey<String>('agy-execution-mode'),
        tilePadding: EdgeInsets.zero,
        title: Text(AgyText.executionModeTitle),
        subtitle: Text(AgyText.executionModeLabel(current)),
        children: <Widget>[
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(AgyText.executionModeHint, style: theme.textTheme.bodySmall),
          ),
          if (controller.executionModeSwitching) const LinearProgressIndicator(),
          if (error != null) Text(error, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          for (final AgyConfigValue choice in controller.executionModeChoices)
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(AgyText.executionModeLabel(choice.value)),
              subtitle: Text(AgyText.executionModeDescription(choice.value)),
              trailing: choice.value == current ? const Icon(AppIcons.selected) : null,
              selected: choice.value == current,
              enabled: controller.canSelectExecutionMode,
              onTap: controller.canSelectExecutionMode
                  ? () => unawaited(controller.selectExecutionMode(choice.value, offered: offered))
                  : null,
            ),
        ],
      );
    },
  );
}

/// 「诊断」: the host's own answer, as counts, booleans and a fixed vocabulary —
/// never a raw line (a stderr line can quote a prompt or a credential).
Future<void> showAgyDiagnostics(BuildContext context, AgyController controller) async {
  final AgyJson found = await controller.diagnostics();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (BuildContext sheet) {
      final ThemeData theme = Theme.of(sheet);
      return SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(AgyText.engineRowTitle, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpace.sm),
              SelectableText(
                agyEngineDiagnostics(controller, found).join('\n'),
                style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', height: 1.4),
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// The host's own answer, as counts, booleans and a fixed vocabulary — never a raw line.
///
/// Shared by the chat page's diagnostics sheet and the engine page's row so the two surfaces
/// cannot disagree about what "diagnostics" means, and so neither can drift into printing stderr.
List<String> agyEngineDiagnostics(AgyController controller, AgyJson diagnostics) {
  final List<String> lines = <String>[];
  final Object? installed = diagnostics['agentInstalled'];
  if (installed != null) lines.add('agentInstalled: $installed');
  final Object? running = diagnostics['running'];
  if (running != null) lines.add('running: $running');
  final Object? exit = diagnostics['exitCode'] ?? controller.exitCode;
  if (exit != null) lines.add('exitCode: $exit');
  final Object? stopReason = diagnostics['stopReason'] ?? controller.stopReason;
  if (stopReason != null) lines.add('stopReason: $stopReason');
  lines.add(AgyText.stderrSummary(controller.stderrLines));
  final Map<String, int> kinds = controller.stderrKinds;
  if (kinds.isNotEmpty) {
    lines.add(kinds.entries.map((MapEntry<String, int> e) => '${e.key} ${e.value}').join(' · '));
  }
  final String? last = controller.lastStderrKind;
  if (last != null) lines.add('lastKind: $last');
  final AgyJson argv = asJsonOrEmpty(diagnostics['argv']);
  final Object? args = argv['args'];
  if (args is num) {
    lines.add('argv: ${argv['program'] ?? AgyText.engineAgentPath} + $args');
    lines.add('proot: ${argv['proot']} · acp: ${argv['agent']}');
  }
  if (installed == false) lines.add('找不到 ${AgyText.engineAgentPath}');
  return lines;
}

/// The same controls, always drawn: the surface behind the header's status pill.
///
/// While agy is healthy the composer's bar above draws nothing (see
/// [AgyEngineBar]) — a page that says 「agy 就绪」 needs no second state line. This
/// is where 启动 · 停止 · 诊断 stay one tap away instead, on the sheet that already
/// owns the session (the pill opens it), so no control ever disappears with a
/// state.
class AgyEngineSheetRow extends StatefulWidget {
  const AgyEngineSheetRow({super.key, required this.controller, this.onDone});

  final AgyController controller;

  /// Called after an action reached the host (the sheet closes on it).
  final VoidCallback? onDone;

  @override
  State<AgyEngineSheetRow> createState() => _AgyEngineSheetRowState();
}

class _AgyEngineSheetRowState extends State<AgyEngineSheetRow> {
  bool _busy = false;

  AgyController get _agy => widget.controller;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    final VoidCallback? done = widget.onDone;
    try {
      await action();
      if (mounted && done != null) done();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final AgyController agy = _agy;
    final bool live = agy.running || agy.starting;
    final bool sessionFailed = agy.sessionFailed;
    return AnimatedBuilder(
      animation: agy,
      builder: (BuildContext context, Widget? _) => Padding(
        padding: const EdgeInsets.only(bottom: AppSpace.sm),
        child: Row(
          children: <Widget>[
            StatusDot(tone: AgyEngineBar._toneOf(agy), size: 8),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    AgyText.engineRowTitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    AgyEngineBar._summaryOf(agy),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                  ),
                ],
              ),
            ),
            _StripKey(
              label: sessionFailed ? AgyText.retry : (live ? AgyText.stopAgy : AgyText.startAgy),
              strong: true,
              onPressed: _busy ? null : () => unawaited(_run(live && !sessionFailed ? agy.shutdown : agy.refresh)),
            ),
            _StripKey(
              label: AgyText.diagnostics,
              strong: false,
              onPressed: () => unawaited(showAgyDiagnostics(context, agy)),
            ),
          ],
        ),
      ),
    );
  }
}
