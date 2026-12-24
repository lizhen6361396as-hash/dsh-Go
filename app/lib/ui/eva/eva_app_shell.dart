import 'dart:async';

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../feel/feel.dart';
import '../../state/agent_backend_state.dart';
import '../../state/eva_ui_state.dart';
import '../../state/hive_state.dart';
import '../../state/session_attention_state.dart';
import '../chat/agent_chat_screen.dart';
import '../chat/chat_screen.dart';
import '../theme/motion.dart';
import 'eva_agent_switch_page.dart';
import 'eva_bottom_dock.dart';
import 'eva_combat_cores_sheet.dart';
import 'eva_command_drawer.dart';
import 'eva_hive_tab.dart';
import 'eva_inbox_tab.dart';
import 'eva_nerv_home.dart';
import 'eva_theme.dart';

/// Top-level NERV Dual-Mode 2-Tab Shell (`01 对话` + hexagonal `+` + `02 指挥部`).
/// - Strictly removes the 3rd `能力` tab.
/// - Strictly isolates 1v1 single chats (`EvaInboxTab`) from `NERV 指挥部` (`EvaHiveTab`).
/// - In EVA mode, `01 对话` starts on the museum-grade `EvaNervHomeScreen` (auto-adapting
///   Light `NERV ARCHIVE` & Dark `NERV COMMAND`) with 1-tap transition to `EvaInboxTab`.
/// - In Compact Wallpaper-Free mode (`isStandard`), lands directly on `EvaInboxTab`.
class EvaAppShell extends ConsumerStatefulWidget {
  const EvaAppShell({super.key, this.revealChatSignal});

  /// Incremented by [HomeShell] when a notification tap or system shortcut requests
  /// revealing the active conversation over the home shell.
  final ValueListenable<int>? revealChatSignal;

  @override
  ConsumerState<EvaAppShell> createState() => _EvaAppShellState();
}

class _EvaAppShellState extends ConsumerState<EvaAppShell> {
  final _scaffoldKey = GlobalKey<ScaffoldState>();

  /// When in EVA mode inside Tab 0 (`01 对话`), toggles between `EvaNervHomeScreen`
  /// (`false`) and the unified single-chat list `EvaInboxTab` (`true`).
  bool _inSingleChatList = false;
  bool _focusSearchOnOpen = false;

  @override
  void initState() {
    super.initState();
    widget.revealChatSignal?.addListener(_onRevealRequested);
  }

  @override
  void didUpdateWidget(covariant EvaAppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.revealChatSignal != widget.revealChatSignal) {
      oldWidget.revealChatSignal?.removeListener(_onRevealRequested);
      widget.revealChatSignal?.addListener(_onRevealRequested);
    }
  }

  @override
  void dispose() {
    widget.revealChatSignal?.removeListener(_onRevealRequested);
    super.dispose();
  }

  void _onRevealRequested() {
    if (!mounted) return;
    if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
      Navigator.of(context).pop();
    }
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    final external = ref.read(activeAgentBackendProvider) != null;
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (ctx) => external
              ? AgentChatScreen(back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop()))
              : ChatScreen(back: (label: '终端对话', onTap: () => Navigator.of(ctx).maybePop())),
        ),
      ),
    );
  }

  void _openDrawer() {
    Feel.tick();
    _scaffoldKey.currentState?.openDrawer();
  }

  void _enterChatList({bool openSearch = false}) {
    Feel.tick();
    setState(() {
      _inSingleChatList = true;
      _focusSearchOnOpen = openSearch;
    });
  }

  void _backToNervHome() {
    Feel.tick();
    setState(() {
      _inSingleChatList = false;
      _focusSearchOnOpen = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final eva = ref.watch(evaUiProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final tokens = EvaThemeTokens.resolve(eva.character, isDark: isDark, pack: eva.activePack);
    final tabIndex = eva.activeTab == EvaShellTab.hive ? 1 : 0;
    final chatPending = ref.watch(pendingInteractionsProvider.select((m) => m.length));
    final hivePending = ref.watch(hiveProvider.select((m) => m.rooms.where((r) => r.question != null).length));
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final showChatList = eva.isStandard || _inSingleChatList;
    // Strictly match the approved 3-phone concept design:
    // Phone 1 (Dark Home) & Phone 2 (Light Home) fill 100% down to the bottom micro-rail with NO redundant dock;
    // Phone 3 (01 终端对话 single-chat list) and 02 NERV 指挥部 display the slanted `01 对话 | + | 02 指挥部` dock!
    final showBottomDock = !keyboardOpen && (tabIndex == 1 || showChatList);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_scaffoldKey.currentState?.isDrawerOpen ?? false) {
          Navigator.of(context).pop();
          return;
        }
        if (tabIndex != 0) {
          ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
          return;
        }
        if (eva.isEva && _inSingleChatList) {
          _backToNervHome();
          return;
        }
        unawaited(SystemNavigator.pop());
      },
      child: Scaffold(
        key: _scaffoldKey,
        backgroundColor: tokens.canvasBg,
        drawerEdgeDragWidth: 40,
        drawer: const EvaCommandDrawer(),
        body: IndexedStack(
          index: tabIndex,
          children: [
            TickerMode(
              enabled: tabIndex == 0,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 380),
                switchInCurve: AppMotion.glide,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0.035, 0),
                      end: Offset.zero,
                    ).animate(anim),
                    child: child,
                  ),
                ),
                child: showChatList
                    ? EvaInboxTab(
                        key: const ValueKey('eva-inbox-list'),
                        onOpenDrawer: _openDrawer,
                        showHomeBack: eva.isEva,
                        onBackToHome: _backToNervHome,
                        initialSearchOpen: _focusSearchOnOpen,
                      )
                    : EvaNervHomeScreen(
                        key: const ValueKey('eva-nerv-home'),
                        onOpenDrawer: _openDrawer,
                        onOpenChats: () => _enterChatList(openSearch: false),
                        onOpenSearch: () => _enterChatList(openSearch: true),
                        onOpenHive: () {
                          Feel.tick();
                          ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive);
                        },
                      ),
              ),
            ),
            TickerMode(
              enabled: tabIndex == 1,
              child: EvaHiveTab(onOpenDrawer: _openDrawer),
            ),
          ],
        ),
        bottomNavigationBar: !showBottomDock
            ? null
            : EvaBottomChamferBar(
                tokens: tokens,
                activeIndex: tabIndex,
                chatPending: chatPending,
                hivePending: hivePending,
                onSelectHome: () {
                  Feel.tick();
                  if (tabIndex != 0) {
                    ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
                  }
                  if (eva.isEva) {
                    setState(() {
                      _inSingleChatList = false;
                      _focusSearchOnOpen = false;
                    });
                  }
                },
                onSelectChat: () {
                  Feel.tick();
                  if (tabIndex != 0) {
                    ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.chat);
                  }
                  setState(() {
                    _inSingleChatList = true;
                    _focusSearchOnOpen = false;
                  });
                },
                onSelectHive: () {
                  Feel.tick();
                  ref.read(evaUiProvider.notifier).setActiveTab(EvaShellTab.hive);
                },
                onSelectCores: () {
                  Feel.tick();
                  unawaited(
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(builder: (_) => EvaAgentSwitchPage(onOpenDrawer: _openDrawer)),
                    ),
                  );
                },
                onTapNew: () => unawaited(showEvaCombatCoresSheet(context, ref, tokens: tokens)),
              ),
      ),
    );
  }
}
