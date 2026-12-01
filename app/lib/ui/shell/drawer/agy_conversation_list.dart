// agy's conversations, in the drawer's own list.
//
// The drawer lists **one** engine's conversations — the one the page shows — and
// agy is such an engine from the person's point of view even though it keeps its
// own ACP session instead of a DSH conversation. So it gets the same list, in the
// same sidebar, with the same rows ([SessionTile]) and the same 新对话 key.
//
// What it does not do: it never starts the child, never stops it, never refreshes
// it, and never switches engines (that is the engine page's job — there is no
// cross-engine row here). Reopening uses exactly two controller calls, both the
// person's press: `newSession()` from 新对话, and `loadSession(id)` from a row —
// the latter only when the host advertises official `session/load`
// (`canLoadSession`) *and* the page is ready to receive it.
//
// Everything else a row can do is read-only, and says so: with no advertised
// `session/load`, with agy stopped, or while a turn is streaming, the drawer
// opens this device's stored lines ([AgyConversations.rowsOf]) under a
// 「仅本机记录」 title. A conversation is never shown as continuable when the
// host cannot continue it.
//
// The store behind it (`agy_conversations.dart`) is the device's record — the same
// bytes the chat page's 「会话」 sheet writes — so which conversation is which can
// never drift between the two surfaces.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../agy/agy_controller.dart';
import '../../../agy/agy_conversations.dart';
import '../../../agy/agy_history.dart';
import '../../../agy/agy_mode.dart';
import '../../../agy/agy_text.dart';
import '../../../l10n/l10n.dart';
import '../../../state/agy_conversations_state.dart';
import '../../common/app_sheet.dart';
import '../../common/empty_view.dart';
import '../../common/sheet_title_bar.dart';
import '../../common/status_dot.dart';
import '../../theme/app_icons.dart';
import '../../theme/theme.dart';
import 'session_tile.dart';

/// The drawer's list while agy is the mode: the agy conversations this device
/// remembers, with the engine's own state said in words above them.
class AgyConversationList extends ConsumerStatefulWidget {
  const AgyConversationList({super.key, required this.onClose});

  /// Closes the drawer once a conversation is open.
  final VoidCallback onClose;

  @override
  ConsumerState<AgyConversationList> createState() => _AgyConversationListState();
}

class _AgyConversationListState extends ConsumerState<AgyConversationList> {
  /// The controller the shell's mode holds — the same one the chat page draws.
  AgyController? _agy;

  /// The session the list was last refreshed for, so a streaming turn does not
  /// re-read the store on every token (the controller notifies per update).
  String? _lastSession;

  /// Re-reads the store once the page has stopped writing it: a turn notifies
  /// per token, and the drawer only needs what is on disk when it settles.
  Timer? _refreshDebounce;

  @override
  void initState() {
    super.initState();
    // The chat page writes this store while the drawer is closed: read it again
    // when the drawer appears, never on a timer.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(ref.read(agyConversationsProvider.notifier).refresh());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _bindController();
  }

  @override
  void dispose() {
    _refreshDebounce?.cancel();
    _agy?.removeListener(_changed);
    super.dispose();
  }

  /// Listens to the controller so the current row, its running dot and the state
  /// line follow what agy is doing — a list that only read it once would keep
  /// pointing at a session the page has already left.
  void _bindController() {
    final AgyController next = ref.read(agyModeProvider.notifier).controller;
    if (identical(next, _agy)) return;
    _agy?.removeListener(_changed);
    _agy = next;
    _lastSession = next.sessionId;
    next.addListener(_changed);
  }

  void _changed() {
    if (!mounted) return;
    final String? id = _agy?.sessionId;
    if (id != _lastSession) {
      _lastSession = id;
      // A new or reopened session is a new row (and a new title): re-read the
      // store rather than guessing what the page recorded.
      unawaited(ref.read(agyConversationsProvider.notifier).refresh());
    }
    _refreshDebounce?.cancel();
    _refreshDebounce = Timer(const Duration(milliseconds: 600), () {
      if (mounted) unawaited(ref.read(agyConversationsProvider.notifier).refresh());
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    _bindController();
    final AsyncValue<List<AgyConversation>> loaded = ref.watch(agyConversationsProvider);
    final List<AgyConversation> kept = loaded.value ?? const <AgyConversation>[];
    final AgyController agy = _agy ?? ref.read(agyModeProvider.notifier).controller;
    final String? current = agy.sessionId;
    return ListView(
      padding: const EdgeInsets.fromLTRB(0, 2, 0, 16),
      children: <Widget>[
        ?_statusLine(agy),
        if (loaded.value == null)
          const SizedBox(height: 1)
        else if (kept.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 24),
            child: EmptyView(
              compact: true,
              icon: AppIcons.chat,
              title: context.l10n.shellNoChatsYet,
            ),
          )
        else
          for (final AgyConversation row in kept)
            SessionTile(
              key: ValueKey<String>('agy-${row.id}'),
              title: row.title.isEmpty ? AgyText.newSession : row.title,
              // A running turn belongs to the conversation it writes into.
              running: row.id == current && agy.streaming,
              current: row.id == current,
              onTap: () => unawaited(_open(row)),
              onLongPress: () => unawaited(_forget(context, row)),
            ),
      ],
    );
  }

  /// The engine's own state, above its conversations: stopped and busy are the
  /// two moments a row cannot do what its tap implies, so they are said here
  /// rather than discovered by pressing.
  ///
  /// Null while agy is healthy — a ready engine needs no line.
  Widget? _statusLine(AgyController agy) {
    final (StatusTone, String)? status = switch (agy.phase) {
      AgyPhase.connecting => (StatusTone.busy, AgyText.statusConnecting),
      AgyPhase.busy => (StatusTone.busy, AgyText.statusBusy),
      AgyPhase.authRequired => (StatusTone.warn, AgyText.statusAuth),
      AgyPhase.unavailable => (StatusTone.error, AgyText.statusUnavailable),
      AgyPhase.failed => (StatusTone.error, AgyText.statusFailed),
      AgyPhase.stopped => (StatusTone.idle, AgyText.statusStopped),
      AgyPhase.ready => null,
    };
    if (status == null) return null;
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    // What the rows can promise right now: with no advertised session/load they
    // are a local record either way; with it, only a running agy can reopen one.
    final String? note = !agy.canLoadSession
        ? AgyText.localRecordNote
        : (agy.phase == AgyPhase.ready ? null : AgyText.localRecordStopped);
    return Padding(
      key: const ValueKey('agy-drawer-state'),
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              StatusDot(tone: status.$1, size: 7),
              const SizedBox(width: AppSpace.xs),
              Expanded(
                child: Text(
                  status.$2,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          if (note != null)
            Padding(
              key: const ValueKey('agy-drawer-note'),
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                note,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.35),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _open(AgyConversation row) async {
    final bool close = await openAgyConversation(context, ref, row);
    if (close && mounted) widget.onClose();
  }

  /// Forgetting a row is asked for, never a stray long press. The agy session
  /// itself stays with the host; only this device's way back goes.
  Future<void> _forget(BuildContext context, AgyConversation row) async {
    final bool? confirmed = await showDialog<bool>(
      context: context,
      builder: (BuildContext context) => AlertDialog(
        title: Text(AgyText.forgetTitle),
        content: Text(AgyText.forgetBody(row.title.isEmpty ? AgyText.newSession : row.title)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(MaterialLocalizations.of(context).cancelButtonLabel),
          ),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(AgyText.forgetConversation)),
        ],
      ),
    );
    if (confirmed ?? false) await ref.read(agyConversationsProvider.notifier).forget(row.id);
  }
}

/// Opens one remembered agy conversation — the drawer's one rule, used by the
/// list and by its search sheet.
///
/// Answers whether the drawer should close (the conversation is on screen now,
/// or it already was). Everything that cannot reopen says so without changing
/// anything on the host: a streaming turn refuses the switch, and a conversation
/// that cannot be resumed is shown read-only, under a title that says so.
Future<bool> openAgyConversation(BuildContext context, WidgetRef ref, AgyConversation row) async {
  final AgyController agy = ref.read(agyModeProvider.notifier).controller;
  if (row.id == agy.sessionId) return true;
  // One session, one turn: switching while agy answers would take the page out of
  // the turn it is drawing. The row stays put and the reason is said.
  if (agy.streaming) {
    _say(context, AgyText.switchWhileBusy);
    return false;
  }
  if (!agy.canLoadSession) {
    await showAgyLocalRecord(context, row, note: AgyText.localRecordNote);
    return false;
  }
  if (agy.phase != AgyPhase.ready) {
    // The host has no session to hand over while it is stopped or failed: say
    // what the stored lines are, and what starting would allow.
    await showAgyLocalRecord(context, row, note: AgyText.localRecordStopped);
    return false;
  }
  // The controller refuses a switch mid-turn too; asking it here keeps the drawer
  // from starting a call it knows will be refused (`canSwitchSession`).
  if (!agy.canSwitchSession) {
    _say(context, AgyText.switchWhileBusy);
    return false;
  }
  final bool opened = await agy.loadSession(row.id);
  if (!opened) {
    if (context.mounted) _say(context, AgyText.resumeFailed);
    return false;
  }
  // The session is open again — but a reopen is only a *reopen* if the lines come
  // with it. agy advertises `session/load` and the host switches the session; this
  // client does not yet adopt the replayed conversation (see `agy-models`'
  // client-buffer + ordering work), so the page can land on an empty transcript.
  // Rather than let an empty page read as an empty conversation, show what this
  // device kept and say why. When the replay is wired, `items` will not be empty
  // and this note disappears on its own.
  if (agy.transcript.items.isEmpty && context.mounted) {
    await showAgyLocalRecord(context, row, note: AgyText.localRecordReopened);
  }
  return true;
}

/// 「这个 agy 不声明 session/load」, said where the person pressed the row.
Future<void> showAgyResumeUnsupported(BuildContext context) async {
  _say(context, AgyText.resumeUnsupported);
}

/// The stored lines of one conversation, read-only.
///
/// No composer, no send, no model chip: this is the local copy of what was said,
/// shown when the session itself cannot be opened. [note] is the sentence that
/// says why — never a promise that the conversation can continue.
Future<void> showAgyLocalRecord(BuildContext context, AgyConversation row, {required String note}) async {
  final List<AgyHistoryRow> rows = await AgyConversations.rowsOf(row.id);
  if (!context.mounted) return;
  await showAppSheet<void>(
    context,
    isScrollControlled: true,
    builder: (BuildContext sheet) => _AgyLocalRecordSheet(row: row, rows: rows, note: note),
  );
}

class _AgyLocalRecordSheet extends StatelessWidget {
  const _AgyLocalRecordSheet({required this.row, required this.rows, required this.note});

  final AgyConversation row;
  final List<AgyHistoryRow> rows;
  final String note;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return SafeArea(
      top: false,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          key: const ValueKey('agy-local-record'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitleBar(AgyText.localRecordTitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.sm),
              child: Text(
                row.title.isEmpty ? AgyText.newSession : row.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.sm),
              child: Text(
                note,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.warning, height: 1.4),
              ),
            ),
            const Divider(height: 1),
            Flexible(
              child: rows.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.fromLTRB(kSheetGutter, AppSpace.md, kSheetGutter, AppSpace.md),
                      child: Text(
                        AgyText.localRecordEmpty,
                        style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                      ),
                    )
                  : ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(kSheetGutter, AppSpace.sm, kSheetGutter, AppSpace.md),
                      itemCount: rows.length,
                      itemBuilder: (BuildContext context, int index) => _line(context, rows[index], index),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// One stored line: the person's, or the agent's. Plain text on purpose — a
  /// read-only copy must not look like something that can be answered.
  Widget _line(BuildContext context, AgyHistoryRow row, int index) {
    final ThemeData theme = Theme.of(context);
    final ColorScheme scheme = theme.colorScheme;
    final bool mine = row.isUser;
    return Padding(
      padding: EdgeInsets.only(top: index == 0 ? 0 : AppSpace.sm),
      child: Container(
        key: ValueKey<String>('agy-record-$index'),
        alignment: mine ? AlignmentDirectional.centerEnd : AlignmentDirectional.centerStart,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: mine ? scheme.primary.withValues(alpha: 0.10) : scheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(AppShape.md),
        ),
        child: Text(
          row.text,
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurface, height: 1.4),
        ),
      ),
    );
  }
}

/// The drawer's search, over agy's conversations instead of DSH sessions: one
/// bar either way, and it searches the list under it.
Future<void> showAgyConversationSearch(BuildContext context) =>
    showAppSheet<void>(context, isScrollControlled: true, builder: (_) => const _AgySearchSheet());

class _AgySearchSheet extends ConsumerStatefulWidget {
  const _AgySearchSheet();

  @override
  ConsumerState<_AgySearchSheet> createState() => _AgySearchSheetState();
}

class _AgySearchSheetState extends ConsumerState<_AgySearchSheet> {
  final TextEditingController _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    final String needle = _query.text.trim().toLowerCase();
    final List<AgyConversation> kept = <AgyConversation>[
      for (final AgyConversation row in ref.watch(agyConversationsProvider).value ?? const <AgyConversation>[])
        if (needle.isEmpty || (row.title.isEmpty ? AgyText.newSession : row.title).toLowerCase().contains(needle)) row,
    ];
    final AgyController agy = ref.read(agyModeProvider.notifier).controller;
    final String? current = agy.sessionId;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            SheetTitleBar(AgyText.conversationsTitle),
            Padding(
              padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, AppSpace.sm),
              child: TextField(
                controller: _query,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                style: theme.textTheme.bodyLarge,
                decoration: InputDecoration(
                  hintText: context.l10n.shellSearchChats,
                  prefixIcon: Icon(AppIcons.search, size: 20, color: colors.textTertiary),
                  isDense: true,
                ),
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(0, 0, 0, AppSpace.md),
                children: <Widget>[
                  for (final AgyConversation row in kept)
                    SessionTile(
                      key: ValueKey<String>('agy-search-${row.id}'),
                      title: row.title.isEmpty ? AgyText.newSession : row.title,
                      running: row.id == current && agy.streaming,
                      current: row.id == current,
                      onTap: () => unawaited(_open(row)),
                      onLongPress: null,
                    ),
                  if (kept.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: AppSpace.md, horizontal: kSheetGutter),
                      child: Text(
                        AgyText.noSessions,
                        style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _open(AgyConversation row) async {
    final NavigatorState navigator = Navigator.of(context);
    final bool close = await openAgyConversation(context, ref, row);
    if (close && mounted) navigator.pop();
  }
}

/// One short sentence in the drawer's own corner (a snack bar has no other home
/// when the drawer is an overlay).
void _say(BuildContext context, String text) {
  final ScaffoldMessengerState? messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}
