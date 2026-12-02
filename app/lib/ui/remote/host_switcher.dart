import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../agy/agy_mode.dart';
import '../../agy/agy_text.dart';
import '../../l10n/l10n.dart';
import '../../pi_mode/engine_mode.dart';
import '../../pi_mode/pi_engine.dart';
import '../../pi_mode/pi_mode_availability.dart';
import '../../pi_mode/pi_mode_strings.dart';
import '../../runtime/local_footprint.dart';
import '../../runtime/runtime_state.dart';
import '../../state/android_features.dart' show operatingSystemProvider;
import '../../state/connection_state.dart';
import '../../state/hosts_state.dart';
import '../common/app_sheet.dart';
import '../common/sheet_title_bar.dart';
import '../common/status_chip.dart';
import '../companion/companion_page.dart';
import '../engine/pi_engine_section.dart' show piEngineSet;
import '../onboarding/local_install.dart';
import '../settings/settings_widgets.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'host_key_dialog.dart';
import 'host_status.dart';

/// Drawer-header chip: `● 本机 · 运行中 ⌄` / `● 电脑 · 已连接 ⌄`. Opens the
/// host sheet.
class HostChip extends ConsumerWidget {
  const HostChip({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final host = ref.watch(activeHostProvider);
    final name = ref.watch(hostNameProvider(host)) ?? (host.isLocal ? l10n.commonThisPhone : l10n.commonRemoteHost);
    final view = watchHostStatus(ref, host);
    return Semantics(
      button: true,
      onTap: onTap,
      label: l10n.remoteHostSwitcherSemantics(name, view.label),
      child: ExcludeSemantics(
        child: GlassSurface(
          tier: GlassTier.pill,
          stadium: true,
          onTap: onTap,
          padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedStatusDot(tone: view.tone, size: 7),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  '$name · ${view.label}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.tabular(theme.textTheme.labelMedium!.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ),
              const SizedBox(width: 2),
              Icon(AppIcons.dropdown, size: 16, color: DshColors.of(context).textTertiary),
            ],
          ),
        ),
      ),
    );
  }
}

/// "切换主机": 本机, saved SSH hosts and the DSH Remote account's hosts, each
/// with its state; picking one makes it active. [onManage] opens the remote
/// page.
Future<void> showHostSheet(BuildContext context, {required VoidCallback onManage}) {
  return showAppSheet<void>(context, isScrollControlled: true, builder: (sheet) => HostSheet(onManage: onManage));
}

class HostSheet extends ConsumerStatefulWidget {
  const HostSheet({super.key, required this.onManage});

  final VoidCallback onManage;

  @override
  ConsumerState<HostSheet> createState() => _HostSheetState();
}

class _HostSheetState extends ConsumerState<HostSheet> {
  /// 本机's two engines, folded under the row. `null` follows the host: on a
  /// phone that is already the active host they start open, so entering an
  /// engine is one tap, not a trip through the engine page.
  bool? _localOpen;

  /// Why the last 本机 · DSH / 本机 · Pi tap did not enter the engine.
  ///
  /// Shown in the sheet, under the two rows: a SnackBar would slide away before
  /// anyone read it, and the sheet is exactly where the person still is. Only a
  /// real reason is ever put here (v31's rule: the phone's own words, nothing at
  /// all when it gave none).
  String? _engineError;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final active = ref.watch(activeHostProvider);
    final ssh = ref.watch(hostsProvider.select((s) => s.ssh));
    final account = ref.watch(relayAccountProvider).value;
    final relayHosts = account?.signedIn == true ? account!.hosts : const <RelayHost>[];

    Future<void> pick(HostRef host) async {
      if (host == active) {
        Navigator.of(context).pop();
        return;
      }
      final navigator = Navigator.of(context);
      final ok = await activateHost(context, ref, host);
      if (ok && navigator.mounted) navigator.pop();
    }

    // 本机 without its runtime: the row installs it, and switches to it once
    // installed (leaving the install page keeps the current host). A build
    // without the runtime has no 本机 row at all.
    final localMissing = ref.watch(localRuntimeProvider.select((s) => s.status.runtimeMissing));
    final localAvailable = ref.watch(localRuntimeProvider.select((s) => s.available));
    void installLocal() {
      final navigator = Navigator.of(context);
      navigator.pop();
      unawaited(navigator.push(MaterialPageRoute<void>(builder: (_) => const LocalInstallPage(useWhenDone: true))));
    }

    final bool android = ref.watch(operatingSystemProvider) == 'android';
    final bool piAvailable = android && ref.watch(piModeAvailableProvider);
    final PiEngineState engine = ref.watch(piEngineProvider);
    final bool agyActive = ref.watch(agyModeProvider);

    // One ✓ per destination, and it means exactly one thing: **what the chat
    // page is showing right now**.
    //
    // agy is not an engine — its ACP session runs on its own, entering it never
    // touches `engine.shown`, and leaving it keeps the session (agy_mode.dart).
    // So `engine.shown == dsh` and "agy is the page" can both be true at once;
    // that is a legal pair of *running* states, not two selections. The sheet
    // answers "where am I", which is one question: while agy's page is up it
    // takes the mark, and DSH/Pi keep theirs only when they are the page. No
    // switch is flipped either way — the engines' on/off state stays whatever
    // the phone reports.
    final bool dshShown = active.isLocal && !agyActive && (!piAvailable || engine.shown == ChatEngine.dsh);
    final bool piShown = active.isLocal && !agyActive && engine.shown == ChatEngine.pi;
    final bool agyShown = active.isLocal && agyActive;
    final bool localOpen = _localOpen ?? active.isLocal;
    final PiEngineController controller = ref.read(piEngineProvider.notifier);

    /// 本机 + one engine, in one tap: activate the host, switch the engine on if
    /// it is off, then make it the conversation the chat page shows.
    ///
    /// The alternative — sending the person to the engine page — is exactly the
    /// detour this replaces. A switch that fails says why (v31's rule: the
    /// phone's own words, and nothing at all when it gave none).
    Future<void> enterEngine(ChatEngine which) async {
      final NavigatorState navigator = Navigator.of(context);
      if (_engineError != null) setState(() => _engineError = null);
      // Leaving agy is a view switch, not a stop: the session is kept, and a
      // pending permission never travels into the DSH/Pi page.
      ref.read(agyModeProvider.notifier).leave();
      if (!active.isLocal) {
        final bool ok = await activateHost(context, ref, HostRef.local);
        if (!ok || !mounted) return; // the reason is already on screen
      }
      final PiEngineState now = ref.read(piEngineProvider);
      final bool on = which == ChatEngine.pi ? now.piOn : now.dshOn;
      if (!on) {
        final EngineSetResult result = await piEngineSet(
          context,
          controller,
          which == ChatEngine.pi ? EngineChoice.pi : EngineChoice.dsh,
          true,
        );
        if (!result.ok) {
          final String? reason = ref.read(piEngineProvider).switchError;
          if (reason != null && mounted) setState(() => _engineError = reason);
          return;
        }
      }
      await controller.show(which);
      if (navigator.mounted) navigator.pop();
    }

    /// 本机 · agy. The tap selects the mode and closes this sheet; it never waits
    /// for the bridge.
    ///
    /// `enter()` flips the mode synchronously and then awaits the host, whose
    /// start (PRoot, the CLI itself) can take seconds. Awaiting it here kept this
    /// sheet — and the page behind it — on screen until the bridge answered, so a
    /// slow start read as "nothing happened". The agy page draws that wait itself
    /// (its own connecting state), which is where it belongs.
    Future<void> enterAgy() async {
      final NavigatorState navigator = Navigator.of(context);
      if (!active.isLocal) {
        // 本机 only: agy is not an engine another host can show. A host switch
        // that fails says why and keeps this sheet open.
        final bool ok = await activateHost(context, ref, HostRef.local);
        if (!ok || !mounted) return;
      }
      unawaited(ref.read(agyModeProvider.notifier).enter());
      if (navigator.mounted) navigator.pop();
    }

    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.8),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SheetTitleBar(l10n.remoteSwitchHost),
              SheetGroup(
                margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                children: [
                  if (localAvailable) ...[
                    _HostRow(
                      host: HostRef.local,
                      title: l10n.commonThisPhone,
                      subtitle: l10n.remoteThisPhoneDsh,
                      active: active.isLocal,
                      // 本机 opens into its two engines instead of only switching
                      // host: which engine's conversation to show is the choice
                      // the person actually came here to make.
                      onTap: localMissing ? installLocal : () => setState(() => _localOpen = !localOpen),
                      expanded: localMissing ? null : localOpen,
                    ),
                    if (!localMissing && localOpen) ...[
                      _EngineRow(
                        semanticsKey: const ValueKey('engine-row-dsh'),
                        icon: AppIcons.terminal,
                        title: '${l10n.commonThisPhone} · DSH',
                        current: dshShown,
                        off: !engine.dshOn,
                        onTap: () => unawaited(enterEngine(ChatEngine.dsh)),
                      ),
                      if (piAvailable)
                        _EngineRow(
                          semanticsKey: const ValueKey('engine-row-pi'),
                          icon: AppIcons.chat,
                          title: '${l10n.commonThisPhone} · Pi',
                          current: piShown,
                          off: !engine.piOn,
                          onTap: () => unawaited(enterEngine(ChatEngine.pi)),
                        ),
                      // agy is not a DSH/Pi engine: it keeps its own ACP session,
                      // so this row only opens its page. The chat page's engine
                      // (DSH/Pi) is left exactly as it was — which is why the two
                      // never carry the ✓ together: the mark says which page is
                      // on screen, and only one page is.
                      if (android)
                        _EngineRow(
                          semanticsKey: const ValueKey('engine-row-agy'),
                          icon: AppIcons.bot,
                          title: '${l10n.commonThisPhone} · ${AgyText.title}',
                          current: agyShown,
                          off: false,
                          note: !agyActive && ref.read(agyModeProvider.notifier).hasSession ? AgyText.continued : null,
                          onTap: () => unawaited(enterAgy()),
                        ),
                      if (_engineError case final String error)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(44, 2, 16, 8),
                          child: Text(
                            error,
                            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).danger),
                          ),
                        ),
                    ],
                  ],
                  for (final h in ssh)
                    _HostRow(
                      host: HostRef.ssh(h.id),
                      title: h.name,
                      subtitle: 'SSH · ${h.address}',
                      active: active == HostRef.ssh(h.id),
                      onTap: () => pick(HostRef.ssh(h.id)),
                    ),
                  for (final h in relayHosts)
                    _HostRow(
                      host: HostRef.relay(h.id, name: h.name),
                      title: h.name,
                      subtitle: h.platform == null
                          ? l10n.remoteRemoteLabel
                          : l10n.remoteRemotePlatform(RelayHost.platformLabel(h.platform!)),
                      active: active == HostRef.relay(h.id),
                      relay: h,
                      onTap: () => pick(HostRef.relay(h.id, name: h.name)),
                    ),
                ],
              ),
              if (relayHosts.length > 1)
                Padding(
                  padding: const EdgeInsets.fromLTRB(SheetTitleBar.inset + 8, 0, SheetTitleBar.inset + 8, 12),
                  child: Text(
                    l10n.remoteRelaySwitchWarning,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
                  ),
                ),
              SheetGroup(
                margin: const EdgeInsets.fromLTRB(SheetTitleBar.inset, 0, SheetTitleBar.inset, 12),
                children: [
                  SettingsTile(
                    icon: AppIcons.pet,
                    tinted: false,
                    title: l10n.companionTitle,
                    subtitle: l10n.companionEntrySubtitle,
                    onTap: () {
                      final navigator = Navigator.of(context);
                      navigator.pop();
                      unawaited(
                        navigator.push(MaterialPageRoute<void>(builder: (_) => const CompanionPage(sections: true))),
                      );
                    },
                  ),
                  SettingsTile(
                    icon: ssh.isEmpty && relayHosts.isEmpty ? AppIcons.add : AppIcons.configure,
                    tinted: false,
                    title: ssh.isEmpty && relayHosts.isEmpty ? l10n.remoteConnectComputer : l10n.remoteManageHosts,
                    subtitle: ssh.isEmpty && relayHosts.isEmpty ? l10n.remoteConnectionMethods : null,
                    onTap: () {
                      Navigator.of(context).pop();
                      widget.onManage();
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
            ],
          ),
        ),
      ),
    );
  }
}

/// 本机 · DSH / 本机 · Pi / 本机 · agy: one tap enters that page.
///
/// The check mark means "this is what the chat page is showing" — one mark,
/// one destination, so the three rows are a real mutually exclusive group.
/// agy belongs in it even though it is not an engine: being on its page is
/// still "where I am", and while it is up DSH/Pi are not marked (they stay
/// exactly as switched on or off as the phone reports). A switch that is off
/// says so, and tapping it turns it on before entering.
class _EngineRow extends StatelessWidget {
  const _EngineRow({
    required this.semanticsKey,
    required this.icon,
    required this.title,
    required this.current,
    required this.off,
    required this.onTap,
    this.note,
  });

  /// On the [Semantics] node itself, so a test can read the selected flag off
  /// the row that carries it (the same place [_HostRow] puts its key).
  final Key semanticsKey;

  final IconData icon;
  final String title;
  final bool current;
  final bool off;
  final String? note;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 28),
      child: Semantics(
        key: semanticsKey,
        selected: current,
        inMutuallyExclusiveGroup: true,
        child: SettingsTile(
          icon: icon,
          tinted: false,
          title: title,
          onTap: onTap,
          value: off
              ? Text(
                  PiText.engineNotOn,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
                )
              : note == null
              ? null
              : Text(
                  note!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: DshColors.of(context).textTertiary),
                ),
          trailing: current ? Icon(AppIcons.selected, size: 20, color: scheme.primary) : const SizedBox(width: 20),
        ),
      ),
    );
  }
}

class _HostRow extends ConsumerWidget {
  const _HostRow({
    required this.host,
    required this.title,
    required this.subtitle,
    required this.active,
    required this.onTap,
    this.relay,
    this.expanded,
  });

  final HostRef host;
  final String title;
  final String subtitle;
  final bool active;
  final VoidCallback onTap;
  final RelayHost? relay;

  /// Non-null on 本机: it opens into its engines, so it shows a chevron.
  final bool? expanded;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    // Live state for 本机 and the active remote host; presence for relay
    // hosts; nothing for idle SSH hosts (connecting just to show a dot
    // would cost a login).
    final HostStatusView? view = host.isLocal || active
        ? watchHostStatus(ref, host)
        : relay != null
        ? HostStatusView.ofRelayHost(relay!)
        : null;
    // The mark says "this is the destination the app is showing". A 本机 that
    // has unfolded into its engines is a heading, not a destination: the engine
    // row underneath answers the question, so the parent keeps only its chevron
    // and its live state. Collapsed (or without engines), 本机 is the answer
    // itself and carries the single ✓.
    final bool marked = active && !(expanded ?? false);
    return Semantics(
      key: ValueKey('host-row-${host.kind.name}-${host.id}'),
      selected: marked,
      child: SettingsTile(
        icon: hostKindIcon(host.kind),
        tinted: false,
        title: title,
        subtitle: subtitle,
        onTap: onTap,
        value: view == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedStatusDot(tone: view.tone, size: 7),
                  const SizedBox(width: 6),
                  Text(view.label),
                ],
              ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (marked) Icon(AppIcons.selected, size: 20, color: scheme.primary) else const SizedBox(width: 20),
            if (expanded case final bool open?) ...[
              const SizedBox(width: 4),
              // One glyph, turned: there is no separate "up" caret.
              AnimatedRotation(
                turns: open ? 0.5 : 0,
                duration: AppMotion.of(context, AppMotion.standard),
                child: Icon(AppIcons.dropdown, size: 16, color: DshColors.of(context).textTertiary),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
