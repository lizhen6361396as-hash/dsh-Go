// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): staging a kept conversation as a Pi session file, safely.
//
// Why this is its own file
// -----------------------
// The file has to be written inside Pi's own environment, and this build has no
// typed native channel for that (`PiPlugin` exposes start/send/stop/reap only).
// Until one exists, the write goes through Pi's own `bash` command — which means
// every byte of a shell command is a place to get wrong. The rules here are
// therefore deliberately narrow:
//
//   * **No untrusted text ever reaches the command.** Conversation text is
//     base64-encoded first (alphabet `A-Za-z0-9+/=` only); the path is built from
//     Pi's own `$HOME` and a *validated* conversation id.
//   * **The path is app-owned and fixed**: `<home>/.pi/agent/dsh-go-history/
//     <id>.jsonl`. No caller-supplied path exists in this API.
//   * **The id is confined**: `^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$`, no `..`.
//     Anything else is refused, so `../../` cannot be spelled.
//   * **The write is atomic and verified**: chunks append to `<path>.part`, then
//     one command compares the byte count and only then renames it into place.
//     A partial or failed write never becomes the file Pi is switched to.
//   * **The write is bounded by the tighter of two limits.** Pi's own wire check
//     refuses a command over 256 KiB (`PiWire.MAX_COMMAND_BYTES`, reason
//     `too_long`), but the real ceiling is the kernel: a single argv string is
//     capped at `MAX_ARG_STRLEN` = 128 KiB, and the child spawn fails with
//     `E2BIG`. Measured on this device against Pi 1.7.0: a 130,105-byte command
//     runs, a 131,129-byte one fails with `spawn E2BIG`. So the base64 payload is
//     chunked to keep each command near 98 KB — under both limits — and the whole
//     staged file has a byte ceiling, so the oldest messages are dropped (and
//     reported as truncated) rather than failing the install.
//
// Pure Dart: the whole plan (chunking, bounds, quoting) is unit-testable, and the
// commands it produces were run against the installed Pi 1.7.0.
library;

import 'dart:convert';

import 'chat_models.dart';
import 'pi_history_file.dart';

/// A finished staging plan: the file's bytes, and the exact commands that write
/// it. Nothing here is executed; [PiModeController] runs it.
class PiHistoryPlan {
  const PiHistoryPlan({
    required this.path,
    required this.jsonl,
    required this.commands,
    required this.messages,
    required this.droppedMessages,
    required this.bytes,
  });

  /// Absolute path inside Pi's environment: `<home>/.pi/agent/dsh-go-history/<id>.jsonl`.
  final String path;

  /// The session file's content (JSONL, version 3).
  final String jsonl;

  /// The commands to run, in order. The last one verifies the byte count and
  /// renames the staged file into place; it fails (exit 1) on a short write.
  final List<String> commands;

  /// Messages Pi will load from it.
  final int messages;

  /// Older messages left out to stay inside [PiHistoryStage.maxStagedBytes].
  final int droppedMessages;

  final int bytes;

  bool get truncated => droppedMessages > 0;
}

abstract final class PiHistoryStage {
  /// `PiWire.MAX_COMMAND_BYTES` in the native plugin: a longer command is
  /// refused before it reaches Pi (reason `too_long`).
  static const int maxCommandBytes = 256 * 1024;

  /// Bytes a single argv string may carry on Linux (`MAX_ARG_STRLEN`).
  ///
  /// Measured on this device: a 131,129-byte `bash` command fails with
  /// `spawn E2BIG`; 130,105 bytes runs. Pi's own 256 KiB wire check never fires
  /// before this one, so this is the limit that matters.
  static const int maxArgBytes = 128 * 1024;

  /// Base64 payload per command: 96 KiB of payload makes a ~98 KB command, well
  /// under [maxArgBytes] and under Pi's 256 KiB record limit.
  static const int commandPayloadBytes = 96 * 1024;

  /// Ceiling for the staged session file itself. A conversation longer than
  /// this is staged from its newest messages, and reported as truncated.
  static const int maxStagedBytes = 512 * 1024;

  /// Directory, relative to Pi's home. Fixed: no caller can name another one.
  static const String relativeDir = '.pi/agent/dsh-go-history';

  static final RegExp _id = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');
  static final RegExp _home = RegExp(r'^/[A-Za-z0-9._/-]{0,150}$');

  /// A conversation id this app is willing to spell into a path.
  static bool validId(String id) => _id.hasMatch(id) && !id.contains('..');

  /// Pi's home, accepted only when it is a plain absolute path.
  ///
  /// `null` for anything with quotes, spaces, `..`, or a non-ASCII byte: the
  /// path is then not spelled at all.
  static String? validHome(String home) {
    final String trimmed = home.trim();
    if (trimmed.isEmpty || !_home.hasMatch(trimmed) || trimmed.contains('..')) return null;
    return trimmed.replaceFirst(RegExp(r'/+$'), '');
  }

  /// The fixed directory for [home].
  static String directory(String home) => '${validHome(home)!}/$relativeDir';

  /// The one path this app writes for [id] under [home], or null when either is
  /// not acceptable.
  static String? pathFor(String id, {required String home}) {
    final String? base = validHome(home);
    if (base == null || !validId(id)) return null;
    return '$base/$relativeDir/$id.jsonl';
  }

  /// Builds the plan for [items]: newest messages that fit, chunked writes, one
  /// verifying rename. Null when there is nothing Pi could load, or when the
  /// home/id are not acceptable.
  static PiHistoryPlan? plan({
    required List<ChatItem> items,
    required String home,
    required String id,
    String cwd = '/root',
    DateTime? now,
    int limitBytes = maxStagedBytes,
    int payloadBytes = commandPayloadBytes,
  }) {
    final String? path = pathFor(id, home: home);
    if (path == null) return null;
    final List<PiHistoryMessage> messages = PiSessionFile.messages(items);
    if (messages.isEmpty) return null;

    // Newest first, then back to order: the tail of a conversation is what the
    // next prompt actually needs.
    List<PiHistoryMessage> kept = messages;
    String jsonl = PiSessionFile.encodeMessages(kept, sessionId: id, cwd: cwd, now: now);
    int dropped = 0;
    while (utf8.encode(jsonl).length > limitBytes && kept.length > 1) {
      // Drop the oldest pair at a time, so user/assistant turns stay paired.
      final int cut = kept.length >= 2 ? 2 : 1;
      kept = kept.sublist(cut);
      dropped += cut;
      jsonl = PiSessionFile.encodeMessages(kept, sessionId: id, cwd: cwd, now: now);
    }
    final String staged = '$path.part';
    final List<String> commands = <String>[
      'mkdir -p "${directory(home)}" && rm -f "$staged"',
      ..._chunks(jsonl, staged, payloadBytes),
      // Verify, then rename: a short write never becomes the session file.
      'n=\$(wc -c < "$staged" 2>/dev/null || echo 0); '
          'if [ "\$n" = "${utf8.encode(jsonl).length}" ]; then mv -f "$staged" "$path" && echo "\$n"; '
          'else echo "size:\$n" >&2; false; fi',
    ];
    return PiHistoryPlan(
      path: path,
      jsonl: jsonl,
      commands: commands,
      messages: kept.length,
      droppedMessages: dropped,
      bytes: utf8.encode(jsonl).length,
    );
  }

  /// `printf` of one base64 chunk, appended. Every chunk stays under
  /// [maxCommandBytes] as a whole JSON command.
  static Iterable<String> _chunks(String jsonl, String staged, int payloadBytes) sync* {
    final String encoded = base64Encode(utf8.encode(jsonl));
    // A base64 character is one ASCII byte; leave room for the command itself.
    final int perChunk = payloadBytes - payloadBytes % 4;
    for (int start = 0; start < encoded.length; start += perChunk) {
      final int end = start + perChunk < encoded.length ? start + perChunk : encoded.length;
      final String chunk = encoded.substring(start, end);
      final String command = "printf '%s' '$chunk' | base64 -d >> \"$staged\"";
      // A plan that cannot be spawned is not a plan: this is the measured
      // kernel limit, not a preference.
      assert(utf8.encode(command).length < maxArgBytes);
      yield command;
    }
  }
}
