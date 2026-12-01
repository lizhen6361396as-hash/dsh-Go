// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: choosing a model, and sending with it.
//
// What these pin down (v3):
//   * Pi 1.7.0's Model object parses, and a record without provider/id is not
//     a model one could ever select;
//   * Pi online with models but none selected is its own state: the picker
//     opens, a pick goes out as `set_model`, the label follows `get_state`,
//     and the next `prompt` carries the message;
//   * Pi online with no model at all is a *different* state, and it blocks
//     sending with a reason of its own;
//   * a failed list read is not an empty list, and a model Pi names still
//     sends;
//   * Pi refusing `set_model` keeps the previous model;
//   * nothing on this path reads a credential file.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_model_selection_test.dart`
library;

import 'dart:async';
import 'dart:io';

import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_core/pi_rpc/records.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// The two models a Pi config might hold, in Pi's own wire shape.
Map<String, dynamic> _model(String provider, String id, {String? name, bool reasoning = false, List<String> input = const <String>['text']}) =>
    <String, dynamic>{
      'id': id,
      'name': name ?? id,
      'api': provider == 'anthropic' ? 'anthropic-messages' : 'openai-completions',
      'provider': provider,
      'reasoning': reasoning,
      'input': input,
      'contextWindow': 200000,
      'maxTokens': 16384,
      'cost': <String, dynamic>{'input': 3, 'output': 15},
    };

// Real ids from Pi 1.7.0 itself (`dist/core/model-resolver.js`
// `defaultModelPerProvider`): provider `openrouter` -> `moonshotai/kimi-k2.7-code`,
// provider `anthropic` -> `claude-opus-5-5`. Note the `/` inside the model id:
// Pi documents that provider ids may contain one, so `provider/model` is a
// display key, never a parse key.
final Map<String, dynamic> _kimi = _model('openrouter', 'moonshotai/kimi-k2.7-code', name: 'Kimi K2.7 Code', reasoning: true);
final Map<String, dynamic> _claude = _model(
  'anthropic',
  'claude-opus-5-5',
  name: 'Claude Opus 5.5',
  reasoning: true,
  input: const <String>['text', 'image'],
);

Map<String, dynamic> _state({Map<String, dynamic>? model}) => <String, dynamic>{
  if (model != null) 'model': model,
  'thinkingLevel': 'off',
  'isStreaming': false,
  'isCompacting': false,
  'sessionId': 'pi-test-session',
  'messageCount': 0,
};

/// The same model as a parsed [PiModel], for the state-only checks below.
const PiModel _claudeModel = PiModel(provider: 'anthropic', id: 'claude-opus-5-5', name: 'Claude Opus 5.5');

/// One accepted prompt: a user echo and an immediate settle is enough here.
const List<Map<String, dynamic>> _script = <Map<String, dynamic>>[
  <String, dynamic>{'type': 'agent_start'},
  <String, dynamic>{'type': 'agent_settled', 'aborted': false},
];

FakePiServer _server({
  Map<String, dynamic>? state,
  List<Map<String, dynamic>>? models,
  bool failModels = false,
}) => FakePiServer(
  streamScript: _script,
  state: state ?? _state(),
  models: <String, dynamic>{'models': models ?? <Map<String, dynamic>>[_kimi, _claude]},
  failModels: failModels,
  recordDelay: Duration.zero,
);

PiModelAvailability _availabilityOf(PiSession session) => piModelAvailability(
  ready: session.state != null,
  loaded: session.modelsLoaded,
  models: session.models,
  error: session.modelsError,
);

// A running turn is not part of the rule any more: a second message is a steer
// into the same turn (see pi_interjection_test.dart).
PiSendBlock? _blockOf(PiSession session) => piSendBlock(
  ready: session.state != null,
  models: session.models,
  currentModel: session.currentModel,
);

class _FakeHandle implements PiRuntimeHandle {
  _FakeHandle(this.session);

  @override
  final PiSession session;

  final StreamController<PiProcessExit> exitEvents = StreamController<PiProcessExit>.broadcast();
  final StreamController<PiBridgeFault> faultEvents = StreamController<PiBridgeFault>.broadcast();

  @override
  Stream<PiProcessExit> get exits => exitEvents.stream;

  @override
  Stream<PiBridgeFault> get faults => faultEvents.stream;

  @override
  bool degraded = false;

  @override
  PiBridgeFault? fault;

  @override
  PiStdioStatus status = const PiStdioStatus(state: 'running', pid: 7, session: 'ephemeral');

  @override
  List<String> notes = const <String>[];

  @override
  Future<void> shutdown() async {
    await session.dispose();
    await exitEvents.close();
    await faultEvents.close();
  }
}

void main() {
  group('PiModel', () {
    test('reads the Model object Pi 1.7.0 sends', () {
      final PiModel? model = PiModel.tryParse(_claude);
      expect(model, isNotNull);
      expect(model!.provider, 'anthropic');
      expect(model.id, 'claude-opus-5-5');
      expect(model.key, 'anthropic/claude-opus-5-5');
      expect(model.label, 'Claude Opus 5.5');
      expect(model.reasoning, isTrue);
      expect(model.supportsImages, isTrue);
      expect(model.contextWindow, 200000);
    });

    test('a record without provider and id is not selectable', () {
      expect(PiModel.tryParse(<String, dynamic>{'id': 'only-id'}), isNull);
      expect(PiModel.tryParse(<String, dynamic>{'provider': 'p'}), isNull);
      expect(PiModel.tryParse(<String, dynamic>{'provider': 'unknown', 'id': 'unknown'}), isNull);
      // Junk entries are dropped, not turned into unusable models.
      expect(PiModel.parseList(<Object?>[_claude, 'nonsense', 7]).single.key, 'anthropic/claude-opus-5-5');
    });
  });

  group('the model pill never claims a read that is not happening', () {
    // The pill's word for each state. `loading` is 「正在读取 Pi 的模型列表…」,
    // so it may only mean "a get_available_models is in flight": a kernel that
    // failed or closed must not sit on it forever.
    test('a kernel that is not up is offline, whatever the last read said', () {
      expect(
        piModelAvailability(ready: false, loaded: false, models: const <PiModel>[], error: null),
        PiModelAvailability.offline,
      );
      // It died after a failed read, and after a good one: still not loading.
      expect(
        piModelAvailability(ready: false, loaded: true, models: const <PiModel>[], error: 'exit 1'),
        PiModelAvailability.offline,
      );
      expect(
        piModelAvailability(ready: false, loaded: true, models: const <PiModel>[_claudeModel], error: null),
        PiModelAvailability.offline,
      );
    });

    test('a real list read in flight is the only loading, and it settles', () {
      expect(
        piModelAvailability(ready: true, loaded: false, models: const <PiModel>[], error: null),
        PiModelAvailability.loading,
      );
      expect(
        piModelAvailability(ready: true, loaded: true, models: const <PiModel>[], error: null),
        PiModelAvailability.empty,
      );
      expect(
        piModelAvailability(ready: true, loaded: true, models: const <PiModel>[], error: 'timeout'),
        PiModelAvailability.failed,
      );
      expect(
        piModelAvailability(ready: true, loaded: false, models: const <PiModel>[_claudeModel], error: null),
        PiModelAvailability.ready,
      );
    });

    test('a failed connect reads offline, and the picker stays shut', () async {
      final PiModeController controller = PiModeController(
        connector: ([PiStartCancellation? _]) async => throw PiBridgeUnavailable('refused', stage: PiStage.failedRefused),
      );
      await controller.open();

      expect(controller.phase, PiModePhase.failed);
      expect(controller.modelAvailability, PiModelAvailability.offline);
      expect(controller.modelAvailability, isNot(PiModelAvailability.loading));
      // Selection rules are untouched: nothing to pick without a live Pi.
      expect(controller.sendBlock, PiSendBlock.notReady);
      await controller.close();
    });

    test('a closed controller reads offline', () {
      final PiModeController controller = PiModeController();
      expect(controller.phase, PiModePhase.closed);
      expect(controller.modelAvailability, PiModelAvailability.offline);
      expect(controller.modelsLoaded, isFalse);
    });
  });

  group('a model list and the one send rule', () {
    test('connected with models, none selected: picker state, then a pick, then a prompt', () async {
      final FakePiServer server = _server(state: _state());
      final PiSession session = await PiSession.connect(server);
      await session.modelsSettled;

      // Pi is up, offers two models, has none selected.
      expect(session.state, isNotNull);
      expect(session.models.map((PiModel m) => m.key), <String>[
        'openrouter/moonshotai/kimi-k2.7-code',
        'anthropic/claude-opus-5-5',
      ]);
      expect(session.currentModel, isNull);
      expect(_availabilityOf(session), PiModelAvailability.ready);
      expect(_blockOf(session), PiSendBlock.noModelSelected);

      // The picker's pick: Pi's own `set_model`, and the label follows what Pi
      // reports back (Pi emits no event for a model change).
      final PiModel picked = session.models.first;
      final PiModel current = await session.selectModel(picked);
      expect(current.key, picked.key);
      expect(session.currentModel?.key, picked.key);
      expect(session.currentModel?.label, 'Kimi K2.7 Code');
      expect(_blockOf(session), isNull);

      // And now the message goes out with that selection.
      await session.send('你好');
      final List<String> commands = server.received.map((Map<String, dynamic> c) => '${c['type']}').toList();
      // `set_model` is followed by a `get_state` on purpose: Pi emits no event
      // for a model change, so the label is read back instead of assumed.
      expect(commands, <String>['get_state', 'get_available_models', 'set_model', 'get_state', 'prompt']);

      final Map<String, dynamic> setModel = server.received.firstWhere((Map<String, dynamic> c) => c['type'] == 'set_model');
      expect(setModel['provider'], 'openrouter');
      expect(setModel['modelId'], 'moonshotai/kimi-k2.7-code');
      final Map<String, dynamic> prompt = server.received.firstWhere((Map<String, dynamic> c) => c['type'] == 'prompt');
      expect(prompt['message'], '你好');
      expect(prompt.containsKey('streamingBehavior'), isFalse);
      expect(session.transcript.items.whereType<UserMessageItem>().single.text, '你好');

      await session.dispose();
    });

    test('connected but no models is a state of its own, and it blocks sending', () async {
      final FakePiServer server = _server(state: _state(), models: <Map<String, dynamic>>[]);
      final PiSession session = await PiSession.connect(server);
      await session.modelsSettled;

      expect(session.state, isNotNull, reason: 'Pi answered: this is not a failure');
      expect(session.models, isEmpty);
      expect(session.modelsError, isNull);
      expect(_availabilityOf(session), PiModelAvailability.empty);
      expect(_blockOf(session), PiSendBlock.noModels);
      // Nothing to pick, so nothing was switched.
      expect(session.currentModel, isNull);
      await session.dispose();
    });

    test('a failed list read is not an empty list, and Pi\'s own model still sends', () async {
      final FakePiServer server = _server(state: _state(model: _claude), failModels: true);
      final PiSession session = await PiSession.connect(server);
      await session.modelsSettled;

      expect(session.models, isEmpty);
      expect(session.modelsError, isNotNull);
      expect(_availabilityOf(session), PiModelAvailability.failed);
      // Pi named a model in `get_state`: a prompt works with it.
      expect(session.currentModel?.key, 'anthropic/claude-opus-5-5');
      expect(_blockOf(session), isNull);
      await session.dispose();
    });

    test('Pi refusing set_model keeps the previous model and throws', () async {
      final FakePiServer server = _server(state: _state(model: _claude));
      final PiSession session = await PiSession.connect(server);
      await session.modelsSettled;

      await expectLater(
        session.selectModel(const PiModel(provider: 'ghost', id: 'not-configured')),
        throwsA(isA<PiRpcException>()),
      );
      expect(session.currentModel?.key, 'anthropic/claude-opus-5-5');
      await session.dispose();
    });
  });

  group('the controller exposes the same rule to the UI', () {
    test('ready with models and none selected: select, label, send', () async {
      final _FakeHandle handle = _FakeHandle(await PiSession.connect(_server(state: _state())));
      final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
      await controller.open();
      await handle.session.modelsSettled;

      expect(controller.phase, PiModePhase.ready);
      expect(controller.modelAvailability, PiModelAvailability.ready);
      expect(controller.currentModel, isNull);
      expect(controller.sendBlock, PiSendBlock.noModelSelected);

      final bool ok = await controller.selectModel(controller.models.last);
      expect(ok, isTrue);
      expect(controller.currentModel?.key, 'anthropic/claude-opus-5-5');
      expect(controller.sendBlock, isNull);

      await controller.send('ping');
      await pumpEventQueue();
      expect(controller.transcript.items.whereType<UserMessageItem>().single.text, 'ping');
      await controller.close();
    });

    test('connected without models blocks the composer with its own reason', () async {
      final _FakeHandle handle = _FakeHandle(await PiSession.connect(_server(state: _state(), models: <Map<String, dynamic>>[])));
      final PiModeController controller = PiModeController(connector: ([PiStartCancellation? _]) async => handle);
      await controller.open();
      await handle.session.modelsSettled;

      expect(controller.phase, PiModePhase.ready);
      expect(controller.modelAvailability, PiModelAvailability.empty);
      expect(controller.sendBlock, PiSendBlock.noModels);
      // Pi answered, so this is not the failure card's business.
      expect(controller.failure, isNull);
      await controller.close();
    });
  });

  group('setup guidance stays inside Pi', () {
    // The one place the app tells someone how to get a model: it may point at
    // Pi's own `/login` and nothing else. No indirect channel is proposed, and
    // an API key is never dressed up as a subscription or account login.
    String strings() => File('lib/pi_mode/pi_mode_strings.dart')
        .readAsLinesSync()
        .where((String line) => !line.trimLeft().startsWith('//'))
        .join('\n');

    test('the only route offered is Pi\'s own /login', () {
      final String source = strings();
      expect(source.contains('/login'), isTrue);
      for (final String forbidden in <String>[
        'agy',
        'ACP',
        'proxy',
        'relay',
        '中转',
        '反向代理',
        'GEMINI_API_KEY',
        'GOOGLE_CLOUD',
      ]) {
        expect(
          source.contains(forbidden),
          isFalse,
          reason: 'the setup text must not propose $forbidden: Pi\'s own login is the only path',
        );
      }
    });

    test('Google / Gemini is named as official built-in auth, with an honest dead end', () {
      final String source = strings();
      expect(source.contains('Google'), isTrue);
      // "official" for the account path, and "no other channel" when absent.
      expect(source.contains('官方'), isTrue);
      expect(source.contains('别的通道'), isTrue);
      // An API key is never called a subscription or account login.
      expect(source.contains('API key 就是 API key'), isTrue);
    });

    test('list, select and send stay provider-agnostic', () {
      // Generic plumbing: no provider name in the model path's code.
      const List<String> files = <String>[
        'lib/pi_core/chat/pi_models.dart',
        'lib/pi_core/chat/pi_session.dart',
        'lib/pi_core/pi_rpc/pi_rpc_client.dart',
        'lib/pi_mode/pi_mode_controller.dart',
        'lib/ui/chat/pi_model_sheet.dart',
        'lib/ui/chat/pi_chat_view.dart',
      ];
      for (final String path in files) {
        final String code = File(path)
            .readAsLinesSync()
            .where((String line) => !line.trimLeft().startsWith('//'))
            .join('\n')
            .toLowerCase();
        for (final String provider in <String>['gemini', 'google', 'anthropic', 'openai', 'openrouter']) {
          expect(
            code.contains(provider),
            isFalse,
            reason: '$path must not special-case $provider: Pi\'s list/select/send are generic',
          );
        }
      }
    });
  });

  group('no credentials on the model path', () {
    const List<String> files = <String>[
      'lib/pi_core/chat/pi_models.dart',
      'lib/pi_core/chat/pi_session.dart',
      'lib/pi_core/pi_rpc/pi_rpc_client.dart',
      'lib/pi_mode/pi_mode_controller.dart',
      'lib/ui/chat/pi_model_sheet.dart',
      'lib/ui/chat/pi_chat_view.dart',
    ];

    test('nothing reads, writes or copies Pi\'s credential files', () {
      for (final String path in files) {
        final File file = File(path);
        expect(file.existsSync(), isTrue, reason: '$path is missing');
        final String code = file
            .readAsLinesSync()
            .where((String line) => !line.trimLeft().startsWith('//'))
            .join('\n');
        for (final String forbidden in <String>['auth.json', 'credentials', 'apiKey', 'api_key']) {
          expect(
            code.contains(forbidden),
            isFalse,
            reason: '$path must not touch $forbidden: Pi\'s credentials stay Pi\'s',
          );
        }
      }
    });
  });
}
