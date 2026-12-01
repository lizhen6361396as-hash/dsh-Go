// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): the engine page's failure line.
//
// The engine page shows *why* Pi is not up without turning into a log viewer:
// metadata only (which stage failed, which exception type), never a path, a
// device identity, a socket name or a token. The controller already keeps the
// full text in memory for the 「详情」 sheet; this is the bounded, redacted half
// that the row can print.
//
// Pure Dart on purpose: the rules are pinned by a plain `dart run`, no phone.
library;

/// Turns the controller's failure text into one bounded, metadata-only line.
abstract final class PiFailureText {
  /// How long the engine page's line may get before it is cut.
  static const int defaultMaxLength = 150;

  /// `<failure> · <stage> · <ExceptionType> · <redacted message>`, cut to
  /// [maxLength] on a word boundary.
  ///
  /// Nothing is invented: every part comes from [failure] or [detail]. When
  /// both are empty the result is empty and the row prints nothing.
  static String brief(String? failure, {String? detail, int maxLength = defaultMaxLength}) {
    final List<String> parts = <String>[];

    final String head = _clean(failure ?? '');
    if (head.isNotEmpty) parts.add(head);

    final String? stage = stageOf(detail);
    if (stage != null && !head.contains(stage)) parts.add(stage);

    final String? type = exceptionTypeOf(detail);
    if (type != null) parts.add(type);

    final String message = _clean(messageOf(detail) ?? '');
    if (message.isNotEmpty && !parts.any((String part) => part.contains(message))) {
      parts.add(message);
    }

    final String joined = parts.join(' · ');
    return _cut(joined, maxLength);
  }

  /// `failed:handshake` out of `… · 阶段 failed:handshake`.
  static String? stageOf(String? detail) {
    if (detail == null || detail.isEmpty) return null;
    final RegExpMatch? match = RegExp(r'阶段\s+([a-z]+:[a-z_]+)').firstMatch(detail);
    return match?.group(1);
  }

  /// `PiRpcException` — the type name only, never its arguments.
  static String? exceptionTypeOf(String? detail) {
    if (detail == null || detail.isEmpty) return null;
    final RegExpMatch? match = RegExp(r'\b([A-Z][A-Za-z0-9]*(?:Exception|Error))\b').firstMatch(detail);
    return match?.group(1);
  }

  /// The human half of an exception: `PiRpcException(here) · 阶段 x` → `here`.
  static String? messageOf(String? detail) {
    if (detail == null || detail.isEmpty) return null;
    String text = detail;
    // Drop the stage trailer and anything after it: the stage is printed on its
    // own, and what follows it is usually the same metadata again.
    final int stageAt = text.indexOf('阶段 ');
    if (stageAt > 0) text = text.substring(0, stageAt);
    // `Type(message)` -> `message`; a bare message stays as it is.
    final RegExpMatch? wrapped = RegExp(r'[A-Z][A-Za-z0-9]*(?:Exception|Error)\(([^)]*)\)').firstMatch(text);
    if (wrapped != null) text = wrapped.group(1) ?? '';
    return text.trim().isEmpty ? null : text.trim();
  }

  // ── redaction ───────────────────────────────────────────────────────────
  //
  // Ordered from the most specific (an id, a path) to the most general (a long
  // opaque token). Every rule replaces with a fixed marker, so the result can
  // be printed without leaking what it replaced.

  static final List<(RegExp, String)> _rules = <(RegExp, String)>[
    // `id: get_state-1`, `pid 4242`, `killedBy=overflow` values that look opaque
    (RegExp(r'\bid:\s*[^\s,;)]+'), 'id:<id>'),
    (RegExp(r'\bpid\s+\d+'), 'pid <n>'),
    // Absolute guest/host paths: /data/user/0/…, /opt/dsh-go/…, /root/.dsh/…
    (RegExp(r'(?<![\w.])/(?:[\w.\-]+/)+[\w.\-]*'), '<path>'),
    // Android sockets and package-scoped names.
    (RegExp(r'@dsh-app\.[\w.]+'), '<socket>'),
    // E-mail addresses.
    (RegExp(r'[\w.+\-]+@[\w.\-]+\.\w+'), '<email>'),
    // Anything long and opaque: tokens, keys, base64, hex digests.
    (RegExp(r'[A-Za-z0-9_\-+/=]{24,}'), '<redacted>'),
  ];

  static String _clean(String text) {
    String out = text;
    for (final (RegExp pattern, String replacement) in _rules) {
      out = out.replaceAll(pattern, replacement);
    }
    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _cut(String text, int maxLength) {
    if (text.length <= maxLength) return text;
    final String head = text.substring(0, maxLength - 1);
    final int space = head.lastIndexOf(' ');
    // Cut on a word boundary when there is one near the end, otherwise hard-cut.
    return '${(space > maxLength ~/ 2 ? head.substring(0, space) : head).trimRight()}…';
  }
}
