// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// 「启动 · 停止 · 重启」 for the local DSH engine, as three equal-width capsules.
//
// It lives in its own file because the engine page shows **two** engines now
// (v31): each row on `PiEngineSection` carries its own actions, and this widget
// is the DSH one. It is self-contained on purpose — every button's enablement
// comes from `localRuntimeProvider` (this engine's own state), never from a busy
// flag shared with Pi, so one engine starting cannot grey out the other.
//
// The dependency on `EngineControl` / `runtime_state` stops here: `lib/pi_mode/`
// still imports neither (see `pi_engine_buttons_test`).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart';
import '../../state/engine_control.dart';
import '../common/app_dialog.dart';
import '../onboarding/local_install.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// 「启动 · 停止 · 重启」: three equal-width capsules. Starting is the one
/// primary action when the engine is down; while it runs all three are quiet.
class EngineActions extends ConsumerWidget {
  const EngineActions({super.key, required this.phase});

  final RuntimePhase phase;

  /// Capsule height.
  static const height = 44.0;
  static const gap = 10.0;

  Future<void> _confirmStop(BuildContext context, WidgetRef ref) async {
    final ok = await showAppDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(context.l10n.phoneEngineStopTitle),
        content: Text(context.l10n.phoneEngineStopBody),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text(context.l10n.commonCancel)),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: DshColors.of(dialog).danger,
              foregroundColor: DshColors.of(dialog).onDanger,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(context.l10n.commonStop),
          ),
        ],
      ),
    );
    if (ok == true) await ref.read(localRuntimeProvider.notifier).stop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final container = ProviderScope.containerOf(context, listen: false);
    // iOS can retain a native/reset error after the installed runtime is gone.
    // Keep the error visible, but offer installation instead of another start.
    final iosNeedsInstall =
        phase == RuntimePhase.error &&
        ref.watch(operatingSystemProvider) == 'ios' &&
        ref.watch(localRuntimeProvider.select((s) => s.status.installedVersion)) == null;
    if (phase == RuntimePhase.notInstalled || iosNeedsInstall) {
      final available = ref.watch(localRuntimeProvider.select((s) => s.available));
      return _Capsule(
        icon: available ? AppIcons.download : AppIcons.computer,
        label: localMissingCopy(l10n, available: available).action,
        primary: true,
        onTap: () => unawaited(openLocalInstall(context)),
      );
    }
    final running = phase == RuntimePhase.running;
    final down = phase == RuntimePhase.installed || phase == RuntimePhase.error;
    return Row(
      children: [
        Expanded(
          child: _Capsule(
            icon: AppIcons.play,
            label: phase == RuntimePhase.error ? l10n.phoneEngineStartAgain : l10n.phoneEngineStart,
            busy: phase == RuntimePhase.starting || phase == RuntimePhase.installing,
            primary: down,
            onTap: down ? () => unawaited(EngineControl.restart(container)) : null,
          ),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: _Capsule(
            icon: AppIcons.stop,
            label: l10n.commonStop,
            busy: phase == RuntimePhase.stopping,
            onTap: running ? () => _confirmStop(context, ref) : null,
          ),
        ),
        const SizedBox(width: gap),
        Expanded(
          child: _Capsule(
            icon: AppIcons.restart,
            label: l10n.phoneEngineRestart,
            onTap: running ? () => unawaited(EngineControl.restart(container)) : null,
          ),
        ),
      ],
    );
  }
}

/// One engine action: a stadium with an icon and a short label. Quiet (a soft
/// neutral fill) unless [primary]; dims when disabled; [busy] swaps the icon
/// for a small ring.
class _Capsule extends StatelessWidget {
  const _Capsule({required this.icon, required this.label, this.onTap, this.primary = false, this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool primary;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final enabled = onTap != null;
    final bg = primary && enabled
        ? scheme.primary
        : (dark ? Colors.white.withValues(alpha: 0.08) : scheme.onSurface.withValues(alpha: 0.06));
    final fg = primary && enabled ? scheme.onPrimary : scheme.onSurface;
    final duration = AppMotion.of(context, AppMotion.standard);
    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: AnimatedOpacity(
        opacity: enabled || busy ? 1 : 0.42,
        duration: duration,
        child: Material(
          color: Colors.transparent,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.std,
            constraints: const BoxConstraints(minHeight: EngineActions.height),
            decoration: ShapeDecoration(color: bg, shape: const StadiumBorder()),
            child: InkWell(
              onTap: onTap,
              splashFactory: rowSplash(context),
              highlightColor: fg.withValues(alpha: 0.08),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    SizedBox.square(
                      dimension: 20,
                      child: busy
                          ? Padding(
                              padding: const EdgeInsets.all(2.5),
                              child: CircularProgressIndicator(strokeWidth: 2, color: fg),
                            )
                          : Icon(icon, size: 20, color: fg),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelLarge?.copyWith(color: fg),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
