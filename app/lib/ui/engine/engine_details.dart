// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// The DSH half of the engine page: one switch and one set of actions.
//
// The page used to carry two engines side by side (DSH and Pi). Pi is not part
// of this build any more, so what is left is one detail block — this file:
//
//   * the row: 本机 DSH, its state word from the phone, and its own on/off
//     switch (the phone's state, never a policy);
//   * 启动 · 停止 · 重启 from the runtime's own state (`EngineActions`,
//     `localRuntimeProvider`), so a failed start keeps its failure card as the
//     only way back.
//
// Choosing a header cell is a view change only; nothing here starts or stops
// anything on its own.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/dsh_engine.dart';
import '../../state/dsh_engine_text.dart';
import '../safe_mode/engine_failure_card.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'engine_actions.dart';

/// DSH's detail block: its row (state, switch) and 启动 · 停止 · 重启.
class DshEngineDetail extends ConsumerWidget {
  const DshEngineDetail({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final DshEngineState engine = ref.watch(dshEngineProvider);
    // The DSH engine's own state, for its own row. A failed start keeps the
    // failure card as the way back, so the capsules step aside exactly as they
    // did when they were one page-level row.
    final RuntimeStatus dsh = ref.watch(localRuntimeProvider.select((s) => s.status));
    final bool dshCard = EngineFailureCard.visibleFor(dsh);
    final String dshLine = engine.dshPhase ?? (engine.dshOn ? DshEngineText.engineOn : DshEngineText.engineOff);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: <Widget>[
        SettingsTile(
          icon: AppIcons.terminal,
          title: DshEngineText.engineDsh,
          subtitle: dshLine,
          tinted: false,
          chevron: false,
          trailing: _EngineSwitch(
            value: engine.dshOn,
            busy: engine.inFlight,
            semanticLabel: DshEngineText.engineDsh,
            onChanged: (bool on) => unawaited(
              dshEngineSet(context, ref.read(dshEngineProvider.notifier), on),
            ),
          ),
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

/// Flips the switch, and asks once when the phone says a turn is running.
///
/// `engine_busy` is not an error the person has to guess about: it is the native
/// side asking "a turn is streaming — really switch now?", and the second request
/// carries `confirmBusy`. Declining is a normal answer, so it leaves no error
/// behind (the controller records none for it).
///
/// Shared by the engine page and the host sheet, so both ask the same question
/// and both fail the same way: with a reason, never with a bare "it did not
/// work" (see [DshEngineState.switchError]).
Future<DshEngineSetResult> dshEngineSet(
  BuildContext context,
  DshEngineController controller,
  bool on,
) async {
  final DshEngineSetResult result = await controller.setOn(on);
  if (!result.busy || !context.mounted) return result;
  final bool? again = await showDialog<bool>(
    context: context,
    builder: (BuildContext context) => AlertDialog(
      title: Text(DshEngineText.engineBusyTitle),
      content: Text(DshEngineText.engineBusyBody),
      actions: <Widget>[
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(DshEngineText.engineBusyCancel),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(true),
          child: Text(DshEngineText.engineBusyGo),
        ),
      ],
    ),
  );
  if (again ?? false) return controller.setOn(on, confirmBusy: true);
  return result;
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
