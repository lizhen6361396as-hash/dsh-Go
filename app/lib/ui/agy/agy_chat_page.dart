// Antigravity (agy): its own conversation, drawn with the chat's own rows.
//
// The rows are the app's real ones — [UserBubble], [AssistantMessage] (markdown,
// thinking, streaming), [AgyToolRow] and [NoticeRow] — and the input is the real
// [Composer]. Only the list around them belongs to agy, because the DSH list is
// built on `chatProvider`; agy has its own ACP session and never joins a DSH
// conversation.
//
// Entered from 切换主机 → 本机 → 本机 · agy (the same surface as 本机 · Pi) and
// from 全部功能. A separate page is deliberate: the DSH/Pi routing and the
// delegation enum stay untouched, so switching back is exactly where it was.
library;

import 'dart:async';

import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../agy/agy_attachments.dart';
import '../../agy/agy_controller.dart';
import '../../agy/agy_conversations.dart';
import '../../agy/agy_history.dart';
import '../../agy/agy_turn_draft.dart';
import '../../l10n/l10n.dart';
import '../../state/attachments.dart' show DraftAttachment;
import 'agy_attachment_strip.dart';
import 'agy_engine_strip.dart';
import 'agy_notice_row.dart';
import 'agy_permission_notice.dart';
import 'agy_tool_row.dart';
import '../../agy/agy_text.dart';
import '../../agy/agy_wire.dart';
import '../shell/drawer/agy_conversation_list.dart' show openAgyConversation;
import '../chat/composer.dart';
import '../chat/widgets/assistant_message.dart';
import '../chat/widgets/chat_card.dart';
import '../chat/widgets/notice_row.dart';
import '../chat/widgets/user_bubble.dart';
import '../common/status_dot.dart';
import '../theme/app_icons.dart';
import '../theme/backdrop.dart';
import '../theme/glass.dart';
import '../theme/shapes.dart';
import '../theme/theme.dart';

/// The transcript list's key: the one scrollable a test means when it says "the
/// conversation".
const Key agyTranscriptKey = ValueKey<String>('agy-transcript');

class AgyChatPage extends ConsumerStatefulWidget {
  const AgyChatPage({
    super.key,
    this.transport,
    this.controller,
    this.embedded = false,
    this.onOpenDrawer,
    this.modelAction,
  });

  /// Test seam. Null uses the real `dsh/agy_acp` channels.
  final AgyTransport? transport;

  /// agy's own model picker, drawn where the chat's model chip sits (top bar,
  /// right of the title). Null: no model entry — the page keeps today's layout,
  /// and the composer still works: this slot never decides whether a send is
  /// allowed.
  final Widget? modelAction;

  /// The shell's controller when agy is the selected mode. Null: this page owns
  /// a controller (the 全部功能 route).
  final AgyController? controller;

  /// Drawn as the chat page's body (no backdrop/scaffold, drawer key instead of
  /// back).
  final bool embedded;
  final VoidCallback? onOpenDrawer;

  @override
  ConsumerState<AgyChatPage> createState() => _AgyChatPageState();
}

class _AgyChatPageState extends ConsumerState<AgyChatPage> with WidgetsBindingObserver {
  late final AgyController _agy;
  late final bool _owned;
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  int _count = 0;
  List<AgyConversation> _sessions = const <AgyConversation>[];

  /// The conversation kept on this device: reopened pages show it while the agent
  /// catches up (Pi's rule — the rows are the app's, not the agent's).
  Timer? _saveDebounce;

  /// The floating 「回到底端」 key. DSH's own rule (`chat_list.dart`'s `_showJump`):
  /// it appears once the person has scrolled away from the newest row, never
  /// otherwise — and it is a notifier, not `setState`, because a scrolling list
  /// must not rebuild its rows to toggle one key.
  final ValueNotifier<bool> _showJump = ValueNotifier<bool>(false);

  /// Far enough to count as "reading history" (and near enough to count as "at the
  /// end"): two thresholds, so a row that grows under the finger cannot flicker it.
  static const double _jumpShowGap = 120;
  static const double _jumpHideGap = 24;

  @override
  void initState() {
    super.initState();
    _owned = widget.controller == null;
    _agy = (widget.controller ?? AgyController(transport: widget.transport ?? AgyChannelTransport()))
      ..addListener(_changed);
    WidgetsBinding.instance.addObserver(this);
    _scroll.addListener(_onScroll);
    unawaited(_loadSessions());
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_bootstrap()));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _agy.removeListener(_changed);
    // Only a page that created the controller may close it; the shell's
    // controller outlives this widget on purpose. Either way the card on it is
    // cancelled on the wire: a permission prompt must not outlive its screen.
    // Leaving the page does not end the agy session — the same rule Pi follows: the child, its
    // running turn and its history stay with the process, and the next open reattaches to them.
    // Only the permission card, which must not outlive its screen, is cancelled on the wire.
    _saveDebounce?.cancel();
    _scroll.removeListener(_onScroll);
    _showJump.dispose();
    unawaited(_saveHistory());
    _agy.cancelPendingPermission();
    if (_owned) unawaited(_agy.detach());
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // A background trip is **temporary**: the request keeps its id, its card and its deadline, so
    // coming back to a still-live prompt does not turn it into a withdrawal the agent never heard.
    // What actually stops a background approval is the host's own gate — `answer()` refuses every
    // answer while the app is not on screen — so keeping the card here adds no authority.
    //
    // `detached` is not temporary: the page is going away, so it withdraws what it was showing, on
    // the wire and (only) once the host acknowledges it. `resumed` needs nothing: the strip reads
    // the queue on the next frame.
    if (state == AppLifecycleState.detached) _agy.cancelPendingPermission();
  }

  /// History first, then the session: the page has to know which session it is
  /// reopening before it asks the host, or it would stop the running one.
  Future<void> _bootstrap() async {
    await _loadHistory();
    if (!mounted) return;
    await _agy.open();
    if (!mounted) return;
    unawaited(_rememberCurrent());
  }

  Future<void> _loadHistory() async {
    AgyHistory history = AgyHistory.empty();
    try {
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      history = AgyHistory.fromJson(prefs.getString(AgyHistory.storageKey));
    } catch (_) {
      // A broken copy is an empty copy; the conversation itself is the agent's.
    }
    if (!mounted) return;
    final AgyHistorySession? latest = history.latest;
    if (latest == null) return;
    _agy.preferSession(latest.id);
    if (_agy.transcript.isEmpty) {
      // Shown as history, not as a live turn: no turn is invented here.
      for (final AgyHistoryRow row in latest.rows) {
        if (row.isUser) {
          _agy.transcript.addUser(row.text);
        } else {
          _agy.transcript.appendText(row.text);
          _agy.transcript.finish();
        }
      }
      if (mounted) setState(() {});
    }
  }

  void _scheduleSave() {
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 900), () => unawaited(_saveHistory()));
  }

  Future<void> _saveHistory() async {
    final String? id = _agy.sessionId;
    if (id == null || id.isEmpty) return;
    if (_agy.transcript.streaming) return;
    final List<AgyHistoryRow> rows = agyHistoryRowsOf(_agy.transcript.items);
    if (rows.isEmpty) return;
    // Reopening a conversation replays it: `loadSession` clears the transcript and
    // rebuilds it from whatever the host replays — recent turns only, or none at
    // all while a replay is still arriving. Writing that copy back would shrink the
    // conversation on this device a little more on every reopen, so a shorter copy
    // never replaces a longer one. (An empty transcript already returned above, and
    // a genuinely different conversation has its own id.)
    final List<AgyHistoryRow> kept = await AgyConversations.rowsOf(id);
    if (rows.length < kept.length) return;
    String title = '';
    for (final AgyConversation ref in _sessions) {
      if (ref.id == id) {
        title = ref.title;
        break;
      }
    }
    // One conversation, written through the store: a read-modify-write that
    // touches only this id. Keeping a copy of the whole document here and writing
    // it back would resurrect a conversation the drawer forgot while this page was
    // open — and two read-modify-writes racing would each keep half of it.
    await AgyConversations.putRows(id, title: title, rows: rows);
  }

  void _changed() {
    if (!mounted) return;
    _scheduleSave();
    // The pending approval is no longer a row in this list: it is pinned above the
    // composer (AgyPermissionNotice), so a new request never moves the transcript and
    // reading older rows can never scroll it away. Only rows count here.
    final int next = _agy.transcript.items.length;
    final bool follow = next != _count && _atBottom;
    _count = next;
    setState(() {});
    if (follow) _scrollToEnd();
    final String? id = _agy.sessionId;
    if (!_owned && id != null && _sessions.every((AgyConversation ref) => ref.id != id)) {
      unawaited(_rememberCurrent());
    }
  }

  bool get _atBottom {
    if (!_scroll.hasClients) return true;
    final ScrollPosition position = _scroll.position;
    return position.maxScrollExtent - position.pixels <= 48;
  }

  /// Shows the key when the list is away from its end, hides it when it is back.
  ///
  /// A stream that appends rows while the person reads history must not move the
  /// view (that is `_changed`'s `follow` rule); what it may do is keep this key
  /// on screen, because the newest row really is below.
  void _onScroll() {
    if (!_scroll.hasClients) return;
    final ScrollPosition position = _scroll.position;
    final double gap = position.maxScrollExtent - position.pixels;
    final bool show = _showJump.value ? gap > _jumpHideGap : gap > _jumpShowGap;
    if (show != _showJump.value) _showJump.value = show;
  }

  /// 「回到底端」: animate to the newest row, then follow again (`_atBottom` is
  /// what `_changed` reads, so one jump re-arms the stream's auto-scroll).
  void _jumpToLatest() {
    _showJump.value = false;
    if (!_scroll.hasClients) return;
    final ScrollPosition position = _scroll.position;
    final double target = position.maxScrollExtent;
    if (target - position.pixels <= 0.5) return;
    unawaited(
      _scroll.animateTo(target, duration: AppMotion.of(context, AppMotion.standard), curve: AppMotion.std).then((_) {
        if (!mounted || !_scroll.hasClients) return;
        final ScrollPosition end = _scroll.position;
        // A finger on the list interrupts the animation, and Flutter completes the
        // future right there: the view then sits where the person put it, so this key
        // keeps its promise only when the animation actually reached its target.
        if ((end.pixels - target).abs() > 0.5) return;
        // The list can still be laying out (a stream appending a row, a taller line):
        // the animation then ends a pixel or two short of the newest row. Landing on
        // the end is the whole promise of this key, so finish the job.
        if (end.maxScrollExtent - end.pixels > 0.5) end.jumpTo(end.maxScrollExtent);
      }),
    );
  }

  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  void _send() {
    final String text = _input.text;
    // Pictures are a prompt on their own: "look at this" needs no words. Nothing
    // at all is still not a turn.
    final List<DraftAttachment> pictures = ref.read(agyDraftImagesProvider);
    if (text.trim().isEmpty && pictures.isEmpty) return;
    if (!_agy.canSend) return;
    // Clear only after the controller accepted the turn into this session; a
    // refused send keeps the words and every picture exactly where the person
    // left them (the draft is read, never taken, before that answer).
    //
    // `pictures` rides along with the wire blocks because the controller is what
    // keeps the failed turn's copy: the answer comes back long after this method
    // returns, and the same bytes are what 「恢复到输入框」 puts back.
    if (!_agy.beginSend(text, images: agyPromptImages(pictures), pictures: pictures)) return;
    final ChatItem? sent = _agy.transcript.items.isEmpty ? null : _agy.transcript.items.last;
    _input.clear();
    if (pictures.isNotEmpty) {
      ref.read(agyDraftImagesProvider.notifier).clear();
      // The row the controller just added, keyed by its own seq: agy has no
      // session store to echo an attachment back from, so the bytes shown above
      // the bubble are the ones the person picked.
      if (sent is UserChatItem) ref.read(agySentImagesProvider.notifier).remember(sent.seq, pictures);
    }
    unawaited(
      _rememberCurrent(
        title: switch (text.trim()) {
          '' => AgyAttachmentText.pictureOnlyTitle,
          final String typed => typed.split('\n').first,
        },
      ),
    );
  }

  Future<void> _newSession() async {
    final bool created = await _agy.newSession();
    if (!created) return;
    _forgetComposerPictures();
    _rememberCurrent(title: AgyText.newSession);
    if (mounted) _scrollToEnd();
  }

  /// A different conversation starts without the previous one's draft or its
  /// sent pictures: both belong to the thread that was on screen.
  void _forgetComposerPictures() {
    ref.read(agyDraftImagesProvider.notifier).clear();
    ref.read(agySentImagesProvider.notifier).clear();
  }

  /// One rule for reopening, shared with the drawer (`openAgyConversation`): the
  /// current conversation just closes, a turn in flight refuses, a host without
  /// `session/load` (or a page that is not ready) opens the device's own record
  /// read-only, and only a ready host with the capability really resumes.
  Future<void> _openConversation(AgyConversation row) async {
    final String? before = _agy.sessionId;
    await openAgyConversation(context, ref, row);
    if (!mounted) return;
    // A replay the host cut short: said once, in the chat's own voice, right after
    // the switch. `replayTruncated == false` is not a promise of a full history, so
    // this only ever claims what came back.
    final String? now = _agy.sessionId;
    if (now != null && now != before && _agy.replayTruncated) {
      _toast(AgyText.replayTruncated(_agy.replayCount));
    }
    // A different conversation starts at its own first row: the key belongs to the
    // thread on screen, and following starts again at its newest line.
    _showJump.value = false;
    if (_agy.sessionId != before) _forgetComposerPictures();
    _scrollToEnd();
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  /// The device's record of agy conversations — the same store the drawer lists
  /// (`agy_conversations.dart`), so a conversation forgotten there cannot come
  /// back the next time this page saves.
  Future<void> _loadSessions() async {
    final List<AgyConversation> rows = await AgyConversations.load();
    if (mounted) setState(() => _sessions = rows);
  }

  Future<void> _rememberCurrent({String? title}) async {
    final String? id = _agy.sessionId;
    if (id == null || id.isEmpty) return;
    String shown = title ?? '';
    if (shown.isEmpty) {
      for (final AgyConversation ref in _sessions) {
        if (ref.id == id) {
          shown = ref.title;
          break;
        }
      }
    }
    if (shown.isEmpty) shown = AgyText.newSession;
    final List<AgyConversation> next = await AgyConversations.rememberSaved(id, title: shown);
    if (mounted) setState(() => _sessions = next);
  }

  Future<void> _showSessionSheet() {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (BuildContext sheet) => SafeArea(
        top: false,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(sheet).height * 0.7),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
            children: <Widget>[
              // The engine's own controls, on the surface that owns the session.
              // The page draws no permanent status card any more (the user's
              // 「大黑框」), so while agy is healthy this is where 启动 · 停止 ·
              // 诊断 live — one tap from the status pill that says 「agy 就绪」.
              AgyEngineSheetRow(
                controller: _agy,
                onDone: () {
                  if (sheet.mounted) Navigator.of(sheet).pop();
                },
              ),
              AgyExecutionModeRow(controller: _agy),
              Text(AgyText.sessionLabel, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpace.sm),
              Text(
                _agy.sessionId ?? AgyText.noSession,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
              const SizedBox(height: AppSpace.md),
              for (final AgyConversation ref in _sessions)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(AppIcons.history),
                  title: Text(ref.title.isEmpty ? ref.id : ref.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: ref.title.isEmpty ? null : Text(ref.id, maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing: ref.id == _agy.sessionId
                      ? Icon(AppIcons.selected, size: 20, color: theme.colorScheme.primary)
                      : null,
                  enabled: _agy.canLoadSession && ref.id != _agy.sessionId,
                  onTap: () {
                    Navigator.of(sheet).pop();
                    unawaited(_openConversation(ref));
                  },
                ),
              if (!_agy.canLoadSession)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpace.sm),
                  child: Text(
                    AgyText.resumeUnsupported,
                    style: theme.textTheme.bodySmall?.copyWith(color: colors.warning),
                  ),
                ),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const Icon(AppIcons.newChat),
                title: Text(AgyText.newSession),
                onTap: () {
                  Navigator.of(sheet).pop();
                  unawaited(_newSession());
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  _AgyStatus get _status => switch (_agy.phase) {
    AgyPhase.connecting => _AgyStatus(StatusTone.busy, AgyText.statusConnecting),
    AgyPhase.ready => _AgyStatus(StatusTone.ok, AgyText.statusReady),
    // A stop in progress is not the same claim as 「生成中」: the person pressed the key and the
    // header says so immediately, while the page stays busy until the agent actually settles.
    AgyPhase.busy => _AgyStatus(StatusTone.busy, _agy.stopping ? AgyText.stopping : AgyText.statusBusy),
    AgyPhase.authRequired => _AgyStatus(StatusTone.warn, AgyText.statusAuth),
    AgyPhase.unavailable => _AgyStatus(StatusTone.error, AgyText.statusUnavailable),
    AgyPhase.failed => _AgyStatus(StatusTone.error, AgyText.statusFailed),
    AgyPhase.stopped => _AgyStatus(StatusTone.idle, AgyText.statusStopped),
  };

  /// How tall the bottom block may be. On a tall phone it is unbounded (the blocks inside it are
  /// compact by design); in a short viewport it may never claim more than what is left once the
  /// header and a readable strip of conversation are accounted for, so the page's own column cannot
  /// overflow — the block scrolls instead.
  ///
  /// [usable] is the height this page really got, which is **not** `MediaQuery.size.height`: a
  /// parent `Scaffold` with `resizeToAvoidBottomInset` shrinks the body around the keyboard and drops
  /// `viewInsets` with it, so subtracting `viewInsets` here counted the keyboard twice. That is how a
  /// landscape phone with the keyboard up got a ceiling 160dp too generous — and the page's own
  /// column overflowed while this ceiling was meant to make that impossible.
  double _bottomBudget(BuildContext context, double usable) {
    // The header says how tall it is (a 44dp key, taller at large text) instead of a flat guess: a
    // fixed 96dp reserve took 40dp of the composer's room in the one shape this ceiling exists for.
    final double headerReserve = _Header.heightOf(context);
    // What the conversation keeps: a readable strip, or — while a request waits — the pending
    // line's own floor, since a 44dp key clipped to less is not a key a finger can hit.
    final double minBody = _agy.pendingPermissions.isEmpty ? 64 : AgyPermissionNotice.minHeight;
    final double budget = usable - headerReserve - minBody;
    return budget < 0 ? 0 : budget;
  }

  @override
  Widget build(BuildContext context) {
    final _AgyStatus status = _status;
    // The composer's pictures: read here so the ＋ tray, an empty field that may
    // still send, and the send itself all agree on one list.
    final List<DraftAttachment> pictures = ref.watch(agyDraftImagesProvider);
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    // Built here, never inside the LayoutBuilder below: `_body()` reads a provider, and a
    // `ref.watch` in a builder runs while the frame is being laid out — after this element's own
    // build is over, which is not a place the page may depend on a provider from.
    final Widget transcript = _body();
    final Widget content = LayoutBuilder(
      builder: (BuildContext context, BoxConstraints viewport) {
        final double topInset = MediaQuery.paddingOf(context).top;
        // The parent already took the keyboard out of these constraints (a `Scaffold` that resizes
        // its body does, and drops `viewInsets` with it), so the strip this page draws for the
        // status bar is the only inset left to hold back.
        final double usable = viewport.hasBoundedHeight ? viewport.maxHeight - topInset : double.infinity;
        return Column(
          children: <Widget>[
            SizedBox(height: topInset),
            _Header(
              status: status,
              embedded: widget.embedded,
              modelAction: widget.modelAction,
              onBack: () => Navigator.of(context).maybePop(),
              onDrawer: widget.onOpenDrawer,
              onSession: _showSessionSheet,
              onNewSession: () => unawaited(_newSession()),
            ),
            Expanded(
              // 正文区:header 与 composer 之间的全部空间。这里放一个 LayoutBuilder,授权条
              // 的高度上限就来自「真正剩下的空间」(已扣掉键盘),而不是 MediaQuery 估算。
              child: LayoutBuilder(
                builder: (BuildContext context, BoxConstraints body) => Column(
                  children: <Widget>[
                    // 待处理的授权:在布局流里,header 之下、transcript 之上 —— 不是浮层,
                    // 也不在输入条上方盖住内容。空队列时高度为 0,不占位;封顶内滚动。
                    AgyPermissionNotice(controller: _agy, maxHeight: AgyPermissionNotice.capFor(body.maxHeight)),
                    Expanded(
                      child: Stack(
                        children: <Widget>[
                          transcript,
                          // 回到底端: the chat's own key, drawn only while the newest row
                          // is out of sight, floated just above the composer so a keyboard,
                          // a short thread or a narrow phone never has to be handled
                          // specially.
                          Positioned(
                            right: AppSpace.floatInset + 4,
                            bottom: 8,
                            child: _JumpToLatest(visible: _showJump, onTap: _jumpToLatest),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            // The bottom block (engine line, escalation, composer) is bounded in a short viewport: a
            // landscape phone with the keyboard up can leave less height than the header and this block
            // need together, and an unbounded block then overflows the page's own column. Squeezed, it
            // scrolls bottom-aligned, so the composer is still what sits nearest the keyboard while the
            // conversation keeps what is left.
            //
            // Deliberately **not** a `Flexible`: a flex sibling would take a share of the free space
            // from the transcript even when the composer needs a fraction of it, which is exactly the
            // blank gap this must not introduce in an ordinary portrait. It is a plain child with a
            // ceiling, so `Expanded` below still receives everything the block does not use.
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: _bottomBudget(context, usable)),
              child: SingleChildScrollView(
                reverse: true,
                child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(AppSpace.floatInset, 4, AppSpace.floatInset, 8),
                    // Above the composer, where the chat page puts its own inline
                    // banner: the state belongs next to the thing that sends, not in a
                    // block under the header (and it draws nothing at all while agy is
                    // healthy). 启动 · 停止 · 诊断 stay reachable from the header pill.
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: <Widget>[
                        AgyEngineBar(controller: _agy, sparse: _agy.transcript.items.isEmpty),
                        // The bar's own gap, placed by the page: a gap inside the bar would
                        // measure as zero against the composer.
                        if (AgyEngineBar.neededFor(_agy)) const SizedBox(height: AgyEngineBar.gap),
                        // The bounded escalation: the agent ignored the stop, so the only thing left is
                        // the person's own process stop. It is offered, never pressed automatically.
                        if (_agy.stopEscalated && _agy.turnOpen)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: Row(
                              children: <Widget>[
                                Expanded(
                                  child: Text(
                                    AgyText.stopEscalatedHint,
                                    style: theme.textTheme.bodySmall?.copyWith(color: colors.warning),
                                  ),
                                ),
                                const SizedBox(width: AppSpace.sm),
                                TextButton(
                                  onPressed: () => unawaited(_agy.shutdown()),
                                  child: Text(AgyText.stopAgy),
                                ),
                              ],
                            ),
                          ),
                        // 待处理的授权:composer 正上方的一条固定提示,不在滚动区里 —— 键盘弹起、
                        // 正在看旧消息都不会把它顶出屏幕。它只读 controller,从不自己批准。
                        Composer(
                          controller: _input,
                          // The page's own state line and cards say why a send is
                          // refused; the composer keeps its normal look and only locks.
                          connected: true,
                          running: _agy.streaming,
                          // The stop key already turned busy; the composer keeps it disabled until the turn
                          // really settles, so a second press cannot look like a second stop.
                          stopping: _agy.stopping,
                          busy: _agy.phase != AgyPhase.ready && _agy.phase != AgyPhase.busy,
                          sessionReady: true,
                          placeholder: AgyText.placeholder,
                          maxLines: 6,
                          keyboardInset: MediaQuery.viewInsetsOf(context).bottom,
                          // The three attachment sockets, used exactly as the DSH chat
                          // uses them: the ＋ key, the tray that unfolds above the field,
                          // and the rule that pictures make an empty field sendable.
                          leading: const AgyAttachButton(),
                          tray: pictures.isEmpty ? null : const AgyAttachmentStrip(),
                          hasAttachments: pictures.isNotEmpty,
                          onSend: _send,
                          onStop: () => unawaited(_agy.stopTurn()),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
    // Embedded hosts draw their own page chrome, but a Material ancestor is not optional: the
    // body contains the real Composer, and a TextField without one is an assertion. Wrapping here
    // keeps the page usable in any host (the shell, a test harness) without changing the layout.
    if (widget.embedded) {
      return Material(type: MaterialType.transparency, child: content);
    }
    return AppBackdrop(
      child: Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: content),
    );
  }

  Widget _body() {
    final List<ChatItem> items = _agy.transcript.items;
    // Read here — during this page's build — so a row can be told whether it has pictures to draw:
    // a `ref.watch` inside an item builder would run outside the build of this element.
    final Map<int, List<DraftAttachment>> sentPictures = ref.watch(agySentImagesProvider);
    final bool showAuth = _agy.phase == AgyPhase.authRequired;
    final bool showUnavailable = _agy.phase == AgyPhase.unavailable && items.isEmpty;
    final bool showFailed = _agy.phase == AgyPhase.failed && items.isEmpty;

    if (items.isEmpty && !showAuth && !showUnavailable && !showFailed) {
      // The host has not answered yet, or agy is not running: both are states, and
      // the body says which one instead of being empty.
      return _Empty(phase: _agy.phase, onStart: () => unawaited(_agy.refresh()));
    }
    final int lastAssistant = items.lastIndexWhere((ChatItem item) => item is AssistantChatItem);
    final int extra = (showAuth ? 1 : 0) + (showUnavailable ? 1 : 0) + (showFailed ? 1 : 0);
    return ListView.builder(
      // Named so a test can measure *this* list instead of whichever Scrollable
      // comes first in the tree (the composer has one too).
      key: agyTranscriptKey,
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      itemCount: items.length + extra,
      itemBuilder: (BuildContext context, int index) {
        if (index < items.length) {
          return _row(items[index], index, showActions: index == lastAssistant, sentPictures: sentPictures);
        }
        int slot = index - items.length;
        if (showUnavailable) {
          if (slot-- == 0) {
            return _StateCard(
              icon: AppIcons.bot,
              title: AgyText.unavailableTitle,
              body: _agy.error ?? AgyText.unavailableBody,
              action: AgyText.retry,
              onAction: () => unawaited(_agy.refresh()),
            );
          }
        }
        if (showAuth) {
          if (slot-- == 0) {
            return _StateCard(
              icon: AppIcons.noApiKey,
              title: AgyText.authTitle,
              body: AgyText.authBody,
              hint: _agy.hint ?? AgyText.authHint,
              action: AgyText.authRetry,
              onAction: () => unawaited(_agy.refresh()),
            );
          }
        }
        if (showFailed) {
          if (slot-- == 0) {
            return _StateCard(
              icon: AppIcons.error,
              title: AgyText.failedTitle,
              body: _agy.error ?? AgyText.failedBody,
              hint: AgyText.authHint,
              action: AgyText.retry,
              onAction: () => unawaited(_agy.refresh()),
            );
          }
        }
        return const SizedBox.shrink();
      },
    );
  }

  Widget _row(
    ChatItem item,
    int index, {
    required bool showActions,
    Map<int, List<DraftAttachment>> sentPictures = const <int, List<DraftAttachment>>{},
  }) {
    final Widget child = switch (item) {
      // A turn that carried pictures shows them above the bubble, from the bytes
      // this page kept when the turn was accepted; a row reopened from the
      // device's history has no pictures to show and draws its words only.
      UserChatItem() => UserBubble(
        text: item.text,
        attachments: sentPictures[item.seq] == null ? null : AgySentPictures(seq: item.seq),
      ),
      AssistantChatItem() => AssistantMessage(item: item, showActions: showActions && !item.streaming),
      // agy 的工具行是 ACP 的一次调用：动词来自 `kind`，详情来自 agent 自己的标题；
      // 没有真实输出的调用只留一行，不画空的结果块（见 AgyToolRow）。
      ToolChatItem() => AgyToolRow(item: item, onRespond: _noApproval),
      // An agy failure is a sentence the controller already made safe, with no
      // DSH `failure` object behind it — the shared row would drop it and print
      // 「本轮出错了」 instead. Everything else stays the chat's own row.
      NoticeChatItem() =>
        item.kind == 'error' && item.failure == null
            ? AgyErrorNotice(
                text: item.text.trim().isEmpty ? AgyText.turnFailed : item.text,
                controller: _agy,
                // Only the row that owns a copy offers it: the controller keys the
                // copy by this row's seq and this session, and a turn that is not
                // over has not failed yet.
                onRestore: _agy.draftForNotice(item.seq) == null ? null : () => unawaited(_restoreFailedTurn(item.seq)),
              )
            : NoticeRow(item: item),
      _ => const SizedBox.shrink(),
    };
    return Padding(
      key: ValueKey<String>(item.key),
      padding: EdgeInsets.only(top: index == 0 ? 0 : (item is ToolChatItem ? AppSpace.xs : AppSpace.sm)),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: AppSpace.readingWidth),
          child: SizedBox(width: double.infinity, child: child),
        ),
      ),
    );
  }

  /// 「恢复到输入框」: the failed turn's exact words and the pictures this page sent with
  /// them, put back where the person can read them.
  ///
  /// Three rules, and they are the whole feature: it **never sends** (the person presses
  /// send), it **never overwrites** what is being typed (a composer that already holds
  /// something asks first, and 取消 leaves both sides untouched), and the copy is used
  /// **once** — taking it is what keeps one failure from becoming two prompts.
  Future<void> _restoreFailedTurn(int noticeSeq) async {
    final AgyTurnDraft? draft = _agy.draftForNotice(noticeSeq);
    if (draft == null) return;
    final List<DraftAttachment> pictures = ref.read(agyDraftImagesProvider);
    final bool occupied = _input.text.trim().isNotEmpty || pictures.isNotEmpty;
    AgyRestoreMode mode = AgyRestoreMode.append;
    if (occupied) {
      final AgyRestoreMode? chosen = await _askRestoreMode(draft);
      if (!mounted || chosen == null) return;
      mode = chosen;
    }
    // Re-read: the sheet may have been open long enough for the composer or the
    // copy to change under it, and the merge must be planned on what is there now.
    final AgyTurnDraft? current = _agy.draftForNotice(noticeSeq);
    if (current == null) return;
    final AgyRestorePlan plan = planAgyRestore(
      draft: current,
      keptText: _input.text,
      keptImages: ref.read(agyDraftImagesProvider),
      mode: mode,
    );
    _input.value = TextEditingValue(
      text: plan.text,
      selection: TextSelection.collapsed(offset: plan.text.length),
    );
    final AgyDraftImages tray = ref.read(agyDraftImagesProvider.notifier);
    tray
      ..clear()
      ..addAll(plan.images);
    _agy.takeDraftForNotice(noticeSeq);
    // What landed, and how far agy got with it: whether a send would repeat the turn is
    // the one fact the person needs before pressing send, so it is never left implicit.
    final String head = plan.lostPictures ? AgyText.restorePicturesLost(plan.dropped) : AgyText.restoredToComposer;
    _toast('$head ${AgyText.restoreDelivery(delivery: current.delivery, tools: current.toolCalls)}');
  }

  /// A composer that already holds something is never overwritten silently: the person
  /// picks, or cancels, and the copy waits on its row either way.
  Future<AgyRestoreMode?> _askRestoreMode(AgyTurnDraft draft) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return showModalBottomSheet<AgyRestoreMode>(
      context: context,
      showDragHandle: true,
      builder: (BuildContext sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(AgyText.restoreConflictTitle, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpace.sm),
              Text(
                AgyText.restoreConflictBody,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary, height: 1.5),
              ),
              const SizedBox(height: AppSpace.md),
              Text(
                '${AgyText.restoreContents(hasText: draft.hasText, pictures: draft.images.length)} '
                '${AgyText.restoreDelivery(delivery: draft.delivery, tools: draft.toolCalls)}',
                style: theme.textTheme.bodySmall?.copyWith(height: 1.5),
              ),
              const SizedBox(height: AppSpace.md),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton.tonal(
                  onPressed: () => Navigator.of(sheet).pop(AgyRestoreMode.append),
                  child: Text(AgyText.restoreAppend),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: OutlinedButton(
                  onPressed: () => Navigator.of(sheet).pop(AgyRestoreMode.replace),
                  child: Text(AgyText.restoreReplace),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(AgyText.restoreCancel)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// agy's approvals are the page's one card, answered with an exact option id;
  /// the tool row itself never asks.
  Future<void> _noApproval(ApprovalRequest request, ApprovalDecision decision) async {}
}

/// 「回到底端」: DSH's own jump key (`chat_list.dart`'s `_JumpToBottom`), with this
/// page's single job — there are no pending approvals to count here, so it is the
/// circle only: 44dp, chrome glass, no blur (it floats over content that scrolls),
/// and it never takes taps while invisible.
class _JumpToLatest extends StatelessWidget {
  const _JumpToLatest({required this.visible, required this.onTap});

  final ValueListenable<bool> visible;
  final VoidCallback onTap;

  static const double _size = 44;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final Duration quick = AppMotion.of(context, AppMotion.quick);
    return ValueListenableBuilder<bool>(
      valueListenable: visible,
      builder: (BuildContext context, bool shown, Widget? child) => IgnorePointer(
        ignoring: !shown,
        child: AnimatedOpacity(
          opacity: shown ? 1 : 0,
          duration: quick,
          curve: AppMotion.std,
          child: AnimatedScale(scale: shown ? 1 : 0.9, duration: quick, curve: AppMotion.std, child: child),
        ),
      ),
      child: SizedBox.square(
        dimension: _size,
        child: Semantics(
          button: true,
          label: AgyText.jumpToLatest,
          excludeSemantics: true,
          child: GlassSurface(
            tier: GlassTier.chrome,
            // Floating over the list: re-sampling the backdrop every frame is the
            // expensive part, and DSH's own jump key does the same.
            blur: false,
            circle: true,
            onTap: onTap,
            child: Tooltip(
              message: AgyText.jumpToLatest,
              child: Center(child: Icon(AppIcons.scrollToBottom, size: 22, color: theme.colorScheme.onSurface)),
            ),
          ),
        ),
      ),
    );
  }
}

class _AgyStatus {
  const _AgyStatus(this.tone, this.label);
  final StatusTone tone;
  final String label;
}

class _Header extends StatelessWidget {
  const _Header({
    required this.status,
    required this.embedded,
    required this.onBack,
    required this.onDrawer,
    required this.onSession,
    required this.onNewSession,
    this.modelAction,
  });

  final _AgyStatus status;
  final bool embedded;
  final VoidCallback onBack;
  final VoidCallback? onDrawer;
  final VoidCallback onSession;
  final VoidCallback onNewSession;

  /// agy's model entry, in the chat's model-chip place (right of the title).
  final Widget? modelAction;

  /// The title pill: 44 like the keys beside it, taller when large text needs
  /// it — the chat header's own rule ([ChatHeader.pillHeightOf]), so the two
  /// pages do not drift apart at 1.5× and above.
  static double _pillHeight(BuildContext context) {
    final TextScaler scaler = MediaQuery.textScalerOf(context);
    final double needed = scaler.scale(15) * 1.35 + scaler.scale(11) * 1.3 + 10;
    return needed < 44 ? 44 : needed;
  }

  /// The height this header claims in the page's column: the tallest thing in its row (a 44dp key,
  /// or the pill once large text makes it taller) plus its own 6dp padding on each side.
  ///
  /// The page reserves exactly this much when it has to divide a short viewport between the header,
  /// the conversation and the composer. A flat number was either too little (the column overflowed)
  /// or too much (40dp the composer needed, taken by a reserve the header never asked for).
  static double heightOf(BuildContext context) => _pillHeight(context) + 12;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.floatInset, 6, AppSpace.floatInset, 6),
      child: Row(
        children: <Widget>[
          _RoundKey(
            icon: embedded ? AppIcons.menu : AppIcons.back,
            onTap: embedded ? (onDrawer ?? () {}) : onBack,
            label: embedded
                ? MaterialLocalizations.of(context).openAppDrawerTooltip
                : MaterialLocalizations.of(context).backButtonTooltip,
          ),
          const SizedBox(width: AppSpace.sm),
          Expanded(
            child: GlassSurface(
              tier: GlassTier.pill,
              stadium: true,
              onTap: onSession,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: _pillHeight(context)),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: <Widget>[
                      Flexible(
                        child: Text(
                          AgyText.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: AppSpace.sm),
                      StatusDot(tone: status.tone, size: 6),
                      const SizedBox(width: 5),
                      Expanded(
                        child: Text(
                          status.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelMedium?.copyWith(color: colors.textTertiary),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (modelAction case final Widget model) ...<Widget>[const SizedBox(width: AppSpace.sm), model],
          const SizedBox(width: AppSpace.sm),
          _RoundKey(icon: AppIcons.newChat, onTap: onNewSession, label: AgyText.newSession),
        ],
      ),
    );
  }
}

class _RoundKey extends StatelessWidget {
  const _RoundKey({required this.icon, required this.onTap, required this.label});

  final IconData icon;
  final VoidCallback onTap;
  final String label;

  @override
  Widget build(BuildContext context) {
    return SizedBox.square(
      dimension: 44,
      child: GlassSurface(
        tier: GlassTier.chrome,
        circle: true,
        onTap: onTap,
        child: Tooltip(
          message: label,
          child: Center(child: Icon(icon, size: 22, color: Theme.of(context).colorScheme.onSurface)),
        ),
      ),
    );
  }
}

/// 页面自己那两句话：agy 的字符串住在 `AgyText`（控制器那一侧），这里只补
/// 「还没答上来」和「没在跑」这两种状态缺的那一句，等它们搬过去再删。
abstract final class _PageText {
  static bool get _en => AppLocale.isEnglish;

  /// Waiting for the host: the bridge (PRoot, the CLI's own start) can take seconds.
  static String get connectingHint => _en
      ? 'Waiting for the local agy to answer…' // l10n:keep page-local copy
      : '正在等本机 agy 应答…'; // l10n:keep page-local copy

  /// Stopped: what to press, said in the body where the person is looking. The
  /// label is the composer's own key, so the two can never drift apart.
  static String get stoppedHint => _en
      ? 'agy is not running. Press ${AgyText.startAgy} below to start it.' // l10n:keep page-local copy
      : 'agy 没在跑。点下面的「${AgyText.startAgy}」把它起来。'; // l10n:keep page-local copy

  /// Failed / unavailable / needs a sign-in: the compact line above the composer
  /// carries the reason and the retry (the page has no card of its own any more).
  static String get cardHint => _en
      ? 'The reason and the retry are in the line above the composer.' // l10n:keep page-local copy
      : '原因和重试在输入条上方那条提示里。'; // l10n:keep page-local copy
}

class _Empty extends StatelessWidget {
  const _Empty({required this.phase, required this.onStart});

  final AgyPhase phase;
  final VoidCallback onStart;

  /// A state the page cannot fix by itself, with the key that tries.
  bool get _canStart => phase == AgyPhase.stopped || phase == AgyPhase.failed || phase == AgyPhase.unavailable;

  String get _title => switch (phase) {
    AgyPhase.connecting => AgyText.statusConnecting,
    AgyPhase.stopped => AgyText.statusStopped,
    AgyPhase.authRequired => AgyText.statusAuth,
    AgyPhase.unavailable => AgyText.statusUnavailable,
    AgyPhase.failed => AgyText.statusFailed,
    AgyPhase.ready || AgyPhase.busy => AgyText.emptyTranscript,
  };

  String? get _hint => switch (phase) {
    AgyPhase.connecting => _PageText.connectingHint,
    AgyPhase.stopped => _PageText.stoppedHint,
    AgyPhase.authRequired || AgyPhase.unavailable || AgyPhase.failed => _PageText.cardHint,
    AgyPhase.ready || AgyPhase.busy => null,
  };

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Center(
      // A short screen (landscape, a small window) still reaches the start key.
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (phase == AgyPhase.connecting)
              const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
            else
              Icon(AppIcons.bot, size: 36, color: colors.textTertiary),
            const SizedBox(height: AppSpace.md),
            Text(
              _title,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: colors.textTertiary),
            ),
            if (_hint case final String hint) ...<Widget>[
              const SizedBox(height: AppSpace.sm),
              Text(
                hint,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary),
              ),
            ],
            if (_canStart) ...<Widget>[
              const SizedBox(height: AppSpace.md),
              FilledButton.tonal(onPressed: onStart, child: Text(AgyText.startAgy)),
            ],
          ],
        ),
      ),
    );
  }
}

class _StateCard extends StatelessWidget {
  const _StateCard({
    required this.icon,
    required this.title,
    required this.body,
    required this.action,
    required this.onAction,
    this.hint,
  });

  final IconData icon;
  final String title;
  final String body;
  final String? hint;
  final String action;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final DshColors colors = DshColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.md, bottom: AppSpace.sm),
      child: ChatCard(
        icon: icon,
        title: title,
        tone: ChatCardTone.attention,
        titleMaxLines: 2,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(ChatCard.inset, 0, ChatCard.inset, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Text(body, style: theme.textTheme.bodySmall?.copyWith(height: 1.5)),
                if (hint case final String hint?) ...<Widget>[
                  const SizedBox(height: AppSpace.sm),
                  Text(hint, style: theme.textTheme.bodySmall?.copyWith(color: colors.textTertiary)),
                ],
                const SizedBox(height: AppSpace.md),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: FilledButton.tonal(onPressed: onAction, child: Text(action)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
