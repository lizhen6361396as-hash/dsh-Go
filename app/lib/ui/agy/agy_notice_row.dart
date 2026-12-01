// An agy turn's failure, said in agy's own words.
//
// The shared [NoticeRow] is the DSH transcript's renderer, and it reads a
// `ChatItem.failure` (code + message) that only a DSH turn has. agy's notices are
// `NoticeChatItem(kind: 'error', text: <already localized, safe sentence>)` with no
// failure object, so asking the DSH renderer to draw one produced exactly what the
// screenshot showed: 「本轮出错了」 for every agy failure, the real sentence thrown
// away, and no way to reach anything else.
//
// So agy gets its own renderer instead of a change to the DSH one:
//
//   * the sentence the controller produced is what is drawn (it is already the
//     safe one: a fixed fallback, or the agent's own message with no logs in it);
//   * 「诊断」 reaches the fixed vocabulary the engine page shows — agentInstalled,
//     running, exit code, stop reason, a stderr *count* — never a raw stderr line;
//   * nothing here overlaps what the engine line above the composer already says,
//     and the row stays one line of text plus one key.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_text.dart';
import 'agy_engine_strip.dart' show showAgyDiagnostics;
import '../chat/widgets/stream_row.dart';
import '../theme/app_icons.dart';
import '../theme/theme.dart';

/// One agy error notice: the sentence, and the fixed-code details behind it.
class AgyErrorNotice extends StatelessWidget {
  const AgyErrorNotice({
    super.key,
    required this.text,
    required this.controller,
    this.onRestore,
    this.onRetry,
  });

  /// The controller's own safe sentence (`AgyText.turnRefused`,
  /// `AgyText.notReady`, `AgyText.permissionExpiredNotice`, …).
  final String text;

  /// Only read when 「诊断」 is pressed: the host's counts, never the raw log.
  final AgyController controller;

  /// Optional: the key that tries the same turn again, when the page has one.
  final VoidCallback? onRetry;

  /// Optional: 「恢复到输入框」 — the failed turn's own words and pictures, back in the
  /// composer. Offered only while the page still holds a copy (`AgyTurnDraft`): the row
  /// never invents one, and the key sends nothing.
  final VoidCallback? onRestore;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors dsh = DshColors.of(context);
    return Semantics(
      liveRegion: true,
      child: StreamRowFrame(
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            SizedBox(
              width: StreamRow.lead,
              height: StreamRow.lead,
              child: Center(child: Icon(AppIcons.error, size: 15, color: dsh.danger)),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: Text(
                  text,
                  // The sentence is short by construction; a host message can be
                  // longer, and three lines is where a notice stops being a notice.
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall?.copyWith(color: dsh.danger, height: 1.45),
                ),
              ),
            ),
            if (onRestore case final VoidCallback restore)
              _NoticeKey(label: AgyText.restoreToComposer, onPressed: restore, color: dsh.danger),
            if (onRetry case final VoidCallback retry)
              _NoticeKey(label: AgyText.retry, onPressed: retry, color: dsh.danger),
            _NoticeKey(
              label: AgyText.diagnostics,
              onPressed: () => unawaited(showAgyDiagnostics(context, controller)),
              color: dsh.danger,
            ),
          ],
        ),
      ),
    );
  }
}

class _NoticeKey extends StatelessWidget {
  const _NoticeKey({required this.label, required this.onPressed, required this.color});

  final String label;
  final VoidCallback onPressed;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    return SizedBox(
      height: StreamRow.lead,
      child: TextButton(
        onPressed: onPressed,
        style: TextButton.styleFrom(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: Size(44, StreamRow.lead),
          tapTargetSize: MaterialTapTargetSize.padded,
          visualDensity: VisualDensity.compact,
          foregroundColor: color,
          shape: const StadiumBorder(),
          textStyle: theme.textTheme.labelLarge?.copyWith(fontSize: 13),
        ),
        child: Text(label, maxLines: 1),
      ),
    );
  }
}
