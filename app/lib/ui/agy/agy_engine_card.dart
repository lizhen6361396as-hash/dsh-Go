// The agy engine strip: the same three things Pi's row carries — its own state, its own
// start/stop, and the reason it is not running.
//
// The page used to draw an empty body when `agy acp` did not come up, which is indistinguishable
// from a broken screen. This card says what the host knows (state, pid, last exit code) and shows
// the child's own stderr tail, because PRoot and the loader explain themselves exactly there.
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

  bool get _running {
    final AgyPhase phase = widget.controller.phase;
    return phase == AgyPhase.ready || phase == AgyPhase.busy || phase == AgyPhase.connecting;
  }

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

  List<String> get _tail => widget.controller.stderrTail;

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
      AgyPhase.failed => (StatusTone.error, AgyText.statusFailed),
      AgyPhase.stopped => (StatusTone.idle, AgyText.statusStopped),
    };
    final int? pid = widget.controller.pid;
    final int? exit = widget.controller.exitCode;
    final List<String> detail = <String>[
      if (pid != null) 'pid $pid',
      if (exit != null) 'exit $exit',
      if (_diagnostics['agentInstalled'] == false) '未找到 ${AgyText.engineAgentPath}',
    ];

    return Container(
      margin: const EdgeInsets.fromLTRB(AppSpace.floatInset, 4, AppSpace.floatInset, 0),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest.withValues(alpha: 0.45),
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
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: <Widget>[
              if (_running)
                _AgyEngineButton(
                  label: '停止 agy',
                  busy: _busy,
                  onTap: () => _run(() => widget.controller.shutdown()),
                )
              else
                _AgyEngineButton(
                  label: '启动 agy',
                  busy: _busy,
                  primary: true,
                  onTap: () => _run(() => widget.controller.refresh()),
                ),
              if (_running)
                _AgyEngineButton(
                  label: AgyText.newSession,
                  busy: _busy,
                  onTap: () => _run(() async {
                    await widget.controller.newSession();
                  }),
                ),
              _AgyEngineButton(label: _details ? '收起诊断' : '诊断', busy: false, onTap: _toggleDetails),
            ],
          ),
          if (_details) ...<Widget>[
            const SizedBox(height: 8),
            if (_tail.isEmpty)
              Text(
                '子进程没有输出 stderr。',
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              )
            else
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  (_tail.length <= 8 ? _tail : _tail.sublist(_tail.length - 8)).join('\n'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: 'monospace',
                    height: 1.35,
                  ),
                ),
              ),
            if (_diagnostics.isNotEmpty) ...<Widget>[
              const SizedBox(height: 6),
              Text(
                _diagnosticsLines(_diagnostics).join('\n'),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  fontFamily: 'monospace',
                  height: 1.35,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  /// A short, content-free summary of the host's own answer: paths and booleans only.
  static List<String> _diagnosticsLines(AgyJson json) {
    final List<String> lines = <String>[];
    final Object? installed = json['agentInstalled'];
    if (installed != null) lines.add('agentInstalled: $installed');
    final Object? exit = json['exitCode'];
    if (exit != null) lines.add('exitCode: $exit');
    final Object? argv = json['argv'];
    if (argv is List && argv.isNotEmpty) lines.add('argv: ${argv.length} 段（见引擎设置）');
    return lines;
  }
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
  final VoidCallback onTap;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme colors = theme.colorScheme;
    return Material(
      color: primary ? colors.primary.withValues(alpha: 0.16) : colors.surface.withValues(alpha: 0.7),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: busy ? null : onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: busy ? colors.onSurfaceVariant : null,
            ),
          ),
        ),
      ),
    );
  }
}
