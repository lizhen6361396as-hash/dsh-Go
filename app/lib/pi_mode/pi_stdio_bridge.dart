// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): the Dart half of the native Pi stdio bridge.
//
// Contract v2 (final), agreed with the Kotlin side — see docs/PROTOCOL.md:
//
//   MethodChannel `dsh/pi`
//     status  (no args) -> {state, executable, pid, session, stderrLines}
//     start   (no args) -> {state, executable, pid, session, stderrLines}
//     stop    (no args)
//     send    {line: String}  one *unframed* JSON line; the native side appends LF
//                          -> {accepted: bool, queued: int}
//
//   EventChannel `dsh/pi/events`
//     {type: started, pid, executable}
//     {type: message, line, truncated?}   one record, already split natively
//     {type: error, code: stdout_overflow|event_overflow, restartable: true}
//     {type: exit,  code, expected, killedBy}   killedBy=overflow after a fatal error
//
// v2 removed the `stderr` and `dropped` events: stderr stays inside the native
// side and only its line count travels, in `status.stderrLines`. A lost record
// is now one fatal `error` event, always followed by an unexpected `exit` with
// `killedBy=overflow`, so the UI offers a restart instead of a half answer.
//
// v3 adds the attachment seam and changes nothing else:
//   caps            (no args) -> {version, maxCommandBytes, maxRecordChars,
//                                 inlineImageBytes, maxAttachmentBytes,
//                                 maxAttachments, inbox}
//   stageAttachment {name: String, bytes: Uint8List, scope: String, request: String}
//                   -> {name, guestPath, bytes, scope, request}   one picked file,
//                      written into `root/pi-inbox/<scope>/<request>/` of this
//                      app's rootfs (`/root/pi-inbox` in the guest, which is
//                      where Pi's `read` tool looks)
//   clearAttachments {scope: String} -> {removed: int}   one conversation only
//
// Subscribe *before* start: a start that fails immediately still reports why
// through `exit` instead of looking like a hang.
//
// Nothing here starts, stops or inspects the DSH engine, and nothing here
// writes to the app's diagnostics store: Pi 模式 keeps its own bounded list.
library;

import 'dart:async';

import 'package:flutter/services.dart';

import 'dart:typed_data';

import '../pi_core/attachments/pi_attachment.dart';
import '../pi_core/attachments/pi_attachment_host.dart';
import '../pi_core/chat/pi_session.dart';
import '../pi_core/pi_rpc/bridge_transport.dart';
import '../pi_core/pi_rpc/records.dart';
import 'pi_runtime_handle.dart';

/// Every wire name and payload key of contract v2, in one place.
///
/// The Kotlin side must use exactly these strings. Changing one is a protocol
/// change: bump [version] and update docs/PROTOCOL.md.
abstract final class PiStdioProtocol {
  /// Bumped when a method name, a key or an event shape changes.
  ///
  /// v4: `stageAttachment` takes `scope` + `request` and answers them back;
  /// `clearAttachments` takes `scope` and clears only that conversation. There
  /// is no whole-inbox call on purpose — one conversation must not be able to
  /// delete files a run in another one is still reading.
  static const int version = 4;

  static const MethodChannel methods = MethodChannel('dsh/pi');
  static const EventChannel events = EventChannel('dsh/pi/events');

  static const String callStatus = 'status';
  static const String callStart = 'start';
  static const String callStop = 'stop';
  static const String callSend = 'send';
  static const String callCaps = 'caps';
  static const String callStageAttachment = 'stageAttachment';
  static const String callClearAttachments = 'clearAttachments';

  static const String keyState = 'state';
  static const String keyExecutable = 'executable';
  static const String keyPid = 'pid';
  static const String keySession = 'session';
  static const String keyStderrLines = 'stderrLines';
  static const String keyLine = 'line';
  static const String keyName = 'name';
  static const String keyBytes = 'bytes';
  static const String keyGuestPath = 'guestPath';
  static const String keyInbox = 'inbox';
  static const String keyMaxCommandBytes = 'maxCommandBytes';
  static const String keyMaxAttachmentBytes = 'maxAttachmentBytes';
  static const String keyMaxAttachments = 'maxAttachments';
  static const String keyRemoved = 'removed';
  static const String keyScope = 'scope';
  static const String keyRequest = 'request';
  static const String keyMaxRequests = 'maxRequests';
  static const String keyActiveRequests = 'activeRequests';
  static const String keyAccepted = 'accepted';
  static const String keyQueued = 'queued';
  static const String keyType = 'type';
  static const String keyCode = 'code';
  static const String keyExpected = 'expected';
  static const String keyKilledBy = 'killedBy';
  static const String keyRestartable = 'restartable';
  static const String keyMessage = 'message';
  // The backpressure report the native side now attaches to an overflow: how
  // deep the queue was, what its limit is, how long it waited, and whether
  // anything was listening at all. Numbers and a flag — never record text.
  static const String keyDepth = 'depth';
  static const String keyLimit = 'limit';
  static const String keyWaitedMs = 'waitedMs';
  static const String keyHadSink = 'hadSink';
  static const String keyTruncated = 'truncated';

  static const String eventStarted = 'started';
  static const String eventMessage = 'message';
  static const String eventError = 'error';
  static const String eventExit = 'exit';

  /// `state` values the native side reports.
  static const String stateRunning = 'running';
  static const String stateStarting = 'starting';
  static const String stateStopped = 'stopped';
  static const String stateFailed = 'failed';

  /// `error.code`: the native queue could not keep up, so records were lost.
  /// Both are fatal for the current process and always restartable.
  static const String errorStdoutOverflow = 'stdout_overflow';
  static const String errorEventOverflow = 'event_overflow';

  /// `status.session`: Pi runs without a persisted session file.
  static const String sessionEphemeral = 'ephemeral';
}

/// What `status` / `start` answer.
class PiStdioStatus {
  const PiStdioStatus({
    required this.state,
    this.executable,
    this.pid,
    this.session,
    this.stderrLines = 0,
  });

  final String state;
  final String? executable;
  final int? pid;

  /// `ephemeral` today: no session file, so nothing survives a restart.
  final String? session;

  /// How many stderr lines the native side holds. A count only: the text never
  /// leaves the phone, and 模式 does not copy it into app diagnostics.
  final int stderrLines;

  bool get running => state == PiStdioProtocol.stateRunning;
  bool get starting => state == PiStdioProtocol.stateStarting;

  static PiStdioStatus fromMap(Object? value) {
    if (value is! Map) return const PiStdioStatus(state: PiStdioProtocol.stateStopped);
    final Object? state = value[PiStdioProtocol.keyState];
    final Object? executable = value[PiStdioProtocol.keyExecutable];
    final Object? pid = value[PiStdioProtocol.keyPid];
    final Object? session = value[PiStdioProtocol.keySession];
    final Object? stderrLines = value[PiStdioProtocol.keyStderrLines];
    return PiStdioStatus(
      state: state is String && state.isNotEmpty ? state : PiStdioProtocol.stateStopped,
      executable: executable is String && executable.isNotEmpty ? executable : null,
      pid: pid is int ? pid : null,
      session: session is String && session.isNotEmpty ? session : null,
      stderrLines: stderrLines is int ? stderrLines : 0,
    );
  }

  @override
  String toString() => 'PiStdioStatus($state${pid == null ? '' : ', pid $pid'}'
      '${executable == null ? '' : ', $executable'}'
      '${session == null ? '' : ', session $session'})';
}

/// One `exit` event: how the Pi process ended, and whether that was asked for.
class PiProcessExit {
  const PiProcessExit({
    this.code,
    this.expected = false,
    this.killedBy,
    this.reason,
    this.stage,
    this.launch,
  });

  final int? code;

  /// True when the exit was our own `stop` (leaving Pi 模式).
  final bool expected;

  /// Who killed it, when the native side can tell: `overflow` after a fatal
  /// error, or the DSH engine restarting the same rootfs.
  final String? killedBy;

  /// A start that never got off the ground: the native reason, verbatim.
  final String? reason;

  /// The native stage the process ended in (`exited`), when it says so.
  final String? stage;

  /// Which launcher ran it (`proot`), when the native side says so. A report
  /// that names the launcher separates "the command was wrong" from "the
  /// launcher could not run it".
  final String? launch;

  bool get unexpected => !expected;

  /// The exit was the native side protecting the stream after a lost record.
  bool get overflowed => killedBy == 'overflow';

  static PiProcessExit fromMap(Map<dynamic, dynamic> value) {
    final Object? code = value[PiStdioProtocol.keyCode];
    final Object? killedBy = value[PiStdioProtocol.keyKilledBy];
    final Object? reason = value[PiStdioProtocol.keyLine] ?? value['reason'] ?? value['message'];
    final Object? stage = value['stage'];
    final Object? launch = value['launch'];
    return PiProcessExit(
      code: code is int ? code : null,
      expected: value[PiStdioProtocol.keyExpected] == true,
      killedBy: killedBy is String && killedBy.isNotEmpty ? killedBy : null,
      reason: reason is String && reason.isNotEmpty ? reason : null,
      stage: stage is String && stage.isNotEmpty ? stage : null,
      launch: launch is String && launch.isNotEmpty ? launch : null,
    );
  }

  @override
  String toString() => 'PiProcessExit(code: $code, expected: $expected'
      '${killedBy == null ? '' : ', killedBy: $killedBy'}'
      '${launch == null ? '' : ', launch: $launch'}'
      '${reason == null ? '' : ', reason: $reason'})';
}

/// A fatal `error` event from the native side.
class PiBridgeFault {
  const PiBridgeFault({
    required this.code,
    this.restartable = true,
    this.detail,
    this.depth,
    this.limit,
    this.waitedMs,
    this.hadSink,
  });

  final String code;
  final bool restartable;

  /// The native side's own words (`error.message` in contract v2), if any.
  final String? detail;

  /// How deep the output queue was when the native side gave up.
  final int? depth;

  /// That queue's limit.
  final int? limit;

  /// How long it waited for a reader before giving up.
  final int? waitedMs;

  /// Whether anything was listening at all (false: the chat page was closed).
  ///
  /// Four numbers and a flag, so the failure line can say what happened without
  /// a single record of the output itself.
  final bool? hadSink;

  bool get overflow =>
      code == PiStdioProtocol.errorStdoutOverflow || code == PiStdioProtocol.errorEventOverflow;

  @override
  String toString() => 'PiBridgeFault($code${restartable ? ', restartable' : ''}'
      '${detail == null ? '' : ', $detail'})';
}

/// The longest exit summary this seam will show or carry.
///
/// The summary is metadata only (see [piExitSummary]), so it is short by
/// construction; this is the last bound, so nothing unbounded can reach the
/// card, the notes or a support report.
const int piExitSummaryLimit = 160;

/// Why the child ended, as one bounded line of metadata, or null when it never
/// did.
///
/// Built only from `exit` / `error` records — never from stdout — and meant to
/// be read *before* the bridge teardown: `close()` marks the host exited, so an
/// `exit` that lands after it is dropped on purpose.
///
/// Metadata only, on purpose: the code (127 = the guest could not exec the
/// command at all), who ended it, which launcher ran it, which stage it stopped
/// in, and a fault's code. The native `reason` and a fault's `detail` are free
/// text taken from the child's stderr: the native redaction is one credential
/// regex and its own comment says raw stderr can carry paths, model names and
/// tokens a regex misses — so it stays in the app's own diagnostics and never
/// becomes engine-visible text here.
String? piExitSummary({PiProcessExit? exit, PiBridgeFault? fault}) {
  final List<String> parts = <String>[];
  if (exit != null) {
    final int? code = exit.code;
    if (code != null) parts.add('exit $code');
    if (exit.killedBy != null) parts.add('killedBy=${exit.killedBy}');
    if (exit.launch != null) parts.add('launch=${exit.launch}');
    final String? stage = exit.stage;
    if (stage != null && stage != 'exited') parts.add('stage=$stage');
    if (parts.isEmpty) parts.add(exit.expected ? 'exited (asked)' : 'exited');
  }
  if (fault != null) parts.add('fault=${fault.code}');
  if (parts.isEmpty) return null;
  final String joined = parts.join(' · ');
  return joined.length > piExitSummaryLimit
      ? '${joined.substring(0, piExitSummaryLimit)}…'
      : joined;
}

/// The host cannot offer Pi at all (no plugin, refused start, timeout).
class PiBridgeUnavailable implements Exception {
  PiBridgeUnavailable(this.message, {this.detail, this.stage});

  final String message;
  final String? detail;

  /// Where the handshake stopped ([PiStage]), so the failure card can say
  /// *which* step failed instead of only "could not connect".
  final String? stage;

  /// One line for the UI: message, then the native half, then the stage.
  String get summary {
    final List<String> parts = <String>[
      if (detail != null && detail!.isNotEmpty) detail!,
      if (stage != null && stage!.isNotEmpty) '阶段 $stage',
    ];
    return parts.isEmpty ? message : '$message · ${parts.join(' · ')}';
  }

  @override
  String toString() =>
      'PiBridgeUnavailable($message${detail == null ? '' : ': $detail'}'
      '${stage == null ? '' : ' @ $stage'})';
}

/// Every step of the start handshake, in order.
///
/// Kept as plain strings on purpose: they travel in `notes` (bounded, local,
/// no stderr text) and in [PiBridgeUnavailable.stage], so a failure on a phone
/// that is not being debugged still says which step it died in.
abstract final class PiStage {
  static const String idle = 'idle';

  /// Subscribed to `dsh/pi/events` — must happen before `start`.
  static const String subscribe = 'subscribe';

  /// `start` sent, waiting for the native side to answer.
  static const String start = 'start';

  /// Native answered with a live child.
  static const String started = 'started';

  /// Reading `get_state` over the bridge.
  static const String handshake = 'handshake';

  /// `get_state` read; prompts may go through.
  static const String ready = 'ready';

  /// `stop` sent while leaving Pi 模式.
  static const String stopping = 'stop';
  static const String closed = 'closed';

  static const String failedNoBridge = 'failed:no_bridge';
  static const String failedRefused = 'failed:refused';
  static const String failedStartTimeout = 'failed:start_timeout';
  static const String failedEarlyExit = 'failed:early_exit';
  static const String failedHandshake = 'failed:handshake';

  /// 「取消」 asked for while the start was still in flight. Not a failure: the
  /// process is ended on purpose, and the engine page says so.
  static const String cancelling = 'stop:cancelling';
  static const String cancelled = 'failed:cancelled';

  static bool isFailure(String stage) => stage.startsWith('failed:');
}

/// [PiStdioHost] over the native channels: the seam [BridgePiTransport]
/// expects, so the whole Pi client/reducer stack above it stays unchanged.
class NativePiStdioHost implements PiStdioHost {
  NativePiStdioHost._({
    MethodChannel? methods,
    EventChannel? events,
  })  : _methods = methods ?? PiStdioProtocol.methods,
        _events = events ?? PiStdioProtocol.events;

  /// Subscribes to the event channel, then starts Pi.
  ///
  /// Throws [PiBridgeUnavailable] when this build has no native side, when the
  /// start call is refused, or when it never answers. A start that is accepted
  /// but fails a moment later arrives as `error` + `exit` events instead —
  /// except when the child dies before this call returns: then the exit is
  /// turned into the same [PiBridgeUnavailable], because nobody is attached yet
  /// to hear the event.
  static Future<NativePiStdioHost> open({
    MethodChannel? methods,
    EventChannel? events,
    Duration startTimeout = const Duration(seconds: 25),
    PiStartCancellation? cancellation,
  }) async {
    final NativePiStdioHost host = NativePiStdioHost._(methods: methods, events: events);
    // Registered before anything native happens: 「取消」 must end the child even
    // while the `start` call itself is still in flight, and it must not wait for
    // the start to come back to do it.
    cancellation?.onCancel(() => unawaited(host._abandon(PiStage.cancelled)));
    host._setStage(PiStage.subscribe);
    host._listen();
    if (cancellation?.cancelled ?? false) {
      await host._abandon(PiStage.cancelled);
      throw PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled);
    }
    Object? started;
    host._setStage(PiStage.start);
    try {
      started = await host._methods.invokeMethod<Object?>(PiStdioProtocol.callStart).timeout(startTimeout);
    } on MissingPluginException catch (error) {
      await host._abandon(PiStage.failedNoBridge);
      throw PiBridgeUnavailable(
        '这个安装包没有 Pi 桥接',
        detail: error.message ?? 'MissingPluginException',
        stage: PiStage.failedNoBridge,
      );
    } on PlatformException catch (error) {
      // A refused start can still have left a child behind (`already_running`
      // is exactly that case), so the abandon path stops it, bounded.
      if (cancellation?.cancelled ?? false) {
        await host._abandon(PiStage.cancelled);
        throw PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled);
      }
      await host._abandon(PiStage.failedRefused);
      throw PiBridgeUnavailable(
        '本机拒绝启动 Pi',
        detail: error.message == null || error.message!.isEmpty ? error.code : '${error.code} · ${error.message}',
        stage: PiStage.failedRefused,
      );
    } on TimeoutException {
      // The native side may still finish starting after we gave up: never
      // leave that child running behind a "timed out" card.
      if (cancellation?.cancelled ?? false) {
        await host._abandon(PiStage.cancelled);
        throw PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled);
      }
      await host._abandon(PiStage.failedStartTimeout);
      throw PiBridgeUnavailable(
        '启动 Pi 超时',
        detail: '${startTimeout.inSeconds}s 内没有回应',
        stage: PiStage.failedStartTimeout,
      );
    }
    if (cancellation?.cancelled ?? false) {
      // The child may have come up while the person was cancelling: the abandon
      // path already ran (or runs now) and ends it.
      await host._abandon(PiStage.cancelled);
      throw PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled);
    }
    host._applyStatus(PiStdioStatus.fromMap(started));
    final PiProcessExit? died = host._exited ? host._lastExit : null;
    if (host._exited) {
      await host._abandon(PiStage.failedEarlyExit);
      throw PiBridgeUnavailable(
        'Pi 启动后立刻退出',
        detail: died?.toString() ?? 'exit before the handshake finished',
        stage: PiStage.failedEarlyExit,
      );
    }
    host._setStage(PiStage.started);
    return host;
  }

  /// `status` without starting anything: what the switch can show before the
  /// user commits to Pi 模式.
  static Future<PiStdioStatus> status({
    MethodChannel? methods,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final MethodChannel channel = methods ?? PiStdioProtocol.methods;
    try {
      final Object? value = await channel.invokeMethod<Object?>(PiStdioProtocol.callStatus).timeout(timeout);
      return PiStdioStatus.fromMap(value);
    } on MissingPluginException {
      return const PiStdioStatus(state: PiStdioProtocol.stateStopped);
    } on PlatformException {
      return const PiStdioStatus(state: PiStdioProtocol.stateStopped);
    } on TimeoutException {
      return const PiStdioStatus(state: PiStdioProtocol.stateStopped);
    }
  }

  final MethodChannel _methods;
  final EventChannel _events;

  /// Ceilings for the two cleanup calls. Long enough for the native stop to
  /// escalate (stdin EOF, SIGQUIT, SIGKILL — about 5 s worst case) and short
  /// enough that a stuck native side cannot pin the UI in "connecting".
  static const Duration stopTimeout = Duration(seconds: 8);
  static const Duration cancelTimeout = Duration(seconds: 2);

  final StreamController<String> _stdout = StreamController<String>();
  final StreamController<String> _stderr = StreamController<String>();
  final StreamController<PiProcessExit> _exits = StreamController<PiProcessExit>.broadcast();
  final StreamController<PiBridgeFault> _faults = StreamController<PiBridgeFault>.broadcast();

  StreamSubscription<dynamic>? _eventsSub;

  /// Bounded local notes (no stderr text, no app diagnostics): what the
  /// 「详情」 sheet shows when a run misbehaves.
  final List<String> _notes = <String>[];

  bool _closed = false;
  bool _exited = false;
  bool _degraded = false;
  String _stage = PiStage.idle;
  String _state = PiStdioProtocol.stateStarting;
  String? _executable;
  String? _session;
  int _pid = 0;
  int _stderrLines = 0;
  PiBridgeFault? _fault;
  PiProcessExit? _lastExit;

  @override
  Stream<String> get stdout => _stdout.stream;

  /// v2 carries no stderr text. The stream stays for [PiStdioHost]; it only
  /// ever receives bridge-side notes.
  @override
  Stream<String> get stderr => _stderr.stream;

  @override
  bool get isOpen => !_closed && !_exited;

  @override
  String get description => 'Pi（${_executable ?? 'pi'}'
      '${_pid == 0 ? '' : ' · pid $_pid'}）';

  /// How the process ended; one event per start, then never again.
  Stream<PiProcessExit> get exits => _exits.stream;

  /// Fatal bridge errors. Always followed by an `exit` with `killedBy=overflow`.
  Stream<PiBridgeFault> get faults => _faults.stream;

  bool get degraded => _degraded;
  PiBridgeFault? get fault => _fault;

  /// The start/stop step this host is in ([PiStage]). Set from the code path
  /// that actually ran, never guessed, and never carrying process output.
  String get stage => _stage;

  /// How the process ended, once it has.
  PiProcessExit? get lastExit => _lastExit;

  List<String> get notes => List<String>.unmodifiable(_notes);
  PiStdioStatus get statusNow =>
      PiStdioStatus(state: _state, executable: _executable, pid: _pid, session: _session, stderrLines: _stderrLines);

  void _setStage(String stage) {
    if (_stage == stage) return;
    _stage = stage;
    _note('阶段：$stage');
  }

  void _applyStatus(PiStdioStatus status) {
    _state = status.state;
    _executable = status.executable ?? _executable;
    _session = status.session ?? _session;
    _pid = status.pid ?? _pid;
    _stderrLines = status.stderrLines;
  }

  void _listen() {
    _eventsSub = _events.receiveBroadcastStream().listen(
          _onEvent,
          onError: _onEventError,
          cancelOnError: false,
        );
  }

  void _onEventError(Object error) {
    final String message = error is PlatformException
        ? '事件通道错误：${error.code}${error.message == null ? '' : ' · ${error.message}'}'
        : '事件通道错误：$error';
    _note(message);
    _stderr.add('[bridge] $message');
  }

  void _onEvent(Object? raw) {
    if (raw is! Map) {
      _note('无法识别的桥接事件：$raw');
      return;
    }
    final Object? type = raw[PiStdioProtocol.keyType];
    if (type is! String) {
      _note('桥接事件缺少 type：$raw');
      return;
    }
    switch (type) {
      case PiStdioProtocol.eventStarted:
        final Object? executable = raw[PiStdioProtocol.keyExecutable];
        final Object? pid = raw[PiStdioProtocol.keyPid];
        if (executable is String && executable.isNotEmpty) _executable = executable;
        if (pid is int) _pid = pid;
        _state = PiStdioProtocol.stateRunning;
      case PiStdioProtocol.eventMessage:
        _onMessage(raw);
      case PiStdioProtocol.eventError:
        _onFault(raw);
      case PiStdioProtocol.eventExit:
        _onExit(raw);
      default:
        _note('未知的桥接事件类型：$type');
    }
  }

  void _onMessage(Map<dynamic, dynamic> raw) {
    final Object? line = raw[PiStdioProtocol.keyLine];
    if (line is! String) {
      _note('message 事件没有 line');
      return;
    }
    if (raw[PiStdioProtocol.keyTruncated] == true) {
      // A half record cannot be parsed; v2 also sends `error` for this case,
      // so only note it here and let the fatal path do the work.
      _degraded = true;
      _note('一条记录过长被截断，已丢弃');
      return;
    }
    if (_stdout.isClosed) return;
    // The native side sends one unframed record per event. The bridge transport
    // re-splits on LF, so give it the terminator it expects.
    _stdout.add(line.endsWith('\n') ? line : '$line\n');
  }

  void _onFault(Map<dynamic, dynamic> raw) {
    final Object? code = raw[PiStdioProtocol.keyCode];
    final Object? detail = raw[PiStdioProtocol.keyMessage];
    int? asInt(Object? value) => value is int ? value : (value is num ? value.toInt() : null);
    final Object? hadSink = raw[PiStdioProtocol.keyHadSink];
    final PiBridgeFault fault = PiBridgeFault(
      code: code is String && code.isNotEmpty ? code : 'unknown',
      restartable: raw[PiStdioProtocol.keyRestartable] != false,
      detail: detail is String && detail.isNotEmpty ? detail : null,
      depth: asInt(raw[PiStdioProtocol.keyDepth]),
      limit: asInt(raw[PiStdioProtocol.keyLimit]),
      waitedMs: asInt(raw[PiStdioProtocol.keyWaitedMs]),
      hadSink: hadSink is bool ? hadSink : null,
    );
    _fault = fault;
    _degraded = true;
    _note('桥接致命错误：${fault.code}');
    if (!_faults.isClosed) _faults.add(fault);
  }

  void _onExit(Map<dynamic, dynamic> raw) {
    if (_exited) return;
    final PiProcessExit exit = PiProcessExit.fromMap(raw);
    _exited = true;
    _lastExit = exit;
    _state = PiStdioProtocol.stateStopped;
    if (exit.overflowed) _degraded = true;
    _finish();
    if (!_exits.isClosed) _exits.add(exit);
  }

  void _note(String message) {
    if (_notes.length >= 40) _notes.removeAt(0);
    _notes.add(message);
  }

  @override
  Future<void> write(String line) async {
    if (!isOpen) throw PiRpcException('Pi 桥接已关闭：$description');
    Object? result;
    try {
      result = await _methods.invokeMethod<Object?>(
        PiStdioProtocol.callSend,
        <String, Object?>{PiStdioProtocol.keyLine: line},
      );
    } on MissingPluginException {
      throw PiRpcException('Pi 桥接不在（MissingPluginException）');
    } on PlatformException catch (error) {
      throw PiRpcException('写入 Pi 失败：${error.code}${error.message == null ? '' : ' · ${error.message}'}');
    }
    if (result is Map && result[PiStdioProtocol.keyAccepted] == false) {
      throw PiRpcException('Pi 桥接拒收这条命令（队列已满）');
    }
  }

  // ── attachments (contract v4) ───────────────────────────────────────────────

  /// The bridge's own numbers. Throws when this build has no `caps` method, so
  /// a caller can tell "no attachment seam" from "text only".
  Future<PiAttachmentLimits> caps() async {
    final Object? value = await _methods.invokeMethod<Object?>(PiStdioProtocol.callCaps);
    final PiAttachmentLimits? limits = PiAttachmentLimits.tryFromCaps(value);
    if (limits == null) throw PiRpcException('Pi 桥接没有给出附件上限');
    return limits;
  }

  /// Writes one picked file into the guest's inbox; the native side answers
  /// where it landed. Only these bytes are sent: no path is passed in, so the
  /// native side cannot be asked to read something the person did not pick.
  Future<PiAttachmentStage> stageAttachment(
    String name,
    Uint8List bytes, {
    required String scope,
    required String request,
    List<String> activeRequests = const <String>[],
  }) async {
    final Object? value = await _methods.invokeMethod<Object?>(
      PiStdioProtocol.callStageAttachment,
      <String, dynamic>{
        PiStdioProtocol.keyName: name,
        PiStdioProtocol.keyBytes: bytes,
        PiStdioProtocol.keyScope: scope,
        PiStdioProtocol.keyRequest: request,
        if (activeRequests.isNotEmpty) PiStdioProtocol.keyActiveRequests: activeRequests,
      },
    );
    if (value is! Map) throw PiRpcException('Pi 桥接没有回答附件路径');
    final Object? guestPath = value[PiStdioProtocol.keyGuestPath];
    if (guestPath is! String || guestPath.isEmpty) throw PiRpcException('Pi 桥接没有回答附件路径');
    final Object? stagedName = value[PiStdioProtocol.keyName];
    final Object? size = value[PiStdioProtocol.keyBytes];
    final Object? stagedScope = value[PiStdioProtocol.keyScope];
    final Object? stagedRequest = value[PiStdioProtocol.keyRequest];
    return PiAttachmentStage(
      name: stagedName is String && stagedName.isNotEmpty ? stagedName : name,
      guestPath: guestPath,
      bytes: size is int ? size : bytes.length,
      scope: stagedScope is String ? stagedScope : scope,
      request: stagedRequest is String ? stagedRequest : request,
    );
  }

  /// Empties one conversation's staging directory. Best effort, and scoped: a
  /// different conversation's run may still be reading its own files.
  Future<int> clearAttachments(String scope) async {
    final Object? value = await _methods.invokeMethod<Object?>(
      PiStdioProtocol.callClearAttachments,
      <String, dynamic>{PiStdioProtocol.keyScope: scope},
    );
    if (value is! Map) return 0;
    final Object? removed = value[PiStdioProtocol.keyRemoved];
    return removed is int ? removed : 0;
  }

  /// Leaving Pi 模式: stop the Pi process. The DSH engine is untouched.
  ///
  /// Bounded on purpose: a native side that never answers `stop` (a worker
  /// still inside a spawn, a platform channel that lost its handler) must not
  /// keep the caller — and with it the "connecting" phase — waiting forever.
  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    if (!_exited) await _stopBounded();
    await _cancelEvents();
    _exited = true;
    _setStage(PiStage.closed);
    _finish();
  }

  /// Open failed: stop whatever the native side may have produced, drop the
  /// subscription, and record the stage the failure happened in.
  ///
  /// A failed or timed-out `start` may still have produced a child (the native
  /// answer only says "not yet", and `already_running` means one is alive), so
  /// this stops too — bounded, and never throwing: the original failure is what
  /// the caller must see.
  Future<void> _abandon(String stage) async {
    _closed = true;
    await _stopBounded();
    await _cancelEvents();
    _finish();
    _setStage(stage);
  }

  /// `stop` with a ceiling. The native call is idempotent and answers
  /// `stopped` when nothing runs, so calling it defensively is safe.
  Future<void> _stopBounded() async {
    _setStage(PiStage.stopping);
    try {
      await _methods.invokeMethod<void>(PiStdioProtocol.callStop).timeout(stopTimeout);
    } on MissingPluginException {
      // Native side already gone; the process went with it.
      _note('stop：没有原生侧');
    } on TimeoutException {
      _note('stop 在 ${stopTimeout.inSeconds}s 内没有回应（原生侧可能仍在收尾）');
    } on PlatformException catch (error) {
      _note('stop 失败：${error.code}${error.message == null ? '' : ' · ${error.message}'}');
    } catch (error) {
      _note('stop 异常：$error');
    }
  }

  /// Cancels the event subscription with a ceiling: `EventChannel.cancel` is a
  /// platform round-trip too, and cleanup must not depend on it answering.
  Future<void> _cancelEvents() async {
    final StreamSubscription<dynamic>? subscription = _eventsSub;
    _eventsSub = null;
    if (subscription == null) return;
    try {
      await subscription.cancel().timeout(cancelTimeout);
    } on TimeoutException {
      _note('事件订阅取消超时（已放弃等待）');
    } catch (error) {
      _note('事件订阅取消失败：$error');
    }
  }

  void _finish() {
    if (!_stdout.isClosed) _stdout.close();
    if (!_stderr.isClosed) _stderr.close();
  }
}

/// [PiAttachmentHost] over the native channels, with the caps cached once.
///
/// The cache matters: `caps` is a platform round-trip and the composer asks on
/// every rebuild. A failed first read is not cached, so a bridge that was not
/// ready yet can still answer later.
class NativePiAttachments implements PiAttachmentHost {
  NativePiAttachments(this._host);

  final NativePiStdioHost _host;
  PiAttachmentLimits? _limits;

  @override
  Future<PiAttachmentLimits> limits() async => _limits ??= await _host.caps();

  @override
  Future<PiAttachmentStage> stage(
    PiAttachment attachment, {
    required String scope,
    required String request,
    List<String> activeRequests = const <String>[],
  }) =>
      _host.stageAttachment(
        attachment.name,
        attachment.bytes,
        scope: scope,
        request: request,
        activeRequests: activeRequests,
      );

  @override
  Future<void> clear(String scope) async {
    try {
      await _host.clearAttachments(scope);
    } catch (_) {
      // Leaving files behind is harmless: the inbox is pruned by count on the
      // native side, and a stale name is never referenced by a later prompt.
    }
  }
}

/// Clears one conversation's staged files when no session exists to ask.
///
/// `clearAttachments` is a plain method-channel call on the plugin: it reads the
/// rootfs and deletes `<inbox>/<scope>/`, so it answers with no Pi process at
/// all — which is exactly the crashed / closed case a forgotten conversation
/// still leaves files in. Scoped and validated on both sides: an empty or
/// malformed token is refused here and again natively (`bad_scope`), and the
/// channel has no whole-inbox call to reach for.
Future<void> clearStagedScope(String scope, {MethodChannel? methods}) async {
  final String? token = piStrictToken(scope);
  if (token == null) return;
  try {
    await (methods ?? PiStdioProtocol.methods).invokeMethod<Object?>(
      PiStdioProtocol.callClearAttachments,
      <String, dynamic>{PiStdioProtocol.keyScope: token},
    );
  } catch (_) {
    // Same rule as [NativePiAttachments.clear]: a scope that could not be
    // emptied is not a reason to fail the forget, and no other scope is touched.
  }
}

/// Default runtime for Pi 模式: native stdio bridge -> [BridgePiTransport] ->
/// [PiSession].
///
/// Deliberately the only place that knows how Pi is reached. Replacing it (a
/// desktop build spawning `pi --mode rpc` itself, or a test double) does not
/// touch the controller, the page or the chat stack.
class NativePiRuntime implements PiRuntimeHandle {
  NativePiRuntime._(this.host, this.transport, this.session, this.attachments);

  static Future<NativePiRuntime> connect({
    MethodChannel? methods,
    EventChannel? events,
    Duration connectTimeout = const Duration(seconds: 25),
    PiStartCancellation? cancellation,
    String attachmentScope = '',
  }) async {
    final NativePiStdioHost host = await NativePiStdioHost.open(
      methods: methods,
      events: events,
      startTimeout: connectTimeout,
      cancellation: cancellation,
    );
    final BridgePiTransport transport = BridgePiTransport(host);
    // v3: attachments are staged through the same native side. A build without
    // `caps` answers with a MissingPluginException and the session stays
    // text-only — it never guesses a budget and never drops a file silently.
    final NativePiAttachments attachments = NativePiAttachments(host);
    host._setStage(PiStage.handshake);
    final PiSession session;
    try {
      session = await PiSession.connect(
        transport,
        timeout: connectTimeout,
        attachmentHost: attachments,
        attachmentScope: attachmentScope,
      );
    } catch (error) {
      // Cleanup is bounded: a handshake that timed out must still end, and the
      // reason the caller sees must name the step it stopped in.
      final String? ended = piExitSummary(exit: host.lastExit, fault: host.fault);
      if (ended != null) host._note('握手失败时进程已结束：$ended');
      await transport.close().timeout(
            NativePiStdioHost.stopTimeout,
            onTimeout: () {},
          );
      host._setStage(PiStage.failedHandshake);
      if (cancellation?.cancelled ?? false) {
        // Closing the transport is what makes a pending `get_state` fail at
        // once (the RPC client errors every pending request on transport done),
        // so a cancel never waits out the handshake timeout.
        throw PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled);
      }
      throw PiBridgeUnavailable(
        'Pi 已启动，但读不到会话状态',
        detail: ended == null ? '$error' : '$error · $ended',
        stage: PiStage.failedHandshake,
      );
    }
    if (cancellation?.cancelled ?? false) {
      // The handshake answered while the person was already cancelling: dispose
      // the whole session, not only the transport, so nothing is left holding
      // the event subscription or a pending request.
      await session.dispose().timeout(
            NativePiStdioHost.stopTimeout,
            onTimeout: () {},
          );
      host._setStage(PiStage.cancelled);
      throw PiBridgeUnavailable('已取消启动 Pi', stage: PiStage.cancelled);
    }
    // The handshake is `get_state`, and only an answer makes this session usable.
    // `PiSession.connect` deliberately keeps a session whose state read failed
    // (Pi answers other commands too), so a null error — not the mere absence of
    // an exception — is what "ready" may claim.
    final String? stateError = session.lastStateError;
    if (stateError != null) {
      // Read *why* the child ended before the teardown: `close()` marks the host
      // exited, so an `exit` landing after it is dropped by design. Without this
      // a child that died mid-handshake — 127, the guest could not exec the
      // command — is reported as a bare "no answer".
      final String? ended = piExitSummary(exit: host.lastExit, fault: host.fault);
      if (ended != null) host._note('握手失败时进程已结束：$ended');
      // Dispose the half-built session instead of only closing the transport:
      // the controller never sees this session, so anything it still holds (its
      // RPC subscriptions, its pending `get_state`) would outlive the failure.
      // `dispose()` closes the client, which closes this transport, so the host
      // is stopped exactly once — the metadata above is read before that.
      await session.dispose().timeout(
            NativePiStdioHost.stopTimeout,
            onTimeout: () {},
          );
      host._setStage(PiStage.failedHandshake);
      throw PiBridgeUnavailable(
        'Pi 已启动，但握手没有回应',
        detail: ended == null ? stateError : '$stateError · $ended',
        stage: PiStage.failedHandshake,
      );
    }
    host._setStage(PiStage.ready);
    // A new Pi session cannot refer to files staged for the previous one *in
    // this conversation*: clearing that scope keeps it bounded and makes a stale
    // path unreachable. Other conversations are untouched on purpose — a run
    // there may still be reading its files. Best effort.
    if (attachmentScope.isNotEmpty) unawaited(attachments.clear(attachmentScope));
    return NativePiRuntime._(host, transport, session, attachments);
  }

  final NativePiStdioHost host;
  final BridgePiTransport transport;
  final PiSession session;

  /// Staging for prompt attachments (contract v4). The session already holds
  /// it; this getter is how the controller reports what Pi accepts.
  final PiAttachmentHost attachments;

  Stream<PiProcessExit> get exits => host.exits;
  Stream<PiBridgeFault> get faults => host.faults;
  bool get degraded => host.degraded;
  PiBridgeFault? get fault => host.fault;
  PiStdioStatus get status => host.statusNow;
  String get stage => host.stage;
  List<String> get notes => host.notes;

  Future<void> shutdown() async {
    await session.dispose();
    await host.close();
  }
}
