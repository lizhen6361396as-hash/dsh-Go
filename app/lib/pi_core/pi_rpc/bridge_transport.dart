/// Transport seam for hosts that own the Pi process themselves.
///
/// This is the integration point for DSH Go on Android: its runtime already
/// executes commands inside the phone's local Ubuntu proot, where the `pi` CLI
/// lives. DSH Go would expose one JSONL stdio channel (`PiStdioHost`) and the
/// whole Dart stack above it — client, reducer, UI — stays unchanged.
///
/// The seam is intentionally tiny: three streams/voids. A native Android
/// process launcher, a proot exec bridge, a WebSocket in the same app, or a
/// test double all fit it. See `docs/android_bridge.md` for the Kotlin side.
library;

import 'dart:async';

import 'lf_splitter.dart';
import 'transport.dart';

/// A raw JSONL stdio channel to a Pi process owned by the host.
abstract class PiStdioHost {
  /// Raw stdout bytes-as-lines, or already split records. Either is fine: the
  /// bridge re-splits defensively on LF only.
  Stream<String> get stdout;

  Stream<String> get stderr;

  /// One command line, LF terminated by the bridge.
  Future<void> write(String line);

  Future<void> close();

  bool get isOpen;

  String get description;
}

/// [PiTransport] over any [PiStdioHost].
class BridgePiTransport implements PiTransport {
  BridgePiTransport(this.host) {
    _stdoutSub = host.stdout.listen(
      (String chunk) {
        for (final String record in _splitter.add(chunk)) {
          if (!_lines.isClosed) _lines.add(record);
        }
      },
      onError: (Object error) {
        if (!_stderr.isClosed) _stderr.add('[bridge] $error');
      },
      onDone: _finish,
      cancelOnError: false,
    );
    _stderrSub = host.stderr.listen(
      (String line) {
        if (!_stderr.isClosed) _stderr.add(line);
      },
      onError: (Object error) {
        if (!_stderr.isClosed) _stderr.add('[bridge stderr] $error');
      },
      cancelOnError: false,
    );
  }

  final PiStdioHost host;
  final LfLineSplitter _splitter = LfLineSplitter();
  final StreamController<String> _lines = StreamController<String>.broadcast(
    sync: true,
  );
  final StreamController<String> _stderr = StreamController<String>.broadcast(
    sync: true,
  );
  final Completer<void> _done = Completer<void>();

  late final StreamSubscription<String> _stdoutSub;
  late final StreamSubscription<String> _stderrSub;

  @override
  Stream<String> get lines => _lines.stream;

  @override
  Stream<String> get stderrLines => _stderr.stream;

  @override
  Future<void> get done => _done.future;

  @override
  bool get isRunning => host.isOpen;

  @override
  String get description => host.description;

  void _finish() {
    for (final String record in _splitter.flush()) {
      if (!_lines.isClosed) _lines.add(record);
    }
    if (!_lines.isClosed) _lines.close();
    if (!_stderr.isClosed) _stderr.close();
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<void> writeLine(String line) async {
    if (!host.isOpen) {
      throw StateError('bridge host is closed: ${host.description}');
    }
    // Awaited on purpose: the host answers asynchronously, and a rejected write
    // has to reach the pending request that caused it (not a timeout 20 s later).
    await host.write(line);
  }

  @override
  Future<void> close() async {
    await _stdoutSub.cancel();
    await _stderrSub.cancel();
    await host.close();
    _finish();
  }
}

/// Test/desktop stand-in for a host-owned process: you push stdout chunks in,
/// and it records what the client wrote.
class InMemoryStdioHost implements PiStdioHost {
  InMemoryStdioHost({this.description = 'in-memory host'});

  @override
  final String description;

  final StreamController<String> _stdout = StreamController<String>.broadcast();
  final StreamController<String> _stderr = StreamController<String>.broadcast();

  /// Every command line the client wrote.
  final List<String> written = <String>[];

  bool _open = true;

  @override
  Stream<String> get stdout => _stdout.stream;

  @override
  Stream<String> get stderr => _stderr.stream;

  @override
  bool get isOpen => _open;

  void pushStdout(String chunk) {
    if (_open) _stdout.add(chunk);
  }

  void pushStderr(String line) {
    if (_open) _stderr.add(line);
  }

  @override
  Future<void> write(String line) async {
    if (_open) written.add(line);
  }

  @override
  Future<void> close() async {
    if (!_open) return;
    _open = false;
    await _stdout.close();
    await _stderr.close();
  }
}
