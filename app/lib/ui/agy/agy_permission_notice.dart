// The pending-approval notice above agy's composer.
//
// Two failures this widget exists to prevent, and both looked like "agy is stuck":
//
//  * the card used to live inside the message list, so reading older rows — or opening
//    the keyboard on a short thread — could scroll it out of sight while the agent kept
//    waiting for an answer nobody could see any more;
//  * the page kept one pending request, so a second prompt replaced the first on screen
//    and the first stayed pending inside the agent until its own deadline cancelled it.
//
// So this is one compact line **in the page's own layout flow**: under the chat header and
// above the transcript. It is not an overlay and not part of the composer block any more —
// the user's words: 「授权面板别在底部挡内容」. Being in the flow is what makes it honest:
// when it appears the transcript gets shorter, nothing is covered, and reading position
// does not move. Its height is capped from the space actually left on screen (a landscape
// phone with the keyboard up has almost none) and its content scrolls inside that cap.
//
// It carries the count, the oldest request's own words, and its live deadline. Opening it
// lists every pending request and answers **exactly** the row that was tapped: this
// widget never grants anything by itself, never auto-approves, and only offers the
// agent's own one-time options (`allow_once` / `reject_once`).
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../../agy/agy_controller.dart';
import '../../agy/agy_permission_queue.dart';
import '../../agy/agy_text.dart';
import '../../agy/agy_wire.dart';
import '../../l10n/l10n.dart' show AppLocale;
import '../theme/app_icons.dart';
import '../theme/shapes.dart';
import '../theme/theme.dart';

/// The pinned line: count + action + deadline, and the way into the full list.
///
/// Draws nothing at all while no request is pending, so a healthy page keeps the exact
/// geometry it had before this widget existed.
/// The dialog's own bounded panel. Tests measure this, never `Dialog` itself: a [Dialog]
/// answers with the route's full-screen box (its `insetPadding` lives inside it).
const Key agyPermissionDialogKey = ValueKey<String>('agy-permission-dialog');

class AgyPermissionNotice extends StatefulWidget {
  const AgyPermissionNotice({super.key, required this.controller, this.clock, this.maxHeight});

  final AgyController controller;

  /// Test seam: the deadline is the host's epoch milliseconds, so a widget test can move
  /// "now" without waiting five real minutes.
  final DateTime Function()? clock;

  /// The tallest this line may get, from the space the page really has for it (the page
  /// measures the body region between the header and the composer with a
  /// [LayoutBuilder]). Null: fall back to [maxHeightOf] for a standalone use.
  final double? maxHeight;

  /// The cap for a body region of [body] logical pixels — the height the page really has
  /// between its header and its composer (a multi-line field, an attachment tray and the
  /// keyboard all take from it before this line sees a pixel).
  ///
  /// A third of it, floored so the line is never crushed, topped so it never becomes a
  /// panel — and never more than the region can give while leaving [minTranscript] for the
  /// conversation, so this line structurally cannot push the transcript off screen even on
  /// a landscape phone with the keyboard up. Content inside scrolls at whatever cap is left.
  /// The line's cap inside a body of [body] logical pixels.
  ///
  /// The 96dp kept for the transcript is **best effort**: it holds while there is room for it
  /// (`body >= 120`), and on a body too small for both the line and that reservation the line
  /// shrinks to a readable 24dp sliver instead of claiming a guarantee it cannot keep.
  static double capFor(double body) {
    if (body <= 0) return 0;
    const double minTranscript = 96;
    final double third = body * 0.32;
    final double wanted = third < 44 ? 44 : (third > 200 ? 200 : third);
    final double room = body - minTranscript;
    final double cap = wanted < room ? wanted : room;
    // Never more than the region itself. A landscape phone with the keyboard up can leave
    // twenty-odd logical pixels between the header and the composer; a cap above that would
    // overflow the page instead of shrinking the line (the line itself scrolls, so it can
    // live — or vanish — at any height).
    final double ceiling = body - 8;
    if (ceiling <= 0) return 0;
    if (cap > ceiling) {
      // A region this short cannot hold both the line and a strip of conversation. The line still
      // gets the height its own key needs (a 24dp key is not reachable), because an unreachable
      // decision is worse than a conversation temporarily reduced to its floor; the transcript's
      // Expanded simply takes what is left.
      final double keyFloor = body < 44 ? body : 44;
      return ceiling < keyFloor ? keyFloor : ceiling;
    }
    if (cap >= 24) return cap;
    return ceiling < 24 ? ceiling : 24;
  }

  /// The tallest this line may get, from the space actually left on screen: what the
  /// page has after the status bar and the keyboard, capped so a small landscape phone
  /// with the keyboard up never gets a card that pushes the transcript off screen, and
  /// so a tall phone never turns the line into a panel. The content scrolls inside it.
  static double maxHeightOf(BuildContext context) {
    final MediaQueryData media = MediaQuery.of(context);
    final double left = media.size.height - media.viewInsets.bottom - media.padding.top;
    final double cap = left * 0.32;
    return cap < 44 ? 44 : (cap > 200 ? 200 : cap);
  }

  @override
  State<AgyPermissionNotice> createState() => _AgyPermissionNoticeState();
}

class _AgyPermissionNoticeState extends State<AgyPermissionNotice> {
  Timer? _tick;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _syncTicker();
  }

  @override
  void didUpdateWidget(AgyPermissionNotice old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
    _syncTicker();
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _tick?.cancel();
    _tick = null;
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    _syncTicker();
  }

  /// One ticker for the line, only while something is pending: the number behind it is a
  /// deadline, so it has to move without the page rebuilding the whole transcript.
  void _syncTicker() {
    final bool wanted = widget.controller.pendingPermissionCount > 0;
    if (!wanted) {
      _tick?.cancel();
      _tick = null;
      return;
    }
    _tick ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() {});
    });
  }

  /// 查看 opens the list of pending requests as a **centred, bounded dialog**.
  ///
  /// Not a bottom sheet: the user's words were 「底部的授权面板挡住内容」, and a sheet that
  /// grows from the bottom edge is the same complaint one tap later. It is also only ever
  /// opened by this key — the page never opens it on its own when a request arrives.
  Future<void> _open() async {
    // The tap says "let me decide", not "let me type": put the field's keyboard away so
    // the dialog is not squeezed behind it.
    FocusManager.instance.primaryFocus?.unfocus();
    await showDialog<void>(
      context: context,
      // No keyboard padding here: `Dialog` already insets itself by `viewInsets` (its own
      // AnimatedPadding), so adding another would lift it twice and leave a gap under it.
      builder: (BuildContext dialog) =>
          _PermissionDialog(controller: widget.controller, clock: widget.clock),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<AgyPermissionEvent> pending = widget.controller.pendingPermissions;
    if (pending.isEmpty) return const SizedBox.shrink();
    final ThemeData theme = Theme.of(context);
    final DshColors dsh = DshColors.of(context);
    final DateTime now = _now();
    final AgyPermissionEvent first = pending.first;
    final String action = agyPermissionAction(first);
    final String label = pending.length == 1
        ? AgyText.permissionWaitingOne(action)
        : AgyText.permissionWaitingMany(pending.length, action);
    final String? target = agyPermissionTarget(first);
    final String? clock = _clockLabel(_remainingMs(first, now));
    return Semantics(
      liveRegion: true,
      container: true,
      // The 6dp gap against the transcript lives **inside** the cap (see the ConstrainedBox
      // below): a margin outside it would make the line cap + 6 tall on the page.
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: widget.maxHeight ?? AgyPermissionNotice.maxHeightOf(context),
        ),
        child: Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: Color.alphaBlend(dsh.warningContainer.withValues(alpha: 0.55), theme.colorScheme.surface),
              shape: Squircle.border(
                AppShape.md,
                side: BorderSide(color: dsh.warning.withValues(alpha: 0.35), width: 0.5),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: Row(
                children: <Widget>[
                  Icon(AppIcons.approval, size: 18, color: dsh.warning),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SingleChildScrollView(
                      primary: false,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(color: dsh.onWarningContainer),
                          ),
                          if (target != null)
                            Text(
                              target,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary),
                            ),
                        ],
                      ),
                    ),
                  ),
                  if (clock != null)
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          clock,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: _overdue(_remainingMs(first, now)) ? dsh.danger : dsh.textTertiary,
                          ),
                        ),
                      ),
                    ),
                  TextButton(
                    onPressed: () => unawaited(_open()),
                    style: TextButton.styleFrom(
                      minimumSize: const Size(44, 40),
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      shape: const StadiumBorder(),
                      textStyle: theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w600),
                    ),
                    child: Text(AgyText.permissionReview, maxLines: 1),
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

/// Every pending request, oldest first, each with its own deadline and its own keys, in a
/// centred dialog with its own close key.
///
/// The list and the pinned line read the same queue, so a row can never outlive the
/// request it answers: answering one row removes exactly that row (the controller is the
/// one that decides), and an expiry takes the row it names.
class _PermissionDialog extends StatefulWidget {
  const _PermissionDialog({required this.controller, this.clock});

  final AgyController controller;
  final DateTime Function()? clock;

  @override
  State<_PermissionDialog> createState() => _PermissionDialogState();
}

class _PermissionDialogState extends State<_PermissionDialog> {
  Timer? _tick;

  DateTime _now() => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    _tick?.cancel();
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  void _answer(String requestId, String optionId) {
    unawaited(widget.controller.answerRequest(requestId, optionId));
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors dsh = DshColors.of(context);
    final List<AgyPermissionEvent> pending = widget.controller.pendingPermissions;
    final DateTime now = _now();
    // Bounded twice, then bounded again by the room its own insets leave: a share of what
    // is really left (the keyboard's inset is not room), a ceiling, and a floor tall enough
    // for the title row — but never a constraint the dialog cannot honour, which would land
    // the overflow on its content instead.
    final MediaQueryData media = MediaQuery.of(context);
    final double available = media.size.height - media.viewInsets.bottom;
    final double share = available * 0.6;
    final double capped = share > 480 ? 480 : (share < 96 ? 96 : share);
    const double insets = 48;
    final double room = available - insets;
    final double dialogCap = capped < room ? capped : (room < 0 ? 0 : room);
    return Dialog(
      // Centred: equal insets above and below (the keyboard is handled by the caller, which
      // pads this dialog out of the way), never wider than a reading column, never flush with
      // any edge.
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        key: agyPermissionDialogKey,
        constraints: BoxConstraints(maxWidth: 460, maxHeight: dialogCap),
        // The whole body scrolls - title row, close key, hint, every request, the footer.
        // Nothing is pinned, so no combination of text scale, landscape and keyboard can
        // leave content without a place to go: the dialog is a window, not a stack.
        child: SingleChildScrollView(
          primary: false,
          padding: const EdgeInsets.fromLTRB(20, 6, 12, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Row(
                children: <Widget>[
                  Flexible(
                    child: Text(
                      AgyText.permissionSheetTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                    icon: const Icon(AppIcons.close),
                  ),
                ],
              ),
              Text(AgyText.permissionSheetHint, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary)),
              const SizedBox(height: AppSpace.md),
              if (pending.isEmpty)
                Text(AgyText.permissionNoPending, style: theme.textTheme.bodySmall?.copyWith(color: dsh.textTertiary))
              else ...<Widget>[
                for (final AgyPermissionEvent request in pending)
                  _RequestRow(
                    key: ValueKey<String>('agy-permission-${request.requestId}'),
                    request: request,
                    now: now,
                    onAnswer: _answer,
                  ),
                const SizedBox(height: AppSpace.sm),
                Text(AgyText.permissionOnceOnly, style: theme.textTheme.labelSmall?.copyWith(color: dsh.textTertiary)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RequestRow extends StatefulWidget {
  const _RequestRow({super.key, required this.request, required this.now, required this.onAnswer});

  final AgyPermissionEvent request;
  final DateTime now;
  final void Function(String requestId, String optionId) onAnswer;

  @override
  State<_RequestRow> createState() => _RequestRowState();
}

class _RequestRowState extends State<_RequestRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final AgyPermissionEvent request = widget.request;
    final DateTime now = widget.now;
    final ThemeData theme = Theme.of(context);
    final DshColors dsh = DshColors.of(context);
    final bool expired = request.expiredAt(now);
    final AgyPermissionOption? allow = request.allowOnce;
    final AgyPermissionOption? reject = request.rejectOnce;
    final String action = agyPermissionAction(request);
    final String title = _reviewText(request.toolName) ?? action;
    final String? detail = _reviewText(request.detail);
    final String? target = detail?.trim() == title.trim() ? null : detail;
    // Native requests can put the command or path in the title without a separate detail.
    final bool showTitlePreview = !_expanded && target == null;
    final String heading = showTitlePreview ? title.replaceAll(RegExp(r'\s+'), ' ').trim() : action;
    final String? clock = _clockLabel(_remainingMs(request, now));
    final bool english = AppLocale.isEnglish;
    final String toggleLabel = _expanded
        ? (english ? 'Hide operation details' : '收起操作详情')
        : (english ? 'Show operation details' : '展开操作详情');
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Expanded(
                child: Text(
                  heading,
                  maxLines: showTitlePreview ? 2 : 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600),
                ),
              ),
              if (clock != null)
                Padding(
                  padding: const EdgeInsets.only(left: AppSpace.sm),
                  child: Text(
                    clock,
                    maxLines: 1,
                    style: theme.textTheme.labelSmall?.copyWith(color: expired ? dsh.danger : dsh.textTertiary),
                  ),
                ),
            ],
          ),
          if (!_expanded && target != null)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                target.replaceAll(RegExp(r'\s+'), ' '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, height: 1.4),
              ),
            ),
          Semantics(
            expanded: _expanded,
            child: TextButton.icon(
              onPressed: () => setState(() => _expanded = !_expanded),
              icon: Icon(_expanded ? AppIcons.collapse : AppIcons.expand, size: 16),
              label: Text(toggleLabel),
            ),
          ),
          if (_expanded)
            DecoratedBox(
              decoration: ShapeDecoration(color: dsh.codeWellBg, shape: Squircle.border(AppShape.md)),
              child: Padding(
                padding: const EdgeInsets.all(AppSpace.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    _ReviewField(label: english ? 'Operation' : '操作', value: title),
                    const SizedBox(height: AppSpace.sm),
                    if (target != null)
                      _ReviewField(label: english ? 'Target or details' : '目标或详情', value: target)
                    else
                      Text(
                        english ? 'No additional target or details were provided.' : '授权请求未附其他目标或详情。',
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: AppSpace.sm),
          if (expired)
            Text(AgyText.permissionExpired, style: theme.textTheme.bodySmall?.copyWith(color: dsh.warning))
          else if (!request.hasOneTimeChoice)
            Text(AgyText.permissionNoOption, style: theme.textTheme.bodySmall?.copyWith(color: dsh.warning))
          else
            Row(
              children: <Widget>[
                if (reject case final AgyPermissionOption option)
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => widget.onAnswer(request.requestId, option.optionId),
                      child: Text(option.label ?? AgyText.permissionReject),
                    ),
                  ),
                if (reject != null && allow != null) const SizedBox(width: AppSpace.sm),
                if (allow case final AgyPermissionOption option)
                  Expanded(
                    child: FilledButton(
                      onPressed: () => widget.onAnswer(request.requestId, option.optionId),
                      child: Text(option.label ?? AgyText.permissionAllowOnce),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _ReviewField extends StatelessWidget {
  const _ReviewField({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final DshColors dsh = DshColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: dsh.codeWellFg)),
        const SizedBox(height: 2),
        Text(value, style: AppType.monoSmall(color: dsh.codeWellFg)),
      ],
    );
  }
}

// Limit the review to the permission event's title and optional summary. The host
// may omit the summary, so never look up raw tool arguments or results as a fallback.
// Preserve line breaks for command review and make control characters visible.
String? _reviewText(String? raw) {
  if (raw == null) return null;
  const int charLimit = 1024;
  const int lineLimit = 16;
  final List<int> prefix = raw.runes.take(charLimit + 1).toList();
  final String text = String.fromCharCodes(prefix.take(charLimit))
      .replaceAll('\r\n', '\n')
      .replaceAll(RegExp(r'[\x00-\x08\x0B-\x1F\x7F-\x9F\u061C\u200E\u200F\u202A-\u202E\u2066-\u2069]'), '�');
  final List<String> lines = text.split('\n');
  if (prefix.length > charLimit || lines.length > lineLimit) {
    return '${lines.take(lineLimit).join('\n')}…';
  }
  return text.trim().isEmpty ? null : text;
}

/// Milliseconds left for one request; null when the host published no deadline.
int? _remainingMs(AgyPermissionEvent request, DateTime now) {
  final int? deadline = request.expiresAtMs;
  return deadline == null ? null : deadline - now.millisecondsSinceEpoch;
}

bool _overdue(int? remainingMs) => remainingMs != null && remainingMs <= 0;

/// 「剩 m:ss」 — the number that makes an expiry visible instead of a surprise.
///
/// Rounded up, so the last second reads 「剩 0:01」 and never 「剩 0:00」 while the request
/// is still answerable.
String? _clockLabel(int? remainingMs) {
  if (remainingMs == null) return null;
  if (remainingMs <= 0) return AgyText.permissionOverdue;
  final int seconds = (remainingMs / 1000).ceil();
  final String tail = (seconds % 60).toString().padLeft(2, '0');
  return AgyText.permissionLeft('${seconds ~/ 60}:$tail');
}
