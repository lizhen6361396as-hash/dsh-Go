// The agy engine strip: the same three things Pi's row carries — its own state, its own
// start/stop, and the reason it is not running.
//
// Two rules shape it:
//
//  * **always available**: the control is drawn whether agy is starting, ready, busy, stopped or
//    failed, because a card that disappears exactly when the child runs leaves the person without
//    any way to stop it. The page renders it unconditionally; the actions that do not apply are
//    disabled, never hidden;
//  * **content-free**: what it says about a child that is not running is a count and a fixed
//    vocabulary (proot / loader / exec / auth / network / disk / signal), never a raw stderr line or
//    a raw argv. An error line may quote a prompt or a credential, and this card is on screen.
library;

import 'package:flutter/material.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_text.dart';
import '../../agy/agy_wire.dart';
import '../common/status_dot.dart';
import '../theme/theme.dart';

class AgyEngineCard extends StatefulWidget {
  const AgyEngineCard({super.key, required this.controller, this.compact = false});

  final AgyController controller;
  final bool compact;

  @override
  State<AgyEngineCard> createState() => _AgyEngineCardState();
}

class _AgyEngineCardState extends State<AgyEngineCard> {
  bool _busy = false;
  bool _details = false;
  AgyJson _diagnostics = const <String, Object?>{};

  /// The child is up: `ready` or `busy` (`AgyController.running`).
  bool get _running => widget.controller.running;

  /// A status read or a start is in flight (`AgyController.starting`).
  bool get _starting => widget.controller.starting;

  /// Either way something of the child exists, so the live key is 「停止」 and a
  /// second 「启动」 is not offered: a start that cannot be cancelled is the same
  /// bug as a run that cannot be stopped. Both keys stay in the tree always; only
  /// one of them is enabled.
  bool get _live => _running || _starting;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _toggleDetails() async {
    final bool open = !_details;
    setState(() => _details = open);
    if (!open) return;
    final AgyJson found = await widget.controller.diagnostics();
    if (mounted) setState(() => _diagnostics = found);
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final AgyPhase phase = widget.controller.phase;
    final (StatusTone tone, String label) = switch (phase) {
      AgyPhase.ready => (StatusTone.ok, AgyText.statusReady),
      AgyPhase.busy => (StatusTone.busy, AgyText.statusBusy),
      AgyPhase.connecting => (StatusTone.busy, AgyText.statusConnecting),
      AgyPhase.authRequired => (StatusTone.warn, AgyText.statusAuth),
      AgyPhase.unavailable => (StatusTone.error, AgyText.statusUnavailable),
      // A failed *session* leaves the child running: saying plainly 「agy 出错」 would read as
      // "the engine is gone" and make 停止 look pointless. The row on the engine page already
      // makes this distinction; the card must not be the one place that lies.
      AgyPhase.failed => (
        StatusTone.error,
        widget.controller.running ? AgyText.statusFailedRunning : AgyText.statusFailed,
      ),
      AgyPhase.stopped => (StatusTone.idle, AgyText.statusStopped),
    };
    final int? pid = widget.controller.pid;
    final int? exit = widget.controller.exitCode;
    final int stderrLines = widget.controller.stderrLines;
    // The child is up but the session did not open: the retry that works is a session, not a start.
    final bool sessionFailed = widget.controller.sessionFailed;
    final String? error = widget.controller.error;
    final List<String> detail = <String>[
      if ((_running || _starting) && pid != null) 'pid $pid',
      if (!_running && !_starting && exit != null) 'exit $exit',
      if (!_running && !_starting && stderrLines > 0) AgyText.stderrSummary(stderrLines),
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(AppSpace.floatInset, 4, AppSpace.floatInset, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: colors.codeWellBg,
        borderRadius: BorderRadius.circular(14),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              StatusDot(tone: tone, size: 8),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (detail.isNotEmpty)
                Flexible(
                  child: Text(
                    detail.join(' · '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              // One of these two is always live: stop while the child runs **or a start is in
              // flight** (a start that cannot be cancelled is the same bug as a run that cannot be
              // stopped), start while it does neither.
              _AgyEngineButton(
                label: sessionFailed ? AgyText.retry : AgyText.startAgy,
                busy: _busy || _starting,
                primary: !_running || sessionFailed,
                onTap: _live && !sessionFailed ? null : () => _run(widget.controller.refresh),
              ),
              _AgyEngineButton(
                label: AgyText.stopAgy,
                busy: _busy,
                onTap: _live ? () => _run(widget.controller.shutdown) : null,
              ),
              if (_running && !sessionFailed)
                _AgyEngineButton(
                  label: AgyText.newSession,
                  busy: _busy,
                  onTap: () => _run(() async {
                    await widget.controller.newSession();
                  }),
                ),
              _AgyEngineButton(
                label: _details ? AgyText.hideDiagnostics : AgyText.diagnostics,
                busy: false,
                onTap: _toggleDetails,
              ),
            ],
          ),
          // The reason, on the card that carries the controls: the host's own code and the step that
          // failed are what the person acts on, and a card without them leaves 停止 unexplained.
          if (error != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                error,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            ),
          if (_details) ...<Widget>[
            const SizedBox(height: 8),
            Text(
              agyEngineDiagnostics(widget.controller, _diagnostics).join('\n'),
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.textTertiary,
                fontFamily: 'monospace',
                height: 1.35,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// The host's own answer, as counts, booleans and a fixed vocabulary — never a raw line.
///
/// Shared by the chat card and the engine page's row so the two surfaces cannot disagree about
/// what "diagnostics" means, and so neither can drift into printing stderr.
List<String> agyEngineDiagnostics(AgyController controller, AgyJson diagnostics) {
  final List<String> lines = <String>[];
  final Object? installed = diagnostics['agentInstalled'];
  if (installed != null) lines.add('agentInstalled: $installed');
  final Object? running = diagnostics['running'];
  if (running != null) lines.add('running: $running');
  final Object? exit = diagnostics['exitCode'] ?? controller.exitCode;
  if (exit != null) lines.add('exitCode: $exit');
  final Object? stopReason = diagnostics['stopReason'] ?? controller.stopReason;
  if (stopReason != null) lines.add('stopReason: $stopReason');
  lines.add(AgyText.stderrSummary(controller.stderrLines));
  final Map<String, int> kinds = controller.stderrKinds;
  if (kinds.isNotEmpty) {
    lines.add(kinds.entries.map((MapEntry<String, int> e) => '${e.key} ${e.value}').join(' · '));
  }
  final String? last = controller.lastStderrKind;
  if (last != null) lines.add('lastKind: $last');
  final AgyJson argv = asJsonOrEmpty(diagnostics['argv']);
  final Object? args = argv['args'];
  if (args is num) {
    lines.add('argv: ${argv['program'] ?? AgyText.engineAgentPath} + $args');
    lines.add('proot: ${argv['proot']} · acp: ${argv['agent']}');
  }
  if (installed == false) lines.add('找不到 ${AgyText.engineAgentPath}');
  return lines;
}

class _AgyEngineButton extends StatelessWidget {
  const _AgyEngineButton({
    required this.label,
    required this.busy,
    required this.onTap,
    this.primary = false,
  });

  final String label;
  final bool busy;
  final VoidCallback? onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final DshColors dsh = DshColors.of(context);
    final bool enabled = !busy && onTap != null;
    return Material(
      color: primary ? scheme.primary.withValues(alpha: enabled ? 0.16 : 0.06) : dsh.codeWellHeader,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: enabled ? onTap : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: enabled ? null : dsh.textTertiary,
            ),
          ),
        ),
      ),
    );
  }
}
