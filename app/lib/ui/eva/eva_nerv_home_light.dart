import 'package:flutter/material.dart';

import '../../state/eva_ui_state.dart';
import 'eva_console_widgets.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Light Mode: `NERV ARCHIVE` Museum-Editorial Full-Viewport Home matching
/// `eva-true-nerv-design-system.jpg` middle phone millimeter for millimeter:
/// - Upper ~50%: Full uncropped canon-plugsuit gold-sun artwork with pure `#F6F5F0` top margin
///   so Asuka & Rei's heads stay 100% clear of status bar / Dynamic Island, balanced by
///   `NERV // ARCHIVE ////` (top-left) and the crimson `NERV` leaf seal (top-right, opens Drawer).
/// - Middle ~24%: Textured vermilion `01 终端对话` poster block with real `EvaMatisse` Black CJK Serif.
/// - Lower ~21%: Pure typographic Swiss hairline 2-column `02 作战核心 | 03 NERV 指挥部` with `EvaMatisse`.
/// - Footer 42dp: Flush `//// 记忆库 · 风控守护 · 设置` rail — ZERO dead bottom whitespace.
class EvaNervArchiveLightHome extends StatelessWidget {
  const EvaNervArchiveLightHome({
    super.key,
    required this.eva,
    required this.tokens,
    required this.themeMode,
    required this.connected,
    required this.totalSingleChats,
    required this.coresCount,
    required this.hivePending,
    required this.themeTooltip,
    required this.onToggleTheme,
    required this.onOpenDrawer,
    required this.onOpenChats,
    required this.onOpenSearch,
    required this.onOpenHive,
    required this.onOpenCores,
    required this.onOpenGuard,
    required this.onOpenMemory,
  });

  final EvaUiState eva;
  final EvaThemeTokens tokens;
  final ThemeMode themeMode;
  final bool connected;
  final int totalSingleChats;
  final int coresCount;
  final int hivePending;
  final String themeTooltip;
  final VoidCallback onToggleTheme;
  final VoidCallback onOpenDrawer;
  final VoidCallback onOpenChats;
  final VoidCallback onOpenSearch;
  final VoidCallback onOpenHive;
  final VoidCallback onOpenCores;
  final VoidCallback onOpenGuard;
  final VoidCallback onOpenMemory;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final (heroImg, heroAlign) = evaHeroBannerProvider(eva, isDark: false, cacheWidth: 1080);

    return ColoredBox(
      color: tokens.canvasBg,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final useScroll = constraints.maxHeight < 560;
          final body = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1) Upper ~50%: Full-Bleed Uncropped Gallery Hero + Top-Right NERV Leaf Emblem
              Expanded(
                flex: 50,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (eva.effectiveShowScene)
                      Image(
                        image: heroImg,
                        fit: BoxFit.cover,
                        alignment: heroAlign,
                        gaplessPlayback: true,
                        errorBuilder: (_, _, _) => ColoredBox(color: tokens.canvasBg),
                      )
                    else
                      ColoredBox(color: tokens.canvasBg),

                    // Gentle archival top blend so status bar stays razor-clean
                    Positioned(
                      left: 0,
                      right: 0,
                      top: 0,
                      height: topPad + 38,
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                tokens.canvasBg.withValues(alpha: 0.90),
                                tokens.canvasBg.withValues(alpha: 0.32),
                                Colors.transparent,
                              ],
                              stops: const [0.0, 0.55, 1.0],
                            ),
                          ),
                        ),
                      ),
                    ),

                    // Top-Left Editorial Stamp + Subtle Light/Dark Switch
                    Positioned(
                      left: 16,
                      top: topPad + 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'NERV // ARCHIVE',
                            style: TextStyle(
                              fontFamily: 'EvaMatisse',
                              fontSize: 12.2,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.9,
                              color: tokens.textPrimary,
                            ),
                          ),
                          const SizedBox(width: 6),
                          EvaHazardStripe(width: 24, height: 8.5, color: tokens.accentPrimary),
                          const SizedBox(width: 6),
                          Tooltip(
                            message: themeTooltip,
                            child: InkResponse(
                              onTap: onToggleTheme,
                              radius: 16,
                              child: Padding(
                                padding: const EdgeInsets.all(4),
                                child: Icon(
                                  Icons.dark_mode_outlined,
                                  size: 16,
                                  color: tokens.textPrimary.withValues(alpha: 0.65),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Top-Right Iconic Crimson NERV Fig-Leaf Seal (tap -> Command Drawer & Settings!)
                    Positioned(
                      right: 10,
                      top: topPad - 2,
                      child: Tooltip(
                        message: '打开指挥抽屉与设置',
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: onOpenDrawer,
                          child: SizedBox(
                            width: 68,
                            height: 68,
                            child: Image.asset(
                              'assets/eva/nerv-emblem.png',
                              fit: BoxFit.contain,
                              filterQuality: FilterQuality.medium,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => Icon(Icons.tune_rounded, size: 20, color: tokens.accentPrimary),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // 2) Middle ~24%: Textured Archival Vermilion Poster Block (`01 终端对话`)
              Expanded(
                flex: 24,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    onTap: onOpenChats,
                    child: CustomPaint(
                      painter: const _VermilionPosterPainter(),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            alignment: Alignment.centerLeft,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Transform.scale(
                                  scaleX: 0.88,
                                  alignment: Alignment.centerLeft,
                                  child: const Text(
                                    '01',
                                    style: TextStyle(
                                      fontFamily: 'EvaMatisse',
                                      fontSize: 60,
                                      fontWeight: FontWeight.w900,
                                      height: 1.0,
                                      letterSpacing: -1.6,
                                      color: Colors.white,
                                      fontFeatures: [FontFeature.tabularFigures()],
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    const Text(
                                      '终端对话',
                                      style: TextStyle(
                                        fontFamily: 'EvaMatisse',
                                        fontSize: 27,
                                        fontWeight: FontWeight.w900,
                                        height: 1.05,
                                        letterSpacing: 1.2,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 4),
                                      child: EvaHazardStripe(
                                        width: 24,
                                        height: 8.5,
                                        color: Colors.white.withValues(alpha: 0.38),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  totalSingleChats > 0
                                      ? '与指挥系统进行对话 · 共 $totalSingleChats 条单聊'
                                      : (connected ? '与指挥系统进行对话' : '点击进入终端对话 · 引擎待命中'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11.8,
                                    letterSpacing: 0.3,
                                    color: Colors.white.withValues(alpha: 0.86),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              // 3) Lower ~21%: Pure Typographic Swiss Hairline 2-Column (`02 作战核心 | 03 NERV 指挥部`)
              Expanded(
                flex: 21,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: _LightArchiveCell(
                        number: '02',
                        title: '作战核心',
                        subtitle: '$coresCount 路模型核心\n查看作战状态与方案',
                        tokens: tokens,
                        onTap: onOpenCores,
                      ),
                    ),
                    VerticalDivider(width: 1, thickness: 0.85, color: tokens.hairline),
                    Expanded(
                      child: _LightArchiveCell(
                        number: '03',
                        title: 'NERV 指挥部',
                        subtitle: hivePending > 0 ? '$hivePending 项协作待拍板\n进入多模型指挥部' : '多模型并行协作\n获取更多权限与情报',
                        badge: hivePending,
                        tokens: tokens,
                        onTap: onOpenHive,
                      ),
                    ),
                  ],
                ),
              ),

              Divider(height: 1, thickness: 0.85, color: tokens.hairline),

              // 4) Flush Bottom Editorial Micro-Rail (ZERO dead whitespace!)
              SizedBox(
                height: 42,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: EvaHomeMicroRail(
                    tokens: tokens,
                    showHazardPrefix: true,
                    onMemory: onOpenMemory,
                    onGuard: onOpenGuard,
                    onSettings: onOpenDrawer,
                  ),
                ),
              ),
            ],
          );

          if (!useScroll) return body;
          return SingleChildScrollView(
            child: SizedBox(height: 640, child: body),
          );
        },
      ),
    );
  }
}

/// Renders rich museum-poster vermilion gradient + subtle architectural diagonal
/// hatching & technical calibration lines (zero plastic flat-red look; 0 FPS static).
class _VermilionPosterPainter extends CustomPainter {
  const _VermilionPosterPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    // Deep archival vermilion gradient
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFD2201A), Color(0xFFC11914), Color(0xFFA91410)],
          stops: [0.0, 0.55, 1.0],
        ).createShader(rect),
    );

    // Subtle luminous paper highlight wash on upper-right
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(0.68, -0.55),
          radius: 0.95,
          colors: [Colors.white.withValues(alpha: 0.10), Colors.transparent],
        ).createShader(rect),
    );

    // Subtle right-side geometric diagonal poster hatching (like museum print)
    canvas.save();
    canvas.clipRect(Rect.fromLTWH(size.width * 0.68, 0, size.width * 0.32, size.height));
    final hatch = Paint()
      ..color = Colors.white.withValues(alpha: 0.055)
      ..strokeWidth = 7.0;
    for (double x = size.width * 0.62; x < size.width + size.height; x += 17) {
      canvas.drawLine(Offset(x, 0), Offset(x - size.height * 0.65, size.height), hatch);
    }
    canvas.restore();

    // Ultra-fine top/bottom print hairlines
    canvas.drawLine(
      Offset.zero,
      Offset(size.width, 0),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.12)
        ..strokeWidth = 0.7,
    );
    canvas.drawLine(
      Offset(0, size.height - 0.5),
      Offset(size.width, size.height - 0.5),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.16)
        ..strokeWidth = 0.8,
    );
  }

  @override
  bool shouldRepaint(covariant _VermilionPosterPainter old) => false;
}

class _LightArchiveCell extends StatelessWidget {
  const _LightArchiveCell({
    required this.number,
    required this.title,
    required this.subtitle,
    required this.tokens,
    required this.onTap,
    this.badge = 0,
  });

  final String number;
  final String title;
  final String subtitle;
  final EvaThemeTokens tokens;
  final VoidCallback onTap;
  final int badge;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(18, 12, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Transform.scale(
                    scaleX: 0.88,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      number,
                      style: TextStyle(
                        fontFamily: 'EvaMatisse',
                        fontSize: 42,
                        fontWeight: FontWeight.w900,
                        height: 1.0,
                        letterSpacing: -1.0,
                        color: tokens.textPrimary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  const Spacer(),
                  if (badge > 0)
                    Container(
                      width: 20,
                      height: 20,
                      color: tokens.accentPrimary,
                      alignment: Alignment.center,
                      child: Text(
                        badge > 9 ? '9+' : '$badge',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'EvaMatisse',
                  fontSize: 17.5,
                  fontWeight: FontWeight.w900,
                  letterSpacing: 0.4,
                  color: tokens.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                subtitle,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 11.2, height: 1.40, color: tokens.textSecondary),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Shared clean bottom rail for both Dark and Light NERV homes (`记忆库 · 风控守护 · 设置`, ZERO `工作区`).
class EvaHomeMicroRail extends StatelessWidget {
  const EvaHomeMicroRail({
    super.key,
    required this.tokens,
    required this.onMemory,
    required this.onGuard,
    required this.onSettings,
    this.showHazardPrefix = false,
  });

  final EvaThemeTokens tokens;
  final VoidCallback onMemory;
  final VoidCallback onGuard;
  final VoidCallback onSettings;
  final bool showHazardPrefix;

  @override
  Widget build(BuildContext context) {
    Widget item(String label, VoidCallback onTap) => InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Text(
          label,
          style: TextStyle(
            fontFamily: 'EvaMatisse',
            fontSize: 12.2,
            fontWeight: FontWeight.w700,
            color: tokens.textPrimary.withValues(alpha: 0.86),
          ),
        ),
      ),
    );

    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (showHazardPrefix) ...[
          EvaHazardStripe(width: 32, height: 8.5, color: tokens.accentPrimary),
          const SizedBox(width: 10),
        ],
        item('记忆库', onMemory),
        Text('·', style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w800)),
        item('风控守护', onGuard),
        Text('·', style: TextStyle(color: tokens.textMuted, fontWeight: FontWeight.w800)),
        item('设置', onSettings),
      ],
    );
  }
}
