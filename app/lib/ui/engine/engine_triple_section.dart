// 对话引擎: DSH · agy **side by side**, in one card, with the chosen engine's own
// controls underneath.
//
// The card opens with two cells in one line, each carrying its own name, its own
// status dot and its own one-word state:
//
// ```
// ┌──────────────────────────────────────────┐
// │ ● DSH            ● agy                   │  ← one row, two equal cells
// │   运行中            就绪                  │
// ├──────────────────────────────────────────┤
// │  (the chosen engine's own row + controls) │
// └──────────────────────────────────────────┘
//
// ```
//
// Pi is **not** part of this build: there is no Pi cell, no Pi row, no Pi switch
// and no way in. The card is DSH and agy, and that is the whole list.
//
// Three rules this header must not break:
//
//  1. **it is a view selector, nothing more.** Tapping a cell picks which detail
//     block is drawn. It never switches an engine on or off and never starts or
//     stops a child — the DSH engine keeps its own switch and agy its own
//     actions in the detail below;
//  2. **one cell per available mode.** An engine that is off, failed or missing
//     keeps its cell (greyed, with its state word);
//  3. **one line at 320dp and at large text.** Each name is drawn with
//     [FittedBox] `scaleDown` — no ellipsis, no second line, no vertical writing —
//     and the cells are `Expanded` with the same gap, so they stay equal width.
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_mode.dart';
import '../../agy/agy_text.dart';
import '../../l10n/l10n.dart';
import '../../state/dsh_engine.dart';
import '../../state/dsh_engine_text.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../common/status_dot.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import '../theme/theme.dart';
import 'agy_engine_section.dart';
import 'engine_details.dart';

/// The header cell of one engine, by key: `engine-cell-dsh` / `-agy`.
Key engineCellKey(EngineCell cell) => ValueKey<String>('engine-cell-${cell.name}');

/// Which engine's detail the card shows. A pure UI choice, and local to this
/// widget: nothing outside reads it, and it is not persisted.
enum EngineCell { dsh, agy }

class EngineTripleSection extends ConsumerStatefulWidget {
  const EngineTripleSection({super.key});

  @override
  ConsumerState<EngineTripleSection> createState() => _EngineTripleSectionState();
}

class _EngineTripleSectionState extends ConsumerState<EngineTripleSection> {
  /// The cell the person tapped; null follows the engine the chat shows.
  EngineCell? _picked;

  @override
  Widget build(BuildContext context) {
    final DshEngineState engine = ref.watch(dshEngineProvider);
    final RuntimeStatus dsh = ref.watch(localRuntimeProvider.select((s) => s.status));
    final AgyController agy = ref.read(agyModeProvider.notifier).controller;
    final EngineCell chosen = _pick();
    return AnimatedBuilder(
      animation: agy,
      builder: (BuildContext context, Widget? _) => SettingsSection(
        title: DshEngineText.engineTitle,
        footer: null,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.md, AppSpace.gutter, AppSpace.sm),
            child: _Cells(
              cells: _cells(engine, dsh, agy),
              chosen: chosen,
              onPick: (EngineCell cell) {
                if (cell == chosen && _picked == cell) return;
                setState(() => _picked = cell);
              },
            ),
          ),
          switch (chosen) {
            EngineCell.dsh => const DshEngineDetail(),
            EngineCell.agy => const AgyEngineDetail(),
          },
        ],
      ),
    );
  }

  /// Which cell is shown: the person's pick, else the engine the chat is
  /// showing, else DSH.
  EngineCell _pick() {
    final EngineCell? picked = _picked;
    if (picked != null) return picked;
    return ref.watch(agyModeProvider) ? EngineCell.agy : EngineCell.dsh;
  }

  List<_CellData> _cells(DshEngineState engine, RuntimeStatus dsh, AgyController agy) {
    final TripleText text = TripleText(AppLocale.isEnglish);
    return <_CellData>[
      _CellData(
        cell: EngineCell.dsh,
        icon: AppIcons.terminal,
        label: DshEngineText.engineDsh,
        status: engine.dshOn ? _dshShort(dsh, text) : DshEngineText.engineOff,
        tone: engine.dshOn ? _runtimeTone(dsh.phase) : StatusTone.idle,
      ),
      _CellData(
        cell: EngineCell.agy,
        icon: AppIcons.bot,
        label: AgyText.title,
        status: agyShortStatus(agy),
        tone: agyStatusTone(agy),
      ),
    ];
  }
}

String _dshShort(RuntimeStatus status, TripleText text) => switch (status.phase) {
  RuntimePhase.running => text.running,
  RuntimePhase.starting => text.starting,
  RuntimePhase.error => text.failed,
  _ => text.notRunning,
};

StatusTone _runtimeTone(RuntimePhase phase) => switch (phase) {
  RuntimePhase.running => StatusTone.ok,
  RuntimePhase.starting => StatusTone.busy,
  RuntimePhase.error => StatusTone.error,
  _ => StatusTone.idle,
};

/// One cell's content: the engine's name, its one-word state and its dot.
class _CellData {
  const _CellData({
    required this.cell,
    required this.icon,
    required this.label,
    required this.status,
    required this.tone,
  });

  final EngineCell cell;
  final IconData icon;
  final String label;
  final String status;
  final StatusTone tone;
}

/// The cells: one row, equal widths, one identity each.
class _Cells extends StatelessWidget {
  const _Cells({required this.cells, required this.chosen, required this.onPick});

  final List<_CellData> cells;
  final EngineCell chosen;
  final ValueChanged<EngineCell> onPick;

  /// The gap between cells. 8dp is the card's own row spacing and keeps each
  /// cell above ~86dp on a 320dp phone.
  static const gap = 8.0;

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          for (int i = 0; i < cells.length; i++) ...<Widget>[
            if (i > 0) const SizedBox(width: gap),
            Expanded(
              child: _Cell(
                // One stable key per engine: a test measures the cell, not the
                // first Text that happens to carry the same word.
                key: engineCellKey(cells[i].cell),
                data: cells[i],
                active: cells[i].cell == chosen,
                onTap: () => onPick(cells[i].cell),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({super.key, required this.data, required this.active, required this.onTap});

  final _CellData data;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DshColors dsh = DshColors.of(context);
    return Semantics(
      button: true,
      selected: active,
      label: '${data.label} · ${data.status}',
      excludeSemantics: true,
      child: Material(
        color: active ? scheme.primary.withValues(alpha: 0.14) : scheme.onSurface.withValues(alpha: 0.05),
        shape: Squircle.border(
          AppShape.md,
          side: BorderSide(
            color: active ? scheme.primary.withValues(alpha: 0.55) : dsh.textTertiary.withValues(alpha: 0.16),
            width: active ? 1 : 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: ConstrainedBox(
            // A 44dp tap target even when the type is small; the cell grows with
            // the text instead of clipping it.
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Row(
                    children: <Widget>[
                      StatusDot(tone: data.tone, size: 7),
                      const SizedBox(width: 5),
                      Expanded(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            data.label,
                            maxLines: 1,
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: active ? scheme.primary : scheme.onSurface,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 1),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      data.status,
                      maxLines: 1,
                      style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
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

/// The one-word states, in the app's two languages.
///
/// Kept here (not with the engine strings) because they are this header's own
/// vocabulary: at most three CJK glyphs, so a 320dp cell with large text still
/// draws the word on one line.
class TripleText {
  const TripleText(this._en);

  final bool _en;

  String get running => _en ? 'running' : '运行中';
  String get starting => _en ? 'starting' : '启动中';
  String get failed => _en ? 'failed' : '出错';
  String get notRunning => _en ? 'stopped' : '未运行';
}
