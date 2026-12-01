// SPDX-License-Identifier: AGPL-3.0
// The overflow failure line: say *why* Pi stopped, and *what to do next*.
//
// What shipped read 「Pi 的输出积压，原生层中止了它（可重启） · killedBy=overflow ·
// exit 0 · event_overflow」 — the mechanism, in the native side's words, with no
// answer to "so what happened to me?". The native side now reports backpressure
// (how deep the queue was, its limit, how long it waited, whether anything was
// reading) and the app says the same thing in the person's terms.
//
// What this pins:
//
//   * the fault carries those numbers, and the `event_overflow` code still maps
//     to "overflow" (the recovery path depends on it);
//   * the line names the cause (nothing was reading the output) and the next step
//     (restart once the chat page is open), in both languages;
//   * the old opaque phrasing is gone.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_overflow_copy_test.dart`
library;

import 'package:dsh_app/l10n/l10n.dart';
import 'package:dsh_app/pi_mode/pi_mode_strings.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => AppLocale.use(AppLocale.zhCN));

  test('an overflow fault carries the backpressure numbers', () {
    const PiBridgeFault fault = PiBridgeFault(
      code: 'event_overflow',
      depth: 256,
      limit: 256,
      waitedMs: 20000,
      hadSink: false,
    );
    expect(fault.depth, 256);
    expect(fault.limit, 256);
    expect(fault.waitedMs, 20000);
    expect(fault.hadSink, isFalse, reason: 'nothing was reading: the chat page was closed');
    // The mapping the recovery path uses is unchanged.
    expect(fault.overflow, isTrue);
    expect(const PiBridgeFault(code: 'stdout_overflow').overflow, isTrue);
    expect(const PiBridgeFault(code: 'transport_closed').overflow, isFalse);
  });

  test('the Chinese line says why and what to do next', () {
    AppLocale.use(AppLocale.zhCN);
    final String line = PiText.overflowTitle;
    expect(line, contains('没有人接收'), reason: 'the cause, in the person\'s terms');
    expect(line, contains('聊天页'), reason: 'and where to look');
    expect(line, contains('重启'), reason: 'the fix stays available');
    // The mechanism-only phrasing is gone.
    expect(line, isNot(contains('原生层')));
  });

  test('the English line says the same thing', () {
    AppLocale.use(AppLocale.en);
    final String line = PiText.overflowTitle;
    expect(line, contains('reading'), reason: 'nothing was reading the output');
    expect(line, contains('chat page'));
    expect(line, contains('restart'), reason: 'the fix stays available');
    expect(line, isNot(contains('native')));
  });
}
