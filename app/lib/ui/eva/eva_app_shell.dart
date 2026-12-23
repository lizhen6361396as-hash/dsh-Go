import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/session_attention_state.dart';
import 'eva_capabilities_page.dart';
import 'eva_command_drawer.dart';
import 'eva_hive_tab.dart';
import 'eva_inbox_tab.dart';
import 'eva_liquid_glass.dart';
import 'eva_theme.dart';

/// Top-level Unit-03 Floating Liquid-Glass 3-Tab Shell for EVA Agent.
/// Replaces DSH Go's raw chat-first mobile shell while keeping 100% of DSH Go's
/// background hosts, runtime engine, and full-featured conversation screens.
class EvaAppShell extends ConsumerStatefulWidget {
  const EvaAppShell({super.key});

  @override
  ConsumerState<EvaAppShell> createState() => _EvaAppShellState();
}

class _EvaAppShellState extends ConsumerState<EvaAppShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  void _openDrawer() {
    Feel.tick();
    _scaffoldKey.currentState?.openDrawer();
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final tabIndex = switch (eva.activeTab) {
      EvaShellTab.chat => 0,
      EvaShellTab.hive => 1,
      EvaShellTab.capabilities => 2,
    };
    final chatPending = ref.watch(pendingInteractionsProvider.select((m) => m.length));
    final hivePending = ref.watch(hiveProvider.select((m) => m.rooms.where((r) => r.question != null).length));
    final bottomPad = MediaQuery.paddingOf(context).bottom;
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
          Navigator.of(context).pop();
          return;
        }
        if (eva.activeTab != EvaShellTab.chat) {
          ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
          return;
        }
        unawaited(SystemNavigator.pop());
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: eva.isStandard ? (isDark ? const Color(0xFF0B0F17) : const Color(0xFFF6F8FC)) : tokens.canvasBg,
        drawerEdgeDragWidth: 44,
        drawer: const EvaCommandDrawer(),
        body: Stack(
          fit: StackFit.expand,
          children: [
            IndexedStack(
              index: tabIndex,
              children: [
                TickerMode(
                  enabled: tabIndex == 0,
                  child: EvaInboxTab(onOpenDrawer: _openDrawer),
                ),
                TickerMode(
                  enabled: tabIndex == 1,
                  child: EvaHiveTab(onOpenDrawer: _openDrawer),
                ),
                TickerMode(
                  enabled: tabIndex == 2,
                  child: EvaCapabilitiesPage(onOpenDrawer: _openDrawer),
                ),
              ],
            ),

            // Unit-03 Centered Floating Liquid-Glass Capsule Island
            if (!keyboardOpen)
              Positioned(
                left: 0,
                right: 0,
                bottom: (bottomPad > 0 ? bottomPad : 10) + 10,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 306),
                    child: EvaLiquidGlass(
                      isDark: isDark,
                      tint: eva.isStandard
                          ? (isDark
                                ? const Color(0xFF131A27).withValues(alpha: 0.94)
                                : const Color(0xFFFFFFFF).withValues(alpha: 0.96))
                          : tokens.glassFill,
                      borderRadius: BorderRadius.circular(30),
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
                      child: Row(
                        children: [
                          _IslandTab(
                            tokens: tokens,
                            icon: Icons.chat_bubble_outline_rounded,
                            activeIcon: Icons.chat_bubble_rounded,
                            label: '消息',
                            badge: chatPending,
                            active: tabIndex == 0,
                            onTap: () {
                              Feel.tick();
                              ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
                            },
                          ),
                          _IslandTab(
                            tokens: tokens,
                            icon: eva.isEva ? Icons.hexagon_outlined : Icons.hub_outlined,
                            activeIcon: eva.isEva ? Icons.hexagon_rounded : Icons.hub_rounded,
                            label: eva.isEva ? '指挥部' : '协作',
                            badge: hivePending,
                            active: tabIndex == 1,
                            onTap: () {
                              Feel.tick();
                              ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive);
                            },
                          ),
                          _IslandTab(
                            tokens: tokens,
                            icon: Icons.grid_view_outlined,
                            activeIcon: Icons.grid_view_rounded,
                            label: '能力',
                            badge: 0,
                            active: tabIndex == 2,
                            onTap: () {
                              Feel.tick();
                              ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.capabilities);
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _IslandTab extends StatelessWidget {
  const _IslandTab({
    required this.tokens,
    required this.icon,
    required this.activeIcon,
    required this.label,
    required this.badge,
    required this.active,
    required this.onTap,
  });

  final EvaThemeTokens tokens;
  final IconData icon;
  final IconData activeIcon;
  final String label;
  final int badge;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fg = active ? tokens.accentPrimary : tokens.textSecondary;
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          padding: const EdgeInsets.symmetric(vertical: 7.5),
          decoration: BoxDecoration(
            color: active ? tokens.accentPrimary.withValues(alpha: tokens.isDark ? 0.22 : 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(24),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Stack(
                clipBehavior: Clip.none,
                children: [
                  Icon(active ? activeIcon : icon, size: 18.5, color: fg),
                  if (badge > 0)
                    Positioned(
                      right: -7,
                      top: -5,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                        constraints: const BoxConstraints(minWidth: 15, minHeight: 15),
                        decoration: BoxDecoration(
                          color: tokens.semanticDanger,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          badge > 99 ? '99+' : '$badge',
                          style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(width: 5),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.2,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
