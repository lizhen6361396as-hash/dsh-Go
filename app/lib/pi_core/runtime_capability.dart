/// Where the Pi process can come from, and what this host can actually do.
library;

import 'dart:io';

import 'pi_rpc/transport.dart';

enum PiTransportKind {
  /// `Process.start('pi', ['--mode','rpc'])` on this host. Works on desktop,
  /// CI, and inside DSH Go's Ubuntu proot — not in a standalone Android APK.
  process,

  /// The host owns the Pi process and pipes JSONL to Dart (DSH Go runtime).
  bridge,

  /// In-process fake server; always available, no model needed.
  fake,
}

class PiRuntimeCapability {
  const PiRuntimeCapability({
    required this.kind,
    required this.available,
    required this.reason,
    this.executable,
    this.version,
  });

  final PiTransportKind kind;
  final bool available;
  final String reason;
  final String? executable;
  final String? version;

  static const String executableEnvVar = 'PI_SWITCH_PI';

  /// Resolution order: `PI_SWITCH_PI`, then `pi` on PATH.
  static String get resolveExecutable {
    final String? override = Platform.environment[executableEnvVar];
    if (override != null && override.trim().isNotEmpty) return override.trim();
    return 'pi';
  }

  /// Probes this host once. Never throws: an unavailable host is a normal,
  /// reportable result, and the UI then offers the fake stream.
  static Future<PiRuntimeCapability> detect({
    Duration timeout = const Duration(seconds: 15),
  }) async {
    if (Platform.isAndroid) {
      return const PiRuntimeCapability(
        kind: PiTransportKind.process,
        available: false,
        reason:
            '独立 Android APK 无法 spawn DSH Go 私有 proot 里的 pi；'
            '需要 DSH Go 运行时通过 bridge 转发（见 docs/android_bridge.md）。',
      );
    }
    final String exe = resolveExecutable;
    try {
      final ProcessResult result = await Process.run(exe, <String>[
        '--version',
      ], runInShell: false).timeout(timeout);
      if (result.exitCode != 0) {
        return PiRuntimeCapability(
          kind: PiTransportKind.process,
          available: false,
          reason: '$exe --version 退出码 ${result.exitCode}',
          executable: exe,
        );
      }
      final String version = '${result.stdout}'.trim().split('\n').first;
      return PiRuntimeCapability(
        kind: PiTransportKind.process,
        available: true,
        reason: '本机可 spawn $exe',
        executable: exe,
        version: version,
      );
    } on ProcessException catch (error) {
      return PiRuntimeCapability(
        kind: PiTransportKind.process,
        available: false,
        reason: '找不到可执行文件 $exe（${error.message}）',
        executable: exe,
      );
    } catch (error) {
      return PiRuntimeCapability(
        kind: PiTransportKind.process,
        available: false,
        reason: '探测 $exe 失败：$error',
        executable: exe,
      );
    }
  }
}

/// Convenience: build the real transport for this host, or null when the host
/// cannot spawn Pi (the caller then shows the fake stream and the reason).
Future<ProcessPiTransport?> startLocalPiTransport({
  String? workingDirectory,
  Map<String, String>? environment,
}) async {
  final PiRuntimeCapability capability = await PiRuntimeCapability.detect();
  if (!capability.available || capability.executable == null) return null;
  return ProcessPiTransport.start(
    executable: capability.executable!,
    workingDirectory: workingDirectory,
    environment: environment,
  );
}
