import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/agent_backend_state.dart';
import '../../state/agent_known_state.dart';
import '../../state/connection_state.dart';
import '../../state/engine_control.dart';
import '../../state/sessions_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../hive/new_room_sheet.dart';
import '../hive/room_page.dart';
import '../remote/agent_sign_in_page.dart';
import 'eva_console_widgets.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Opens the unified Combat Cores (`02 作战核心`) picker & quick-launch bottom sheet.
/// Lets the user start a new 1v1 chat with DSH/DeepSeek or any configured external Combat Core
/// (Antigravity / Claude / Codex / OpenCode), sign in to unauthenticated cores, or launch a
/// `NERV 指挥部` collaboration room.
Future<void> showEvaCombatCoresSheet(
  BuildContext context,
  WidgetRef ref, {
  required EvaThemeTokens tokens,
}) async {
  Feel.tick();
  final container = ProviderScope.containerOf(context, listen: false);
  final nav = Navigator.of(context);
  final agents = ref.read(knownAgentsProvider);
  final connected = ref.read(activeConnectionProvider).value != null;

  void openDshNewChat() {
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(null));
    ref.read(currentSessionProvider.notifier).select(null);
    unawaited(
      nav.push(
        CupertinoPageRoute<void>(
          builder: (ctx) => ChatScreen(
            back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  void openAgentCore(KnownAgent agent) {
    if (agent.signInMissing) {
      unawaited(nav.push(AgentSignInPage.route(agent.id, choose: true)));
      return;
    }
    unawaited(ref.read(agentBackendChoiceProvider.notifier).select(agent.id));
    unawaited(ref.read(agentChatProvider.notifier).newChat());
    unawaited(
      nav.push(
        CupertinoPageRoute<void>(
          builder: (ctx) => AgentChatScreen(
            back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()),
          ),
        ),
      ),
    );
  }

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) {
      final bottomPad = MediaQuery.paddingOf(ctx).bottom;
      return Container(
        decoration: BoxDecoration(
          color: tokens.isDark ? const Color(0xFF10131C) : const Color(0xFFF6F5F0),
          border: Border(top: BorderSide(color: tokens.accentPrimary, width: 1.5)),
        ),
        padding: EdgeInsets.fromLTRB(18, 14, 18, bottomPad + 16),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    '02',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w900,
                      color: tokens.accentPrimary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '作战核心 · 发起新任务',
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: tokens.textPrimary),
                  ),
                  const Spacer(),
                  EvaHazardStripe(width: 34, height: 9, color: tokens.accentPrimary),
                ],
              ),
              const SizedBox(height: 12),

              if (!connected)
                Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: tokens.semanticWarning.withValues(alpha: tokens.isDark ? 0.16 : 0.10),
                    border: Border.all(color: tokens.semanticWarning.withValues(alpha: 0.45), width: 0.8),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.power_settings_new_rounded, size: 17, color: tokens.semanticWarning),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '本机核心引擎未启动，启动后将自动发现全部已安装作战核心',
                          style: TextStyle(fontSize: 12, color: tokens.textPrimary),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          Navigator.of(ctx).pop();
                          unawaited(EngineControl.ensureStarted(container));
                        },
                        child: const Text('启动'),
                      ),
                    ],
                  ),
                ),

              // 1) Primary built-in DSH / DeepSeek Core
              _CoreTile(
                tokens: tokens,
                icon: EvaModelBrandIcon(kind: 'deepseek', size: 28, showBg: false, isDark: tokens.isDark),
                title: 'DeepSeek / DSH 主核心',
                subtitle: '内置全功能 Agent · 透明记忆 · 手机技能与多模型渠道',
                statusText: connected ? '就绪' : '待启动',
                statusColor: connected ? tokens.semanticSuccess : tokens.semanticWarning,
                onTap: () {
                  Navigator.of(ctx).pop();
                  openDshNewChat();
                },
              ),

              // 2) Live discovered External Combat Cores (Antigravity / Claude / Codex / OpenCode)
              for (final agent in agents) ...[
                Divider(height: 1, thickness: 0.55, color: tokens.hairline),
                _CoreTile(
                  tokens: tokens,
                  icon: EvaModelBrandIcon(kind: agent.id, size: 28, showBg: false, isDark: tokens.isDark),
                  title: agent.label,
                  subtitle: agent.signInMissing
                      ? '需要登录账号以接入本机 ${agent.label} 核心'
                      : (agent.id == 'acp:agy'
                            ? 'Antigravity 作战核心 · 已受 Clash 门禁与并发保护'
                            : '直连本机 ${agent.label} 独立会话'),
                  statusText: agent.signInMissing ? '需登录' : '就绪',
                  statusColor: agent.signInMissing ? tokens.semanticWarning : tokens.semanticSuccess,
                  onTap: () {
                    Navigator.of(ctx).pop();
                    openAgentCore(agent);
                  },
                ),
              ],

              const SizedBox(height: 12),
              Divider(height: 1, thickness: 0.8, color: tokens.hairline),
              const SizedBox(height: 10),

              // 3) Launch NERV Command Center (Hive Collaboration Room)
              InkWell(
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final id = await showNewRoomSheet(context);
                  if (context.mounted && id != null) {
                    unawaited(nav.push(RoomPage.route(id)));
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                  decoration: BoxDecoration(
                    color: tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.16 : 0.08),
                    border: Border.all(color: tokens.accentPrimary.withValues(alpha: 0.42), width: 0.9),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.hexagon_outlined, size: 20, color: tokens.accentPrimary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '新建 NERV 指挥部协作群',
                              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: tokens.textPrimary),
                            ),
                            Text(
                              '拉取多个作战核心并行评审方案、编码审查（与单聊彻底隔断）',
                              style: TextStyle(fontSize: 11.2, color: tokens.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.chevron_right_rounded, size: 18, color: tokens.accentPrimary),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}

class _CoreTile extends StatelessWidget {
  const _CoreTile({
    required this.tokens,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.statusText,
    required this.statusColor,
    required this.onTap,
  });

  final EvaThemeTokens tokens;
  final Widget icon;
  final String title;
  final String subtitle;
  final String statusText;
  final Color statusColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 2),
        child: Row(
          children: [
            icon,
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: tokens.textPrimary)),
                  const SizedBox(height: 1.5),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 11.5, color: tokens.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
              decoration: BoxDecoration(
                color: statusColor.withValues(alpha: tokens.isDark ? 0.18 : 0.11),
                border: Border.all(color: statusColor.withValues(alpha: 0.45), width: 0.7),
              ),
              child: Text(
                statusText,
                style: TextStyle(fontSize: 10.2, fontWeight: FontWeight.w700, color: statusColor),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
