import 'dart:async';

import 'package:dsh_client/dsh_client.dart' show ModelInfo;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../eva/eva_cost_router.dart';
import '../../state/models_state.dart';
import '../chat/model_sheet.dart' show shortModelName;
import '../settings/settings_widgets.dart';
import '../shell/page_frame.dart';

/// P2 Cost-aware T0 model routing & smart context compaction settings page.
class EvaRouterPage extends ConsumerWidget {
  const EvaRouterPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(evaCostRouterProvider);
    final controller = ref.read(evaCostRouterProvider.notifier);
    final catalog = ref.watch(currentModelCatalogProvider);
    final bestT0 = pickBestT0Model(catalog, pinnedKey: router.pinnedT0Key);
    final allModels = <ModelInfo>[
      if (catalog != null)
        for (final g in catalog.groups) ...g.models,
    ];
    final pct = (router.compactThreshold * 100).round();

    return AppPage.list(
      title: '成本感知路由与智能压缩',
      subtitle: Text(
        'T0 廉价/免费模型优先承接起标题、摘要与压缩，保护旗舰模型与 Antigravity 单并发配额',
        style: Theme.of(context).textTheme.bodySmall,
      ),
      children: [
        SettingsSection(
          title: '智能省流策略',
          children: [
            SettingsSwitchTile(
              icon: Icons.route_outlined,
              title: '开启成本感知路由',
              subtitle: '自动识别免费/低价 T0 模型承接轻量辅助与压缩任务（已累计省流 ${router.savedFlagshipCalls} 次）',
              value: router.enabled,
              onChanged: (v) => unawaited(controller.setEnabled(v)),
            ),
            SettingsSwitchTile(
              icon: Icons.compress_rounded,
              title: '高上下文一键智能压缩提醒',
              subtitle: '当对话上下文占用达到 $pct% 时，在输入区上方显示一键 /compact 压缩入口',
              value: router.autoCompactPrompt,
              onChanged: (v) => unawaited(controller.setAutoCompactPrompt(v)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('压缩提醒阈值：$pct%', style: Theme.of(context).textTheme.bodySmall),
                  Slider(
                    value: router.compactThreshold,
                    min: 0.50,
                    max: 0.90,
                    divisions: 8,
                    label: '$pct%',
                    onChanged: (v) => unawaited(controller.setCompactThreshold(v)),
                  ),
                ],
              ),
            ),
          ],
        ),
        SettingsSection(
          title: 'T0 辅助模型选择',
          children: [
            SettingsTile(
              icon: Icons.auto_fix_high_outlined,
              title: '当前命中的 T0 模型',
              subtitle: bestT0 == null
                  ? '连接模型渠道后自动匹配免费/低价模型'
                  : '${shortModelName(bestT0.name)}（${classifyModelTier(bestT0).label} · ${bestT0.provider}）',
              value: Text(router.pinnedT0Key == null ? '自动优选' : '手动指定'),
              onTap: router.pinnedT0Key == null ? null : () => unawaited(controller.setPinnedT0(null)),
            ),
            if (allModels.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ChoiceChip(
                      label: const Text('自动优选'),
                      selected: router.pinnedT0Key == null,
                      onSelected: (_) => unawaited(controller.setPinnedT0(null)),
                    ),
                    for (final m in allModels.where((m) => classifyModelTier(m).rank <= 2).take(8))
                      ChoiceChip(
                        label: Text('${shortModelName(m.name)} · ${classifyModelTier(m).label}'),
                        selected: router.pinnedT0Key == '${m.provider}\u0000${m.id}',
                        onSelected: (_) => unawaited(controller.setPinnedT0(m)),
                      ),
                  ],
                ),
              ),
          ],
        ),
      ],
    );
  }
}
