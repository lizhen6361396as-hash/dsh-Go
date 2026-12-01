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

import '../pi_core/attachments/pi_attachment.dart';
import '../pi_core/attachments/pi_attachment_host.dart';
import '../pi_core/chat/chat_models.dart';
import '../pi_core/chat/pi_history_stage.dart';
import '../pi_core/chat/pi_models.dart';
import '../pi_core/chat/pi_session.dart';
import '../pi_core/pi_rpc/records.dart';
import 'engine_mode.dart';
import 'pi_conversation_store.dart';
import 'pi_runtime_handle.dart';
import 'pi_space.dart';
import 'turn_tokens.dart';
import 'pi_mode_strings.dart';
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
    PiAttachmentCleaner? attachmentCleaner,
  }) : _connector = connector,
       _store = store ?? PiConversationStore(),
       _conversationId = conversationId ?? _mintConversationId(),
       _attachmentCleaner = attachmentCleaner ?? clearStagedScope {
    // One space, always: the delegation policy that used to project a second
    // space is gone (see `pi_space.dart`). The `master` argument is kept so a
    // caller can name its own store key (tests do), and it is the space's only
    // input.
    _space = PiSpace.legacy(master);
    _master = _space.master;
    _conversationStartedAt = DateTime.now();
    // Kept history is read once, at launch, so the page shows it before anyone
    // presses 启动. Bounded by the backend, never awaited here.
    unawaited(storeReady);
  }

  /// Injected by tests; null means the native bridge.
  final PiRuntimeConnector? _connector;

  /// Empties one conversation's staged files when no session is alive to ask.
  ///
  /// A crashed or closed Pi has no [PiAttachmentHost], but the files a
  /// forgotten conversation left are still there; this reaches the same native
  /// call without a process. Scoped on purpose: one validated conversation
  /// token in, only that directory removed.
  final PiAttachmentCleaner _attachmentCleaner;

  /// Where this controller's conversations are kept.
  final PiConversationStore _store;

  /// The space this controller writes into. One space since v30: [PiSpace.legacy].
  late PiSpace _space;

  /// The store key this controller's records live under.
  ///
  /// In production it is always [PiMaster.local]: there is one Pi space (see
  /// `pi_space.dart`), so nothing here opens a second one. The `master:`
  /// constructor argument survives as a **record-key compatibility parameter** —
  /// a test can name its own key to keep two controllers' rows apart — and it
  /// deliberately does **not** buy a second selection: `PiConversationStore`
  /// keeps one selected conversation for the whole app.
  late String _master;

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

  /// A close was asked for and has not finished. Claimed synchronously by
  /// [close] so a start that is still queued (claimed, but not yet `_starting`)
  /// does not begin behind a page that is already leaving.
  bool _closeRequested = false;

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

  /// Dismisses that line — and nothing else.
  ///
  /// The banner is a *notice*, never a gate. What Pi may do is decided by other
  /// state: `nativeDiverged` still refuses to send, a running handover still
  /// refuses, the context consent still has to be given, and the open turn still
  /// decides whether a message is a send or an interjection. Clearing the text
  /// must not look like "the problem went away", so nothing else is touched.
  void dismissBanner() {
    if (_banner == null) return;
    _banner = null;
    notifyListeners();
  }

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

  /// A turn Pi was given has not ended yet: it is still streaming, or the
  /// prompt was admitted and settlement has not arrived. Selecting, creating,
  /// deleting or restoring a conversation is refused while this holds — the
  /// answer being written belongs to the conversation on screen.
  bool get turnPending => streaming || _turns.openCount > 0;

  /// A conversation handover is running (a kept conversation is being written
  /// into Pi and switched to). Nothing else may start one, and nothing is sent
  /// meanwhile: the conversation on screen is not the one Pi is being given yet.
  ///
  /// A count, not a flag: a second handover may be queued behind the first (a
  /// double tap on the retry card), and the first one finishing must not make the
  /// session look free while the second still stages.
  int _handoverDepth = 0;

  /// Claims a handover synchronously and makes the busy state visible at once:
  /// every other entry point refuses from this instant, and the page can grey
  /// the key it is about to be held by.
  void _beginHandover() {
    _handoverDepth += 1;
    notifyListeners();
  }

  /// Releases one claim. The flag only goes down when the last one is gone, so a
  /// queued handover never leaves the session looking free while it still runs.
  void _endHandover() {
    if (_handoverDepth > 0) _handoverDepth -= 1;
    notifyListeners();
  }

  /// True while any handover (a selection or a history retry) is in flight.
  bool get _handover => _handoverDepth > 0;

  // ── One operation owner ─────────────────────────────────────────────────
  //
  // New, resume, send, forget, the policy/space transition and the lifecycle
  // (open / close / restart) all mutate the one Pi session, and every one of
  // them has awaits in front of its mutation. Without a single owner, two of
  // them can pass their guards, interleave at those awaits and leave the native
  // session on a conversation the page is not showing (measured: `new` during a
  // resume, or two resumes with different staging latencies).
  //
  // [_operation] runs one body at a time; a body that calls another guarded
  // method re-enters (the zone value says "you already own it"), so a restart
  // can still call close and open.

  static const Object _opZoneKey = #piOperationOwner;

  Future<void> _opChain = Future<void>.value();
  Object? _opOwner;

  bool get _ownsOperation {
    // `identical(null, null)` is true, so the null case (nobody holds it) must
    // be excluded explicitly — otherwise every caller believes it owns the slot.
    final Object? current = Zone.current[_opZoneKey];
    return current != null && identical(current, _opOwner);
  }

  Future<T> _operation<T>(Future<T> Function() body) async {
    if (_ownsOperation) return body();
    final Completer<void> done = Completer<void>();
    final Future<void> previous = _opChain;
    _opChain = done.future;
    await previous;
    final Object owner = Object();
    _opOwner = owner;
    try {
      return await runZoned(body, zoneValues: <Object?, Object?>{_opZoneKey: owner});
    } finally {
      _opOwner = null;
      done.complete();
    }
  }

  /// Bumped by everything that makes work in flight stale: a space change, a
  /// teardown, a new conversation, a handover. An operation that sees a
  /// different epoch after an await abandons its writes instead of landing them
  /// in a space or a conversation it no longer belongs to.
  int _epoch = 0;

  bool get handoverRunning => _handover;

  /// Pi's own conversation cannot be vouched for (a switch that timed out, or a
  /// success Pi could not confirm). Sending is refused until Pi is restarted:
  /// a prompt would otherwise go into a conversation nobody can name.
  bool get nativeDiverged => _session?.diverged ?? false;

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
  ///
  /// Still true when the native conversation cannot be vouched for: "the rows
  /// are not Pi's" is exactly what it says, and a prompt must never go out
  /// without live context or a person's agreement. What changes there is the
  /// affordance, not this predicate — the page offers the restart instead of a
  /// question whose answer it would refuse (see [acknowledgeHistoryOnly]).
  bool get needsContextConsent => _context == PiContext.historyOnly && !_contextAcknowledged;

  /// The person agreed to prompt without the shown history.
  ///
  /// This is not a way past a diverged session: agreeing cannot make a prompt
  /// legal when the native conversation is unknown, so it is refused here and
  /// the banner names the way back (a restart). The composer does not offer the
  /// question in that state — the unconfirmed card and its 重启 come first.
  void acknowledgeHistoryOnly() {
    if (_context != PiContext.historyOnly) return;
    if (nativeDiverged) {
      _banner = '没能确认 Pi 的会话：重启 Pi 之前不会再发消息';
      notifyListeners();
      return;
    }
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

  // ── The space this page writes into ─────────────────────────────────────
  //
  // One space since v30 (see `pi_space.dart`): the delegation policy that used to
  // project a second one is gone, and the delegation capability is derived and
  // reported by the native side. Nothing here reads preferences or a channel, and
  // no lifecycle file is imported.

  /// The space this controller writes into. Always [PiSpace.legacy].
  PiSpace get space => _space;

  /// Whether a prompt may be dispatched. Always true: there is no policy
  /// authority left to wait for.
  bool get dispatchAllowed => _space.dispatchAllowed;

  /// What the projection currently is — a report hook, no behaviour.
  Map<String, Object?> get spaceReport => _space.report(
        conversationId: _conversationId,
        keptConversations: _store.conversations(_master).length,
      );

  /// Starts a new Pi conversation: the current rows are kept under their own
  /// id, the page goes empty, and Pi is asked for a fresh session
  /// (`new_session`) when it is up.
  ///
  /// Returns false when nothing was started (a turn is still streaming, or Pi
  /// refused the switch because an extension cancelled it).
  Future<bool> newConversation() {
    // Same synchronous interlock as resume: a tap during a handover is refused
    // now, not queued to run after it and move the page a second time.
    if (_handover) {
      _banner = '正在切换对话，稍后再开新对话';
      notifyListeners();
      return Future<bool>.value(false);
    }
    if (turnPending) {
      _banner = 'Pi 正在生成，先停止再开新对话';
      notifyListeners();
      return Future<bool>.value(false);
    }
    return _operation(_newConversation);
  }

  Future<bool> _newConversation() async {
    if (_handover) {
      _banner = '正在切换对话，稍后再开新对话';
      notifyListeners();
      return false;
    }
    if (turnPending) {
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
          _banner = session.diverged
              ? '没能确认 Pi 的会话：重启 Pi 之前不会再发消息'
              : 'Pi 扩展取消了新会话，当前对话保留';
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
    // Older work (a staging in flight, a queued selection) belongs to the
    // conversation being left.
    _epoch += 1;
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
    await _store.select(_conversationId);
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
  Future<bool> resumeConversation(String sessionId) {
    // Claimed synchronously, before anything is queued: a second tap, a new
    // conversation or a prompt in the same frame sees the handover and is
    // refused instead of silently running after it.
    if (_handover) {
      _banner = '正在切换对话，稍等';
      notifyListeners();
      return Future<bool>.value(false);
    }
    if (turnPending) {
      _banner = 'Pi 正在生成，先停止再切换对话';
      notifyListeners();
      return Future<bool>.value(false);
    }
    _beginHandover();
    return _operation(() => _resumeConversation(sessionId)).whenComplete(_endHandover);
  }

  Future<bool> _resumeConversation(String sessionId) async {
    // The record key this handover belongs to, captured once: every row read and
    // written below is filed under it, and the handover is abandoned if the
    // controller moved to another key meanwhile. (The *selection* is one value
    // for the whole app — see `PiConversationStore.select`.)
    final String master = _master;
    final int epoch = _epoch;
    await storeReady;
    if (epoch != _epoch || master != _master) return false;
    final PiConversationRecord? record = _store.record(PiConversationKey(master, sessionId));
    if (record == null || record.items.isEmpty) return false;
    if (record.sessionId == _conversationId && !_restored && _context == PiContext.live) return false;
    await _persistNow();
    if (epoch != _epoch || master != _master) return false;
    // Where the app stands now, so a refused handover puts the previous
    // conversation back instead of leaving a half-switched page.
    final _PiConversationState previous = _captureConversation();
    _adopt(record);
    _restored = true;
    // From here until Pi confirms the load, the rows are this device's copy.
    _context = PiContext.historyOnly;
    _contextAcknowledged = false;
    _contextFailure = null;
    _contextMessages = 0;
    _contextStaged = 0;
    _contextDropped = 0;
    await _store.select(record.sessionId);
    if (epoch != _epoch || master != _master) return false;
    final PiSession? session = _session;
    if (session == null) {
      _context = PiContext.historyOnly;
      _banner = '已载入本机保存的对话：Pi 未运行，这些内容还不在它的上下文里';
      notifyListeners();
      return true;
    }
    // Seal first: from here until Pi answers, a late record of the previous
    // conversation is refused instead of drawn into this one (pi_session.dart).
    // Sealing keeps the rows, so a refusal costs nothing.
    session.sealConversation();
    PiSwitchOutcome outcome;
    try {
      outcome = await _installHistory(session, record);
    } catch (error) {
      // No answer at all: whether Pi moved is unknown.
      session.markDiverged();
      _contextFailure = '$error';
      outcome = PiSwitchOutcome.unknown;
    }
    if (epoch != _epoch || master != _master || !identical(session, _session)) {
      // The world moved while Pi was being given the rows (a space transition, a
      // stop, another session): this handover is stale. The conversation it
      // asked for never became the one on screen, so the page goes back to the
      // one it was on — and the selection is only rewritten in the space that
      // still owns it.
      session.abortConversation();
      _restoreConversation(previous);
      if (master == _master) await _store.select(previous.conversationId);
      notifyListeners();
      return false;
    }
    switch (outcome) {
      case PiSwitchOutcome.loaded:
        _banner = _loadedBanner();
        notifyListeners();
        return true;
      case PiSwitchOutcome.refused:
        // Pi did not move. Put the previous conversation back — its rows, its
        // store slot and its Pi context are all still there — and keep sending
        // possible, because nothing diverged.
        session.abortConversation();
        _restoreConversation(previous);
        await _store.select(previous.conversationId);
        _banner = '没能把这条对话交给 Pi：仍停在原来的对话';
        notifyListeners();
        return false;
      case PiSwitchOutcome.unverified:
      case PiSwitchOutcome.unknown:
        // Pi answered success without loading anything, or did not answer: the
        // native conversation is not known. Show the previous conversation (its
        // rows are the app's copy, never lost) and stop sending until Pi is
        // restarted — a prompt would go out into a conversation nobody can name.
        _restoreConversation(previous);
        // Never call an unconfirmed handover loaded: the rows are this device's
        // copy and the composer stays closed until Pi is restarted.
        _context = PiContext.historyOnly;
        _contextAcknowledged = false;
        _contextMessages = 0;
        _contextStaged = 0;
        _contextDropped = 0;
        _contextFailure = _contextFailure ?? '没能确认 Pi 的会话';
        await _store.select(previous.conversationId);
        _banner = '没能确认 Pi 的会话：重启 Pi 之前不会再发消息';
        notifyListeners();
        return false;
    }
  }

  /// What a conversation handover has to be able to put back: everything that
  /// makes the rows on screen one conversation rather than another.
  _PiConversationState _captureConversation() => _PiConversationState(
    conversationId: _conversationId,
    startedAt: _conversationStartedAt,
    piSessionId: _piSessionId,
    keptRows: _keptRows,
    transcript: _transcript,
    lastTranscript: _lastTranscript,
    restored: _restored,
    context: _context,
    contextMessages: _contextMessages,
    contextStaged: _contextStaged,
    contextDropped: _contextDropped,
    contextFailure: _contextFailure,
    contextAcknowledged: _contextAcknowledged,
    selectionPersistedFor: _selectionPersistedFor,
  );

  void _restoreConversation(_PiConversationState state) {
    _conversationId = state.conversationId;
    _conversationStartedAt = state.startedAt;
    _piSessionId = state.piSessionId;
    _keptRows = state.keptRows;
    _transcript = state.transcript;
    _lastTranscript = state.lastTranscript;
    _restored = state.restored;
    _context = state.context;
    _contextMessages = state.contextMessages;
    _contextStaged = state.contextStaged;
    _contextDropped = state.contextDropped;
    _contextFailure = state.contextFailure;
    _contextAcknowledged = state.contextAcknowledged;
    _selectionPersistedFor = state.selectionPersistedFor;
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
  Future<PiSwitchOutcome> _installHistory(PiSession session, PiConversationRecord record) async {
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
      // The rows on screen are this conversation's: fold them into its kept half
      // before Pi's own rows are reset by the switch, so a successful re-load
      // never empties the page — or the record written from it — and only a
      // *commit* drops the previous conversation's rows (pi_session.dart).
      if (record.sessionId == _conversationId && _transcript.items.isNotEmpty) {
        _snapshotLiveRows(session);
      }
      final PiSwitchOutcome outcome = await session.switchToSessionFile(plan.path);
      if (outcome != PiSwitchOutcome.loaded) {
        // The reason is Pi's own answer: a refusal is definite, an unverified or
        // unanswered switch leaves the native conversation unknown.
        return _failedInstall(switch (outcome) {
          PiSwitchOutcome.refused => 'Pi 扩展取消了这次会话切换',
          PiSwitchOutcome.unverified => 'Pi 打开了一个空会话，没有载入这些历史',
          _ => 'Pi 没有回答这次会话切换',
        }, outcome: outcome);
      }
      final int count = session.state?.messageCount ?? 0;
      _context = PiContext.loaded;
      _contextMessages = count;
      _contextStaged = plan.messages;
      _contextDropped = plan.droppedMessages;
      _restored = false;
      _contextFailure = null;
      return PiSwitchOutcome.loaded;
    } catch (error) {
      // A throw here is a transport that died or a timeout: Pi's own state is
      // unknown, so the session must stop sending until it is recovered.
      session.markDiverged();
      return _failedInstall('载入历史失败：$error', outcome: PiSwitchOutcome.unknown);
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

  PiSwitchOutcome _failedInstall(String reason, {PiSwitchOutcome outcome = PiSwitchOutcome.refused}) {
    _context = PiContext.historyOnly;
    _contextFailure = reason;
    _contextMessages = 0;
    _contextStaged = 0;
    _contextDropped = 0;
    return outcome;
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
  ///
  /// The conversation's staged files go with it, and only after the deletion is
  /// settled. That holds with no live Pi too: a crashed or closed session has no
  /// attachment host, so the same scoped call is made at the channel level
  /// ([PiAttachmentCleaner]) — one validated conversation token, no whole-inbox
  /// purge, and a dead session no longer blocks the delete.
  Future<bool> forgetConversation(String sessionId) {
    if (_handover) {
      _banner = '正在切换对话，稍后再删除';
      notifyListeners();
      return Future<bool>.value(false);
    }
    return _operation(() => _forgetOwned(sessionId));
  }

  Future<bool> _forgetOwned(String sessionId) async {
    if (_handover) {
      _banner = '正在切换对话，稍后再删除';
      notifyListeners();
      return false;
    }
    if (turnPending) {
      _banner = 'Pi 正在生成，先停止再删除对话';
      notifyListeners();
      return false;
    }
    final bool current = sessionId == _conversationId;
    // The scope belongs to the conversation being forgotten, computed from its
    // own id — never the one on screen, and never a wildcard.
    final String forgottenScope = piAttachmentScope(master: _master, conversationId: sessionId);
    if (current) {
      final PiSession? session = _session;
      if (session != null) {
        try {
          if (!await session.newSession()) {
            _banner = session.diverged
                ? '没能确认 Pi 的会话：重启 Pi 之前不会再发消息'
                : 'Pi 扩展取消了新会话，这条对话没有删除';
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
    // Deletion is settled past this point (Pi confirmed, or it was not on this
    // conversation / not running at all). Only now do the files this
    // conversation handed to Pi go: a refused forget keeps them, because the
    // conversation still exists. One scope only — another conversation or
    // master may still be reading its own.
    await _clearStagedFiles(forgottenScope);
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
    await _store.select(_conversationId);
    notifyListeners();
    return true;
  }

  /// Empties exactly one conversation's staging directory, alive Pi or not.
  ///
  /// With a session the host's own `clear` is used (it already swallows a
  /// refused call). Without one — crashed, stopped, never started — the
  /// channel-level cleaner answers instead, because that native call only needs
  /// the rootfs. Both take a single scope and delete `<inbox>/<scope>/`; there
  /// is no call that empties the inbox, so no path here can touch another
  /// conversation's files.
  Future<void> _clearStagedFiles(String scope) async {
    // `piAttachmentScope` always ends in `-<8 hex>`; anything that is not one
    // strict token is refused instead of being handed to a directory delete.
    if (piStrictToken(scope) == null) return;
    final PiAttachmentHost? live = _session?.attachmentHost;
    if (live != null) {
      try {
        await live.clear(scope);
      } catch (error) {
        _notes = <String>[..._notes, '清空暂存目录失败：$error'];
      }
      return;
    }
    try {
      await _attachmentCleaner(scope);
    } catch (error) {
      _notes = <String>[..._notes, '清空暂存目录失败：$error'];
    }
  }

  /// Tries once more to hand the rows on screen to Pi as a real session.
  ///
  /// The card offers this when the install failed (a refused `switch_session`,
  /// a `bash` that did not run): nothing is retried behind the person's back.
  Future<bool> retryHistoryInstall() {
    // Same ownership as a selection, claimed before the first await: the busy
    // state is visible immediately, and a prompt, a new conversation or a
    // policy switch is refused while this runs. A second tap on the same card is
    // queued behind the first (serialised), never run beside it: two stagings
    // would fight over the same `.part` file and both fail.
    final PiSession? session = _session;
    if (session == null || !isReady) return Future<bool>.value(false);
    if (session.diverged) {
      // Fail-closed: Pi's conversation is not known, so re-staging into it is
      // not a recovery. The restart card is the way out.
      _banner = '没能确认 Pi 的会话：重启 Pi 之前不会再发消息';
      notifyListeners();
      return Future<bool>.value(false);
    }
    if (turnPending) {
      _banner = 'Pi 正在生成，先停止再载入历史';
      notifyListeners();
      return Future<bool>.value(false);
    }
    _beginHandover();
    return _operation(_retryHistoryInstall).whenComplete(_endHandover);
  }

  Future<bool> _retryHistoryInstall() async {
    // The space and the session this retry belongs to; both are re-checked after
    // the awaits, before anything is projected or written.
    final String master = _master;
    final int epoch = _epoch;
    final PiSession? session = _session;
    if (session == null || !isReady || session.diverged) return false;
    final PiConversationRecord? record = _store.record(PiConversationKey(master, _conversationId));
    if (record == null || record.items.isEmpty) return false;
    _contextAcknowledged = false;
    final PiSwitchOutcome outcome = await _installHistory(session, record);
    if (epoch != _epoch || master != _master || !identical(session, _session)) {
      // Another operation took the session or the space moved while this retry
      // was staging: its answer is not this page's to report.
      return false;
    }
    _banner = switch (outcome) {
      PiSwitchOutcome.loaded => _loadedBanner(),
      PiSwitchOutcome.refused => 'Pi 仍然没有载入这些历史：提问不会带上上面的内容',
      _ => '没能确认 Pi 的会话：重启 Pi 之前不会再发消息',
    };
    notifyListeners();
    return outcome == PiSwitchOutcome.loaded;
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
      await _store.select(_conversationId);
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
  Future<void> open() => _disposed ? Future<void>.value() : _operation(_openOwned);

  Future<void> _openOwned() async {
    // A page that went away while this was queued: nothing is started.
    if (_disposed) return;
    if (!_space.dispatchAllowed) {
      // One space, dispatch always allowed: this is a guard for a future
      // restriction, and it says why instead of returning silently.
      _banner = _space.reason ?? 'Pi 现在不能开始新的对话';
      notifyListeners();
      return;
    }
    if (_open && _phase != PiModePhase.failed) return;
    // One opener at a time, claimed before the first await: a failed start must
    // never end another generation's live process (see [_starting]). A refused
    // claim now says why instead of returning silently.
    if (!await _claim('启动')) return;
    try {
      if (_closeRequested) {
        // A close was asked for while this start was still queued: the page is
        // on its way out, so nothing is started. The close that asked frees the
        // slot once this body returns.
        return;
      }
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
  ///
  /// This is the escape hatch for a start that is handshaking, so it must not
  /// queue behind the very start it cancels. A handshake can take a minute
  /// (25 s start + 25 s `get_state`), and a native side that never answers used
  /// to keep the overlay open forever: the old row that had nothing to press is
  /// the same bug one level down.
  ///
  /// So the intent is claimed synchronously — a close that arrives between
  /// `open()` being queued and `_starting` being set still lands, because the
  /// queued start sees [_closeRequested] and does not begin — the child is
  /// cancelled at once, and while a start holds the operation slot the teardown
  /// runs beside it instead of behind it. Nothing is attached over the closed
  /// page: [_connect] shuts a handle down when `_open` went false before it
  /// answered.
  Future<void> close() {
    _closeRequested = true;
    return _closeEntry().whenComplete(() {
      _closeRequested = false;
    });
  }

  Future<void> _closeEntry() {
    // A body that already owns the slot (a restart, a lifecycle step) closes
    // inside it; queueing again would deadlock on its own claim.
    if (_ownsOperation) return _closeOwned();
    final Future<void> cancelled = cancelStart();
    if (_starting || _busy) {
      // The start owns the slot and may not answer for a long time: tear down
      // beside it rather than wait for it.
      return _closeBesideStart(cancelled);
    }
    return _operation(() async {
      await cancelled;
      await _closeOwned();
    });
  }

  Future<void> _closeBesideStart(Future<void> cancelled) async {
    // Bounded: the cancel is a token flip, not a wait for the child.
    await cancelled.timeout(cleanupBound, onTimeout: () {});
    await _closeOwned();
  }

  Future<void> _closeOwned() async {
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
    if (_keptRows.isNotEmpty) unawaited(_store.select(_conversationId));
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
  ///
  /// A tap while a start holds the slot is refused **now**, with the line the
  /// page shows — not queued behind the handshake, which is what a bare
  /// [_operation] would do and what made the button look dead for a minute.
  Future<void> restart() {
    if (!_ownsOperation && (_starting || _busy)) {
      _banner = 'Pi 正在启动，先点「取消」再重启';
      notifyListeners();
      return Future<void>.value();
    }
    return _operation(_restartOwned);
  }

  Future<void> _restartOwned() async {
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
  ///
  /// A running turn is deliberately **not** a reason: a second message is a
  /// `steer` into the same turn (see [_openTurn]).
  PiSendBlock? get sendBlock => piSendBlock(
    ready: isReady,
    models: models,
    currentModel: currentModel,
    diverged: nativeDiverged,
    handover: _handover,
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
  /// [attachments] are the composer's picked files. The order matters and is
  /// the reason this is one method: **every gate is checked before a byte is
  /// staged**, so a refused send writes nothing into Pi's inbox, names no path
  /// in a prompt and leaves the person's draft exactly where it was. Only after
  /// the gates does the session plan, stage and dispatch.
  ///
  /// Returns false when nothing was sent — the caller must then keep the draft.
  /// The public, trusted **normal turn** token for Pi's root turn.
  ///
  /// Stable per conversation so a delegation started inside this turn is
  /// cancelled when the turn closes; the native side refuses a delegation
  /// outside a turn, which is why this is opened here and closed on every
  /// terminal path (settled, exit, close).
  static const String turnToken = 'pi:local';

  /// Per-send bookkeeping: each send opens its own token and closes it on
  /// settlement, exit, close or a rejected dispatch — never on the prompt's
  /// acknowledgement, which only means Pi took the message.
  final TurnTokens _turns = TurnTokens(prefix: 'pi:turn:');

  /// Opens the normal root turn, or reuses the one already open.
  ///
  /// Reuse is what makes an interjection safe: a second message sent while the
  /// first answer still streams is a `steer` **inside** the same turn, so it must
  /// not open a second turn token — the native busy counter is closed once per
  /// settle, and two tokens for one settle would leak one for good. A new token is
  /// minted only when no turn is open, i.e. when a real new turn begins.
  Future<void> _openTurn() async {
    final String? open = _turns.open;
    if (open != null) return;
    final String token = _turns.openTurn();
    try {
      await const EngineModeClient().turn(active: true, turn: token, engine: EngineChoice.pi);
    } catch (_) {
      // A build without the mode channel still sends: the turn is a delegation
      // gate, not a transport.
    }
  }

  /// Closes the normal root turn: a live delegated child is cancelled with it.
  ///
  /// Exactly one token is closed per settle, which is the token [_openTurn] left
  /// open — however many messages were steered into that turn.
  Future<void> endTurn([TurnClose how = TurnClose.settled]) async {
    final String? token = _turns.open;
    if (token == null) return;
    _turns.close(token, how);
    try {
      await const EngineModeClient().turn(active: false, turn: token, engine: EngineChoice.pi);
    } catch (_) {}
  }

  Future<bool> send(String text, {List<PiAttachment> attachments = const <PiAttachment>[]}) {
    if (_handover) {
      // The conversation on screen is not the one Pi is being handed yet.
      _banner = '正在切换对话，稍后再发';
      notifyListeners();
      return Future<bool>.value(false);
    }
    return _operation(() => _sendOwned(text, attachments: attachments));
  }

  Future<bool> _sendOwned(String text, {List<PiAttachment> attachments = const <PiAttachment>[]}) async {
    if (!_space.dispatchAllowed) {
      // See [_openOwned]: one space, so this only fires if a future restriction
      // says so — and it is never a silent no-op.
      _banner = _space.reason ?? 'Pi 现在不能发送';
      notifyListeners();
      return false;
    }
    final PiSession? session = _session;
    if (session == null || !isReady) return false;
    if (_handover) {
      // The conversation on screen is not the one Pi is being handed yet.
      _banner = '正在切换对话，稍后再发';
      notifyListeners();
      return false;
    }
    if (session.diverged) {
      // Fail-closed: the native conversation is unknown, so nothing is sent
      // into it. Restarting Pi is the way back (a fresh process, a known state).
      _banner = '没能确认 Pi 的会话：重启 Pi 之前不会再发消息';
      notifyListeners();
      return false;
    }
    final String trimmed = text.trim();
    if (trimmed.isEmpty) return false;
    if (needsContextConsent) {
      // The rows above the composer are this device's copy only. Sending here
      // would reach the model with no history at all — refused until the
      // person chooses (see [acknowledgeHistoryOnly]). Checked before staging:
      // a refusal must not leave files behind.
      _banner = '这些历史不在 Pi 的上下文里：先确认再发送';
      notifyListeners();
      return false;
    }
    // Whether *this* send owns the turn. An interjection reuses the turn the
    // first message opened, so a rejected steer must not close it: the answer
    // being written still belongs to that turn.
    final bool ownsTurn = _turns.open == null;
    final int epoch = _epoch;
    await _openTurn();
    if (epoch != _epoch || !identical(session, _session) || session.diverged) {
      // The world moved between opening the turn and dispatching it (a stop, a
      // restart, another session, an unconfirmed handover): this prompt belongs
      // to a conversation that is no longer on screen.
      if (ownsTurn) unawaited(endTurn(TurnClose.rejected));
      return false;
    }
    try {
      // Admitted is not settled: the turn stays open until the transcript stops
      // streaming, the process exits or the page closes.
      return await session.send(trimmed, attachments: attachments);
    } catch (_) {
      // A rejected dispatch is not a turn — but only when it was its own.
      if (ownsTurn) unawaited(endTurn(TurnClose.rejected));
      rethrow;
    }
  }

  /// True when this build's bridge can stage attachments at all.
  bool get canAttach => isReady && (_session?.attachmentHost != null);

  /// True when Pi's own model metadata declares image input
  /// (`input` containing `image`). Pi downgrades an image to a placeholder for
  /// a model without it, so the composer says so instead of sending one.
  bool get acceptsImages => currentModel?.inputs.contains('image') ?? false;

  /// Where this conversation's staged attachments live on the device.
  ///
  /// Per conversation **and** per master: two Pi spaces (a local one and a
  /// collaborative one) therefore never share a directory, so neither can prune
  /// the other's files while its run is still reading them.
  String get attachmentScope => piAttachmentScope(master: _master, conversationId: _conversationId);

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
      if (_disposed) {
        // The page that asked for this start is gone: end the child it produced
        // instead of attaching it to a controller nobody reads.
        await handle.shutdown();
        return;
      }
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
        final PiSwitchOutcome outcome = await _installHistory(handle.session, kept);
        _banner = switch (outcome) {
          PiSwitchOutcome.loaded => _loadedBanner(),
          PiSwitchOutcome.refused => '已显示本机保存的历史，但 Pi 没有载入它们：提问不会带上上面的内容',
          _ => '没能确认 Pi 的会话：重启 Pi 之前不会再发消息',
        };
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

  /// The native runtime, started with this conversation's staging scope.
  ///
  /// An instance tear-off (not `static`) on purpose: the scope belongs to this
  /// controller, and a connector that could not carry it would stage every
  /// conversation's files in one directory.
  Future<PiRuntimeHandle> _nativeConnector([PiStartCancellation? cancellation]) =>
      NativePiRuntime.connect(cancellation: cancellation, attachmentScope: attachmentScope);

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
        // Settled is the only normal close. `agent_settled` is what flips
        // streaming off, so this is the real end of the turn — not the prompt's
        // acknowledgement, which only means Pi took the message.
        unawaited(endTurn(TurnClose.settled));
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
    unawaited(endTurn());
    _exit = exit;
    // Snapshot first: the rows this process produced must reach the store, and
    // the next open must not replace them with the kept half alone.
    _snapshotLiveRows();
    unawaited(_persistNow());
    // Whatever Pi had loaded died with it.
    _invalidateContext();
    unawaited(endTurn(TurnClose.disposed));
    final PiSession? session = _session;
    // The session is gone the moment the process is: keeping it would make
    // every later call ask a dead transport (a forget would be refused with
    // "transport is not running" until Pi is restarted). The handle stays, so
    // 重启 can still tear it down and start again.
    _session = null;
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
      // What the person needs: *why* Pi stopped (nothing was reading its output)
      // and *what to do next* (restart once the chat page is open). The old line
      // — 「输出积压，原生层中止了它（可重启）」 — only described the mechanism, so
      // it read like an opaque crash.
      _failure = PiText.overflowTitle;
      _failureDetail = _overflowDetail(exit);
    } else {
      _failure = 'Pi 进程意外退出';
      _failureDetail = '${exit.code == null ? 'exit code 未知' : 'exit ${exit.code}'}'
          '${exit.killedBy == null ? '' : ' · killedBy=${exit.killedBy}'}'
          '${exit.launch == null ? '' : ' · launch=${exit.launch}'}';
    }
    notifyListeners();
  }

  /// `killedBy=overflow · 积压 256/256 · 等待 20000ms · hadSink=false · exit 0 · event_overflow`
  ///
  /// The backpressure numbers the native side reports, and the codes that say
  /// which seam overflowed. Metadata only: no record of the output is kept or
  /// printed, here or on the card.
  String _overflowDetail(PiProcessExit exit) {
    final PiBridgeFault? fault = _fault;
    final String backlog = fault?.depth == null && fault?.limit == null
        ? ''
        : '积压 ${fault?.depth ?? '?'}/${fault?.limit ?? '?'}';
    return <String>[
      'killedBy=overflow',
      if (backlog.isNotEmpty) backlog,
      if (fault?.waitedMs != null) '等待 ${fault!.waitedMs}ms',
      if (fault?.hadSink != null) 'hadSink=${fault!.hadSink}',
      if (exit.code != null) 'exit ${exit.code}',
      if (fault != null) fault.code,
    ].join(' · ');
  }

  void _onFault(PiBridgeFault fault) {
    _fault = fault;
    _banner = fault.overflow ? '桥接丢数据，本次回答不完整；重启后重新提问' : '桥接报错：${fault.code}';
    notifyListeners();
  }

  Future<void> _teardown() async {
    // Anything in flight was working against the session being dropped: its
    // epoch is over, so no stale write may land after this point.
    _epoch += 1;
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
    // First, so nothing that is still in flight can publish into a dead page.
    _disposed = true;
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

  /// True once [dispose] ran.
  ///
  /// A start that was already in flight outlives the page that asked for it (the
  /// engine page can be popped, the app can be torn down), and its teardown still
  /// calls `notifyListeners()` — which is a hard error on a disposed
  /// [ChangeNotifier] ("A PiModeController was used after being disposed"). The
  /// work is allowed to finish and clean up; it is just not published.
  bool _disposed = false;

  /// True once this controller was disposed: it can no longer publish anything.
  bool get isDisposed => _disposed;

  @override
  void notifyListeners() {
    if (_disposed) return;
    if (!_updates.isClosed) _updates.add(null);
    super.notifyListeners();
  }
}

/// One conversation as the page was showing it, for a handover that has to be
/// put back (see [PiModeController._captureConversation]).
class _PiConversationState {
  const _PiConversationState({
    required this.conversationId,
    required this.startedAt,
    required this.piSessionId,
    required this.keptRows,
    required this.transcript,
    required this.lastTranscript,
    required this.restored,
    required this.context,
    required this.contextMessages,
    required this.contextStaged,
    required this.contextDropped,
    required this.contextFailure,
    required this.contextAcknowledged,
    required this.selectionPersistedFor,
  });

  final String conversationId;
  final DateTime startedAt;
  final String? piSessionId;
  final List<ChatItem> keptRows;
  final ChatTranscript transcript;
  final ChatTranscript lastTranscript;
  final bool restored;
  final PiContext context;
  final int contextMessages;
  final int contextStaged;
  final int contextDropped;
  final String? contextFailure;
  final bool contextAcknowledged;
  final String? selectionPersistedFor;
}

/// The delegation capability the readback last published.
///
/// Derived by the native side from the two engine switches — both on, nothing
/// more — and set by `engine_policy_watch.dart` from the one authoritative
/// readback. It is **not** a gate: v30 has no persisted policy to enforce, so
/// nothing here refuses a prompt. Kept as one place to read the derived answer
/// from, for reporting and for the engine page's one line.
abstract final class PiPolicyRelay {
  static bool delegateAvailable = false;
}

/// The app-wide controller. The switch, the overlay and the page all read it;
/// tests build their own [PiModeController] with an injected connector.
final PiModeController piMode = PiModeController();
