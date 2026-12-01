// agy on the engine page: its own row, with its own start / stop and its own 「进入对话」.
//
// Why actions and not a switch: Pi has a persisted on/off preference, agy does not — its child is
// started for a conversation and stopped when the person is done. So this row carries **actions**,
// and they are drawn in every state: a control that only exists while the child is stopped could
// never stop it, and one that only exists while it runs could never start it.
//
// The row shares the shell's one controller (`agyModeProvider`), so it and the chat page can never
// disagree about the child, and it only ever calls `syncStatus` on appearing — reading the host's
// state here never starts anything.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_mode.dart';
import '../../agy/agy_text.dart';
import '../../agy/agy_wire.dart';
import '../agy/agy_engine_card.dart' show agyEngineDiagnostics;
import '../common/status_dot.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

class AgyEngineSection extends ConsumerStatefulWidget {
  const AgyEngineSection({super.key});

  @override
  ConsumerState<AgyEngineSection> createState() => _AgyEngineSectionState();
}

class _AgyEngineSectionState extends ConsumerState<AgyEngineSection> {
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

  Future<void> _openDiagnostics() async {
    final AgyJson found = await _agy.diagnostics();
    if (!mounted) return;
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
                  agyEngineDiagnostics(_agy, found).join('\n'),
                  style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', height: 1.4),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  String _line(AgyController agy) {
    final bool childUp = agy.running;
    final String base = switch (agy.phase) {
      // The session failed but the child is still there: "offline" would be a lie, and it is the
      // child the person has to stop.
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

  StatusTone _toneOf(AgyController agy) => switch (agy.phase) {
    AgyPhase.ready => StatusTone.ok,
    AgyPhase.busy => StatusTone.busy,
    AgyPhase.connecting => StatusTone.busy,
    AgyPhase.authRequired => StatusTone.warn,
    AgyPhase.unavailable => StatusTone.error,
    AgyPhase.failed => StatusTone.error,
    AgyPhase.stopped => StatusTone.idle,
  };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final AgyController agy = _agy;
    return AnimatedBuilder(
      animation: agy,
      builder: (BuildContext context, Widget? _) {
        final bool running = agy.running;
        // A session that failed with the child still up is retried on the session, not by starting
        // a second child: the host would refuse that as `agy_busy` and nothing would change.
        final bool retry = agy.sessionFailed;
        final StatusTone tone = _toneOf(agy);
        return SettingsSection(
          title: AgyText.title,
          footer: null,
          children: <Widget>[
            SettingsTile(
              icon: AppIcons.bot,
              title: AgyText.engineRowTitle,
              subtitle: _line(agy),
              tinted: false,
              chevron: false,
              value: const _AgyEnterChip(),
              trailing: Padding(
                padding: const EdgeInsetsDirectional.only(start: AppSpace.sm),
                child: StatusDot(tone: tone, size: 8),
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
                  Row(
                    children: <Widget>[
                      Expanded(
                        child: _AgyAction(
                          icon: retry ? AppIcons.refresh : AppIcons.play,
                          label: retry ? AgyText.retry : AgyText.startAgy,
                          onTap: (running && !retry) || _busy ? null : () => unawaited(_run(agy.refresh)),
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: _AgyAction(
                          icon: AppIcons.stop,
                          // 停止 follows the host's child, not the page's phase: a failed session must
                          // never take away the one control that ends the process.
                          label: AgyText.stopAgy,
                          onTap: running && !_busy ? () => unawaited(_run(agy.shutdown)) : null,
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: _AgyAction(
                          icon: AppIcons.terminal,
                          label: AgyText.diagnostics,
                          onTap: () => unawaited(_openDiagnostics()),
                        ),
                      ),
                    ],
                  ),
                  // The native code and the step, on the row itself: a failure that is only visible
                  // inside the chat page is a failure the person cannot act on from here.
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

/// 「进入对话」/「正在对话」: choosing agy as the conversation source. Pure UI — selecting the mode
/// starts nothing, so the chip stays enabled even while agy is stopped; the chat page then shows
/// the stopped state and the start control.
class _AgyEnterChip extends ConsumerWidget {
  const _AgyEnterChip();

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
          color: current
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.onSurface.withValues(alpha: 0.06),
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
      child: Material(
        color: scheme.surfaceContainerHighest.withValues(alpha: enabled ? 0.9 : 0.5),
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Icon(icon, size: 16, color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.38)),
                const SizedBox(width: AppSpace.xs),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: enabled ? scheme.onSurface : scheme.onSurface.withValues(alpha: 0.38),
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
