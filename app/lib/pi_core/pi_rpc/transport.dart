/// Transports that carry Pi RPC records.
///
/// The client is deliberately transport-agnostic: the same [PiRpcClient] drives
/// a real `pi --mode rpc` subprocess, a scripted replay, or the in-process fake
/// server used for the deterministic demo stream.
///
/// Scope note (see `docs/boundary.md`): `ProcessPiTransport` works where the
/// host may spawn the `pi` executable — a desktop/CI/Linux host, or DSH Go's
/// own Ubuntu proot. A standalone Flutter Android APK cannot reach DSH Go's
/// private proot, so on Android this transport reports itself unavailable and
/// the UI falls back to the fake stream with an explicit banner.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'lf_splitter.dart';
import 'records.dart';

abstract class PiTransport {
  /// Raw stdout records, already split on LF and stripped of CR.
  Stream<String> get lines;

  /// stderr diagnostics. Never parsed as protocol data.
  Stream<String> get stderrLines;

  /// Completes when the transport can no longer produce records.
  Future<void> get done;

  /// One complete command, written as a single LF-terminated JSON record.
  ///
  /// A returned future carries the write itself: a bridge that answers
  /// asynchronously (the Android host does) fails here, and the client must be
  /// able to fail the *matching* pending request at once instead of waiting for
  /// its timeout.
  Future<void> writeLine(String line);

  Future<void> close();

  bool get isRunning;

  /// Human-readable origin, shown in the status bar.
  String get description;
}

/// Spawns `pi --mode rpc` and speaks JSONL over its stdio.
class ProcessPiTransport implements PiTransport {
  ProcessPiTransport._(this._process, this.executable, this.arguments) {
    _stdoutSub = _process.stdout
        .transform(utf8.decoder)
        .listen(_onStdout, onError: _onStreamError, cancelOnError: false);
    _stderrSub = _process.stderr
        .transform(utf8.decoder)
        .listen(_onStderr, onError: _onStreamError, cancelOnError: false);
    _doneCompleter = Completer<void>();
    _process.exitCode.then((int code) {
      _exitCode = code;
      _flushPending();
      _closeLines();
      if (!_doneCompleter.isCompleted) _doneCompleter.complete();
    });
  }

  static Future<ProcessPiTransport> start({
    String executable = 'pi',
    List<String> arguments = const <String>['--mode', 'rpc', '--no-session'],
    String? workingDirectory,
    Map<String, String>? environment,
  }) async {
    final Process process = await Process.start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      environment: environment,
    );
    return ProcessPiTransport._(process, executable, arguments);
  }

  final Process _process;
  final String executable;
  final List<String> arguments;

  final LfLineSplitter _stdoutSplitter = LfLineSplitter();
  final LfLineSplitter _stderrSplitter = LfLineSplitter();
  final StreamController<String> _lines = StreamController<String>.broadcast(
    sync: true,
  );
  final StreamController<String> _stderr = StreamController<String>.broadcast(
    sync: true,
  );

  late final StreamSubscription<String> _stdoutSub;
  late final StreamSubscription<String> _stderrSub;
  late final Completer<void> _doneCompleter;
  int? _exitCode;
  bool _closed = false;

  int? get exitCode => _exitCode;
  bool get isRunning => !_closed && _exitCode == null;

  @override
  String get description => '$executable ${arguments.join(' ')}';

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Stream<String> get stderrLines => _stderr.stream;

  @override
  Future<void> get done => _doneCompleter.future;

  void _onStdout(String chunk) {
    for (final String record in _stdoutSplitter.add(chunk)) {
      if (!_lines.isClosed) _lines.add(record);
    }
  }

  void _onStderr(String chunk) {
    for (final String record in _stderrSplitter.add(chunk)) {
      if (!_stderr.isClosed) _stderr.add(record);
    }
  }

  void _onStreamError(Object error) {
    if (!_stderr.isClosed) _stderr.add('[transport] $error');
  }

  void _flushPending() {
    for (final String record in _stdoutSplitter.flush()) {
      if (!_lines.isClosed) _lines.add(record);
    }
  }

  void _closeLines() {
    _closed = true;
    if (!_lines.isClosed) _lines.close();
    if (!_stderr.isClosed) _stderr.close();
  }

  @override
  Future<void> writeLine(String line) async {
    if (!isRunning) {
      throw PiRpcException('transport is not running: $description');
    }
    try {
      _process.stdin.writeln(line);
    } catch (error) {
      throw PiRpcException('write failed: $error');
    }
  }

  @override
  Future<void> close() async {
    // Close stdin for an orderly shutdown, then give Pi a moment before SIGTERM.
    try {
      await _process.stdin.flush();
      await _process.stdin.close();
    } catch (_) {
      // Already gone.
    }
    try {
      await done.timeout(const Duration(seconds: 3));
    } on TimeoutException {
      _process.kill(ProcessSignal.sigterm);
      try {
        await done.timeout(const Duration(seconds: 2));
      } on TimeoutException {
        _process.kill(ProcessSignal.sigkill);
      }
    }
    await _stdoutSub.cancel();
    await _stderrSub.cancel();
    _closeLines();
  }
}

/// Replays a fixed list of records. Used by tests and by the offline demo when
/// no live transport is allowed.
class ScriptedPiTransport implements PiTransport {
  ScriptedPiTransport(
    this._records, {
    this.recordDelay = Duration.zero,
    this.autoPlay = true,
  }) {
    if (autoPlay) unawaited(play());
  }

  final List<String> _records;
  final Duration recordDelay;
  final bool autoPlay;

  final StreamController<String> _lines = StreamController<String>.broadcast(
    sync: true,
  );
  final StreamController<String> _stderr = StreamController<String>.broadcast(
    sync: true,
  );
  final Completer<void> _done = Completer<void>();

  /// Every command line this transport received, in order.
  final List<String> written = <String>[];

  bool _running = true;

  Future<void> play() async {
    for (final String record in _records) {
      if (!_running) break;
      if (recordDelay > Duration.zero) await Future<void>.delayed(recordDelay);
      if (_lines.isClosed) break;
      _lines.add(record);
    }
    _finish();
  }

  void _finish() {
    _running = false;
    if (!_lines.isClosed) _lines.close();
    if (!_stderr.isClosed) _stderr.close();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Stream<String> get stderrLines => _stderr.stream;

  @override
  Future<void> get done => _done.future;

  @override
  bool get isRunning => _running;

  @override
  String get description => 'scripted (${_records.length} records)';

  @override
  Future<void> writeLine(String line) async => written.add(line);

  @override
  Future<void> close() async {
    _finish();
  }
}
