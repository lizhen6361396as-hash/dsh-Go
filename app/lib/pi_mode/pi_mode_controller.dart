// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): lifecycle of the Pi session that the switch and the
// overlay share.
//
// Three rules this file exists to keep:
//
//  1. The DSH engine is never touched. Nothing here imports lib/runtime,
//     lib/state/engine_control.dart or any runtime bridge: opening Pi 模式 does
//     not start, stop, restart or reset the engine, so the DSH page under the
//     overlay keeps working exactly as it was.
//  2. Leaving Pi 模式 stops Pi. [close] shuts the Pi process down (the native
//     `stop` call) and keeps only a read-only copy of the transcript.
//  3. A dead Pi is never hidden. A fatal bridge error or an unexpected exit
//     leaves the overlay open on a clear reason plus an explicit restart, and
//     the transcript says the answer is incomplete instead of pretending.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../pi_core/chat/chat_models.dart';
import '../pi_core/chat/pi_history_stage.dart';
import '../pi_core/chat/pi_models.dart';
import '../pi_core/chat/pi_session.dart';
import '../pi_core/pi_rpc/records.dart';
import 'pi_conversation_store.dart';
import 'pi_runtime_handle.dart';
import 'pi_stdio_bridge.dart';

/// Where Pi 模式 is right now. The overlay is open independently of it, so a
/// failed connection still has somewhere to show the reason.
enum PiModePhase {
  /// Closed: no Pi process, no overlay.
  closed,

  /// Starting the process and reading `get_state`.
  connecting,

  /// Pi answered: prompts go through.
  ready,

  /// Could not connect, or the process died. [PiModeController.failure] says why.
  failed,
}

/// Where the rows on screen stand with respect to Pi's own context.
enum PiContext {
  /// Nothing kept on screen: Pi's live session is the whole story.
  live,

  /// Pi loaded these rows (`switch_session` accepted): a prompt goes out with
  /// them in context.
  loaded,

  /// The rows are this device's copy only — Pi does not have them (it is not
  /// running, or it refused the session file). A prompt would reach the model
  /// without them, so [PiModeController.send] refuses until the person says so.
  historyOnly,
}

/// Owns the Pi session for the whole app: one at a time, opened by the switch,
/// closed when the user leaves Pi 模式.
///
/// A plain [ChangeNotifier] on purpose: the switch sits inside HomeShell's
/// Stack and the overlay is its sibling, and both only need to rebuild.
///
/// Conversations outlive the process
/// ---------------------------------
/// Pi runs with `--no-session`, so Pi itself forgets everything when the child
/// exits (Pi 1.7.0: an ephemeral session "cannot be resumed after Pi exits").
/// The transcript this controller renders is therefore kept by the app in
/// [PiConversationStore], keyed by `(master, conversationId)`:
///
///   * [newConversation] mints a new id, asks Pi for a fresh session
///     (`new_session`) and keeps the previous rows under the old id;
///   * [restoreConversations] (run once, at construction) brings the last
///     conversation of [master] back as readable history;
///   * [resumeConversation] hands a kept conversation back to Pi as a real
///     session (`bash` writes a Pi session file, `switch_session` loads it), so
///     Pi's own context holds those messages again — verified on Pi 1.7.0.
///
/// Continuation is never faked. [PiContext] says where the rows on screen
/// stand: `loaded` (Pi has them), `historyOnly` (this device has them and Pi
/// does not), `live` (nothing kept). A `historyOnly` conversation refuses a
/// prompt until the person says so ([acknowledgeHistoryOnly]), so nothing is
/// ever sent to a model under a history it cannot see.
///
/// [master] exists so a second, isolated Pi conversation space can run beside
/// this one (a cooperative session, a second engine): its records are keyed by
/// its own master and are never listed, resumed or overwritten here. DSH is
/// not involved anywhere in this file — its sessions, selection and drafts are
/// untouched.
class PiModeController extends ChangeNotifier {
  PiModeController({
    PiRuntimeConnector? connector,
    PiConversationStore? store,
    String master = PiMaster.local,
    String? conversationId,
  }) : _connector = connector,
       _store = store ?? PiConversationStore(),
       _master = master,
       _conversationId = conversationId ?? _mintConversationId() {
    _conversationStartedAt = DateTime.now();
    // Kept history is read once, at launch, so the page shows it before anyone
    // presses 启动. Bounded by the backend, never awaited here.
    unawaited(storeReady);
  }

  /// Injected by tests; null means the native bridge.
  final PiRuntimeConnector? _connector;

  /// Where this controller's conversations are kept.
  final PiConversationStore _store;

  /// Whose conversations these are: [PiMaster.local] for this app's Pi 模式.
  final String _master;

  static const ChatTranscript _empty = ChatTranscript();

  /// Ids are the app's own: `pi-<millis>-<n>`. Never a DSH session id and
  /// never Pi's ephemeral one.
  static int _conversationSeq = 0;
  static String _mintConversationId() => 'pi-${DateTime.now().millisecondsSinceEpoch}-${++_conversationSeq}';

  bool _open = false;
  PiModePhase _phase = PiModePhase.closed;
  String? _failure;
  String? _failureDetail;
  String? _banner;

  PiRuntimeHandle? _handle;
  PiSession? _session;
  StreamSubscription<ChatTranscript>? _changesSub;
  StreamSubscription<PiProcessExit>? _exitsSub;
  StreamSubscription<PiBridgeFault>? _faultsSub;

  ChatTranscript _transcript = _empty;
  ChatTranscript _lastTranscript = _empty;
  PiState? _state;
  List<String> _notes = const <String>[];
  PiProcessExit? _exit;
  PiBridgeFault? _fault;
  bool _busy = false;

  // ── Kept conversation ───────────────────────────────────────────────────
  //
  // The id is this controller's own; the store keeps the rows under
  // (master, id). See [PiConversationStore].

  String _conversationId;
  late DateTime _conversationStartedAt;
  String? _piSessionId;

  /// True while the rows on screen came from the store rather than from a live
  /// Pi: the page says so, and the first connect installs them into Pi.
  bool _restored = false;

  /// Rows kept for the conversation on screen, drawn *above* the live session's
  /// own rows.
  ///
  /// `switch_session` loads a file without emitting a single event, so a
  /// resumed conversation's history never appears on Pi's stream: the page has
  /// to draw the kept rows itself, and Pi's live rows follow them.
  List<ChatItem> _keptRows = const <ChatItem>[];

  /// Where those rows stand with Pi's own context.
  ///
  /// Starts at [PiContext.historyOnly]: until the kept history was read, this
  /// app cannot claim Pi holds anything, and a prompt must not slip through
  /// while the restore is still in flight. Reading an empty store downgrades it
  /// to [PiContext.live].
  PiContext _context = PiContext.historyOnly;

  /// The session whose rows were already merged into [_keptRows]. A session
  /// contributes exactly once: closing, crashing and teardown can all ask for a
  /// snapshot, and merging twice would duplicate the rows (generation-aware).
  Object? _mergedOwner;

  /// How many messages Pi confirmed it loaded, when [_context] is loaded.
  int _contextMessages = 0;

  /// How many messages were staged, and how many older ones were left out to
  /// stay inside the byte ceiling (both shown, so "history" is never a guess).
  int _contextStaged = 0;
  int _contextDropped = 0;

  /// Why installing the history failed (shown next to the card), or null.
  String? _contextFailure;

  /// True once the person agreed to prompt without the shown history.
  bool _contextAcknowledged = false;

  /// The one restore, shared by the constructor, [open] and [resumeConversation].
  Future<void>? _restoreFuture;

  Timer? _persistTimer;

  /// Debounce for the kept transcript: a streaming turn writes once it settles.
  static const Duration persistDelay = Duration(milliseconds: 600);

  /// How long a start may wait for the kept history before connecting anyway.
  static const Duration storeBound = Duration(seconds: 3);

  /// Claimed synchronously by [open] / [restart] before their first `await`:
  /// [_busy] only turns true inside `_connect`, and the teardown in front of it
  /// awaits platform round-trips, so without this a second tap in that window
  /// starts a second generation. The refused start of the second sends `stop`,
  /// which the native side applies to whatever is running — the first one.
  bool _starting = false;

  /// Which start owns the controller. Every start claims a new number, and a
  /// handle that comes back under an older number is shut down instead of
  /// attached — a cancelled or superseded start can never clobber the live one.
  int _generation = 0;

  /// The token of the start that is in flight, if any: 「取消」 is this and
  /// nothing else.
  PiStartCancellation? _cancel;

  /// True between 「取消」 and the start settling, so the page can say
  /// 「正在取消…」 instead of pretending the start is still healthy.
  bool _cancelRequested = false;

  /// True while a stop / teardown runs. Distinct from [_busy] (a start): the
  /// engine page shows 「停止中」 and keeps 启动 out of reach until it ends.
  bool _stopping = false;

  /// The cleanup of the previous generation, while it runs. A new start waits
  /// for it (bounded) instead of racing it, so two generations never own the
  /// native child at the same time — and a tap during a stop is queued, not
  /// dropped on the floor.
  Future<void>? _settling;

  /// Ceiling for waiting on that cleanup. The bridge bounds its own `stop`
  /// (8 s) and event-subscription cancel (2 s), so this is the outer guard for
  /// a native side that answers neither.
  static const Duration cleanupBound = Duration(seconds: 12);

  /// True while the overlay is open (independently of the process state).
  bool get isOpen => _open;

  PiModePhase get phase => _phase;

  /// True when Pi answered and prompts can go through.
  bool get isReady => _phase == PiModePhase.ready;

  /// One line for the failure card; null unless [phase] is failed.
  String? get failure => _failure;

  /// The technical half of [failure] (native code, exception text).
  String? get failureDetail => _failureDetail;

  /// A transient line above the transcript: "restarted", "answer incomplete".
  String? get banner => _banner;

  /// Why the last process ended, if it did.
  PiProcessExit? get lastExit => _exit;

  /// The last fatal bridge error (v2: an overflow), if any.
  PiBridgeFault? get lastFault => _fault;

  /// True once records were lost: the visible answer may be incomplete.
  bool get degraded => _fault != null || (_handle?.degraded ?? false);

  /// Whether the overlay offers 「重启」. A dead process always does.
  bool get canRestart => _phase == PiModePhase.failed || (_exit?.unexpected ?? false);

  /// What the page draws: the kept rows of this conversation, then whatever the
  /// live session has produced since (a resumed session starts empty).
  ChatTranscript get transcript {
    final ChatTranscript base = _open ? _transcript : _lastTranscript;
    if (_keptRows.isEmpty) return base;
    return ChatTranscript(
      items: <ChatItem>[..._keptRows, ...base.items],
      streaming: base.streaming,
      lastError: base.lastError,
    );
  }

  /// The live session, or null when Pi is not connected. [PiChatView] needs it
  /// to render and to send; nothing else should hold on to it.
  PiSession? get session => _session;

  PiState? get state => _state;

  /// Model label for the status chip: `provider/model`, or null.
  String? get modelLabel => _state?.modelLabel;

  /// Bounded local notes for the 「详情」 sheet. Never the app's diagnostics.
  List<String> get notes => List<String>.unmodifiable(<String>[..._notes, ...?_handle?.notes]);

  PiStdioStatus? get status => _handle?.status;

  bool get streaming => _transcript.streaming;

  /// True when there is something to look at even though Pi is closed.
  bool get hasHistory => transcript.items.isNotEmpty;

  // ── Kept conversations ──────────────────────────────────────────────────
  //
  // Read by the chat page (draft key, "resumed" line) and by the picker. Every
  // write here is Pi's own: no DSH session id, draft or selection is touched.

  /// Whose conversations these are ([PiMaster.local] unless a second,
  /// isolated Pi space was asked for).
  String get master => _master;

  /// This conversation's id, minted by the app.
  String get conversationId => _conversationId;

  /// The composer draft slot of this conversation.
  ///
  /// Distinct from `piChatKey` (the view's identity) on purpose: every kept Pi
  /// conversation has its own draft, and none of them can land in a DSH
  /// session's slot (`pi:` prefix, DSH ids are opaque Host tokens).
  String get composerDraftKey => 'pi:$_conversationId';

  /// The conversations this master kept, newest first.
  List<PiConversationRecord> get conversations => _store.conversations(_master);

  /// True while what is on screen is kept history, not a live Pi transcript.
  bool get restoredFromStore => _restored;

  /// Where the rows on screen stand with Pi's own context.
  PiContext get context => _context;

  /// How many messages Pi said it loaded (`context == loaded`).
  int get contextMessages => _contextMessages;

  /// How many messages were staged for this conversation (only user/assistant
  /// text can be staged: tool cards are not a valid Pi context on their own).
  int get contextStaged => _contextStaged;

  /// Older messages left out to stay inside the staging byte ceiling.
  int get contextDropped => _contextDropped;

  /// The history Pi loaded is not the whole conversation.
  bool get contextTruncated => _contextDropped > 0;

  /// Resolves once the conversation on screen has a settled identity: the kept
  /// history was read, and a restored conversation was adopted if there was one.
  ///
  /// Anything that keys off the conversation id (the composer draft slot, the
  /// v4 draft move) must wait for this instead of using the placeholder id the
  /// controller was built with.
  Future<void> get conversationSettled => storeReady;

  /// Why the kept history could not be installed into Pi, or null.
  String? get contextFailure => _contextFailure;

  /// A prompt would reach the model without the rows above it: the composer
  /// must ask before sending.
  bool get needsContextConsent => _context == PiContext.historyOnly && !_contextAcknowledged;

  /// The person agreed to prompt without the shown history.
  void acknowledgeHistoryOnly() {
    if (_context != PiContext.historyOnly) return;
    _contextAcknowledged = true;
    notifyListeners();
  }

  /// True when Pi answered in this conversation (its ephemeral session id).
  String? get piSessionId => _piSessionId;

  /// The first thing asked in this conversation, for a picker row.
  String? get conversationTitle {
    for (final ChatItem item in transcript.items) {
      if (item is! UserMessageItem) continue;
      final String text = item.text.trim().replaceAll(RegExp(r'\s+'), ' ');
      if (text.isEmpty) continue;
      return text.length <= 40 ? text : '${text.substring(0, 40)}…';
    }
    return null;
  }

  /// Resolves once the kept history was read (empty or not).
  Future<void> get storeReady => _restoreFuture ??= restoreConversations();

  /// Reads this master's kept conversations once and puts the last one back on
  /// screen as readable history. Safe to call any number of times; never
  /// clobbers a live session or a conversation already being shown.
  Future<void> restoreConversations() async {
    try {
      await _store.restore();
    } catch (_) {
      // An unreadable store is an empty store, not a failed launch.
    }
    if (_open || _session != null) return;
    if (_restored && transcript.items.isNotEmpty) return;
    // The conversation this device last showed comes back even when it holds
    // nothing but a draft: no fallback to a different conversation.
    final PiConversationRecord? selected = _store.selectedRecord(_master);
    final PiConversationRecord? target = selected ?? _store.latest(_master);
    if (target == null) {
      // Nothing kept at all: an empty conversation, and Pi is the whole story.
      _context = PiContext.live;
      notifyListeners();
      return;
    }
    _adopt(target);
    _restored = true;
    if (target.items.isEmpty) {
      _context = PiContext.live;
      notifyListeners();
      return;
    }
    // Until a Pi session takes them, these rows are this device's copy only.
    _context = PiContext.historyOnly;
    _banner = '已载入上次的 Pi 对话（本机保存）：Pi 未运行，这些内容不在它的上下文里';
    notifyListeners();
  }

  /// Starts a new Pi conversation: the current rows are kept under their own
  /// id, the page goes empty, and Pi is asked for a fresh session
  /// (`new_session`) when it is up.
  ///
  /// Returns false when nothing was started (a turn is still streaming, or Pi
  /// refused the switch because an extension cancelled it).
  Future<bool> newConversation() async {
    if (streaming) {
      _banner = 'Pi 正在生成，先停止再开新对话';
      notifyListeners();
      return false;
    }
    await _persistNow();
    final PiSession? session = _session;
    String banner = '已开始新的 Pi 对话（Pi 下次启动时也是新会话）';
    if (session != null) {
      // A live Pi must confirm the fresh session *before* this app drops the
      // conversation it is showing: clearing first would leave the page empty
      // while Pi still holds the old context (and would lose the rows if the
      // switch then failed).
      try {
        final bool started = await session.newSession();
        if (!started) {
          _banner = 'Pi 扩展取消了新会话，当前对话保留';
          notifyListeners();
          return false;
        }
        banner = '已开始新的 Pi 对话（Pi 侧也是新会话）';
      } catch (error) {
        _banner = 'Pi 没有确认新会话（$error），当前对话保留';
        notifyListeners();
        return false;
      }
    }
    _conversationId = _mintConversationId();
    _selectionPersistedFor = null;
    _conversationStartedAt = DateTime.now();
    _piSessionId = null;
    _restored = false;
    _context = PiContext.live;
    _contextMessages = 0;
    _contextFailure = null;
    _contextAcknowledged = false;
    _keptRows = const <ChatItem>[];
    _transcript = _empty;
    _lastTranscript = _empty;
    _state = session?.state;
    _banner = banner;
    await _store.select(_master, _conversationId);
    notifyListeners();
    return true;
  }

  /// Opens a kept conversation again and hands it to Pi as a real session.
  ///
  /// The rows are written as a Pi session file and loaded with
  /// `switch_session` (both verified on Pi 1.7.0), so a prompt goes out with
  /// them in context. When Pi is not running, or refuses the file, the rows are
  /// shown as this device's copy ([PiContext.historyOnly]) and
  /// [needsContextConsent] keeps a prompt from going out silently.
  Future<bool> resumeConversation(String sessionId) async {
    if (streaming) {
      _banner = 'Pi 正在生成，先停止再切换对话';
      notifyListeners();
      return false;
    }
    await storeReady;
    final PiConversationRecord? record = _store.record(PiConversationKey(_master, sessionId));
    if (record == null || record.items.isEmpty) return false;
    if (record.sessionId == _conversationId && !_restored && _context == PiContext.live) return false;
    await _persistNow();
    _adopt(record);
    _restored = true;
    // From here until Pi confirms the load, the rows are this device's copy.
    _context = PiContext.historyOnly;
    _contextAcknowledged = false;
    _contextFailure = null;
    _contextMessages = 0;
    _contextStaged = 0;
    _contextDropped = 0;
    await _store.select(_master, record.sessionId);
    final PiSession? session = _session;
    if (session == null) {
      _context = PiContext.historyOnly;
      _banner = '已载入本机保存的对话：Pi 未运行，这些内容还不在它的上下文里';
      notifyListeners();
      return true;
    }
    final bool loaded = await _installHistory(session, record);
    _banner = loaded ? _loadedBanner() : '已显示本机保存的历史，但 Pi 没有载入它们：提问不会带上上面的内容';
    notifyListeners();
    return true;
  }

  /// Stages [record] as a Pi session file and loads it into [session].
  ///
  /// The write itself is `bash` (there is no typed native channel yet), so
  /// [PiHistoryStage] keeps every rule that makes that safe: base64-only payload,
  /// an app-owned path, a confined conversation id, chunks under Pi's 256 KiB
  /// command limit, and a byte-counted rename. Any failure — a refused command,
  /// a short write, a transport that dies mid-install — leaves
  /// [PiContext.historyOnly] with the reason, never a half-loaded context.
  ///
  /// `switch_session` reports success even for a path it cannot read (measured
  /// on 1.7.0: success + `messageCount: 0`), so the load only counts when Pi
  /// then reports messages.
  Future<bool> _installHistory(PiSession session, PiConversationRecord record) async {
    // Nothing may look "loaded" while the staging is still being attempted: a
    // prompt sent in this window would reach the model without the rows.
    _context = PiContext.historyOnly;
    final String? home = await _piHome(session);
    if (home == null) return _failedInstall('读不到 Pi 的家目录');
    if (!PiHistoryStage.validId(record.sessionId)) {
      return _failedInstall('会话 id 不合法，未写入 Pi 的文件');
    }
    final PiHistoryPlan? plan = PiHistoryStage.plan(
      items: record.items,
      home: home,
      id: record.sessionId,
    );
    if (plan == null) return _failedInstall('这条对话没有可以载入的文字');
    try {
      for (final String command in plan.commands) {
        // A crash, a stop or a restart between two chunks ends the install: the
        // next connect starts over rather than writing into a dead session.
        if (!identical(_session, session) || !session.client.transport.isRunning) {
          return _failedInstall('载入历史时 Pi 已断开');
        }
        final PiBashResult step = await session.bash(command);
        if (!step.ok) {
          return _failedInstall('写入会话文件失败（exit ${step.exitCode}）');
        }
      }
      final bool switched = await session.switchToSessionFile(plan.path);
      if (!switched) return _failedInstall('Pi 扩展取消了这次会话切换');
      final int count = session.state?.messageCount ?? 0;
      if (count <= 0) {
        // Success but nothing loaded: Pi opened an empty session.
        return _failedInstall('Pi 打开了一个空会话，没有载入这些历史');
      }
      _context = PiContext.loaded;
      _contextMessages = count;
      _contextStaged = plan.messages;
      _contextDropped = plan.droppedMessages;
      _restored = false;
      _contextFailure = null;
      return true;
    } catch (error) {
      return _failedInstall('载入历史失败：$error');
    }
  }

  /// What Pi got, said exactly: how many messages, text only, and whether older
  /// turns were left out by the byte ceiling.
  String _loadedBanner() {
    if (_contextDropped > 0) {
      return '已继续上次的对话：Pi 只载入最近 $_contextMessages 条（只有文字），更早的 $_contextDropped 条放不下';
    }
    return '已继续上次的对话：Pi 已载入 $_contextMessages 条历史（只有文字），接下来的提问会带上它们';
  }

  bool _failedInstall(String reason) {
    _context = PiContext.historyOnly;
    _contextFailure = reason;
    _contextMessages = 0;
    _contextStaged = 0;
    _contextDropped = 0;
    return false;
  }

  /// Merges the live session's rows into the kept ones, once per session.
  ///
  /// A crash must not cost the rows Pi already produced, and the next open must
  /// not overwrite the stored record with only the kept half. [owner] is the
  /// session those rows came from: merging twice for the same session would
  /// duplicate them, so each session contributes exactly once.
  void _snapshotLiveRows([PiSession? owner]) {
    final PiSession? session = owner ?? _session;
    if (session == null || identical(_mergedOwner, session)) return;
    _mergedOwner = session;
    final List<ChatItem> live = _transcript.items;
    if (live.isEmpty) return;
    final Set<String> known = <String>{for (final ChatItem row in _keptRows) row.id};
    _keptRows = List<ChatItem>.unmodifiable(<ChatItem>[
      ..._keptRows,
      for (final ChatItem row in live)
        if (known.add(row.id)) row,
    ]);
    // They are part of the conversation now, not a second copy on screen.
    _transcript = _empty;
    _lastTranscript = _empty;
  }

  /// Forgets that Pi holds this conversation.
  ///
  /// A closed, crashed or restarted Pi is a *new* process with an empty session:
  /// keeping `loaded` across that would claim a context Pi no longer has. The
  /// rows stay on screen; the next connect stages them again.
  void _invalidateContext({String? reason}) {
    _contextMessages = 0;
    _contextStaged = 0;
    _contextDropped = 0;
    _piHomeCached = null;
    _context = _keptRows.isEmpty ? PiContext.live : PiContext.historyOnly;
    if (reason != null) _contextFailure = reason;
  }

  /// Pi's home inside its own environment, resolved once per session.
  ///
  /// A path is handed to `switch_session` unexpanded, so the shell's `$HOME`
  /// cannot be used there: this asks Pi once and caches the answer.
  String? _piHomeCached;

  Future<String?> _piHome(PiSession session) async {
    final String? cached = _piHomeCached;
    if (cached != null && cached.isNotEmpty) return cached;
    final PiBashResult result = await session.bash(r'printf %s "$HOME"');
    if (!result.ok) return null;
    // Validated, not trusted: anything but a plain absolute path is refused and
    // no file is written (see PiHistoryStage.validHome).
    final String? home = PiHistoryStage.validHome(result.output);
    if (home == null) return null;
    _piHomeCached = home;
    return home;
  }

  /// Forgets one kept conversation (and the one on screen, when it is this).
  ///
  /// Refused while a turn streams: forgetting the conversation Pi is answering
  /// into would throw away the answer it is still writing.
  ///
  /// Forgetting the conversation Pi is *on* asks Pi for a fresh session first:
  /// deleting the rows while the live session still holds them would leave the
  /// page empty over a context that is not, and a failed switch must change
  /// nothing at all. Returns false when nothing was forgotten.
  Future<bool> forgetConversation(String sessionId) async {
    if (streaming) {
      _banner = 'Pi 正在生成，先停止再删除对话';
      notifyListeners();
      return false;
    }
    final bool current = sessionId == _conversationId;
    if (current) {
      final PiSession? session = _session;
      if (session != null) {
        try {
          if (!await session.newSession()) {
            _banner = 'Pi 扩展取消了新会话，这条对话没有删除';
            notifyListeners();
            return false;
          }
        } catch (error) {
          _banner = 'Pi 没有确认新会话（$error），这条对话没有删除';
          notifyListeners();
          return false;
        }
      }
    }
    await _store.remove(PiConversationKey(_master, sessionId));
    if (!current) {
      notifyListeners();
      return true;
    }
    _transcript = _empty;
    _lastTranscript = _empty;
    _keptRows = const <ChatItem>[];
    _restored = false;
    _context = PiContext.live;
    _contextMessages = 0;
    _contextFailure = null;
    _contextAcknowledged = false;
    _conversationId = _mintConversationId();
    _selectionPersistedFor = null;
    _conversationStartedAt = DateTime.now();
    _piSessionId = null;
    await _store.select(_master, _conversationId);
    notifyListeners();
    return true;
  }

  /// Tries once more to hand the rows on screen to Pi as a real session.
  ///
  /// The card offers this when the install failed (a refused `switch_session`,
  /// a `bash` that did not run): nothing is retried behind the person's back.
  Future<bool> retryHistoryInstall() async {
    final PiSession? session = _session;
    if (session == null || !isReady || streaming) return false;
    final PiConversationRecord? record = _store.record(PiConversationKey(_master, _conversationId));
    if (record == null || record.items.isEmpty) return false;
    _contextAcknowledged = false;
    final bool loaded = await _installHistory(session, record);
    _banner = loaded ? _loadedBanner() : 'Pi 仍然没有载入这些历史：提问不会带上上面的内容';
    notifyListeners();
    return loaded;
  }

  /// The conversation this device would reopen, already written.
  String? _selectionPersistedFor;

  /// Says "this is the conversation in use" the moment it holds something —
  /// even a draft that was never sent.
  ///
  /// The draft store flushes a typed draft on its own; if the app dies right
  /// after that, the next process must reopen *this* conversation (and its
  /// draft slot), not another one. Written once per conversation, so typing does
  /// not mean a preferences write per keystroke.
  Future<void> noteDraftActivity() async {
    if (_selectionPersistedFor == _conversationId) return;
    _selectionPersistedFor = _conversationId;
    try {
      await _store.select(_master, _conversationId);
    } catch (_) {
      // A store that cannot write is not a reason to lose the draft.
      _selectionPersistedFor = null;
    }
  }

  /// The store, for tests and for a picker that needs rows beyond the getters.
  PiConversationStore get store => _store;

  /// Puts this conversation's kept rows back on screen when the live copy is
  /// gone (a close, a restart, a crash) — the same id, not another one.
  void _reviveFromStore() {
    if (_restored || transcript.items.isNotEmpty) return;
    final PiConversationRecord? record = _store.record(PiConversationKey(_master, _conversationId));
    if (record == null || record.items.isEmpty) return;
    _adopt(record);
    _restored = true;
  }

  /// Puts a kept record on screen (no session install yet).
  void _adopt(PiConversationRecord record) {
    _conversationId = record.sessionId;
    _conversationStartedAt = record.createdAt ?? record.updatedAt;
    _piSessionId = record.piSessionId;
    _keptRows = List<ChatItem>.unmodifiable(record.items);
    _transcript = _empty;
    _lastTranscript = _empty;
  }

  /// Writes queued behind each other: a turn's settle, a close and a new
  /// conversation can all land at once, and the last one must win.
  Future<void> _writing = Future<void>.value();

  /// Writes the current rows now (close, exit, new conversation).
  Future<void> _persistNow() {
    _persistTimer?.cancel();
    _persistTimer = null;
    final Future<void> run = _writing.then((_) => _writeNow());
    _writing = run.then<void>((_) {}, onError: (Object _) {});
    return run;
  }

  Future<void> _writeNow() async {
    // Never under a transient id: until the kept history is read, the id on this
    // controller is only a placeholder (a typed draft must not become a second
    // conversation).
    await storeReady.timeout(storeBound, onTimeout: () {});
    final List<ChatItem> items = transcript.items;
    final PiConversationKey key = PiConversationKey(_master, _conversationId);
    try {
      if (items.isEmpty) {
        // Nothing said in this conversation: no record to keep.
        if (_store.record(key) != null) await _store.remove(key);
        return;
      }
      await _store.save(
        PiConversationRecord(
          key: key,
          createdAt: _conversationStartedAt,
          updatedAt: DateTime.now(),
          piSessionId: _piSessionId ?? _state?.sessionId,
          items: items,
        ),
      );
    } catch (_) {
      // Keeping history must never take the session down with it.
    }
  }

  /// Writes the current rows soon, coalescing a streaming turn's many changes.
  void _persistSoon() {
    if (transcript.streaming) return;
    _persistTimer?.cancel();
    _persistTimer = Timer(persistDelay, () => unawaited(_persistNow()));
  }

  /// Opens the overlay and connects Pi. Idempotent, except that a failed
  /// connection is retryable: the overlay stays open after a failure (it has
  /// to, that is where the reason is shown), and 「启动 Pi」 used to be a silent
  /// no-op in exactly that state — the only way out was 「重启」.
  Future<void> open() async {
    if (_open && _phase != PiModePhase.failed) return;
    // One opener at a time, claimed before the first await: a failed start must
    // never end another generation's live process (see [_starting]). A refused
    // claim now says why instead of returning silently.
    if (!await _claim('启动')) return;
    try {
      // The kept history is read before the child starts, so a resumed
      // conversation is on screen before Pi answers — and the connect below
      // seeds it. Bounded: an unreadable store must not hold the start up.
      await storeReady.timeout(storeBound, onTimeout: () {});
      // A retry after a dead process must not stack a second handle on the first.
      if (_handle != null || _session != null) await _teardown();
      _open = true;
      _failure = null;
      _failureDetail = null;
      _banner = null;
      _exit = null;
      _fault = null;
      notifyListeners();
      await _connect();
    } finally {
      _starting = false;
    }
  }

  /// Leaves Pi 模式: the Pi process goes away, the DSH engine does not.
  Future<void> close() async {
    if (!_open && !_busy && !_starting && !_stopping) return;
    // A start in flight is cancelled first: stopping must not leave the child
    // running behind a closed overlay, and must not race the teardown below.
    if (_busy || _starting) await cancelStart();
    if (!_open) return;
    _open = false;
    _phase = PiModePhase.closed;
    final PiSession? session = _session;
    if (session != null) _lastTranscript = session.transcript;
    // Kept before the teardown: the session is the only thing that knows the
    // rows, and it is about to be disposed.
    await _persistNow();
    // What was on screen becomes this conversation's kept rows: the next Pi is a
    // new process, and the reopen has to hand them to it again.
    _snapshotLiveRows(session);
    if (_keptRows.isEmpty) _keptRows = List<ChatItem>.unmodifiable(transcript.items);
    _invalidateContext();
    // Which conversation was open is this device's own fact, and the next
    // process opens it again (only the *unsent* draft is a separate slot).
    if (_keptRows.isNotEmpty) unawaited(_store.select(_master, _conversationId));
    await _settle().timeout(cleanupBound, onTimeout: () {});
    _transcript = _empty;
    _state = null;
    _notes = const <String>[];
    _banner = null;
    notifyListeners();
  }

  /// 「取消」 while Pi is starting: ends the native child through the bridge's own
  /// stop path instead of waiting for the handshake to time out.
  ///
  /// Not a UI-only flag: the token runs the bridge's cancel action, which sends
  /// the real `stop` and drops the event subscription, so the pending
  /// `get_state` fails at once (the RPC client errors every pending request when
  /// the transport ends). The start then settles as `failed:cancelled`, which is
  /// recorded as closed — asked for, not broken — and 启动 is usable again.
  Future<void> cancelStart() async {
    final PiStartCancellation? token = _cancel;
    if (token == null || _cancelRequested) return;
    _cancelRequested = true;
    _banner = '正在取消启动 Pi…';
    notifyListeners();
    token.cancel('user');
  }

  /// Restarts Pi in place (after a fatal error or an unexpected exit), keeping
  /// the overlay open and the DSH engine alone.
  Future<void> restart() async {
    if (!_open) {
      await open();
      return;
    }
    // Same one-opener rule as [open]: the teardown below is not atomic. The
    // failure card's 重启 Pi used to hit a bare `return` here, which is the
    // "button does nothing" report: it now says why, and 取消 is one tap away.
    if (!await _claim('重启')) return;
    try {
      final bool wasDead = _phase == PiModePhase.failed || (_exit?.unexpected ?? false);
      _invalidateContext();
      await _teardown();
      _transcript = _empty;
      _state = null;
      _exit = null;
      _fault = null;
      _failure = null;
      _failureDetail = null;
      _banner = wasDead ? '已重启 Pi（临时会话，上一条回答不完整）' : '已重启 Pi';
      notifyListeners();
      await _connect();
    } finally {
      _starting = false;
    }
  }

  /// Takes the one start slot, or says why not — never a silent no-op.
  ///
  ///  * a start is already in flight: refused, with a line the page shows
  ///    (「先取消」), because the person has to be told what is holding it;
  ///  * a stop is still winding down: waits for it, bounded, so the tap is
  ///    queued behind the cleanup instead of racing it.
  Future<bool> _claim(String what) async {
    if (_starting || _busy) {
      _banner = 'Pi 正在启动，先点「取消」再$what';
      notifyListeners();
      return false;
    }
    final Future<void>? settling = _settling;
    if (settling != null) {
      await settling.timeout(cleanupBound, onTimeout: () {});
      if (_starting || _busy) {
        _banner = 'Pi 正在启动，先点「取消」再$what';
        notifyListeners();
        return false;
      }
    }
    _starting = true;
    return true;
  }

  /// Runs one teardown and publishes it, so a start that arrives meanwhile waits
  /// for it (see [_claim]) instead of stacking a second generation.
  Future<void> _settle() {
    final Future<void> previous = _settling ?? Future<void>.value();
    final Completer<void> done = Completer<void>();
    _settling = done.future;
    _stopping = true;
    unawaited(() async {
      try {
        await previous;
        await _teardown();
      } finally {
        _stopping = false;
        if (identical(_settling, done.future)) _settling = null;
        if (!done.isCompleted) done.complete();
      }
    }());
    return done.future;
  }

  // ── Pi's own models ─────────────────────────────────────────────────────
  //
  // Model selection is Pi's, not DSH's: the list comes from Pi's
  // `get_available_models`, the switch is Pi's `set_model`, and nothing here
  // reads, writes or copies a credential. Pi's config (`~/.pi/agent`) stays
  // the only place credentials live.

  bool _switchingModel = false;
  String? _modelError;

  /// Pi's own model list as last read; empty when Pi has none configured.
  List<PiModel> get models => _session?.models ?? const <PiModel>[];

  /// Why the last `get_available_models` failed, or null.
  String? get modelsError => _session?.modelsError;

  /// True once a list read came back (success or failure): tells a read that is
  /// still in flight apart from "Pi has no model".
  bool get modelsLoaded => _session?.modelsLoaded ?? false;

  /// The model Pi says it is using, or null when none is selected.
  ///
  /// Null unless Pi is up: the session's state outlives an unexpected exit, and
  /// the pill puts a remembered model ahead of its own state — so a dead kernel
  /// used to keep showing the last model's name as if it were selected and
  /// usable, over 「Pi 离线」. Only a running Pi can name the model it will use.
  PiModel? get currentModel =>
      isReady ? (_session?.currentModel ?? _state?.model) : null;

  /// What the picker has to show (offline / loading / ready / empty / failed).
  PiModelAvailability get modelAvailability => piModelAvailability(
    ready: isReady,
    loaded: modelsLoaded,
    models: models,
    error: modelsError,
  );

  /// Why a prompt cannot go out yet; null when it can.
  PiSendBlock? get sendBlock => piSendBlock(
    ready: isReady,
    streaming: streaming,
    models: models,
    currentModel: currentModel,
  );

  /// True while a `set_model` is in flight: the picker shows it.
  bool get switchingModel => _switchingModel;

  /// The last model-switch failure, or null.
  String? get modelError => _modelError;

  /// Switches Pi's session to [model]. Returns false when Pi refused.
  ///
  /// A running turn keeps the model it started with; the next prompt uses the
  /// one selected here.
  Future<bool> selectModel(PiModel model) async {
    final PiSession? session = _session;
    if (session == null || !isReady || _switchingModel) return false;
    _switchingModel = true;
    notifyListeners();
    try {
      await session.selectModel(model);
      _modelError = null;
      return true;
    } catch (error) {
      // Shown by the picker (a toast), not as a transcript banner: the turn
      // itself is untouched, and Pi kept the previous model.
      _modelError = '$error';
      return false;
    } finally {
      _switchingModel = false;
      notifyListeners();
    }
  }

  /// Reads Pi's model list again (after configuring a model in Pi itself).
  Future<void> reloadModels() async {
    final PiSession? session = _session;
    if (session == null || !isReady) return;
    await session.loadModels(timeout: PiSession.modelListTimeout);
    notifyListeners();
  }

  /// Sends one prompt. No-op when Pi is not ready, or when the rows on screen
  /// are not in Pi's context and the person has not agreed to that yet.
  ///
  /// Returns false when nothing was sent.
  Future<bool> send(String text) async {
    final PiSession? session = _session;
    if (session == null || !isReady) return false;
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (needsContextConsent) {
      // The rows above the composer are this device's copy only. Sending here
      // would reach the model with no history at all — refused until the
      // person chooses (see [acknowledgeHistoryOnly]).
      _banner = '这些历史不在 Pi 的上下文里：先确认再发送';
      notifyListeners();
      return false;
    }
    await session.send(trimmed);
    return true;
  }

  /// Stops the current run (`abort`); the session stays usable.
  Future<void> abort() async {
    final PiSession? session = _session;
    if (session == null || !isReady) return;
    await session.abort();
  }

  /// Forgets the read-only transcript shown while Pi is closed — including
  /// the copy this app kept, which is what brought it back after a restart.
  void clearHistory() {
    if (_open) return;
    _lastTranscript = _empty;
    _transcript = _empty;
    _keptRows = const <ChatItem>[];
    _restored = false;
    _context = PiContext.live;
    _contextMessages = 0;
    _contextFailure = null;
    _contextAcknowledged = false;
    unawaited(forgetConversation(_conversationId));
  }

  Future<void> _connect() async {
    final int generation = ++_generation;
    final PiStartCancellation token = PiStartCancellation();
    _cancel = token;
    _cancelRequested = false;
    _phase = PiModePhase.connecting;
    _busy = true;
    notifyListeners();
    _reviveFromStore();
    final PiRuntimeConnector connector = _connector ?? _nativeConnector;
    try {
      final PiRuntimeHandle handle = await connector(token);
      if (generation != _generation || !_open) {
        // Superseded or closed while connecting: this handle is not the live
        // one, so it is shut down instead of attached over the current state.
        await handle.shutdown();
        return;
      }
      // Rows kept from an earlier run are handed to Pi as a real session, so
      // the page and Pi's context show the same conversation. If that fails,
      // the rows stay as this device's copy and the composer asks first.
      // Staged on every connect: a closed/crashed Pi forgot its session, and a
      // resumed one must be handed the rows again.
      final PiConversationKey keptKey = PiConversationKey(_master, _conversationId);
      final PiConversationRecord? kept = _keptRows.isEmpty
          ? null
          : (_store.record(keptKey) ??
                PiConversationRecord(key: keptKey, updatedAt: DateTime.now(), items: _keptRows));
      _attach(handle);
      if (kept != null && kept.items.isNotEmpty) {
        // The kept rows are already on screen ([transcript] draws them above
        // the live rows); this only hands the same rows to Pi.
        final bool loaded = await _installHistory(handle.session, kept);
        _banner = loaded ? _loadedBanner() : '已显示本机保存的历史，但 Pi 没有载入它们：提问不会带上上面的内容';
      }
      _phase = PiModePhase.ready;
    } on PiBridgeUnavailable catch (error) {
      if (token.cancelled || error.stage == PiStage.cancelled) {
        _cancelled();
      } else {
        _phase = PiModePhase.failed;
        _failure = error.message;
        // The stage names the step that failed (bridge / refused / timeout /
        // early exit / handshake), so a report from a phone says more than
        // "could not connect".
        _failureDetail = error.summary;
      }
    } catch (error) {
      if (token.cancelled) {
        _cancelled();
      } else {
        _phase = PiModePhase.failed;
        _failure = '连接本机 Pi 失败';
        _failureDetail = '$error';
      }
    } finally {
      if (generation == _generation) {
        _busy = false;
        _cancel = null;
        _cancelRequested = false;
      }
      notifyListeners();
    }
  }

  /// Asked for, not broken: no failure card, no red detail, and 启动 is usable
  /// again because the overlay is no longer open.
  void _cancelled() {
    _phase = PiModePhase.closed;
    _open = false;
    _failure = null;
    _failureDetail = null;
    _banner = '已取消启动 Pi';
  }

  static Future<PiRuntimeHandle> _nativeConnector([PiStartCancellation? cancellation]) =>
      NativePiRuntime.connect(cancellation: cancellation);

  void _attach(PiRuntimeHandle handle) {
    _handle = handle;
    final PiSession session = handle.session;
    _session = session;
    _transcript = session.transcript;
    _state = session.state;
    _piSessionId = session.state?.sessionId ?? _piSessionId;
    _notes = session.diagnostics;
    _changesSub = session.changes.listen((ChatTranscript transcript) {
      final bool wasStreaming = _transcript.streaming;
      _transcript = transcript;
      if (wasStreaming && !transcript.streaming) {
        // The turn just settled: kept now, not after a debounce — the app can
        // be killed between two frames.
        unawaited(_persistNow());
      } else {
        // A streaming turn writes when it settles; anything else is debounced.
        _persistSoon();
      }
      notifyListeners();
    });
    _exitsSub = handle.exits.listen(_onExit);
    _faultsSub = handle.faults.listen(_onFault);
  }

  void _onExit(PiProcessExit exit) {
    _exit = exit;
    // Snapshot first: the rows this process produced must reach the store, and
    // the next open must not replace them with the kept half alone.
    _snapshotLiveRows();
    unawaited(_persistNow());
    // Whatever Pi had loaded died with it.
    _invalidateContext();
    final PiSession? session = _session;
    if (session != null) unawaited(session.dispose());
    if (exit.expected) {
      // Asked for (leaving Pi 模式): [close] is already running.
      notifyListeners();
      return;
    }
    _phase = PiModePhase.failed;
    // Metadata only. `exit.reason` and a fault's `detail` are the child's own
    // stderr, redacted by one credential regex on the native side: the card and
    // the details sheet show the code, who ended it and which launcher ran it,
    // never that free text (see [piExitSummary]).
    if (exit.overflowed) {
      _failure = 'Pi 的输出积压，原生层中止了它（可重启）';
      _failureDetail = 'killedBy=overflow'
          '${exit.code == null ? '' : ' · exit ${exit.code}'}'
          '${_fault == null ? '' : ' · ${_fault!.code}'}';
    } else {
      _failure = 'Pi 进程意外退出';
      _failureDetail = '${exit.code == null ? 'exit code 未知' : 'exit ${exit.code}'}'
          '${exit.killedBy == null ? '' : ' · killedBy=${exit.killedBy}'}'
          '${exit.launch == null ? '' : ' · launch=${exit.launch}'}';
    }
    notifyListeners();
  }

  void _onFault(PiBridgeFault fault) {
    _fault = fault;
    _banner = fault.overflow ? '桥接丢数据，本次回答不完整；重启后重新提问' : '桥接报错：${fault.code}';
    notifyListeners();
  }

  Future<void> _teardown() async {
    // Every open/restart passes here: the rows of the session being dropped are
    // merged before it disappears, so nothing is lost and nothing is doubled.
    _snapshotLiveRows();
    await _changesSub?.cancel();
    await _exitsSub?.cancel();
    await _faultsSub?.cancel();
    _changesSub = null;
    _exitsSub = null;
    _faultsSub = null;
    final PiRuntimeHandle? handle = _handle;
    _handle = null;
    _session = null;
    if (handle != null) {
      try {
        await handle.shutdown();
      } catch (error) {
        // The process is gone either way; the overlay is closing.
        _failureDetail = _failureDetail ?? '$error';
      }
    }
  }

  /// True between a click and the connection settling: the engine page shows
  /// a spinner instead of accepting a second click.
  bool get busy => _busy;

  // ── What the engine page may offer ──────────────────────────────────────
  //
  // The page used to compute its three enable rules from [_busy] alone, so one
  // long start greyed 启动 / 停止 / 重启 together and left nothing to press. The
  // rules live here now: the page cannot disagree with the controller, and a
  // cancel is always reachable while a start is in flight.

  /// 启动 Pi: nothing is starting, stopping, or already running.
  bool get startAllowed =>
      !_busy && !_starting && !_stopping && _phase != PiModePhase.ready && _phase != PiModePhase.connecting;

  /// 停止 Pi: there is something to stop (or a start to cancel), and no stop is
  /// already running.
  bool get stopAllowed => (_open || _busy) && !_stopping && !_cancelRequested;

  /// 重启 Pi: only while no start or stop owns the slot. Distinct from
  /// [canRestart], which says whether a restart would make sense at all (the
  /// failure card's rule).
  bool get restartAllowed => !_busy && !_starting && !_stopping;

  /// 取消: a start is in flight and the cancel was not already asked for.
  bool get cancelAllowed => _busy && _cancel != null && !_cancelRequested;

  /// A cancel was asked for and the start has not settled yet.
  bool get cancelling => _cancelRequested;

  /// A stop / teardown is running.
  bool get stopping => _stopping;

  @override
  void dispose() {
    _persistTimer?.cancel();
    _persistTimer = null;
    unawaited(_persistNow());
    if (!_updates.isClosed) unawaited(_updates.close());
    super.dispose();
  }

  /// Every change, as a stream: Riverpod providers cannot watch a plain
  /// [ChangeNotifier] without the legacy import, and the chat page's state is
  /// a provider. Listeners that already use [addListener] are unaffected.
  Stream<void> get updates => _updates.stream;
  final StreamController<void> _updates = StreamController<void>.broadcast();

  @override
  void notifyListeners() {
    if (!_updates.isClosed) _updates.add(null);
    super.notifyListeners();
  }
}

/// The app-wide controller. The switch, the overlay and the page all read it;
/// tests build their own [PiModeController] with an injected connector.
final PiModeController piMode = PiModeController();
