// 对话引擎: DSH · Pi · agy **side by side**, in one card, with the chosen engine's
// own controls underneath.
//
// The user's words: 「DSH/Pi/agy 要并排,不要 agy 单独一行」. Until v32 the page was
// two cards — 「对话引擎」 with the DSH and Pi rows, and a second 「agy」 card under
// it — so agy read as a different thing from the other two, and the person had to
// scan two blocks to see whether an engine was up.
//
// So the card now opens with three cells in one line, each carrying its own name,
// its own status dot and its own one-word state:
//
// ```
// ┌──────────────────────────────────────────┐
// │ ● DSH      ○ Pi       ● agy              │  ← one row, three equal cells
// │   运行中      已关闭      就绪            │
// ├──────────────────────────────────────────┤
// │  (the chosen engine's own row + controls) │
// └──────────────────────────────────────────┘
// ```
//
// Three rules this header must not break:
//
//  1. **it is a view selector, nothing more.** Tapping a cell picks which detail
//     block is drawn. It never switches an engine on or off, never starts or
//     stops a child and never calls the host — the engines keep their own
//     independent switches (DSH, Pi) and their own actions (agy) in the detail
//     below, exactly as before;
//  2. **one cell per available mode.** An engine that is off, failed or missing
//     keeps its cell (greyed, with its state word). Pi is temporarily disabled
//     in this build, so DSH and agy take equal space;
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
import '../../pi_mode/engine_mode.dart';
import '../../pi_mode/pi_engine.dart';
import '../../pi_mode/pi_mode_availability.dart';
import '../../pi_mode/pi_mode_controller.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../../runtime/runtime_bridge.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart' show operatingSystemProvider;
import '../common/status_dot.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import '../theme/theme.dart';
import 'agy_engine_section.dart';
import 'pi_engine_section.dart';

/// The header cell of one engine, by key: `engine-cell-dsh` / `-pi` / `-agy`.
Key engineCellKey(EngineCell cell) => ValueKey<String>('engine-cell-${cell.name}');

/// Which engine's detail the card shows. A pure UI choice, and local to this
/// widget: nothing outside reads it, and it is not persisted — the page opens on
/// whichever engine the chat is showing.
enum EngineCell { dsh, pi, agy }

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
    final bool piAvailable =
        ref.watch(piModeAvailableProvider) && ref.watch(operatingSystemProvider) == 'android';
    final PiEngineState engine = ref.watch(piEngineProvider);
    final RuntimeStatus dsh = ref.watch(localRuntimeProvider.select((s) => s.status));
    final AgyController agy = ref.read(agyModeProvider.notifier).controller;
    final EngineCell chosen = _pick(piAvailable, engine);
    return AnimatedBuilder(
      animation: agy,
      builder: (BuildContext context, Widget? _) => SettingsSection(
        title: PiText.engineTitle,
        footer: null,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(AppSpace.gutter, AppSpace.md, AppSpace.gutter, AppSpace.sm),
            child: _Cells(
              cells: _cells(piAvailable, engine, dsh, agy),
              chosen: chosen,
              onPick: (EngineCell cell) {
                if (cell == chosen && _picked == cell) return;
                setState(() => _picked = cell);
              },
            ),
          ),
          switch (chosen) {
            EngineCell.dsh => const DshEngineDetail(),
            EngineCell.pi => const PiEngineDetail(),
            EngineCell.agy => const AgyEngineDetail(),
          },
          if (piAvailable) const EngineDelegateNote(),
        ],
      ),
    );
  }

  /// Which cell is shown: the person's pick while it is still a cell that
  /// exists on this platform, else the engine the chat is showing, else DSH.
  EngineCell _pick(bool piAvailable, PiEngineState engine) {
    final EngineCell? picked = _picked;
    if (picked != null && (picked != EngineCell.pi || piAvailable)) return picked;
    if (ref.watch(agyModeProvider)) return EngineCell.agy;
    return engine.shown == ChatEngine.pi && piAvailable ? EngineCell.pi : EngineCell.dsh;
  }

  List<_CellData> _cells(
    bool piAvailable,
    PiEngineState engine,
    RuntimeStatus dsh,
    AgyController agy,
  ) {
    final TripleText text = TripleText(AppLocale.isEnglish);
    return <_CellData>[
      _CellData(
        cell: EngineCell.dsh,
        icon: AppIcons.terminal,
        label: PiText.engineDsh,
        status: engine.dshOn ? _dshShort(dsh, text) : PiText.engineOff,
        tone: engine.dshOn ? _runtimeTone(dsh.phase) : StatusTone.idle,
      ),
      if (piAvailable)
        _CellData(
          cell: EngineCell.pi,
          icon: AppIcons.chat,
          label: PiText.enginePi,
          status: engine.piOn ? _piShort(piMode.phase, text) : PiText.engineOff,
          tone: engine.piOn ? _piTone(piMode.phase) : StatusTone.idle,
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

String _piShort(PiModePhase phase, TripleText text) => switch (phase) {
  PiModePhase.ready => text.online,
  PiModePhase.connecting => text.starting,
  PiModePhase.failed => text.failed,
  PiModePhase.closed => text.notRunning,
};

StatusTone _runtimeTone(RuntimePhase phase) => switch (phase) {
  RuntimePhase.running => StatusTone.ok,
  RuntimePhase.starting => StatusTone.busy,
  RuntimePhase.error => StatusTone.error,
  _ => StatusTone.idle,
};

StatusTone _piTone(PiModePhase phase) => switch (phase) {
  PiModePhase.ready => StatusTone.ok,
  PiModePhase.connecting => StatusTone.busy,
  PiModePhase.failed => StatusTone.error,
  PiModePhase.closed => StatusTone.idle,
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

/// The three cells: one row, equal widths, one identity each.
class _Cells extends StatelessWidget {
  const _Cells({required this.cells, required this.chosen, required this.onPick});

  final List<_CellData> cells;
  final EngineCell chosen;
  final ValueChanged<EngineCell> onPick;

  /// The gap between cells. 8dp is the card's own row spacing and keeps three
  /// cells above ~86dp each on a 320dp phone.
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

/// The three one-word states, in the app's two languages.
///
/// Kept here (not in `pi_mode_strings`) because they are this header's own
/// vocabulary: at most three CJK glyphs, so a 320dp cell with large text still
/// draws the word on one line.
class TripleText {
  const TripleText(this._en);

  final bool _en;

  String get running => _en ? 'running' : '运行中';
  String get starting => _en ? 'starting' : '启动中';
  String get online => _en ? 'online' : '在线';
  String get failed => _en ? 'failed' : '出错';
  String get notRunning => _en ? 'stopped' : '未运行';
}
