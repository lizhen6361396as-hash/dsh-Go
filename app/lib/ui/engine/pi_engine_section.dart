// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): the DSH / Pi selector on the engine page.
//
// This is the only way into Pi mode. It sits in the existing engine page —
// the one with 启动 · 停止 · 重启 — directly above those capsules, and it is a
// *conversation source* switch, not an engine control:
//
//   * it never calls EngineControl, the runtime bridge or the DSH service;
//   * 启动 / 停止 / 重启 keep meaning exactly what they meant, and they are the
//     only thing that starts or stops the DSH engine;
//   * choosing Pi starts Pi's own process and shows Pi in the chat page;
//     choosing DSH stops Pi and shows the DSH conversation again (the DSH
//     session selection was never touched, so it is still the one that was
//     open).
//
// It is deliberately outside the failure-card guard: a DSH engine that failed
// to start must still let the person switch back or over.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pi_core/chat/pi_models.dart';
import '../../pi_mode/pi_engine.dart';
import '../../pi_mode/pi_failure_text.dart';
import '../../pi_mode/pi_mode_controller.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../../state/android_features.dart' show operatingSystemProvider;
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../common/segmented_pill.dart';
import '../settings/settings_widgets.dart';

class PiEngineSection extends ConsumerWidget {
  const PiEngineSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Pi's process is the Android side's (a proot child next to the engine):
    // no selector where there is no channel to open.
    if (ref.watch(operatingSystemProvider) != 'android') return const SizedBox.shrink();
    final ChatEngine engine = ref.watch(piEngineProvider).engine;
    final bool isPi = engine == ChatEngine.pi;
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    // One watch: the controller is a ChangeNotifier, the provider a stream of
    // its changes.
    ref.watch(piModeUpdatesProvider);
    final PiModePhase phase = piMode.phase;

    return SettingsSection(
      title: PiText.engineTitle,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.sm, AppSpace.gutter, AppSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SegmentedPill<ChatEngine>(
                segments: [
                  PillSegment<ChatEngine>(ChatEngine.dsh, PiText.engineDsh),
                  PillSegment<ChatEngine>(ChatEngine.pi, PiText.enginePi),
                ],
                selected: engine,
                onChanged: (ChatEngine next) => unawaited(
                  next == ChatEngine.pi
                      ? ref.read(piEngineProvider.notifier).selectPi()
                      : ref.read(piEngineProvider.notifier).selectDsh(),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Text(
                isPi ? PiText.enginePiNote : PiText.engineDshNote,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
              if (isPi) ...[
                const SizedBox(height: AppSpace.md),
                const _PiRow(),
              ],
            ],
          ),
        ),
      ],
      footer: isPi
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppSpace.gutter),
              child: Text(
                PiText.piIndependent,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            )
          : null,
    );
  }
}

/// Pi's own state and its own three actions (nothing here reaches DSH).
class _PiRow extends ConsumerWidget {
  const _PiRow();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final Color primary = Theme.of(context).colorScheme.primary;
    // Reads the controller instead of taking its state as constructor
    // parameters: a row built during `connecting` cannot keep three disabled
    // buttons after the controller has moved on.
    ref.watch(piModeUpdatesProvider);
    final PiModePhase phase = piMode.phase;
    final bool running = phase == PiModePhase.ready;
    final bool failed = phase == PiModePhase.failed;
    final bool busy = piMode.busy;
    final bool cancelling = piMode.cancelling;
    final bool stopping = piMode.stopping;
    final String? failure = piMode.failure;
    // 「Pi 在线」 is Pi's own `get_state` answer, never the DSH engine's state.
    final String status = switch (phase) {
      PiModePhase.connecting => cancelling
          ? PiText.cancellingPi
          : stopping
          ? PiText.stoppingPi
          : PiText.kernelStarting,
      PiModePhase.ready => piMode.streaming
          ? '${PiText.kernelOnline} · ${PiText.streaming}'
          : PiText.kernelOnline,
      PiModePhase.failed => PiText.kernelFailed,
      PiModePhase.closed => PiText.kernelOffline,
    };
    // What Pi's own config offers, so the engine page says why a send would be
    // refused before the chat page has to.
    final String modelsLine = switch (piMode.modelAvailability) {
      // Only rendered while Pi is online, so this case is the honest fallback:
      // a kernel that is not up is reading nothing.
      PiModelAvailability.offline => PiText.kernelOffline,
      PiModelAvailability.loading => PiText.modelsLoading,
      PiModelAvailability.empty => PiText.emptyTitle,
      PiModelAvailability.failed => PiText.modelsFailed,
      PiModelAvailability.ready => switch (piMode.currentModel) {
        final PiModel current? => '${current.label} · ${piMode.models.length} ${PiText.modelsCount}',
        null => '${piMode.models.length} ${PiText.modelsCount} · ${PiText.pickModel}',
      },
    };
    final PiEngineController controller = ref.read(piEngineProvider.notifier);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            SizedBox.square(
              dimension: 14,
              child: busy || phase == PiModePhase.connecting
                  ? CircularProgressIndicator(strokeWidth: 2, color: primary)
                  : Icon(
                      failed ? AppIcons.error : AppIcons.terminal,
                      size: 14,
                      color: failed ? colors.danger : (running ? primary : colors.textTertiary),
                    ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Text(
                status,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: failed ? colors.danger : colors.textTertiary,
                ),
              ),
            ),
          ],
        ),
        if (running) ...[
          const SizedBox(height: AppSpace.xxs),
          Padding(
            padding: const EdgeInsets.only(left: 22),
            child: Text(
              modelsLine,
              style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
            ),
          ),
        ],
        if (failed && failure != null) ...[
          const SizedBox(height: AppSpace.xs),
          // Why, in metadata only: the stage that failed and the exception type,
          // with paths, ids, sockets and tokens replaced. Bounded on purpose —
          // the full text stays in the 「详情」 sheet, not on the engine page.
          Text(
            PiFailureText.brief(failure, detail: piMode.failureDetail),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
          ),
        ],
        const SizedBox(height: AppSpace.sm),
        // The rules come from the controller (startAllowed / stopAllowed /
        // restartAllowed / cancelAllowed), never from a single `busy` flag:
        // while a start is in flight the first capsule becomes 「取消」, which
        // ends the native child through the bridge's own stop path. One of
        // these three is always live.
        Row(
          children: [
            Expanded(
              child: _PiAction(
                icon: busy || stopping ? AppIcons.close : AppIcons.play,
                label: busy || stopping ? PiText.cancelPi : PiText.startPi,
                onTap: piMode.cancelAllowed
                    ? () => unawaited(piMode.cancelStart())
                    : piMode.startAllowed
                    ? () => unawaited(controller.startPi())
                    : null,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: _PiAction(
                icon: AppIcons.stop,
                label: PiText.stopPi,
                onTap: piMode.stopAllowed ? () => unawaited(controller.stopPi()) : null,
              ),
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: _PiAction(
                icon: AppIcons.restart,
                label: PiText.restartPi,
                onTap: piMode.restartAllowed ? () => unawaited(controller.restartPi()) : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpace.xs),
        Text(
          PiText.piEphemeral,
          style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
        ),
      ],
    );
  }
}

class _PiAction extends StatelessWidget {
  const _PiAction({required this.icon, required this.label, this.onTap});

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
              children: [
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
