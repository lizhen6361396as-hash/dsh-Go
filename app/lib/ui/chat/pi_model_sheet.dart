// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): Pi's model picker.
//
// The sheet is the app's own model sheet shape — the same glass bottom sheet,
// the same title bar, the same two-column cards with the check ring the DSH
// picker uses — but it is fed by Pi's `get_available_models` and it switches
// with Pi's `set_model`. Nothing here reads a credential, writes a Pi config
// file or calls a provider: Pi's list is Pi's.
//
// Three states, kept apart on purpose:
//   * models to pick      -> the grid;
//   * Pi up, none offered -> the setup card (what to do inside Pi), not an error;
//   * the list failed     -> the same card, saying the list could not be read.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../pi_core/chat/pi_models.dart';
import '../../pi_mode/pi_chat_state.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../common/app_sheet.dart';
import '../common/pressable.dart';
import '../common/sheet_title_bar.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// Opens Pi's model picker.
///
/// The list is read live from the Pi snapshot, so a 「Read again」 inside the
/// sheet shows what Pi now reports without reopening it.
Future<void> showPiModelSheet(
  BuildContext context, {
  required Future<bool> Function(PiModel model) onPick,
  required Future<void> Function() onReload,
}) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (BuildContext context) => _PiModelSheet(setupOnly: false, onPick: onPick, onReload: onReload),
  );
}

/// Opens the same sheet on the "Pi is up, no model" card: the one place that
/// says what to do inside Pi, and offers a re-read.
Future<void> showPiSetupSheet(
  BuildContext context, {
  required Future<void> Function() onReload,
}) {
  return showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (BuildContext context) =>
        _PiModelSheet(setupOnly: true, onPick: (_) async => false, onReload: onReload),
  );
}

class _PiModelSheet extends ConsumerStatefulWidget {
  const _PiModelSheet({required this.setupOnly, required this.onPick, required this.onReload});

  /// Show the setup card even when there is something to pick.
  final bool setupOnly;
  final Future<bool> Function(PiModel model) onPick;
  final Future<void> Function() onReload;

  @override
  ConsumerState<_PiModelSheet> createState() => _PiModelSheetState();
}

class _PiModelSheetState extends ConsumerState<_PiModelSheet> {
  PiModel? _picking;
  String? _error;
  bool _reloading = false;

  Future<void> _pick(PiModel model) async {
    if (_picking != null) return;
    if (model == ref.read(piChatProvider).currentModel) {
      unawaited(Navigator.of(context).maybePop());
      return;
    }
    setState(() {
      _picking = model;
      _error = null;
    });
    final bool ok = await widget.onPick(model);
    if (!mounted) return;
    setState(() => _picking = null);
    if (ok) {
      unawaited(Navigator.of(context).maybePop());
    } else {
      setState(() => _error = PiText.modelSwitchFailed);
    }
  }

  Future<void> _reload() async {
    if (_reloading) return;
    setState(() {
      _reloading = true;
      _error = null;
    });
    await widget.onReload();
    if (!mounted) return;
    setState(() => _reloading = false);
  }

  /// Provider → its models, in Pi's own order.
  Map<String, List<PiModel>> _grouped(List<PiModel> models) {
    final Map<String, List<PiModel>> groups = <String, List<PiModel>>{};
    for (final PiModel model in models) {
      groups.putIfAbsent(model.provider, () => <PiModel>[]).add(model);
    }
    return groups;
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    // Live from the Pi snapshot: a re-read inside the sheet shows up here.
    final PiChatSnapshot pi = ref.watch(piChatProvider);
    final Map<String, List<PiModel>> groups = _grouped(widget.setupOnly ? const <PiModel>[] : pi.models);
    final String? failure = _error ?? (groups.isEmpty ? pi.modelsError : null);
    final PiModel? current = pi.currentModel;

    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          SheetTitleBar(
            PiText.modelPickerTitle,
            actions: <Widget>[
              SheetIconButton(
                icon: AppIcons.refresh,
                tooltip: PiText.reloadModels,
                onPressed: _reloading ? null : () => unawaited(_reload()),
              ),
            ],
          ),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.md),
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Icon(AppIcons.model, size: 14, color: colors.textTertiary),
                    const SizedBox(width: AppSpace.xs),
                    Expanded(
                      child: Text(
                        PiText.modelPickerNote,
                        style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: AppSpace.md),
                if (groups.isEmpty)
                  _PiModelEmptyCard(failure: failure, reloading: _reloading, onReload: () => unawaited(_reload()))
                else
                  for (final MapEntry<String, List<PiModel>> group in groups.entries) ...<Widget>[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(8, AppSpace.sm, 8, AppSpace.xs),
                      child: Semantics(
                        header: true,
                        child: Text(
                          group.key,
                          style: theme.textTheme.labelLarge?.copyWith(color: colors.textTertiary),
                        ),
                      ),
                    ),
                    _PiModelGrid(
                      models: group.value,
                      current: current,
                      picking: _picking,
                      onPick: _pick,
                    ),
                    const SizedBox(height: AppSpace.sm),
                  ],
                if (failure != null && groups.isNotEmpty) ...<Widget>[
                  const SizedBox(height: AppSpace.xs),
                  Text(failure, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Pi is connected and offers nothing: what to do inside Pi, then read again.
class _PiModelEmptyCard extends StatelessWidget {
  const _PiModelEmptyCard({required this.failure, required this.reloading, required this.onReload});

  final String? failure;
  final bool reloading;
  final VoidCallback onReload;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Container(
      padding: const EdgeInsets.all(AppSpace.md),
      decoration: BoxDecoration(
        color: colors.textTertiary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppShape.md),
        border: Border.all(color: colors.textTertiary.withValues(alpha: 0.2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(failure == null ? AppIcons.model : AppIcons.error, size: 16, color: colors.textTertiary),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(failure == null ? PiText.emptyTitle : PiText.modelsFailed, style: theme.textTheme.titleSmall),
              ),
            ],
          ),
          const SizedBox(height: AppSpace.xs),
          Text(
            PiText.emptyBody,
            style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
          ),
          if (failure != null) ...<Widget>[
            const SizedBox(height: AppSpace.xs),
            Text(failure!, style: theme.textTheme.bodySmall?.copyWith(color: colors.danger)),
          ],
          const SizedBox(height: AppSpace.md),
          Text(PiText.setupTitle, style: theme.textTheme.labelLarge),
          const SizedBox(height: AppSpace.xs),
          for (int i = 0; i < PiText.setupSteps.length; i++)
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.xs),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text('${i + 1}. ', style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                  Expanded(
                    child: Text(
                      PiText.setupSteps[i],
                      style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: AppSpace.xs),
          Text(
            PiText.setupFooter,
            style: theme.textTheme.labelSmall?.copyWith(color: colors.textTertiary),
          ),
          const SizedBox(height: AppSpace.sm),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonal(
              onPressed: reloading ? null : onReload,
              child: reloading
                  ? const SizedBox.square(
                      dimension: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : Text(PiText.reloadModels),
            ),
          ),
        ],
      ),
    );
  }
}

/// Two columns while every name fits in two lines, one otherwise — the DSH
/// picker's rule, on Pi's names.
class _PiModelGrid extends StatelessWidget {
  const _PiModelGrid({required this.models, required this.current, required this.picking, required this.onPick});

  final List<PiModel> models;
  final PiModel? current;
  final PiModel? picking;
  final Future<void> Function(PiModel model) onPick;

  static const double gap = 12;

  @override
  Widget build(BuildContext context) {
    Widget card(PiModel model) => _PiModelCard(
      key: ValueKey<String>(model.key),
      model: model,
      selected: model == current,
      busy: picking == model,
      onTap: picking == null ? () => unawaited(onPick(model)) : null,
    );
    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        if (!_namesFit(context, (constraints.maxWidth - gap) / 2)) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              for (int i = 0; i < models.length; i++) ...<Widget>[
                if (i > 0) const SizedBox(height: gap),
                card(models[i]),
              ],
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            for (int i = 0; i < models.length; i += 2) ...<Widget>[
              if (i > 0) const SizedBox(height: gap),
              if (i + 1 < models.length)
                IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(child: card(models[i])),
                      const SizedBox(width: gap),
                      Expanded(child: card(models[i + 1])),
                    ],
                  ),
                )
              else
                card(models[i]),
            ],
          ],
        );
      },
    );
  }

  bool _namesFit(BuildContext context, double cardWidth) {
    final double room = cardWidth - 2 * (_PiModelCard.padding + _PiModelCard.border) - 8 - _PiCheckRing.size;
    final TextPainter painter = TextPainter(
      maxLines: 2,
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    try {
      TextStyle? style = _PiModelCard.nameStyle(Theme.of(context));
      if (MediaQuery.boldTextOf(context)) style = style?.merge(const TextStyle(fontWeight: FontWeight.bold));
      for (final PiModel model in models) {
        painter.text = TextSpan(text: model.label, style: style);
        painter.layout(maxWidth: room);
        if (painter.didExceedMaxLines) return false;
      }
      return true;
    } finally {
      painter.dispose();
    }
  }
}

/// One model: its name, the provider and wire id under it, the check ring at
/// the top right. Selected: a faint primary wash, a primary hairline and a
/// solid check — the same three signals as the DSH picker.
class _PiModelCard extends StatelessWidget {
  const _PiModelCard({super.key, required this.model, required this.selected, required this.busy, required this.onTap});

  final PiModel model;
  final bool selected;
  final bool busy;
  final VoidCallback? onTap;

  static const BorderRadius radius = BorderRadius.all(Radius.circular(AppShape.lg));
  static const double padding = 16;
  static const double border = 1.5;

  static TextStyle? nameStyle(ThemeData theme) => theme.textTheme.titleSmall?.copyWith(height: 1.35);

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final DshColors dsh = DshColors.of(context);
    final bool dark = theme.brightness == Brightness.dark;
    final String detail = model.id == model.label ? model.provider : '${model.provider} · ${model.id}';
    return Semantics(
      button: true,
      enabled: onTap != null,
      selected: selected,
      inMutuallyExclusiveGroup: true,
      label: model.key,
      onTap: onTap,
      excludeSemantics: true,
      child: Pressable(
        onTap: onTap,
        child: GlassSurface(
          tier: GlassTier.card,
          borderRadius: radius,
          child: AnimatedContainer(
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            padding: const EdgeInsets.all(padding),
            decoration: ShapeDecoration(
              color: selected
                  ? colors.primary.withValues(alpha: dark ? 0.14 : 0.07)
                  : colors.primary.withValues(alpha: 0),
              shape: RoundedSuperellipseBorder(
                borderRadius: radius,
                side: BorderSide(
                  color: selected
                      ? colors.primary.withValues(alpha: dark ? 0.7 : 0.55)
                      : colors.primary.withValues(alpha: 0),
                  width: border,
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: Text(
                        model.label,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: nameStyle(theme),
                      ),
                    ),
                    const SizedBox(width: 8),
                    if (busy)
                      const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
                    else
                      _PiCheckRing(selected: selected),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  detail,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The picker's 20 selection ring, as on the DSH model cards.
class _PiCheckRing extends StatelessWidget {
  const _PiCheckRing({required this.selected});

  final bool selected;

  static const double size = 20;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    final Color ring = theme.brightness == Brightness.dark
        ? Colors.white.withValues(alpha: 0.22)
        : colors.onSurface.withValues(alpha: 0.18);
    return SizedBox.square(
      dimension: size,
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          DecoratedBox(
            decoration: ShapeDecoration(shape: CircleBorder(side: BorderSide(color: ring, width: 1.5))),
          ),
          AnimatedScale(
            scale: selected ? 1 : 0.5,
            duration: AppMotion.of(context, AppMotion.quick),
            curve: AppMotion.std,
            child: AnimatedOpacity(
              opacity: selected ? 1 : 0,
              duration: AppMotion.of(context, AppMotion.quick),
              child: DecoratedBox(
                decoration: ShapeDecoration(color: colors.primary, shape: const CircleBorder()),
                child: Icon(AppIcons.selected, size: 14, color: colors.onPrimary),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
