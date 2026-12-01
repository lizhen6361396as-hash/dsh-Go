// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// The DSH and Pi halves of the engine page: one switch, one set of actions and
// one 「进入对话」 per engine, and an error line that is honest and clears itself.
//
// v30 put the DSH capsules at the bottom of the page and offered no visible way
// to choose which engine the chat page shows; a switch that failed without a
// reason hung a bare 「没能切换这个引擎」 over the card. v31 gave each engine its
// own row. v32 puts the three engines in one card **side by side**
// (`engine_triple_section.dart`): a horizontal header of three cells picks which
// engine's detail is shown below, and this file supplies the DSH and Pi halves.
//
// The details, not the header: each block is only drawn for the engine that is
// shown, and each keeps its own rule —
//
//   * its own on/off switch (the phone's state, never a policy);
//   * its own 启动 · 停止 · 重启, enabled from **that** engine's state;
//   * its own 「进入对话」: the visible way to make it the conversation source.
//
// With both engines on they may hand each other one bounded task; the native side
// derives that (`delegateAvailable`) and this page only says it — there is
// nothing to choose. Choosing a cell is a view change: it starts, stops and
// switches nothing.
//
// The DSH controls live here but come from the ui layer (`EngineActions`,
// `localRuntimeProvider`): `lib/pi_mode/` still imports neither, which
// `pi_engine_buttons_test` keeps asserting.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pi_core/chat/pi_models.dart';
import '../../pi_mode/engine_mode.dart';
import '../../pi_mode/pi_engine.dart';
import '../../pi_mode/pi_failure_text.dart';
import '../../pi_mode/pi_mode_controller.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart' show operatingSystemProvider;
import '../safe_mode/engine_failure_card.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import '../settings/settings_widgets.dart';
import 'engine_actions.dart';

/// DSH's detail block: its row (state, switch, 「进入对话」) and 启动 · 停止 · 重启.
class DshEngineDetail extends ConsumerWidget {
  const DshEngineDetail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PiEngineState engine = ref.watch(piEngineProvider);
    // The DSH engine's own state, for its own row. A failed start keeps the
    // failure card as the way back, so the capsules step aside exactly as they
    // did when they were one page-level row.
    final RuntimeStatus dsh = ref.watch(localRuntimeProvider.select((s) => s.status));
    final bool dshCard = EngineFailureCard.visibleFor(dsh);
    final String dshLine = engine.dshPhase ?? (engine.dshOn ? PiText.engineOn : PiText.engineOff);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: <Widget>[
        SettingsTile(
          icon: AppIcons.terminal,
          title: PiText.engineDsh,
          subtitle: dshLine,
          tinted: false,
          chevron: false,
          value: const _EnterConversation(engine: ChatEngine.dsh),
          trailing: _EngineSwitch(
            value: engine.dshOn,
            busy: engine.inFlight == EngineChoice.dsh,
            semanticLabel: PiText.engineDsh,
            onChanged: (bool on) =>
                unawaited(_flip(context, ref.read(piEngineProvider.notifier), EngineChoice.dsh, on)),
          ),
          // The row is a shortcut for the chip — under the **same** condition, so
          // a disabled chip cannot be bypassed by tapping the row it sits in.
          onTap: engine.dshOn ? () => unawaited(ref.read(piEngineProvider.notifier).show(ChatEngine.dsh)) : null,
        ),
        if (!dshCard)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.xs, AppSpace.gutter, AppSpace.sm),
            child: EngineActions(phase: dsh.phase),
          ),
      ],
    );
  }
}

/// Pi's detail block: its row, and Pi's own three actions (nothing reaches DSH).
class PiEngineDetail extends ConsumerWidget {
  const PiEngineDetail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Pi is the Android side's (a proot child next to the DSH engine): its row
    // only exists where there is a channel to flip.
    if (ref.watch(operatingSystemProvider) != 'android') return const SizedBox.shrink();
    ref.watch(piModeUpdatesProvider);
    final PiEngineState engine = ref.watch(piEngineProvider);
    final PiModePhase phase = piMode.phase;
    final String piLine = !engine.piOn
        ? PiText.engineOff
        : switch (phase) {
            PiModePhase.connecting =>
              piMode.cancelling
                  ? PiText.cancellingPi
                  : piMode.stopping
                  ? PiText.stoppingPi
                  : PiText.kernelStarting,
            PiModePhase.ready =>
              piMode.streaming ? '${PiText.kernelOnline} · ${PiText.streaming}' : PiText.kernelOnline,
            PiModePhase.failed => PiText.kernelFailed,
            PiModePhase.closed => PiText.engineOff,
          };

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: <Widget>[
        SettingsTile(
          icon: AppIcons.chat,
          title: PiText.enginePi,
          subtitle: piLine,
          tinted: false,
          chevron: false,
          value: const _EnterConversation(engine: ChatEngine.pi),
          trailing: _EngineSwitch(
            value: engine.piOn,
            busy: engine.inFlight == EngineChoice.pi,
            semanticLabel: PiText.enginePi,
            onChanged: (bool on) => unawaited(_flip(context, ref.read(piEngineProvider.notifier), EngineChoice.pi, on)),
          ),
          onTap: engine.piOn ? () => unawaited(ref.read(piEngineProvider.notifier).show(ChatEngine.pi)) : null,
        ),
        // Pi's own actions only matter while Pi is on (or when it failed to come
        // up): a switch that is off needs no capsules.
        if (engine.piOn || phase == PiModePhase.failed || phase == PiModePhase.connecting)
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.xs, AppSpace.gutter, AppSpace.sm),
            child: const _PiRow(),
          ),
      ],
    );
  }
}

/// What the two switches mean together, and why one of them did not move.
///
/// Said in one line, never as a control: there is no policy left to pick, and no
/// "is the tool mounted" claim — the native side derives this from the two
/// switches alone. A reason is only rendered when it really says the capability
/// is off.
class EngineDelegateNote extends ConsumerWidget {
  const EngineDelegateNote({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(operatingSystemProvider) != 'android') return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final DshColors dshColors = DshColors.of(context);
    final PiEngineState engine = ref.watch(piEngineProvider);
    final PiEngineController controller = ref.read(piEngineProvider.notifier);
    final String delegateLine = engine.delegateAvailable
        ? PiText.delegateBothOn
        : engine.bothOn
        ? PiText.delegateNotReady(engine.delegateReason ?? PiText.delegateNoReason)
        : PiText.delegateOneOnly;
    final String? switchError = engine.switchError;
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.xs, AppSpace.gutter, AppSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Text(delegateLine, style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
          // Only a real reason is shown — the native side's own words. A switch
          // that failed without one says nothing here rather than hanging a bare
          // 「没能切换这个引擎」 over the card, and a busy answer is a question the
          // dialog asked, not an error.
          if (switchError != null && switchError.trim().isNotEmpty) ...[
            const SizedBox(height: AppSpace.xs),
            InkWell(
              onTap: () => controller.clearSwitchError(),
              borderRadius: BorderRadius.circular(AppShape.sm),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Expanded(
                      child: Text(switchError, style: theme.textTheme.bodySmall?.copyWith(color: dshColors.danger)),
                    ),
                    const SizedBox(width: AppSpace.xs),
                    Icon(AppIcons.close, size: 14, color: dshColors.danger),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Flips one switch, and asks once when the phone says a turn is running.
Future<void> _flip(BuildContext context, PiEngineController controller, EngineChoice engine, bool on) =>
    piEngineSet(context, controller, engine, on);

/// Flips one engine switch, and asks once when the phone says a turn is running.
///
/// `engine_busy` is not an error the person has to guess about: it is the native
/// side asking "a turn is streaming — really switch now?", and the second request
/// carries `confirmBusy`. Declining is a normal answer, so it leaves no error
/// behind (the controller records none for it).
///
/// Shared by the engine page and the host sheet, so both ask the same question
/// and both fail the same way: with a reason, never with a bare "it did not
/// work" (see [PiEngineState.switchError]).
Future<EngineSetResult> piEngineSet(
  BuildContext context,
  PiEngineController controller,
  EngineChoice engine,
  bool on,
) async {
  final EngineSetResult result = await controller.setEngine(engine, on);
  if (!result.busy || !context.mounted) return result;
  final bool? again = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text(PiText.engineBusyTitle),
      content: Text(PiText.engineBusyBody),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(PiText.consentCancel)),
        FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(PiText.engineBusyGo)),
      ],
    ),
  );
  if (again ?? false) return controller.setEngine(engine, on, confirmBusy: true);
  return result;
}

/// 「进入对话」 / 「正在对话」: the visible way to choose which engine the chat page
/// (and the drawer) shows.
///
/// v30 only offered "tap the row", which nothing on screen said out loud. The
/// chip is the affordance; the row tap stays as a shortcut. It never starts or
/// stops anything — [PiEngineController.show] is a UI choice — and it is disabled
/// while the engine is not running, so nobody is sent into an empty engine.
class _EnterConversation extends ConsumerWidget {
  const _EnterConversation({required this.engine});

  final ChatEngine engine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final PiEngineState state = ref.watch(piEngineProvider);
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool current = state.shown == engine;
    final bool running = engine == ChatEngine.pi ? state.piOn : state.dshOn;
    final bool enabled = !current && running;
    final String label = current ? PiText.inConversation : PiText.enterConversation;

    return Semantics(
      button: !current,
      enabled: enabled,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: current
            ? PiText.inConversationHint
            : running
            ? PiText.enterConversationHint
            : PiText.enterNeedsEngine,
        child: Material(
          color: current
              ? scheme.primary.withValues(alpha: 0.14)
              : scheme.onSurface.withValues(alpha: enabled ? 0.06 : 0.03),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? () => unawaited(ref.read(piEngineProvider.notifier).show(engine)) : null,
            customBorder: const StadiumBorder(),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Icon(
                    current ? AppIcons.chat : AppIcons.expand,
                    size: 13,
                    color: current ? scheme.primary : scheme.onSurface.withValues(alpha: enabled ? 0.75 : 0.35),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    label,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: current ? scheme.primary : scheme.onSurface.withValues(alpha: enabled ? 0.75 : 0.35),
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

/// A settings switch that shows the request it is waiting for.
class _EngineSwitch extends StatelessWidget {
  const _EngineSwitch({required this.value, required this.busy, required this.semanticLabel, required this.onChanged});

  final bool value;
  final bool busy;
  final String semanticLabel;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    if (busy) {
      return const SizedBox.square(
        dimension: 24,
        child: Center(child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))),
      );
    }
    return Semantics(
      label: semanticLabel,
      child: Switch(value: value, onChanged: onChanged),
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
    // Reads the controller instead of taking its state as constructor
    // parameters: a row built during `connecting` cannot keep three disabled
    // buttons after the controller has moved on.
    ref.watch(piModeUpdatesProvider);
    final PiModePhase phase = piMode.phase;
    final bool running = phase == PiModePhase.ready;
    final bool failed = phase == PiModePhase.failed;
    final bool busy = piMode.busy;
    final bool stopping = piMode.stopping;
    final String? failure = piMode.failure;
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
        if (running) ...[
          Text(modelsLine, style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary)),
          const SizedBox(height: AppSpace.xs),
        ],
        if (failed && failure != null) ...[
          // Why, in metadata only: the stage that failed and the exception type,
          // with paths, ids, sockets and tokens replaced. Bounded on purpose —
          // the full text stays in the 「详情」 sheet, not on the engine page.
          Text(
            PiFailureText.brief(failure, detail: piMode.failureDetail),
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.danger),
          ),
          const SizedBox(height: AppSpace.sm),
        ],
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
