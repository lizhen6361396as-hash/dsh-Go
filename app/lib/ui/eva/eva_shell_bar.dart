import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/session_attention_state.dart';
import 'eva_theme.dart';

/// Compact 2-Tab bottom bar (`01 对话` / `02 指挥部`) for EVA mode fallback shells.
/// Strictly removes the 3rd `能力` tab and hides automatically when soft keyboard opens.
class EvaShellBar extends ConsumerWidget {
  const EvaShellBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final state = ref.watch(evaUiProvider);
    if (!state.isEva) return const SizedBox.shrink();
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: state.activePack);
    final chatPending = ref.watch(pendingInteractionsProvider.select((m) => m.length));
    final hiveAsks = ref.watch(hiveProvider.select((m) => m.rooms.where((r) => r.question != null).length));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.canvasBg,
          border: Border(top: BorderSide(color: tokens.hairline, width: 0.75)),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(12, 6, 12, bottomInset > 0 ? bottomInset : 8),
          child: Row(
            children: [
              _TabItem(
                tokens: tokens,
                icon: Icons.chat_bubble_outline_rounded,
                activeIcon: Icons.chat_bubble_rounded,
                label: '01 对话',
                badgeCount: chatPending,
                selected: state.activeTab != EvaShellTab.hive,
                onTap: () {
                  Feel.tick();
                  ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
                },
              ),
              _TabItem(
                tokens: tokens,
                icon: Icons.hexagon_outlined,
                activeIcon: Icons.hexagon_rounded,
                label: '02 指挥部',
                badgeCount: hiveAsks,
                selected: state.activeTab == EvaShellTab.hive,
                onTap: () {
                  Feel.tick();
                  ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TabItem extends StatelessWidget {
  const _TabItem({
    required this.tokens,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
  });

  final EvaThemeTokens tokens;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final color = selected ? tokens.accentPrimary : tokens.textSecondary;
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: badgeCount > 0 ? '$label，$badgeCount 项待处理' : label,
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: selected ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.16 : 0.10) : Colors.transparent,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(selected ? activeIcon : icon, size: 18, color: color),
                  const SizedBox(width: 6),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                      color: color,
                    ),
                  ),
                  if (badgeCount > 0) ...[
                    const SizedBox(width: 5),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                      color: tokens.accentPrimary,
                      child: Text(
                        badgeCount > 9 ? '9+' : '$badgeCount',
                        textScaler: TextScaler.noScaling,
                        style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
