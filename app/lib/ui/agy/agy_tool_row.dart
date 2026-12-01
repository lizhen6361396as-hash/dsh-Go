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
import '../../theme/app_icons.dart';
import '../chat/render/long_text.dart';
import '../chat/tool_view.dart';
import '../chat/widgets/approval_card.dart';
import '../chat/widgets/stream_row.dart';
import '../chat/widgets/tool_row.dart' show ToolDetail;
import '../common/expand_reveal.dart';
import '../common/tool_glyph.dart';
import '../fx/orbs/thinking_orb.dart';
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

  /// Real output the agent sent for this call. `null`-free by construction: the
  /// shared [ToolDetail] decides how to draw each shape.
  bool get _hasResult {
    final ToolView v = view;
    if (v.failureText?.trim().isNotEmpty ?? false) return true;
    if (v.resultText.trim().isNotEmpty) return true;
    if (v.hasImages) return true;
    if (v.diff?.isNotEmpty ?? false) return true;
    if (v.readWindow != null) return true;
    if (v.writtenContent?.isNotEmpty ?? false) return true;
    return false;
  }

  bool get _hasArguments {
    final String raw = widget.item.arguments.trim();
    return raw.isNotEmpty && raw != '{}';
  }

  /// A finished call with nothing to show still says why it is empty — but only
  /// on request, and only with what is proven: agy sent no detail, which is not
  /// the same claim as "the tool produced no output".
  bool get _hasEmptyNote => widget.item.status == ToolStatus.failed && !_hasResult;

  bool get _expandable => _hasResult || _hasArguments || _hasEmptyNote;

  @override
  Widget build(BuildContext context) {
    final ToolChatItem item = widget.item;
    final ToolView v = view;
    final AgyToolLine line = agyToolLine(title: item.name.trim().isEmpty ? null : item.name, kind: _kind);
    final String? target = line.target;
    final DshColors dsh = DshColors.of(context);
    final bool open = _expandable && _open;

    final Widget header = Semantics(
      button: _expandable,
      expanded: _expandable ? open : null,
      label: <String>[line.verb, ?target].join(' '),
      child: StreamRowFrame(
        onTap: _expandable ? () => setState(() => _open = !_open) : null,
        child: Row(
          children: <Widget>[
            ToolGlyph(name: line.glyph, size: StreamRow.lead),
            const SizedBox(width: StreamRow.gap),
            Text(line.verb, style: StreamRow.label(context)),
            if (target != null && target.isNotEmpty) ...<Widget>[
              const StreamDot(),
              Expanded(
                child: Text(
                  target,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: AppType.mono(size: 12.5, color: dsh.textTertiary, height: 1.3),
                ),
              ),
            ] else
              const Spacer(),
            if (_trail(context) case final Widget trail) ...<Widget>[const SizedBox(width: 8), trail],
            if (_expandable) ...<Widget>[const SizedBox(width: 4), StreamChevron(open: open)],
          ],
        ),
      ),
    );

    final Widget? body = _expandable
        ? Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 8),
            child: _hasResult
                ? ToolDetail(view: v)
                : _hasArguments
                ? LongTextWell(
                    title: context.l10n.chatParameters,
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

  /// Row-end state. Success is quiet — a finished call says nothing, exactly as
  /// the CLI's own line does — so only the states a person must act on draw.
  Widget? _trail(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors dsh = DshColors.of(context);
    final TextStyle? label = theme.textTheme.labelSmall?.copyWith(fontSize: 12);
    return switch (widget.item.status) {
      ToolStatus.streaming ||
      ToolStatus.running => const ThinkingOrb(state: OrbState.solving, size: OrbSize.px20, displaySize: 18),
      ToolStatus.awaitingApproval => Text(
        context.l10n.commonWaitingApproval,
        style: label?.copyWith(color: dsh.warning),
      ),
      ToolStatus.failed => Icon(AppIcons.failed, size: 16, color: dsh.danger),
      ToolStatus.denied => Text(context.l10n.commonDeclined, style: label?.copyWith(color: dsh.warning)),
      ToolStatus.cancelled => Text(context.l10n.commonCancelled, style: label?.copyWith(color: dsh.textTertiary)),
      ToolStatus.succeeded => null,
    };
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
