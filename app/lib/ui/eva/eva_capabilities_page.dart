import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cost_router.dart';
import '../../eva/eva_memory_store.dart';
import '../../state/eva_ui_state.dart';
import '../../state/models_state.dart';
import '../../state/sessions_state.dart' show currentSessionProvider;
import '../chat/model_sheet.dart' show shortModelName;
import '../common/brief_notice.dart';
import '../features/all_features_page.dart';
import '../features/schedules_page.dart';
import '../features/skills_page.dart';
import '../phone/phone_control_screen.dart';
import '../phone/phone_skills_page.dart';
import '../providers/providers_page.dart';
import '../settings/antigravity_quota_page.dart';
import '../settings/antigravity_risk_guard_page.dart';
import '../settings/appearance/appearance_page.dart';
import '../settings/personalization_page.dart';
import '../settings/settings_screen.dart';
import '../workspace/workspaces_page.dart';
import 'eva_memory_page.dart';
import 'eva_router_page.dart';
import 'eva_theme.dart';
import 'eva_visuals.dart';

/// Top-level Tab 3 「能力」page in EVA 3-Tab shell.
/// Implements the blueprint's 4 crisp liquid-glass capability cards with full
/// P2 local FTS5 memory/KB, phone automation, workspaces/models/cost routing,
/// Antigravity risk guard, and offline EVA visual themes.
class EvaCapabilitiesPage extends ConsumerStatefulWidget {
  const EvaCapabilitiesPage({super.key, this.onOpenDrawer});

  final VoidCallback? onOpenDrawer;

  @override
  ConsumerState<EvaCapabilitiesPage> createState() => _EvaCapabilitiesPageState();
}

class _EvaCapabilitiesPageState extends ConsumerState<EvaCapabilitiesPage> {
  bool _importing = false;

  void _open(Widget page) {
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page)));
  }

  Future<void> _importPack() async {
    if (_importing) return;
    setState(() => _importing = true);
    final messenger = ScaffoldMessenger.maybeOf(context);
    try {
      final res = await ref.read(evaUiProvider.notifier).importEvaPack();
      if (!mounted || res.cancelled) return;
      if (res.ok && res.pack != null) {
        messenger?.showBriefNotice('已装载主题包：${res.pack!.name}');
      } else if (res.error != null) {
        messenger?.showBriefNotice(res.error!);
      }
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(evaUiProvider);
    final mem = ref.watch(evaMemoryProvider);
    final router = ref.watch(evaCostRouterProvider);
    final catalog = ref.watch(currentModelCatalogProvider);
    final t0Model = pickBestT0Model(catalog, pinnedKey: router.pinnedT0Key);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: state.activePack);
    final topPad = MediaQuery.paddingOf(context).top;

    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: EvaSceneBackdrop(state: state, isDark: isDark, dimmed: true),
        ),
        Scaffold(
          backgroundColor: Colors.transparent,
          body: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(16, topPad + 12, 16, 12),
                  child: Row(
                    children: [
                      GestureDetector(
                        onTap: widget.onOpenDrawer ?? () => _open(const SettingsScreen()),
                        child: Container(
                          padding: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: tokens.accentPrimary, width: 1.4),
                          ),
                          child: CircleAvatar(
                            radius: 18,
                            backgroundColor: tokens.surfaceSoft,
                            child: Icon(Icons.tune_rounded, size: 18, color: tokens.accentPrimary),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '能力中心',
                              style: TextStyle(
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                                color: tokens.textPrimary,
                              ),
                            ),
                            Text(
                              '${tokens.codeBadge} · ${state.activePack?.name ?? EvaThemeTokens.characterLabel(state.character)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      const EvaFocusModeButton(),
                      const SizedBox(width: 6),
                      IconButton(
                        tooltip: '全部设置',
                        onPressed: () => _open(const SettingsScreen()),
                        icon: Icon(Icons.settings_outlined, color: tokens.textPrimary, size: 21),
                      ),
                    ],
                  ),
                ),
              ),
              SliverPadding(
                padding: EdgeInsets.fromLTRB(16, 4, 16, MediaQuery.paddingOf(context).bottom + 104),
                sliver: SliverList.list(
                  children: [
                    // Card 1: Local Transparent 3-Layer Memory & SQLite FTS5 KB
                    _CapabilityCard(
                      tokens: tokens,
                      icon: Icons.psychology_outlined,
                      tag: mem.fts5Enabled ? 'MEMORY · FTS5' : 'MEMORY · SQLITE',
                      title: '透明记忆与本地知识库',
                      subtitle:
                          '本地三层记忆（画像/情景/技能）+ 毫秒级 FTS5 文档检索 · 当前已索引 ${mem.totalCount} 条，对话自动关联、随时可查可删',
                      actions: [
                        _CapAction('记忆与知识库', Icons.search_rounded, () => _open(const EvaMemoryPage())),
                        _CapAction('个性化偏好', Icons.badge_outlined, () => _open(const PersonalizationPage())),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Card 2: Phone Skills & Automation
                    _CapabilityCard(
                      tokens: tokens,
                      icon: Icons.smartphone_outlined,
                      tag: 'AUTOMATION',
                      title: '手机技能与自动化',
                      subtitle: '手机操控权限自检、录制回放技能、Agent 技能库与定时自动化任务',
                      actions: [
                        _CapAction('手机操控', Icons.touch_app_outlined, () => _open(const PhoneControlScreen())),
                        _CapAction('手机技能', Icons.bolt_outlined, () => _open(const PhoneSkillsPage())),
                        _CapAction('技能库', Icons.extension_outlined, () {
                          final sid = ref.read(currentSessionProvider);
                          _open(sid != null ? SkillsPage(sessionId: sid) : const AllFeaturesPage());
                        }),
                        _CapAction('定时任务', Icons.schedule_outlined, () => _open(const SchedulesPage())),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Card 3: Workspaces, Models, Cost Routing & Antigravity Risk Guard
                    _CapabilityCard(
                      tokens: tokens,
                      icon: Icons.hub_outlined,
                      tag: 'MODELS · ROUTING · GUARD',
                      title: '工作区、成本路由与守护中心',
                      subtitle: router.enabled && t0Model != null
                          ? 'T0 省流路由已就绪（${shortModelName(t0Model.name)}）· Antigravity 红线门禁与配额守护'
                          : '项目工作区、多后端模型与成本路由、Antigravity 红线门禁与手动配额查询',
                      actions: [
                        _CapAction('工作区', Icons.folder_outlined, () => _open(const WorkspacesPage())),
                        _CapAction('模型渠道', Icons.model_training_outlined, () => _open(const ProvidersPage())),
                        _CapAction('成本路由', Icons.route_outlined, () => _open(const EvaRouterPage())),
                        _CapAction('风控红线', Icons.shield_outlined, () => _open(const AntigravityRiskGuardPage())),
                        _CapAction('查配额', Icons.speed_outlined, () => _open(const AntigravityQuotaPage())),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Card 4: EVA Visual Themes & Local Theme Packs
                    _CapabilityCard(
                      tokens: tokens,
                      icon: Icons.palette_outlined,
                      tag: 'EVA VISUAL',
                      title: 'EVA 视觉主题与本地主题包',
                      subtitle: state.activePack != null
                          ? '当前装载：${state.activePack!.name}（${state.activePack!.assetSummary}）'
                          : '内置明日香 / 绫波丽 / NERV 三套全色板主题，支持导入本地 .evapack 或一键切回标准 UI',
                      footer: Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Row(
                          children: [
                            for (final (i, c) in EvaCharacter.values.indexed) ...[
                              if (i > 0) const SizedBox(width: 8),
                              Expanded(
                                child: EvaCharacterPreviewCard(
                                  character: c,
                                  selected: state.activePack == null && state.character == c,
                                  isDark: isDark,
                                  onTap: () => unawaited(ref.read(evaUiProvider.notifier).setCharacter(c)),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      actions: [
                        _CapAction(
                          _importing ? '解包中…' : '导入 .evapack',
                          Icons.inventory_2_outlined,
                          _importing ? null : () => unawaited(_importPack()),
                        ),
                        _CapAction('外观与图标', Icons.tune_outlined, () => _open(const AppearancePage())),
                        _CapAction(
                          '切回标准 UI',
                          Icons.layers_clear_outlined,
                          () => unawaited(ref.read(evaUiProvider.notifier).setMode(EvaUiMode.standard)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _CapAction {
  const _CapAction(this.label, this.icon, this.onTap);

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
}

class _CapabilityCard extends StatelessWidget {
  const _CapabilityCard({
    required this.tokens,
    required this.icon,
    required this.tag,
    required this.title,
    required this.subtitle,
    required this.actions,
    this.footer,
  });

  final EvaThemeTokens tokens;
  final IconData icon;
  final String tag;
  final String title;
  final String subtitle;
  final List<_CapAction> actions;
  final Widget? footer;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: tokens.glassFill,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: tokens.rimStart, width: 0.9),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.20 : 0.12),
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon, size: 20, color: tokens.accentPrimary),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        tag,
                        style: TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.8,
                          color: tokens.accentPrimary,
                        ),
                      ),
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w700, color: tokens.textPrimary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              subtitle,
              style: TextStyle(fontSize: 12.5, height: 1.4, color: tokens.textSecondary),
            ),
            ?footer,
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final a in actions)
                  Material(
                    type: MaterialType.transparency,
                    child: InkWell(
                      onTap: a.onTap,
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                        decoration: BoxDecoration(
                          color: tokens.surfaceSoft,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: tokens.hairline, width: 0.75),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(a.icon, size: 15, color: tokens.accentPrimary),
                            const SizedBox(width: 6),
                            Text(
                              a.label,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: tokens.textPrimary),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
