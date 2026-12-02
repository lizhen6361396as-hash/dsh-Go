// One agy tool call as a row of the agy conversation.
//
// The chat's own [ToolRow] is written for DSH tools: its header verb comes from
// the DSH tool name and its body always ends in a 「结果」 section — with
// 「没有输出」 when the host sent no output. agy is an ACP session, so a call
// arrives as `{title, kind, status}` and nothing else: the DSH header printed the
// agent's English `title` as if it were the tool's name (「File ../opt/…」), and
// every completed call opened onto an empty 「结果 / 没有输出」 block — the 315028
// screenshot. The original CLI shows one compact line per call and no empty
// result box, so this row does the same:
//
//   * verb from the ACP `kind` (localized), detail from the agent's own title;
//   * a call that brought no detail is a single quiet line — no empty result
//     block, no repeated 「完成」 status;
//   * a call that did bring real output (text, diff, image, error) keeps it,
//     expandable, rendered by the shared [ToolDetail];
//   * a pending / running / failed / cancelled call still says so, and an
//     approval card still shows when one is attached.
//
// Everything else (geometry, glyphs, colors, motion, purpose-built detail
// renderers) is the app's own: this file only decides what an agy row *is*.
library;

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../chat/render/long_text.dart';
import '../chat/tool_view.dart';
import '../chat/widgets/approval_card.dart';
import '../chat/widgets/stream_row.dart';
import '../chat/widgets/tool_row.dart' show ToolDetail;
import '../common/expand_reveal.dart';
import '../common/tool_glyph.dart';
import '../fx/orbs/thinking_orb.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';
import 'agy_tool_label.dart';

/// One agy tool call as a chat row. Same constructor shape as the shared
/// `ToolRow`, so the agy page swaps one line and nothing else.
class AgyToolRow extends StatefulWidget {
  const AgyToolRow({super.key, required this.item, required this.onRespond});

  final ToolChatItem item;
  final ApprovalResponder onRespond;

  @override
  State<AgyToolRow> createState() => _AgyToolRowState();
}

class _AgyToolRowState extends State<AgyToolRow> {
  ToolView? _view;
  bool _open = false;

  ToolView get view => _view = ToolView.of(widget.item, _view);

  /// The ACP kind, as the transcript kept it (`meta['agyKind']`).
  String? get _kind {
    final Object? meta = widget.item.meta;
    if (meta is Map) {
      final Object? kind = meta['agyKind'];
      if (kind is String && kind.isNotEmpty) return kind;
    }
    return null;
  }

  /// Use a structured path only if the title had no target and all diff blocks
  /// identify the same file. Never pick one path to represent a multi-file call.
  String? _diffTarget() {
    final Object? meta = widget.item.meta;
    if (meta is! Map || meta['diffs'] is! List) return null;
    String? target;
    for (final Object? block in meta['diffs'] as List) {
      if (block is! Map || block['path'] is! String) return null;
      final String path = (block['path'] as String).trim();
      if (path.isEmpty || (target != null && path != target)) return null;
      target = path;
    }
    return target;
  }

  bool get _partialDiff {
    final Object? meta = widget.item.meta;
    if (meta is! Map || meta['diffs'] is! List) return false;
    return (meta['diffs'] as List).any((Object? block) => block is Map && block['truncated'] == true);
  }

  @override
  Widget build(BuildContext context) {
    final ToolChatItem item = widget.item;
    final ToolView v = view;
    final AgyToolLine line = agyToolLine(title: item.name.trim().isEmpty ? null : item.name, kind: _kind);
    final String? target = line.target ?? _diffTarget();
    final DshColors dsh = DshColors.of(context);
    final Color targetColor = Theme.of(context).colorScheme.onSurfaceVariant;
    final l10n = context.l10n;
    final bool shownDiff =
        item.status == ToolStatus.succeeded && v.failureText == null && (v.diff?.isNotEmpty ?? false);
    final bool hasResult =
        (v.failureText?.trim().isNotEmpty ?? false) ||
        v.resultText.trim().isNotEmpty ||
        v.hasImages ||
        (v.diff?.isNotEmpty ?? false) ||
        v.readWindow != null ||
        (v.writtenContent?.isNotEmpty ?? false);
    final String arguments = item.arguments.trim();
    final bool hasArguments = arguments.isNotEmpty && arguments != '{}';
    // A failed call can explain that agy sent no details even without a result.
    final bool expandable = hasResult || hasArguments || item.status == ToolStatus.failed;
    final bool open = expandable && _open;
    final bool partialDiff = shownDiff && _partialDiff;
    final String? status = switch (item.status) {
      ToolStatus.streaming || ToolStatus.running => l10n.commonRunning,
      ToolStatus.awaitingApproval => l10n.commonWaitingApproval,
      ToolStatus.failed => l10n.commonFailed,
      ToolStatus.denied => l10n.commonDeclined,
      ToolStatus.cancelled => l10n.commonCancelled,
      ToolStatus.succeeded => shownDiff ? l10n.chatChanges : null,
    };
    final Widget? trail = _trail(context, status);

    final Widget header = Semantics(
      button: expandable,
      expanded: expandable ? open : null,
      label: <String>[line.verb, ?target, ?status].join(', '),
      child: StreamRowFrame(
        onTap: expandable ? () => setState(() => _open = !_open) : null,
        child: ExcludeSemantics(
          child: LayoutBuilder(
            builder: (context, constraints) => Row(
              children: <Widget>[
                ToolGlyph(name: line.glyph, size: StreamRow.lead),
                const SizedBox(width: StreamRow.gap),
                if (target != null) ...<Widget>[
                  ConstrainedBox(
                    constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.25),
                    child: Text(
                      line.verb,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: StreamRow.label(context),
                    ),
                  ),
                  const StreamDot(),
                  Expanded(
                    child: Text(
                      target,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppType.mono(size: 12.5, color: targetColor, height: 1.3),
                    ),
                  ),
                ] else
                  Expanded(
                    child: Text(
                      line.verb,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: StreamRow.label(context),
                    ),
                  ),
                if (trail != null) ...<Widget>[
                  const SizedBox(width: 8),
                  ConstrainedBox(constraints: BoxConstraints(maxWidth: constraints.maxWidth * 0.38), child: trail),
                ],
                if (expandable) ...<Widget>[
                  const SizedBox(width: 4),
                  Tooltip(message: open ? l10n.commonCollapse : l10n.commonDetails, child: StreamChevron(open: open)),
                ],
              ],
            ),
          ),
        ),
      ),
    );

    final Widget? body = expandable
        ? Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: hasResult
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      if (partialDiff)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: Text(
                            AppLocale.isEnglish ? 'Diff preview is incomplete.' : '差异预览仅包含部分内容。',
                            style: StreamRow.detail(context),
                          ),
                        ),
                      ToolDetail(view: v),
                    ],
                  )
                : hasArguments
                ? LongTextWell(
                    title: l10n.chatParameters,
                    text: v.prettyArguments,
                    style: AppType.monoSmall(color: dsh.codeWellFg),
                    maxHeight: 280,
                  )
                : _emptyNote(context),
          )
        : null;

    final ApprovalRequest? pending = item.pendingApproval;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        header,
        if (body != null) ExpandReveal(open: open, child: body),
        if (pending != null)
          Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            child: ApprovalCard(request: pending, view: v, onRespond: widget.onRespond),
          ),
      ],
    );
  }

  /// Quiet on ordinary success. A diff advertises the available detail without
  /// presenting exact line totals for a bounded diff preview.
  Widget? _trail(BuildContext context, String? status) {
    if (status == null) return null;
    final DshColors dsh = DshColors.of(context);
    final ToolStatus state = widget.item.status;
    final Color color = switch (state) {
      ToolStatus.failed => dsh.danger,
      ToolStatus.awaitingApproval || ToolStatus.denied => dsh.warning,
      _ => dsh.textTertiary,
    };
    final Widget label = Text(
      status,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 12, color: color),
    );
    final Widget? glyph = switch (state) {
      ToolStatus.streaming ||
      ToolStatus.running => const ThinkingOrb(state: OrbState.solving, size: OrbSize.px20, displaySize: 18),
      ToolStatus.failed => Icon(AppIcons.failed, size: 16, color: color),
      _ => null,
    };
    if (glyph == null) return label;
    return Row(mainAxisSize: MainAxisSize.min, children: [glyph, const SizedBox(width: 4), Flexible(child: label)]);
  }

  /// A terminal call with no detail at all: one quiet sentence, naming whose
  /// silence it is (agy's), instead of an empty 「结果」 block.
  Widget _emptyNote(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(StreamRow.indent, 2, 0, 2),
    child: Text(
      AppLocale.isEnglish ? 'agy sent no details for this call.' : 'agy 没有给这次调用附详情。',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: DshColors.of(context).textTertiary),
    ),
  );
}
