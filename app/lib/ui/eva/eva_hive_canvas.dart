import 'dart:math' as math;

import 'package:dsh_client/dsh_client.dart' show RoomTask, RoomTaskState;
import 'package:flutter/material.dart';

import '../../state/hive_state.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Unified NERV Command Center palette derived from [EvaThemeTokens].
class EvaHivePalette {
  const EvaHivePalette({required this.tokens, required this.standard});

  final EvaThemeTokens tokens;
  final bool standard;

  bool get isDark => tokens.isDark;
  Color get bg => standard ? (isDark ? const Color(0xFF0B0F17) : const Color(0xFFF5F7FB)) : tokens.sceneMid;
  Color get bgTop => standard ? (isDark ? const Color(0xFF0E1420) : const Color(0xFFF8FAFC)) : tokens.sceneTop;
  Color get bgBottom => standard ? (isDark ? const Color(0xFF090D14) : const Color(0xFFEDF2F7)) : tokens.sceneBottom;
  Color get cardBg => tokens.glassFill;
  Color get cardBorder => tokens.hairline;
  Color get hexGridStroke => isDark
      ? const Color(0xFF8FA2C8).withValues(alpha: standard ? 0.08 : 0.14)
      : const Color(0xFF64748B).withValues(alpha: standard ? 0.16 : 0.26);
  Color get hexNodeFill => tokens.surface;
  Color get hexNodeBusyFill => tokens.accentPrimary.withValues(alpha: isDark ? 0.22 : 0.14);
  Color get hexNodeStroke => isDark
      ? Colors.white.withValues(alpha: 0.20)
      : const Color(0xFF475569).withValues(alpha: 0.56);
  Color get amber => standard ? tokens.accentPrimary : tokens.accentSecondary;
  Color get amberGlow => tokens.accentSecondary;
  Color get nervRed => tokens.semanticDanger;
  Color get nervGreen => tokens.semanticSuccess;
  Color get accent => tokens.accentPrimary;
  Color get textPrimary => tokens.textPrimary;
  Color get textSecondary => tokens.textSecondary;
  Color get textMuted => tokens.textMuted;
}

/// Unit-03 segmented amber/green/crimson task progress bar for Hive rooms.
class EvaSegmentedProgress extends StatelessWidget {
  const EvaSegmentedProgress({
    super.key,
    required this.tasks,
    required this.pal,
    this.height = 5.5,
  });

  final List<RoomTask> tasks;
  final EvaHivePalette pal;
  final double height;

  @override
  Widget build(BuildContext context) {
    if (tasks.isEmpty) return const SizedBox.shrink();
    final shown = tasks.length > 14 ? tasks.sublist(0, 14) : tasks;
    return Row(
      children: [
        for (int i = 0; i < shown.length; i++) ...[
          if (i > 0) const SizedBox(width: 3),
          Expanded(
            child: Container(
              height: height,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                color: switch (shown[i].state) {
                  RoomTaskState.done => pal.nervGreen,
                  RoomTaskState.doing => pal.amber,
                  RoomTaskState.need => pal.nervRed,
                  RoomTaskState.open => pal.isDark
                      ? Colors.white.withValues(alpha: 0.11)
                      : const Color(0xFF0F172A).withValues(alpha: 0.10),
                },
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _AxialSlot {
  const _AxialSlot(this.q, this.r);
  final int q;
  final int r;
}

List<_AxialSlot> _hexRingSlots(int ring) {
  if (ring <= 0) return const [_AxialSlot(0, 0)];
  const dirs = [
    _AxialSlot(1, -1),
    _AxialSlot(1, 0),
    _AxialSlot(0, 1),
    _AxialSlot(-1, 1),
    _AxialSlot(-1, 0),
    _AxialSlot(0, -1),
  ];
  final out = <_AxialSlot>[];
  var q = -ring;
  var r = ring;
  for (final d in dirs) {
    for (int step = 0; step < ring; step++) {
      out.add(_AxialSlot(q, r));
      q += d.q;
      r += d.r;
    }
  }
  return out;
}

List<_AxialSlot> _allocateSlots(int count) {
  if (count <= 0) return const [];
  final out = <_AxialSlot>[const _AxialSlot(0, 0)];
  var ring = 1;
  while (out.length < count) {
    for (final slot in _hexRingSlots(ring)) {
      out.add(slot);
      if (out.length >= count) break;
    }
    ring++;
  }
  return out;
}

class _PlacedHex {
  const _PlacedHex({required this.cell, required this.center, required this.radius});
  final HiveCell cell;
  final Offset center;
  final double radius;
}

class _EmptyHex {
  const _EmptyHex({required this.center, required this.radius});
  final Offset center;
  final double radius;
}

class _ClusterLayout {
  const _ClusterLayout({
    required this.deviceIndex,
    required this.deviceName,
    required this.anchor,
    required this.hexNodes,
    required this.emptySlots,
    required this.labelPos,
  });

  final int deviceIndex;
  final String deviceName;
  final Offset anchor;
  final List<_PlacedHex> hexNodes;
  final List<_EmptyHex> emptySlots;
  final Offset labelPos;
}

/// Unit-03 NERV pointy-top hexagonal honeycomb topology canvas adapted directly to
/// DSH Go's live [HiveModel]. Runs at 0 FPS when idle, backgrounded, or reduced motion.
class EvaHiveHexCanvas extends StatefulWidget {
  const EvaHiveHexCanvas({
    super.key,
    required this.model,
    required this.pal,
    this.selectedCellId,
    this.enableMotion = true,
    required this.onTapCell,
  });

  final HiveModel model;
  final EvaHivePalette pal;
  final String? selectedCellId;
  final bool enableMotion;
  final ValueChanged<HiveCell> onTapCell;

  @override
  State<EvaHiveHexCanvas> createState() => _EvaHiveHexCanvasState();
}

class _EvaHiveHexCanvasState extends State<EvaHiveHexCanvas>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 4),
  );
  bool _tickerEnabled = true;
  bool _appActive = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final active = state == AppLifecycleState.resumed;
    if (_appActive == active) return;
    _appActive = active;
    _syncAnimation();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant EvaHiveHexCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimation();
  }

  void _syncAnimation() {
    final busy = widget.model.cells.values.any((c) => c.busy);
    final reduceMotion = MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    final shouldRun = widget.enableMotion && busy && _tickerEnabled && _appActive && !reduceMotion;
    if (shouldRun) {
      if (!_anim.isAnimating) _anim.repeat();
    } else if (_anim.isAnimating) {
      _anim.stop(canceled: false);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _anim.dispose();
    super.dispose();
  }

  List<_ClusterLayout> _computeLayout(Size size) {
    final devices = widget.model.devices;
    final deviceCount = math.max(1, devices.length);
    final isSingle = deviceCount <= 1;
    final hexR = isSingle ? 25.0 : 23.0;
    final dx = hexR * math.sqrt(3);
    final dy = hexR * 1.5;

    final grouped = <int, List<HiveCell>>{};
    for (final c in widget.model.cells.values) {
      final idx = c.device.clamp(0, deviceCount - 1);
      grouped.putIfAbsent(idx, () => []).add(c);
    }

    Offset anchorFor(int i) {
      if (deviceCount <= 1) return Offset(size.width * 0.50, size.height * 0.50);
      if (deviceCount == 2) {
        return i == 0 ? Offset(size.width * 0.30, size.height * 0.62) : Offset(size.width * 0.70, size.height * 0.38);
      }
      final angle = -math.pi / 2 + (2 * math.pi * i) / deviceCount;
      return Offset(
        size.width * (0.5 + 0.28 * math.cos(angle)),
        size.height * (0.48 + 0.30 * math.sin(angle)),
      );
    }

    Offset axialOffset(_AxialSlot s) => Offset(dx * (s.q + s.r / 2.0), dy * s.r);

    final out = <_ClusterLayout>[];
    for (int i = 0; i < deviceCount; i++) {
      final center = anchorFor(i);
      final list = grouped[i] ?? const <HiveCell>[];
      final slots = _allocateSlots(list.length);
      final placed = <_PlacedHex>[
        for (int j = 0; j < list.length; j++)
          _PlacedHex(cell: list[j], center: center + axialOffset(slots[j]), radius: hexR),
      ];
      final filledRing = list.isEmpty
          ? 0
          : slots
              .map((s) => math.max(s.q.abs(), math.max(s.r.abs(), (s.q + s.r).abs())))
              .fold<int>(0, math.max);
      final filledKeys = slots.map((s) => '${s.q},${s.r}').toSet();
      final empties = <_EmptyHex>[
        for (final s in _hexRingSlots(filledRing + 1))
          if (!filledKeys.contains('${s.q},${s.r}'))
            _EmptyHex(center: center + axialOffset(s), radius: hexR),
      ];
      var maxY = center.dy;
      for (final p in placed) {
        maxY = math.max(maxY, p.center.dy + p.radius);
      }
      for (final e in empties) {
        maxY = math.max(maxY, e.center.dy + e.radius);
      }
      final devName = i < devices.length && devices[i].name.isNotEmpty ? devices[i].name : '本机节点';
      out.add(_ClusterLayout(
        deviceIndex: i,
        deviceName: devName,
        anchor: center,
        hexNodes: placed,
        emptySlots: empties,
        labelPos: Offset(center.dx, maxY + 14),
      ));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final isSingle = widget.model.devices.length <= 1;
    final cellCount = math.max(1, widget.model.cells.length);
    final ring = _allocateSlots(cellCount)
            .map((s) => math.max(s.q.abs(), math.max(s.r.abs(), (s.q + s.r).abs())))
            .fold<int>(0, math.max) +
        1;
    final baseHeight = isSingle ? math.max(144.0, 2 * (ring * 25.0 * 1.5 + 25.0) + 12.0).clamp(144.0, 260.0) : 280.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final clusters = _computeLayout(Size(width, baseHeight));
        final allPlaced = [for (final c in clusters) ...c.hexNodes];
        var maxBottom = 0.0;
        for (final c in clusters) {
          for (final p in c.hexNodes) {
            maxBottom = math.max(maxBottom, p.center.dy + p.radius);
          }
          for (final e in c.emptySlots) {
            maxBottom = math.max(maxBottom, e.center.dy + e.radius);
          }
          if (!isSingle) maxBottom = math.max(maxBottom, c.labelPos.dy + 14);
        }
        final hexHeight = math.max(baseHeight, maxBottom + 8);
        final busyCells = widget.model.cells.values.where((c) => c.busy).toList();

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: hexHeight,
              width: double.infinity,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapUp: (details) {
                  final tap = details.localPosition;
                  for (final p in allPlaced) {
                    if ((tap - p.center).distance <= p.radius * 1.05) {
                      widget.onTapCell(p.cell);
                      return;
                    }
                  }
                },
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        size: Size(width, hexHeight),
                        painter: _EvaHiveCanvasPainter(
                          clusters: clusters,
                          pal: widget.pal,
                          selectedCellId: widget.selectedCellId,
                          animation: _anim,
                        ),
                      ),
                    ),
                    for (final p in allPlaced)
                      Positioned(
                        left: p.center.dx - p.radius * 0.56,
                        top: p.center.dy - p.radius * 0.56,
                        width: p.radius * 1.12,
                        height: p.radius * 1.12,
                        child: IgnorePointer(
                          child: Stack(
                            clipBehavior: Clip.none,
                            alignment: Alignment.center,
                            children: [
                              EvaModelBrandIcon(
                                kind: p.cell.agent,
                                size: p.radius * 1.02,
                                showBg: false,
                                isDark: widget.pal.isDark,
                              ),
                              if (p.cell.waiting || p.cell.asks.isNotEmpty)
                                Positioned(
                                  right: -2,
                                  top: -2,
                                  child: Container(
                                    width: 16,
                                    height: 16,
                                    decoration: BoxDecoration(
                                      color: widget.pal.nervRed,
                                      shape: BoxShape.circle,
                                      border: Border.all(color: widget.pal.bg, width: 1.5),
                                    ),
                                    alignment: Alignment.center,
                                    child: const Text(
                                      '?',
                                      style: TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (!isSingle)
                      for (final c in clusters)
                        Positioned(
                          left: (c.labelPos.dx - 56).clamp(4.0, math.max(4.0, width - 116)),
                          top: c.labelPos.dy - 8,
                          width: 112,
                          child: IgnorePointer(
                            child: Text(
                              c.deviceName,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: widget.pal.textSecondary,
                              ),
                            ),
                          ),
                        ),
                  ],
                ),
              ),
            ),
            if (busyCells.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final cell in busyCells.take(4))
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: widget.pal.amber.withValues(alpha: widget.pal.isDark ? 0.16 : 0.10),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: widget.pal.amber.withValues(alpha: 0.38), width: 0.8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            EvaModelBrandIcon(kind: cell.agent, size: 15, showBg: false, isDark: widget.pal.isDark),
                            const SizedBox(width: 5),
                            Text(
                              '${cell.name} · ${cell.task?.title.isNotEmpty == true ? cell.task!.title : '执行中'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: widget.pal.textPrimary),
                            ),
                          ],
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

class _EvaHiveCanvasPainter extends CustomPainter {
  _EvaHiveCanvasPainter({
    required this.clusters,
    required this.pal,
    required this.selectedCellId,
    required this.animation,
  }) : super(repaint: animation);

  final List<_ClusterLayout> clusters;
  final EvaHivePalette pal;
  final String? selectedCellId;
  final Animation<double> animation;

  double get phase => animation.value;

  Path _roundedHexPath(Offset c, double r, {double cornerFrac = 0.20}) {
    final verts = List<Offset>.generate(6, (i) {
      final angle = (math.pi / 3.0) * i - math.pi / 2.0;
      return Offset(c.dx + r * math.cos(angle), c.dy + r * math.sin(angle));
    });
    final p = Path();
    for (int i = 0; i < 6; i++) {
      final prev = verts[(i + 5) % 6];
      final curr = verts[i];
      final next = verts[(i + 1) % 6];
      final start = Offset.lerp(curr, prev, cornerFrac)!;
      final end = Offset.lerp(curr, next, cornerFrac)!;
      if (i == 0) {
        p.moveTo(start.dx, start.dy);
      } else {
        p.lineTo(start.dx, start.dy);
      }
      p.quadraticBezierTo(curr.dx, curr.dy, end.dx, end.dy);
    }
    p.close();
    return p;
  }

  @override
  void paint(Canvas canvas, Size size) {
    const gridR = 25.0;
    final gdx = gridR * math.sqrt(3);
    final gdy = gridR * 1.5;
    final origin = clusters.length == 1 ? clusters.first.anchor : Offset.zero;
    final startRow = ((-origin.dy - gridR) / gdy).floor();
    final endRow = ((size.height - origin.dy + gridR) / gdy).ceil();
    final startCol = ((-origin.dx - gridR) / gdx).floor();
    final endCol = ((size.width - origin.dx + gridR) / gdx).ceil();

    // 1) Continuous pointy-top hex lattice fading softly at edges.
    for (int row = startRow; row <= endRow; row++) {
      final y = origin.dy + row * gdy;
      final xShift = row.isOdd ? gdx / 2 : 0.0;
      for (int col = startCol; col <= endCol; col++) {
        final x = origin.dx + xShift + col * gdx;
        if (x < -gdx || x > size.width + gdx || y < -gdy || y > size.height + gdy) continue;
        final edgeDist = math.min(math.min(x, size.width - x), math.min(y, size.height - y));
        final fade = (edgeDist / 64.0).clamp(0.0, 1.0);
        if (fade <= 0.03) continue;
        canvas.drawPath(
          _roundedHexPath(Offset(x, y), gridR - 1.6, cornerFrac: 0.14),
          Paint()
            ..color = pal.hexGridStroke.withValues(alpha: pal.hexGridStroke.a * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = pal.isDark ? 0.75 : 0.90,
        );
      }
    }

    // 1.5) Sci-Fi MAGI Concentric Radar Calibration Rings & Crosshair Reticle
    final center = clusters.length == 1 ? clusters.first.anchor : Offset(size.width / 2, size.height / 2);
    final radarColor = pal.amber.withValues(alpha: pal.isDark ? 0.16 : 0.18);
    final radarPaint = Paint()
      ..color = radarColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8;
    for (final r in [46.0, 82.0, 118.0]) {
      if (r < math.min(size.width, size.height) * 0.56) {
        canvas.drawCircle(center, r, radarPaint);
      }
    }
    canvas.drawLine(Offset(10, center.dy), Offset(size.width - 10, center.dy), radarPaint);
    canvas.drawLine(Offset(center.dx, 8), Offset(center.dx, size.height - 8), radarPaint);

    // Subtle glowing radial conduits from cluster anchor to outer active nodes
    for (final cluster in clusters) {
      for (final node in cluster.hexNodes) {
        if ((node.center - cluster.anchor).distance < 6) continue;
        canvas.drawLine(
          cluster.anchor,
          node.center,
          Paint()
            ..color = (node.cell.busy ? pal.amber : pal.nervRed).withValues(alpha: pal.isDark ? 0.34 : 0.24)
            ..strokeWidth = node.cell.busy ? 1.4 : 0.9,
        );
      }
    }

    // 2) Outer empty amber slots.
    for (final cluster in clusters) {
      for (final empty in cluster.emptySlots) {
        final path = _roundedHexPath(empty.center, empty.radius - 2.0, cornerFrac: 0.16);
        canvas.drawPath(
          path,
          Paint()
            ..color = pal.amber.withValues(alpha: pal.isDark ? 0.24 : 0.34)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.95,
        );
        canvas.drawPath(
          path,
          Paint()
            ..color = pal.isDark
                ? const Color(0xFF232734).withValues(alpha: 0.45)
                : const Color(0xFFE2E8F0).withValues(alpha: 0.40),
        );
      }
    }

    // 3) Cross-device glowing energy conduits.
    if (clusters.length > 1) {
      for (int i = 1; i < clusters.length; i++) {
        final a = clusters.first.anchor;
        final b = clusters[i].anchor;
        final path = Path()
          ..moveTo(a.dx, a.dy)
          ..lineTo(b.dx, b.dy);
        canvas.drawPath(
          path,
          Paint()
            ..color = pal.amber.withValues(alpha: pal.isDark ? 0.56 : 0.72)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5,
        );
        final pos = Offset.lerp(a, b, (phase + i * 0.27) % 1.0)!;
        canvas.drawCircle(pos, 3.0, Paint()..color = pal.amberGlow);
      }
    }

    // 4) Hex agent nodes with busy water wave fill & crisp status rim.
    for (final cluster in clusters) {
      for (final p in cluster.hexNodes) {
        final path = _roundedHexPath(p.center, p.radius, cornerFrac: 0.20);
        final isSelected = p.cell.id == selectedCellId;
        final isBusy = p.cell.busy;
        final isWaiting = p.cell.waiting || p.cell.asks.isNotEmpty;

        if (isBusy) {
          final pulse = 0.55 + 0.45 * math.sin(phase * math.pi * 2);
          canvas.drawCircle(
            p.center,
            p.radius * 0.95,
            Paint()
              ..color = pal.amber.withValues(alpha: 0.12 + 0.10 * pulse)
              ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9),
          );
        }

        canvas.drawPath(
          path,
          Paint()
            ..color = isBusy ? pal.hexNodeBusyFill : pal.hexNodeFill
            ..style = PaintingStyle.fill,
        );

        if (isBusy) {
          canvas.save();
          canvas.clipPath(path);
          final rect = Rect.fromCircle(center: p.center, radius: p.radius);
          final level = 0.44 + 0.06 * math.sin(phase * math.pi * 2);
          final waterTop = rect.bottom - rect.height * level;
          final wave = Path()..moveTo(rect.left - 4, waterTop);
          for (double x = rect.left - 4; x <= rect.right + 4; x += 4) {
            wave.lineTo(x, waterTop + 2.2 * math.sin((x / 13.0) + phase * math.pi * 4));
          }
          wave
            ..lineTo(rect.right + 4, rect.bottom + 4)
            ..lineTo(rect.left - 4, rect.bottom + 4)
            ..close();
          canvas.drawPath(
            wave,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [pal.amber.withValues(alpha: 0.32), pal.amber.withValues(alpha: 0.52)],
              ).createShader(rect),
          );
          canvas.restore();
        }

        final rimColor = isWaiting
            ? pal.nervRed.withValues(alpha: 0.88)
            : isSelected
            ? pal.accent
            : isBusy
            ? pal.amber.withValues(alpha: 0.92)
            : pal.hexNodeStroke;
        canvas.drawPath(
          path,
          Paint()
            ..color = rimColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = isSelected || isBusy || isWaiting ? 1.8 : 0.95,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _EvaHiveCanvasPainter old) =>
      old.clusters != clusters || old.selectedCellId != selectedCellId || old.pal.isDark != pal.isDark;
}
