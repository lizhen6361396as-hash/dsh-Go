// agy on the engine page: the row that belongs to agy, in the 对话引擎 card the
// other two engines live in.
//
// Until v32 this was its own settings section — a second card with its own 「agy」
// heading under the DSH/Pi card. The user's words: 「DSH/Pi/agy 要并排,不要 agy
// 单独一行」. So the section wrapper is gone: the triple's own header picks the
// engine (engine_triple_section.dart), and this file supplies agy's detail block —
// its row, its 「进入对话」 chip and its own actions.
//
// Why actions and not a switch: Pi and DSH have a persisted on/off preference, agy
// does not — its child is started for a conversation and stopped when the person is
// done. So this row carries **actions**, and they are drawn in every state: a
// control that only exists while the child is stopped could never stop it, and one
// that only exists while it runs could never start it.
//
// The row shares the shell's one controller (`agyModeProvider`), so it and the chat
// page can never disagree about the child, and it only ever calls `syncStatus` on
// appearing — reading the host's state here never starts anything.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_mode.dart';
import '../../agy/agy_text.dart';
import '../agy/agy_engine_strip.dart' show showAgyDiagnostics;
import '../common/status_dot.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// The short word under agy's name on the triple's header cell. Never longer than
/// three CJK glyphs, so 320dp with large text still draws it on one line.
String agyShortStatus(AgyController agy) {
  if (agy.sessionFailed && !agy.running) return AgyText.cellFailed;
  return switch (agy.phase) {
    AgyPhase.ready => AgyText.cellReady,
    AgyPhase.busy => AgyText.cellBusy,
    AgyPhase.connecting => AgyText.cellConnecting,
    AgyPhase.authRequired => AgyText.cellAuth,
    AgyPhase.unavailable => AgyText.cellUnavailable,
    AgyPhase.failed => AgyText.cellFailed,
    AgyPhase.stopped => AgyText.cellOffline,
  };
}

StatusTone agyStatusTone(AgyController agy) => switch (agy.phase) {
  AgyPhase.ready => StatusTone.ok,
  AgyPhase.busy => StatusTone.busy,
  AgyPhase.connecting => StatusTone.busy,
  AgyPhase.authRequired => StatusTone.warn,
  AgyPhase.unavailable => StatusTone.error,
  AgyPhase.failed => StatusTone.error,
  AgyPhase.stopped => StatusTone.idle,
};

/// The row's own sentence: the state, and the host's exit code when it ended by
/// itself.
String agyStatusLine(AgyController agy) {
  final bool childUp = agy.running;
  final String base = switch (agy.phase) {
    // The session failed but the child is still there: "offline" would be a lie,
    // and it is the child the person has to stop.
    AgyPhase.failed when childUp => AgyText.statusFailedRunning,
    AgyPhase.ready => AgyText.statusReady,
    AgyPhase.busy => AgyText.statusBusy,
    AgyPhase.connecting => AgyText.statusConnecting,
    AgyPhase.authRequired => AgyText.statusAuth,
    AgyPhase.unavailable => AgyText.statusUnavailable,
    AgyPhase.failed => AgyText.statusFailed,
    AgyPhase.stopped => AgyText.statusStopped,
  };
  final int? exit = agy.exitCode;
  return agy.phase == AgyPhase.failed && !childUp && exit != null ? '$base · exit $exit' : base;
}

/// agy's detail block: its row (state, 「进入对话」, status dot) and its own 启动 /
/// 停止 / 诊断, under the triple's header.
class AgyEngineDetail extends ConsumerStatefulWidget {
  const AgyEngineDetail({super.key});

  @override
  ConsumerState<AgyEngineDetail> createState() => _AgyEngineDetailState();
}

class _AgyEngineDetailState extends ConsumerState<AgyEngineDetail> {
  bool _busy = false;

  AgyController get _agy => ref.read(agyModeProvider.notifier).controller;

  @override
  void initState() {
    super.initState();
    // Read, never start: the row appears with whatever the host is already doing.
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_agy.syncStatus()));
  }

  Future<void> _run(Future<void> Function() action) async {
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
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final AgyController agy = _agy;
    return AnimatedBuilder(
      animation: agy,
      builder: (BuildContext context, Widget? _) {
        final bool running = agy.running;
        // A session that failed with the child still up is retried on the session,
        // not by starting a second child: the host would refuse that as `agy_busy`
        // and nothing would change.
        final bool retry = agy.sessionFailed;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: 2,
          children: <Widget>[
            SettingsTile(
              icon: AppIcons.bot,
              title: AgyText.engineRowTitle,
              subtitle: agyStatusLine(agy),
              tinted: false,
              chevron: false,
              value: const AgyEngineEnterChip(),
              trailing: Padding(
                padding: const EdgeInsetsDirectional.only(start: AppSpace.sm),
                child: StatusDot(tone: agyStatusTone(agy), size: 8),
              ),
              onTap: () => unawaited(ref.read(agyModeProvider.notifier).enter()),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.xs, AppSpace.gutter, AppSpace.sm),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  if (agy.stderrLines > 0 || agy.exitCode != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpace.xs),
                      child: Text(
                        <String>[
                          if (agy.exitCode != null) 'exit ${agy.exitCode}',
                          if (agy.stderrLines > 0) AgyText.stderrSummary(agy.stderrLines),
                        ].join(' · '),
                        style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                  // Content-sized keys in a Wrap, not three full-width capsules:
                  // agy's row is one of three now, and the same 320dp phone has to
                  // hold the header's three cells above it. A wrap (never a Row)
                  // keeps large text from overflowing — the keys move to a second
                  // line instead of clipping.
                  Wrap(
                    spacing: AppSpace.sm,
                    runSpacing: AppSpace.xs,
                    children: <Widget>[
                      _AgyAction(
                        icon: retry ? AppIcons.refresh : AppIcons.play,
                        label: retry ? AgyText.retry : AgyText.startAgy,
                        onTap: (running && !retry) || _busy ? null : () => unawaited(_run(agy.refresh)),
                      ),
                      _AgyAction(
                        icon: AppIcons.stop,
                        // 停止 follows the host's child, not the page's phase: a
                        // failed session must never take away the one control that
                        // ends the process.
                        label: AgyText.stopAgy,
                        onTap: running && !_busy ? () => unawaited(_run(agy.shutdown)) : null,
                      ),
                      _AgyAction(
                        icon: AppIcons.terminal,
                        label: AgyText.diagnostics,
                        onTap: () => unawaited(showAgyDiagnostics(context, agy)),
                      ),
                    ],
                  ),
                  // The native code and the step, on the row itself: a failure that
                  // is only visible inside the chat page is a failure the person
                  // cannot act on from here.
                  if (agy.error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpace.xs),
                      child: Text(
                        agy.error!,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 「进入对话」/「正在对话」: choosing agy as the conversation source. Pure UI —
/// selecting the mode starts nothing, so the chip stays enabled even while agy is
/// stopped; the chat page then shows the stopped state and the start control.
class AgyEngineEnterChip extends ConsumerWidget {
  const AgyEngineEnterChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool current = ref.watch(agyModeProvider);
    final String label = current ? AgyText.inChat : AgyText.enterChat;
    return Semantics(
      button: !current,
      enabled: !current,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: current ? label : AgyText.enterChatHint,
        child: Material(
          color: current ? scheme.primary.withValues(alpha: 0.14) : scheme.onSurface.withValues(alpha: 0.06),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: current ? null : () => unawaited(ref.read(agyModeProvider.notifier).enter()),
            customBorder: const StadiumBorder(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    current ? AppIcons.chat : AppIcons.expand,
                    size: 13,
                    color: current ? scheme.primary : scheme.onSurface.withValues(alpha: 0.75),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: current ? scheme.primary : scheme.onSurface.withValues(alpha: 0.75),
                      fontWeight: current ? FontWeight.w600 : FontWeight.w500,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A compact key: content-sized, min 40dp tall (the padded tap target is 48), one
/// line, no ellipsis — the label shrinks instead of losing characters.
class _AgyAction extends StatelessWidget {
  const _AgyAction({required this.icon, required this.label, this.onTap});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool enabled = onTap != null;
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: enabled ? 0.9 : 0.5),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(icon, size: 16, color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.38)),
                  const SizedBox(width: AppSpace.xs),
                  Flexible(
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        label,
                        maxLines: 1,
                        style: theme.textTheme.labelMedium?.copyWith(
                          color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.38),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
