// SPDX-License-Identifier: AGPL-3.0
// Pi removed: what an upgrade from a build that had it must still do.
//
// Pi mode is not part of this build — no entry, no start, no runtime, no RPC,
// no model/provider and no delegation. Three things must survive that:
//
//   1. **a legacy selection maps to DSH.** A device left on Pi
//      (`pi_shown_engine_v1 = 'pi'`) opens on the DSH engine, and the preference
//      is rewritten to say so rather than deleted;
//   2. **kept data stays readable.** Pi's conversation index, its history files
//      and its draft slots are not deleted and are not rewritten; the schema
//      code that reads them is pinned here;
//   3. **nothing executable comes back.** The wire can still *say* `piOn: true`
//      and still understand `engine: 'pi'`; this build ignores the first and
//      never sends the second, and it never calls the removed stdio methods.
//
// Run inside the app tree: `flutter test test/pi_legacy/pi_removed_upgrade_test.dart`
library;

import 'dart:convert';

import 'package:dsh_app/pi_legacy/chat_models.dart';
import 'package:dsh_app/pi_legacy/pi_conversation_store.dart';
import 'package:dsh_app/pi_legacy/pi_history_file.dart';
import 'package:dsh_app/state/dsh_engine.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The mocked `dsh/pi` channel: every method it was asked for, in order.
class _Channel {
  static const MethodChannel channel = MethodChannel('dsh/pi');
  static final List<MethodCall> calls = <MethodCall>[];

  static void reset() => calls.clear();

  static void install(TestDefaultBinaryMessenger messenger, {Object? mode, String setEngineCode = 'engine_started'}) {
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      calls.add(call);
      switch (call.method) {
        case 'mode':
          return mode ?? <String, Object?>{'dshOn': true, 'dshPhase': 'running'};
        case 'setEngine':
          return <String, Object?>{
            'result': <String, Object?>{'code': setEngineCode},
            'mode': <String, Object?>{'dshOn': true},
          };
        default:
          return null;
      }
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final TestDefaultBinaryMessenger messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    _Channel.reset();
  });

  tearDown(() => messenger.setMockMethodCallHandler(_Channel.channel, null));

  group('a legacy Pi selection maps to DSH', () {
    test('every stored value means the DSH engine', () {
      expect(DshLegacySelection.selectionOf('pi'), 'dsh');
      expect(DshLegacySelection.selectionOf('dsh'), 'dsh');
      expect(DshLegacySelection.selectionOf('something-newer'), 'dsh');
      expect(DshLegacySelection.selectionOf(null), isNull, reason: 'nothing stored = follow the engine, which is DSH');
    });

    test('the key is rewritten, never removed', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        DshLegacySelection.preferenceKey: 'pi',
        // A kept Pi conversation index and a Pi draft slot: nothing here may
        // touch them.
        PiConversationStore.preferenceKey: '{"v":1}',
        'chat_draft_pi:local': 'half-typed Pi draft',
      });

      await DshLegacySelection.mapStoredSelection();

      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(DshLegacySelection.preferenceKey), 'dsh', reason: 'mapped, not dropped');
      expect(prefs.getString(PiConversationStore.preferenceKey), '{"v":1}', reason: 'kept Pi history index untouched');
      expect(prefs.getString('chat_draft_pi:local'), 'half-typed Pi draft', reason: 'kept Pi draft untouched');
    });

    test('a value that already says dsh is left alone', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{DshLegacySelection.preferenceKey: 'dsh'});
      expect(DshLegacySelection.needsRewrite('dsh'), isFalse);
      await DshLegacySelection.mapStoredSelection();
      expect((await SharedPreferences.getInstance()).getString(DshLegacySelection.preferenceKey), 'dsh');
    });

    test('nothing stored writes nothing', () async {
      expect(DshLegacySelection.needsRewrite(null), isFalse);
      await DshLegacySelection.mapStoredSelection();
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(DshLegacySelection.preferenceKey), isFalse);
    });
  });

  group('the switch reads the DSH half of the wire only', () {
    test('a payload that still carries Pi fields is a DSH readback', () {
      final DshEngineSwitches? read = DshEngineSwitches.fromPayload(<Object?, Object?>{
        'type': 'mode',
        'dshOn': true,
        'piOn': true,
        'delegateAvailable': true,
        'delegateReason': null,
        'dshPhase': 'running',
        'piPhase': 'ready',
        'busyTurn': false,
      });
      expect(read, isNotNull, reason: 'old native side, new app: the frame still counts');
      expect(read!.dshOn, isTrue);
      expect(read.dshPhase, 'running');
    });

    test('a half answer is not a readback', () {
      expect(DshEngineSwitches.fromPayload(<Object?, Object?>{'type': 'mode', 'piOn': false}), isNull);
      expect(DshEngineSwitches.fromPayload(<Object?, Object?>{'type': 'mode', 'dshOn': 'yes'}), isNull);
      expect(DshEngineSwitches.fromPayload(<Object?, Object?>{'type': 'stdio', 'dshOn': true}), isNull);
      expect(DshEngineSwitches.fromPayload(null), isNull);
      expect(DshEngineSwitches.fromPayload('dshOn'), isNull);
    });

    test('setEngine answers carry the state the phone ended in', () {
      final DshEngineSetResult ok = DshEngineSetResult.fromMap(<Object?, Object?>{
        'result': <Object?, Object?>{'code': 'engine_started', 'steps': <Object?>['runtime', 'service']},
        'mode': <Object?, Object?>{'dshOn': true, 'dshPhase': 'running'},
      });
      expect(ok.ok, isTrue);
      expect(ok.busy, isFalse);
      expect(ok.unavailable, isFalse);
      expect(ok.switches.dshOn, isTrue);
      expect(ok.steps, <String>['runtime', 'service']);

      final DshEngineSetResult refused = DshEngineSetResult.fromMap(<Object?, Object?>{
        'result': <Object?, Object?>{'code': 'engine_busy', 'detail': 'a turn is running'},
        'mode': <Object?, Object?>{'dshOn': true},
      });
      expect(refused.ok, isFalse);
      expect(refused.busy, isTrue);
      expect(refused.detail, 'a turn is running');

      expect(DshEngineSetResult.fromMap(null).unavailable, isTrue, reason: 'no answer is never a success');
    });
  });

  group('the channel is asked for DSH and nothing else', () {
    test('setOn asks for the dsh engine, with no confirmBusy on the first try', () async {
      _Channel.install(messenger);
      final DshEngineSetResult result = await const DshEngineClient().setOn(true);
      expect(result.code, DshEngineSetCode.started);
      expect(_Channel.calls.map((MethodCall c) => c.method).toList(), <String>['setEngine']);
      final Map<Object?, Object?> args = (_Channel.calls.single.arguments as Map).cast<Object?, Object?>();
      expect(args['engine'], 'dsh');
      expect(args['on'], isTrue);
      expect(args.containsKey('confirmBusy'), isFalse);
      expect(args['engine'], isNot('pi'), reason: 'the removed engine is never asked for');
    });

    test('confirmBusy is sent only when asked', () async {
      _Channel.install(messenger);
      await const DshEngineClient().setOn(true, confirmBusy: true);
      final Map<Object?, Object?> args = (_Channel.calls.single.arguments as Map).cast<Object?, Object?>();
      expect(args['confirmBusy'], isTrue);
    });

    test('the readback is one `mode` call, no stdio, no turn', () async {
      _Channel.install(messenger);
      final DshEngineSwitches? read = await const DshEngineClient().read();
      expect(read?.dshOn, isTrue);
      expect(_Channel.calls.map((MethodCall c) => c.method).toList(), <String>['mode']);
      for (final String gone in <String>['turn', 'start', 'stop', 'status', 'caps', 'stageAttachment', 'clearAttachments']) {
        expect(_Channel.calls.any((MethodCall c) => c.method == gone), isFalse, reason: '`$gone` was Pi\'s');
      }
    });

    test('a build without the channel reports unavailable, never an engine', () async {
      final DshEngineSetResult result = await const DshEngineClient().setOn(true);
      expect(result.unavailable, isTrue);
      final DshEngineSwitches? read = await const DshEngineClient().read();
      expect(read, isNull);
    });
  });

  group('the controller follows the DSH switch and never revives Pi', () {
    ProviderContainer container(DshEngineClient client) {
      final ProviderContainer c = ProviderContainer(
        overrides: [dshEngineProvider.overrideWith(() => DshEngineController(client: client))],
      );
      addTearDown(c.dispose);
      return c;
    }

    test('a frame that still claims Pi on only moves the DSH switch', () {
      final ProviderContainer c = container(const DshEngineClient());
      c.read(dshEngineProvider.notifier).applyModeEvent(<Object?, Object?>{
        'type': 'mode',
        'dshOn': false,
        'piOn': true,
      });
      final DshEngineState state = c.read(dshEngineProvider);
      expect(state.dshOn, isFalse);
      expect(state.resolved, isTrue, reason: 'the readback landed');
      expect(state.switchError, isNull);
    });

    test('a half payload never becomes "off"', () {
      final ProviderContainer c = container(const DshEngineClient());
      c.read(dshEngineProvider.notifier).applyModeEvent(<Object?, Object?>{'type': 'mode', 'dshOn': true});
      c.read(dshEngineProvider.notifier).applyModeEvent(<Object?, Object?>{'type': 'mode', 'piOn': false});
      final DshEngineState state = c.read(dshEngineProvider);
      expect(state.dshOn, isTrue, reason: 'the last good readback stands');
    });

    test('a refusal keeps the reason, and a clean readback clears it', () {
      final ProviderContainer c = container(const DshEngineClient());
      final DshEngineController controller = c.read(dshEngineProvider.notifier);
      controller.applyModeEvent(<Object?, Object?>{
        'type': 'mode',
        'committed': false,
        'detail': 'a turn is running',
        'dshOn': true,
      });
      expect(c.read(dshEngineProvider).switchError, 'a turn is running');
      controller.applyModeEvent(<Object?, Object?>{'type': 'mode', 'dshOn': true});
      expect(c.read(dshEngineProvider).switchError, isNull);
    });
  });

  group('kept Pi data is still readable', () {
    test('the conversation index round-trips through the unchanged schema', () async {
      final String kept = jsonEncode(<String, Object?>{
        'v': 1,
        'selected': <String, Object?>{PiMaster.local: 'pi-b'},
        'conversations': <String, Object?>{
          'local/pi-a': <String, Object?>{
            'at': 1000,
            'items': <Object?>[
              <String, Object?>{'t': 'u', 'id': 'u-a', 'text': 'older question'},
            ],
          },
          'local/pi-b': <String, Object?>{
            'at': 2000,
            'items': <Object?>[
              <String, Object?>{'t': 'u', 'id': 'u-b', 'text': 'newer question'},
            ],
          },
        },
      });
      SharedPreferences.setMockInitialValues(<String, Object>{PiConversationStore.preferenceKey: kept});

      final PiConversationStore store = PiConversationStore();
      await store.restore();
      expect(store.selectedId(), 'pi-b', reason: 'the last Pi selection is still readable');
      expect(
        store.conversations(PiMaster.local).map((PiConversationRecord r) => r.sessionId).toList(),
        <String>['pi-b', 'pi-a'],
      );
      // Reading is not rewriting: the stored document is exactly what it was.
      final SharedPreferences prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(PiConversationStore.preferenceKey), kept);
    });

    test('a kept history file still encodes to the Pi session format', () {
      final String? jsonl = PiSessionFile.encode(
        const <ChatItem>[
          UserMessageItem(id: 'user-1', text: '第一个问题'),
          AssistantTextItem(id: 'assistant-1', text: '第一个回答', complete: true),
        ],
        sessionId: 'pi-conv-1',
      );
      expect(jsonl, isNotNull, reason: 'the schema code is kept, not deleted');
      final List<Map<String, dynamic>> lines = const LineSplitter()
          .convert(jsonl!)
          .where((String line) => line.trim().isNotEmpty)
          .map((String line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(lines.first['type'], 'session');
      expect(lines.last['type'], isNot('session'));
    });
  });
}
