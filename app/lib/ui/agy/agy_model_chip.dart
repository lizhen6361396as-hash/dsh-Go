// agy's model chip: the selector that sits where a DSH model chip sits.
//
// The list it draws is the **live session's own** ACP `configOptions` (category `model`), read
// through `AgyController`. There is no built-in catalog, no provider, no fallback list: a session
// that advertised nothing gets a chip that says so, and a tap on it explains why instead of opening
// an empty sheet.
//
// Three states the person can tell apart at a glance:
//   loading     — the session has not answered yet (a small spinner, no choice)
//   ready       — the agent named the current model and offered values (the name, tap = menu)
//   unavailable — the session offered no model selector (a short 「没有模型列表」, tap = reason)
// plus `failed`, which keeps the previous model **in force** and shows the agent's own words at the
// top of the menu. A failed switch never becomes an engine error and never hides 停止: nothing here
// touches the turn, the phase, or the transcript.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_mode.dart';
import '../../agy/agy_text.dart';
import '../../agy/agy_wire.dart';
// The theme barrel, not `glass.dart` alone: `GlassSurface` and `GlassTier` (which lives in
// `surfaces.dart`, a sibling that `glass.dart` only imports) both have to be in scope here.
import '../theme/theme.dart';

/// The model selector for the agy chat page.
///
/// Constructed `const` so the page can put it in `modelAction` without owning any state: it reads
/// the shell's one `AgyController` and listens to it itself.
class AgyModelChip extends ConsumerWidget {
  const AgyModelChip({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The same instance the chat page and the engine row use (`agyModeProvider`), read lazily like
    // they do; creating it here starts nothing.
    final AgyController agy = ref.read(agyModeProvider.notifier).controller;
    return ListenableBuilder(
      listenable: agy,
      builder: (BuildContext context, Widget? _) => _Chip(agy: agy),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.agy});

  final AgyController agy;

  static const double _padStart = 12;
  static const double _padEnd = 8;
  static const double _chevron = 16;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final AgyModelPhase phase = agy.modelPhase;
    final String label = switch (phase) {
      AgyModelPhase.ready || AgyModelPhase.failed =>
        agy.selectedModelName ?? agy.selectedModelId ?? AgyText.modelPickerTitle,
      AgyModelPhase.loading => AgyText.modelPickerTitle,
      AgyModelPhase.unavailable => AgyText.modelUnavailable,
    };
    final bool muted = phase == AgyModelPhase.unavailable || phase == AgyModelPhase.loading;
    final bool warn = phase == AgyModelPhase.failed;

    void tap() {
      if (phase == AgyModelPhase.ready || phase == AgyModelPhase.failed) {
        unawaited(showAgyModelSheet(context, agy));
        return;
      }
      final String? reason = agy.modelReason;
      if (reason == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(reason)));
    }

    return GlassSurface(
      tier: GlassTier.chrome,
      style: DshThemeStyle.of(context).headerGlass(colors),
      stadium: true,
      onTap: tap,
      child: Semantics(
        label: '${AgyText.modelPickerTitle}: $label',
        button: true,
        onTap: tap,
        excludeSemantics: true,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 44),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(_padStart, 0, _padEnd, 0),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                if (phase == AgyModelPhase.loading) ...<Widget>[
                  SizedBox(
                    width: 12,
                    height: 12,
                    child: CircularProgressIndicator(strokeWidth: 1.6, color: colors.onSurfaceVariant),
                  ),
                  const SizedBox(width: 6),
                ],
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontSize: 13,
                      color: warn
                          ? colors.error
                          : muted
                          ? colors.onSurfaceVariant
                          : null,
                      fontWeight: muted ? FontWeight.w400 : null,
                    ),
                  ),
                ),
                SizedBox(
                  width: _chevron,
                  child: Icon(
                    Icons.expand_more_rounded,
                    size: 16,
                    color: muted ? colors.onSurfaceVariant : null,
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

/// The menu: only the values the session advertised, in the agent's own order.
///
/// It stays live while it is open (`ListenableBuilder`), so a switch that is in flight shows its
/// progress and a refusal shows the agent's own sentence right above the list — with the previous
/// model still ticked, because that is still what the session uses.
Future<void> showAgyModelSheet(BuildContext context, AgyController agy) async {
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (BuildContext sheetContext) => ListenableBuilder(
      listenable: agy,
      builder: (BuildContext context, Widget? _) => _Sheet(agy: agy),
    ),
  );
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.agy});

  final AgyController agy;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final List<AgyConfigValue> choices = agy.modelChoices;
    final String? current = agy.selectedModelId;
    final String? reason = agy.modelReason;

    Future<void> choose(AgyConfigValue value) async {
      // Taken before the sheet closes: the sheet's own context is gone by the time the agent
      // answers, and the message about a refused choice belongs on the page, not nowhere.
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      final NavigatorState navigator = Navigator.of(context);
      if (navigator.canPop()) navigator.pop();
      final bool ok = await agy.selectModel(value.value);
      if (ok) return;
      final String message = agy.modelReason ?? AgyText.modelSwitchFailed;
      messenger
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message)));
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Text(
                      AgyText.modelPickerTitle,
                      style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ),
                  if (agy.modelSwitching)
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 1.6),
                    ),
                ],
              ),
            ),
            // A refusal names what happened, above the list it applies to. The ticked row is still
            // the model the session actually uses.
            if (agy.modelError != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                child: Text(
                  agy.modelError!,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.error),
                ),
              ),
            if (choices.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                child: Text(
                  reason ?? AgyText.modelReasonNotAdvertised,
                  style: theme.textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: choices.length,
                  itemBuilder: (BuildContext context, int index) {
                    final AgyConfigValue value = choices[index];
                    final bool selected = value.value == current;
                    final bool enabled = agy.canSelectModel && !selected;
                    return ListTile(
                      dense: true,
                      enabled: enabled || selected,
                      selected: selected,
                      title: Text(value.name, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: value.description == null
                          ? null
                          : Text(value.description!, maxLines: 2, overflow: TextOverflow.ellipsis),
                      trailing: selected ? Icon(Icons.check_rounded, color: colors.primary) : null,
                      onTap: !enabled && !selected ? null : () => unawaited(choose(value)),
                    );
                  },
                ),
              ),
            // ACP lets a selector change while the agent generates; this says what that means here
            // rather than disabling the choice for a contract that does not require it.
            if (agy.streaming)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: Text(
                  AgyText.modelBusyHint,
                  style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
