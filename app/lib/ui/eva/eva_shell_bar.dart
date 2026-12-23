import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/session_attention_state.dart';
import 'eva_theme.dart';

/// Compact 3-Tab liquid-glass bottom bar (会话 / 蜂巢 / 能力) for EVA mode.
/// Sits cleanly beneath the page body so it NEVER overlaps the chat composer,
/// hides automatically while the keyboard is open, and vanishes completely in
/// Standard UI mode.
class EvaShellBar extends ConsumerWidget {
  const EvaShellBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!evaUiBuild) return const SizedBox.shrink();
    final state = ref.watch(evaUiProvider);
    if (!state.isEva) return const SizedBox.shrink();
    // Never fight the soft keyboard or landscape typing mode.
    if (MediaQuery.viewInsetsOf(context).bottom > 0) return const SizedBox.shrink();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(state.character, isDark: isDark, pack: state.activePack);
    final chatPending = ref.watch(pendingInteractionsProvider.select((m) => m.length));
    final hiveAsks = ref.watch(hiveProvider.select((m) => m.rooms.where((r) => r.question != null).length));
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: tokens.glassFill,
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
                label: '会话',
                badgeCount: chatPending,
                selected: state.activeTab == EvaShellTab.chat,
                onTap: () {
                  Feel.tick();
                  ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
                },
              ),
              _TabItem(
                tokens: tokens,
                icon: Icons.hive_outlined,
                activeIcon: Icons.hive_rounded,
                label: '蜂巢',
                badgeCount: hiveAsks,
                selected: state.activeTab == EvaShellTab.hive,
                onTap: () {
                  Feel.tick();
                  ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive);
                },
              ),
              _TabItem(
                tokens: tokens,
                icon: Icons.grid_view_outlined,
                activeIcon: Icons.grid_view_rounded,
                label: '能力',
                selected: state.activeTab == EvaShellTab.capabilities,
                onTap: () {
                  Feel.tick();
                  ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.capabilities);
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
            borderRadius: BorderRadius.circular(14),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              padding: const EdgeInsets.symmetric(vertical: 6),
              decoration: BoxDecoration(
                color: selected ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.16 : 0.10) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Icon(selected ? activeIcon : icon, size: 20, color: color),
                      if (badgeCount > 0)
                        Positioned(
                          right: -8,
                          top: -4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: tokens.semanticWarning,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Text(
                              badgeCount > 9 ? '9+' : '$badgeCount',
                              textScaler: TextScaler.noScaling,
                              style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Colors.black),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: color,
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
