// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: the header says which kernel is online — and only Pi can make it say
// 「Pi 在线」.
//
// The DSH engine can be starting, connected, or down; none of that may turn
// Pi's line green. These tests pin the rule itself (a truth table over Pi's own
// three flags) and then read the chat page's source, so a later edit that
// reaches for the engine's connection to draw Pi's status fails here instead of
// on a phone.
import 'dart:io';

import 'package:dsh_app/pi_core/chat/pi_models.dart';
import 'package:dsh_app/pi_mode/pi_chat_state.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:flutter_test/flutter_test.dart';

PiChatSnapshot _snapshot({
  required PiModePhase phase,
  bool ready = false,
  bool running = false,
  List<PiModel> models = const <PiModel>[],
  PiModel? current,
  String? error,
  String? modelsError,
  bool modelsLoaded = false,
}) => PiChatSnapshot(
  items: const <Never>[],
  running: running,
  phase: phase,
  ready: ready,
  modelLabel: current?.key,
  notice: null,
  error: error,
  models: models,
  currentModel: current,
  modelsError: modelsError,
  modelsLoaded: modelsLoaded,
);

const PiModel _qwen = PiModel(provider: 'openrouter', id: 'qwen3-coder', name: 'Qwen3 Coder');

void main() {
  group('which kernel is online', () {
    test('only Pi\'s own answer makes Pi online', () {
      expect(piKernelOf(connecting: false, ready: false, failed: false), PiKernel.offline);
      expect(piKernelOf(connecting: true, ready: false, failed: false), PiKernel.starting);
      expect(piKernelOf(connecting: false, ready: false, failed: true), PiKernel.failed);
      // Ready wins over a stale connecting flag, and nothing else can set it.
      expect(piKernelOf(connecting: true, ready: true, failed: false), PiKernel.online);
    });

    test('a closed or failed Pi never reads as online, whatever else is true', () {
      expect(_snapshot(phase: PiModePhase.closed).kernel, PiKernel.offline);
      expect(_snapshot(phase: PiModePhase.connecting).kernel, PiKernel.starting);
      expect(_snapshot(phase: PiModePhase.failed, error: 'Pi 进程意外退出').kernel, PiKernel.failed);
      expect(_snapshot(phase: PiModePhase.ready, ready: true).kernel, PiKernel.online);
    });

    test('Pi online with no model is its own state, not "online and fine"', () {
      final PiChatSnapshot empty =
          _snapshot(phase: PiModePhase.ready, ready: true, modelsLoaded: true);
      expect(empty.kernel, PiKernel.online);
      expect(empty.availability, PiModelAvailability.empty);
      expect(empty.connectedWithoutModels, isTrue);
      expect(empty.canSend, isFalse);
      expect(empty.sendBlock, PiSendBlock.noModels);

      final PiChatSnapshot ready = _snapshot(
        phase: PiModePhase.ready,
        ready: true,
        models: const <PiModel>[_qwen],
        current: _qwen,
      );
      expect(ready.connectedWithoutModels, isFalse);
      expect(ready.canSend, isTrue);
      expect(ready.canPickModel, isTrue);
    });

    test('a Pi that is not up reads offline; only a live read is loading', () {
      // 「正在读取 Pi 的模型列表…」 is a claim that a read is happening. A kernel
      // that is starting, closed or failed is reading nothing: the pill must not
      // spin there (the reported bug), it says Pi is offline.
      expect(_snapshot(phase: PiModePhase.connecting).availability, PiModelAvailability.offline);
      expect(_snapshot(phase: PiModePhase.failed, error: 'x').availability, PiModelAvailability.offline);
      expect(_snapshot(phase: PiModePhase.closed).availability, PiModelAvailability.offline);
      // Pi online, list read still out: the one honest loading.
      expect(_snapshot(phase: PiModePhase.ready, ready: true).availability, PiModelAvailability.loading);
      // The read came back and failed: failed, not loading.
      expect(
        _snapshot(phase: PiModePhase.ready, ready: true, modelsError: 'boom', modelsLoaded: true).availability,
        PiModelAvailability.failed,
      );
      // Pi online with models: ready, whatever the read flag says.
      expect(
        _snapshot(phase: PiModePhase.ready, ready: true, models: const <PiModel>[_qwen]).availability,
        PiModelAvailability.ready,
      );
    });
  });

  group('the chat page cannot borrow the DSH engine\'s state for Pi', () {
    /// The body of `_piHeaderStatus`, comments stripped.
    String piHeaderStatusBody() {
      final List<String> lines = File('lib/ui/chat/chat_screen.dart').readAsLinesSync();
      final int start = lines.indexWhere((String line) => line.contains('HeaderStatus _piHeaderStatus('));
      expect(start, isNot(-1), reason: 'the Pi header status helper moved: update this test');
      final List<String> body = <String>[];
      for (int i = start; i < lines.length; i++) {
        final String line = lines[i];
        if (i > start && line.startsWith('  }')) break;
        if (line.trimLeft().startsWith('//')) continue;
        body.add(line);
      }
      return body.join('\n');
    }

    test('Pi\'s status line reads Pi\'s snapshot only', () {
      final String body = piHeaderStatusBody();
      for (final String forbidden in <String>[
        'activeConnectionProvider',
        'localRuntimeProvider',
        'remoteConnectionProvider',
        'EngineControl',
        'chatProvider(',
        'sessionsProvider',
        'currentSessionProvider',
      ]) {
        expect(
          body.contains(forbidden),
          isFalse,
          reason: 'Pi\'s status line must not read $forbidden: Pi is not DSH',
        );
      }
      expect(body.contains('pi.kernel'), isTrue, reason: 'the line is decided by Pi\'s kernel state');
    });

    test('the header swaps the whole status when Pi is the engine', () {
      final String source = File('lib/ui/chat/chat_screen.dart').readAsLinesSync()
          .where((String line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      expect(
        source.contains('final headerStatus = piActive ? _piHeaderStatus(piChat) : status;'),
        isTrue,
        reason: 'Pi must replace the status, not tint it',
      );
    });

    test('the Pi snapshot has no DSH input at all', () {
      final String source = File('lib/pi_mode/pi_chat_state.dart').readAsLinesSync()
          .where((String line) => !line.trimLeft().startsWith('//'))
          .join('\n');
      for (final String forbidden in <String>[
        'activeConnectionProvider',
        'localRuntimeProvider',
        'EngineControl',
        'chatProvider(',
        'sessionsProvider',
        'currentSessionProvider',
      ]) {
        expect(source.contains(forbidden), isFalse, reason: 'pi_chat_state.dart must not read $forbidden');
      }
      expect(source.contains('piKernelOf('), isTrue);
    });
  });
}
