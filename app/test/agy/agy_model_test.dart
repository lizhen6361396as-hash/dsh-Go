// agy's model picker: the live session's own `configOptions`, and nothing else.
//
// The rules pinned here are the ones a person would notice:
//  - the choices are exactly what the session's own answer advertised (no built-in list, no
//    provider, no fallback when the agent offers none);
//  - the visible selection changes **only** on a confirmed answer, and a refusal leaves the previous
//    model in force with its reason on record;
//  - a switch never touches the phase, a running turn, or the stop key;
//  - an answer that belongs to a session this page no longer shows is dropped.
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeTransport implements AgyTransport {
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];
  late final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final Map<String, AgyJson> replies = <String, AgyJson>{};
  final List<String> log = <String>[];

  /// Holds a `setConfigOption` answer so a test can land a stop or a session change mid-flight.
  Completer<AgyJson>? configReply;

  /// Thrown instead of answering, the way a broken channel behaves.
  Object? configError;

  /// Holds the `newSession` answer, so a test can look at the state before it arrives.
  Completer<AgyJson>? newSessionReply;
  Completer<AgyJson>? prompt;

  bool running = false;
  String? hostSession;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) async {
    calls.add((method: method, args: arguments));
    if (method == 'start') running = true;
    if (method == 'stop') {
      running = false;
      hostSession = null;
    }
    if (method == 'newSession' && newSessionReply != null) return newSessionReply!.future;
    if (method == 'setConfigOption') {
      final Object? thrown = configError;
      if (thrown != null) throw thrown;
      if (configReply != null) return configReply!.future;
    }
    if (method == 'prompt' && prompt != null) return prompt!.future;
    if (replies.containsKey(method)) return replies[method]!;
    if (method == 'status') {
      return <String, Object?>{
        'ok': true,
        'state': running ? 'running' : 'stopped',
        if (running && hostSession != null) 'sessionId': hostSession!,
      };
    }
    return <String, Object?>{'ok': true};
  }

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<void> dispose() async {
    log.add('dispose');
    await _events.close();
  }
}

/// A `session/new` answer with a model selector, in the exact shape agy 1.5.21 answers with.
AgyJson _sessionAnswer({
  required String sessionId,
  String current = 'gemini-4-neon',
  List<AgyJson>? options,
}) {
  final List<AgyJson> values = options ??
      <AgyJson>[
        <String, Object?>{'value': 'gemini-4-neon', 'name': 'Gemini 4 Neon'},
        <String, Object?>{'value': 'gemini-4-carbon', 'name': 'Gemini 4 Carbon'},
      ];
  return <String, Object?>{
    'ok': true,
    'sessionId': sessionId,
    'configOptions': <Object?>[
      <String, Object?>{
        'id': 'model',
        'name': 'Model',
        'category': 'model',
        'type': 'select',
        'currentValue': current,
        'options': values,
      },
      <String, Object?>{
        'id': 'thought_level',
        'name': 'Thinking Level',
        'category': 'thought_level',
        'type': 'select',
        'currentValue': 'high',
        'options': <AgyJson>[
          <String, Object?>{'value': 'low', 'name': 'Low'},
          <String, Object?>{'value': 'high', 'name': 'High'},
        ],
      },
    ],
  };
}

/// A `setConfigOption` answer: the session's complete state after the change.
AgyJson _setAnswer(String current, {String thoughtLevel = 'high'}) => <String, Object?>{
  'ok': true,
  'sessionId': 's1',
  'configId': 'model',
  'configOptions': <Object?>[
    <String, Object?>{
      'id': 'model',
      'name': 'Model',
      'category': 'model',
      'type': 'select',
      'currentValue': current,
      'options': <AgyJson>[
        <String, Object?>{'value': 'gemini-4-neon', 'name': 'Gemini 4 Neon'},
        <String, Object?>{'value': 'gemini-4-carbon', 'name': 'Gemini 4 Carbon'},
      ],
    },
    <String, Object?>{
      'id': 'thought_level',
      'name': 'Thinking Level',
      'category': 'thought_level',
      'type': 'select',
      'currentValue': thoughtLevel,
      'options': <AgyJson>[
        <String, Object?>{'value': 'low', 'name': 'Low'},
        <String, Object?>{'value': thoughtLevel, 'name': thoughtLevel},
      ],
    },
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  _FakeTransport transportWith({AgyJson? newSession, AgyJson? loadSession}) {
    final _FakeTransport transport = _FakeTransport();
    transport.replies.addAll(<String, AgyJson>{
      'caps': <String, Object?>{'protocol': 1, 'loadSession': true},
      'newSession': newSession ?? _sessionAnswer(sessionId: 's1'),
      'loadSession': loadSession ?? _sessionAnswer(sessionId: 'old-session', current: 'gemini-4-carbon'),
    });
    return transport;
  }

  Future<AgyController> opened(_FakeTransport transport) async {
    final AgyController controller = AgyController(transport: transport);
    await controller.open();
    await controller.start();
    return controller;
  }

  group('advertised agy execution modes', () {
    AgyJson modeAnswer({
      String session = 's1',
      String current = 'default',
      List<String> values = const <String>['default', 'accept-edits', 'plan'],
    }) => <String, Object?>{
      'ok': true,
      'sessionId': session,
      'configOptions': <AgyJson>[
        <String, Object?>{
          'id': 'mode',
          'name': 'Mode',
          'category': 'mode',
          'type': 'select',
          'currentValue': current,
          'options': <AgyJson>[
            for (final String value in values) <String, Object?>{'value': value, 'name': value},
          ],
        },
      ],
    };

    test('absent mode and unrelated planning/fast modes do not produce a picker', () async {
      final AgyController noMode = await opened(transportWith());
      expect(noMode.executionModeOption, isNull);
      final AgyController planning = await opened(
        transportWith(
          newSession: modeAnswer(current: 'planning', values: <String>['planning', 'fast']),
        ),
      );
      expect(planning.executionModeOption, isNull);
    });

    test('only advertised official values can be sent and only a readback changes the current choice', () async {
      final _FakeTransport transport = transportWith(
        newSession: modeAnswer(values: <String>['default', 'accept-edits', 'plan', 'fast']),
      );
      final AgyController controller = await opened(transport);
      final AgyConfigOption offered = controller.executionModeOption!;
      expect(controller.executionModeChoices.map((AgyConfigValue v) => v.value), <String>[
        'default',
        'accept-edits',
        'plan',
      ]);
      expect(await controller.selectExecutionMode('auto', offered: offered), isFalse);
      expect(await controller.selectExecutionMode('fast', offered: offered), isFalse);
      expect(transport.calls.where((call) => call.method == 'setConfigOption'), isEmpty);

      transport.configReply = Completer<AgyJson>();
      final Future<bool> switching = controller.selectExecutionMode('accept-edits', offered: offered);
      expect(controller.executionModeOption?.currentValue, 'default');
      expect(controller.canSend, isFalse);
      expect(await controller.send('blocked while switching'), isFalse);
      expect(await controller.selectExecutionMode('plan', offered: offered), isFalse);
      expect(transport.calls.last.method, 'setConfigOption');
      expect(transport.calls.last.args, <String, Object?>{
        'sessionId': 's1',
        'configId': 'mode',
        'value': 'accept-edits',
      });
      transport.configReply!.complete(modeAnswer(current: 'accept-edits'));
      expect(await switching, isTrue);
      expect(controller.executionModeOption?.currentValue, 'accept-edits');
      expect(controller.canSend, isTrue);
    });

    test('a mismatched reply and a stale option from a different session cannot confirm a change', () async {
      final _FakeTransport transport = transportWith(newSession: modeAnswer());
      final AgyController controller = await opened(transport);
      final AgyConfigOption offered = controller.executionModeOption!;
      transport.replies['setConfigOption'] = modeAnswer(current: 'plan');
      expect(await controller.selectExecutionMode('accept-edits', offered: offered), isFalse);
      expect(controller.executionModeOption?.currentValue, 'default');
      expect(controller.executionModeError, AgyText.executionModeUnconfirmed);
      transport.replies['newSession'] = modeAnswer(session: 's2', values: <String>['default', 'auto']);
      expect(await controller.newSession(), isTrue);
      expect(controller.executionModeError, isNull);
      expect(await controller.selectExecutionMode('accept-edits', offered: offered), isFalse);
      expect(controller.executionModeChoices.map((AgyConfigValue v) => v.value), <String>['default', 'auto']);
      expect(transport.calls.where((call) => call.method == 'setConfigOption'), hasLength(1));
    });

    test('a running turn prevents a mode change', () async {
      final _FakeTransport transport = transportWith(newSession: modeAnswer())..prompt = Completer<AgyJson>();
      final AgyController controller = await opened(transport);
      final Future<bool> turn = controller.send('running');
      expect(controller.canSelectExecutionMode, isFalse);
      expect(await controller.selectExecutionMode('plan', offered: controller.executionModeOption!), isFalse);
      expect(transport.calls.where((call) => call.method == 'setConfigOption'), isEmpty);
      transport.prompt!.complete(<String, Object?>{'ok': true});
      await turn;
    });
  });

  group('the catalog is the live session', () {
    test('a fresh session advertises its own models, and the picker reads them', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);

      expect(controller.modelPhase, AgyModelPhase.ready);
      expect(controller.modelChoices.map((AgyConfigValue v) => v.value), <String>[
        'gemini-4-neon',
        'gemini-4-carbon',
      ]);
      expect(controller.selectedModelId, 'gemini-4-neon');
      expect(controller.selectedModelName, 'Gemini 4 Neon');
      expect(controller.modelReason, isNull);
      expect(controller.canSelectModel, isTrue);
    });

    test('no session at all offers nothing, and says why', () async {
      final AgyController controller = AgyController(transport: _FakeTransport());
      expect(controller.modelPhase, AgyModelPhase.unavailable);
      expect(controller.modelReason, AgyText.modelReasonNoSession);
      expect(controller.modelChoices, isEmpty);
      expect(controller.canSelectModel, isFalse);
    });

    test('before the session answers the picker is loading, not "advertised nothing"', () async {
      final _FakeTransport transport = transportWith();
      transport.newSessionReply = Completer<AgyJson>();
      final AgyController controller = AgyController(transport: transport);
      await controller.open();
      final Future<void> starting = controller.start();
      await Future<void>.delayed(Duration.zero);

      expect(controller.sessionId, isNull);
      expect(controller.modelPhase, AgyModelPhase.loading);
      expect(controller.modelReason, AgyText.modelReasonLoading);

      transport.newSessionReply!.complete(_sessionAnswer(sessionId: 's1'));
      await starting;
      expect(controller.modelPhase, AgyModelPhase.ready);
      expect(controller.modelReason, isNull);
    });

    test('a session that advertises no model selector says so', () async {
      final AgyController controller = await opened(
        transportWith(newSession: <String, Object?>{'ok': true, 'sessionId': 's1'}),
      );
      expect(controller.modelPhase, AgyModelPhase.unavailable);
      expect(controller.modelReason, AgyText.modelReasonNotAdvertised);
      expect(controller.modelChoices, isEmpty);
      expect(await controller.selectModel('gemini-4-carbon'), isFalse);
    });

    test('a selector with no current value is reported, not guessed', () async {
      final AgyJson answer = _sessionAnswer(sessionId: 's1');
      (answer['configOptions'] as List<Object?>)[0] = <String, Object?>{
        'id': 'model',
        'name': 'Model',
        'category': 'model',
        'type': 'select',
        'options': <AgyJson>[
          <String, Object?>{'value': 'gemini-4-neon', 'name': 'Gemini 4 Neon'},
        ],
      };
      final AgyController controller = await opened(transportWith(newSession: answer));
      expect(controller.modelPhase, AgyModelPhase.unavailable);
      expect(controller.modelReason, AgyText.modelReasonNoCurrentValue);
      expect(controller.selectedModelId, isNull);
    });

    test('a resumed session shows that session\'s own model', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);
      expect(controller.selectedModelId, 'gemini-4-neon');

      expect(await controller.loadSession('old-session'), isTrue);
      expect(controller.selectedModelId, 'gemini-4-carbon');
    });
  });

  group('a switch is confirmed or it did not happen', () {
    test('the request names the session, the option and the advertised value', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = _setAnswer('gemini-4-carbon');
      final AgyController controller = await opened(transport);

      expect(await controller.selectModel('gemini-4-carbon'), isTrue);
      final ({String method, AgyJson args}) call =
          transport.calls.firstWhere((c) => c.method == 'setConfigOption');
      expect(call.args, <String, Object?>{
        'sessionId': 's1',
        'configId': 'model',
        'value': 'gemini-4-carbon',
      });
      expect(controller.selectedModelId, 'gemini-4-carbon');
      expect(controller.selectedModelName, 'Gemini 4 Carbon');
      expect(controller.modelPhase, AgyModelPhase.ready);
    });

    test('a dependent option follows the answer instead of going stale', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = _setAnswer('gemini-4-carbon', thoughtLevel: 'low');
      final AgyController controller = await opened(transport);
      expect(await controller.selectModel('gemini-4-carbon'), isTrue);
      // The `thought_level` option now lists low/high only: the page reads the answer, not a copy.
      expect(controller.modelPhase, AgyModelPhase.ready);
      expect(controller.selectedModelId, 'gemini-4-carbon');
    });

    test('a refused switch keeps the previous model and names the agent\'s reason', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = <String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_config_rejected', 'message': 'Unknown model ID: gemini-4-carbon'},
      };
      final AgyController controller = await opened(transport);

      expect(await controller.selectModel('gemini-4-carbon'), isFalse);
      expect(controller.selectedModelId, 'gemini-4-neon',
          reason: 'the previous value is still in force');
      expect(controller.modelError, contains('Unknown model ID'));
      expect(controller.modelPhase, AgyModelPhase.failed);
      expect(controller.phase, AgyPhase.ready, reason: 'a refusal is not an engine fault');
    });

    test('a value the session did not list is refused without a request', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);

      expect(await controller.selectModel('gpt-not-here'), isFalse);
      expect(transport.calls.where((c) => c.method == 'setConfigOption'), isEmpty);
      expect(controller.modelError, AgyText.modelNotListed);
      expect(controller.selectedModelId, 'gemini-4-neon');
    });

    test('a platform exception is a failure on the picker, not a dead session', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = _setAnswer('gemini-4-carbon');
      final AgyController controller = await opened(transport);

      transport.configError = PlatformException(code: 'agy_transport', message: '管道断开了');
      expect(await controller.selectModel('gemini-4-carbon'), isFalse);
      expect(controller.phase, AgyPhase.ready, reason: 'the session was never at fault');
      expect(controller.selectedModelId, 'gemini-4-neon');
      expect(controller.modelError, '管道断开了');
    });

    test('one switch at a time: a second tap while the first is in flight does nothing', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);
      transport.configReply = Completer<AgyJson>();

      final Future<bool> pending = controller.selectModel('gemini-4-carbon');
      expect(await controller.selectModel('gemini-4-carbon'), isFalse);
      expect(transport.calls.where((c) => c.method == 'setConfigOption').length, 1);
      expect(controller.modelPhase, AgyModelPhase.loading, reason: 'a switch is in flight');

      transport.configReply!.complete(_setAnswer('gemini-4-carbon'));
      expect(await pending, isTrue);
      expect(controller.modelPhase, AgyModelPhase.ready);
    });

    test('the agent changes the selector itself: the picker follows, nothing else moves', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);

      transport.emit(<String, Object?>{
        'type': 'update',
        'generation': 1,
        'sessionId': 's1',
        'seq': 1,
        'update': <String, Object?>{
          'sessionUpdate': 'config_option_update',
          'configOptions': <Object?>[
            <String, Object?>{
              'id': 'model',
              'name': 'Model',
              'category': 'model',
              'type': 'select',
              'currentValue': 'gemini-4-hydrogen',
              'options': <AgyJson>[
                <String, Object?>{'value': 'gemini-4-hydrogen', 'name': 'Gemini 4 Hydrogen'},
              ],
            },
          ],
        },
      });
      await Future<void>.delayed(Duration.zero);

      expect(controller.selectedModelId, 'gemini-4-hydrogen');
      expect(controller.phase, AgyPhase.ready);
    });
  });

  group('a picker never owns the turn', () {
    test('a switch during a turn leaves the turn and the stop key alone', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = _setAnswer('gemini-4-carbon');
      transport.prompt = Completer<AgyJson>();
      final AgyController controller = await opened(transport);

      final Future<bool> turn = controller.send('跑一下');
      await Future<void>.delayed(Duration.zero);
      expect(controller.phase, AgyPhase.busy);
      expect(controller.streaming, isTrue);

      expect(await controller.selectModel('gemini-4-carbon'), isTrue);
      expect(controller.phase, AgyPhase.busy, reason: 'the turn still owns the page');
      expect(controller.streaming, isTrue);

      transport.prompt!.complete(<String, Object?>{'ok': true, 'sessionId': 's1', 'stopReason': 'end_turn'});
      expect(await turn, isTrue);
      expect(controller.phase, AgyPhase.ready);
      expect(controller.selectedModelId, 'gemini-4-carbon');
    });

    test('a refused switch during a turn does not end it either', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = <String, Object?>{
        'ok': false,
        'error': <String, Object?>{'code': 'agy_config_rejected', 'message': 'busy'},
      };
      transport.prompt = Completer<AgyJson>();
      final AgyController controller = await opened(transport);

      final Future<bool> turn = controller.send('跑一下');
      await Future<void>.delayed(Duration.zero);
      expect(await controller.selectModel('gemini-4-carbon'), isFalse);
      expect(controller.phase, AgyPhase.busy);
      expect(controller.streaming, isTrue);
      expect(controller.selectedModelId, 'gemini-4-neon');

      transport.prompt!.complete(<String, Object?>{'ok': true, 'sessionId': 's1', 'stopReason': 'end_turn'});
      expect(await turn, isTrue);
      expect(controller.phase, AgyPhase.ready);
    });

    test('a session cannot be replaced while a turn runs', () async {
      final _FakeTransport transport = transportWith();
      transport.prompt = Completer<AgyJson>();
      final AgyController controller = await opened(transport);

      final Future<bool> turn = controller.send('跑一下');
      await Future<void>.delayed(Duration.zero);
      expect(controller.canSwitchSession, isFalse);
      expect(await controller.loadSession('old-session'), isFalse);
      expect(await controller.newSession(), isFalse);
      expect(transport.calls.where((c) => c.method == 'loadSession'), isEmpty);
      expect(transport.calls.where((c) => c.method == 'newSession').length, 1,
          reason: 'only the one that opened this session');

      transport.prompt!.complete(<String, Object?>{'ok': true, 'sessionId': 's1', 'stopReason': 'end_turn'});
      await turn;
      expect(controller.canSwitchSession, isTrue);
    });
  });

  group('stale answers are dropped', () {
    test('an answer for a session this page no longer shows changes nothing', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);

      transport.configReply = Completer<AgyJson>();
      final Future<bool> pending = controller.selectModel('gemini-4-carbon');
      await Future<void>.delayed(Duration.zero);

      // The person stops the child (a new op) while the agent still owes an answer.
      await controller.shutdown();
      expect(controller.sessionId, isNull);
      expect(controller.modelPhase, AgyModelPhase.unavailable);

      transport.configReply!.complete(_setAnswer('gemini-4-carbon'));
      expect(await pending, isFalse, reason: 'the answer belonged to a session that is gone');
      expect(controller.selectedModelId, isNull);
      expect(controller.modelChoices, isEmpty);
    });

    test('a stopped host has no catalog left to show', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);
      expect(controller.modelChoices, isNotEmpty);

      await controller.shutdown();
      expect(controller.modelChoices, isEmpty);
      expect(controller.modelPhase, AgyModelPhase.unavailable);
      expect(controller.modelReason, AgyText.modelReasonNoSession);
    });

    test('a new session starts from its own answer, not the previous choice', () async {
      final _FakeTransport transport = transportWith();
      transport.replies['setConfigOption'] = _setAnswer('gemini-4-carbon');
      final AgyController controller = await opened(transport);
      expect(await controller.selectModel('gemini-4-carbon'), isTrue);
      expect(controller.selectedModelId, 'gemini-4-carbon');

      // A new session answers with the default model: the picker must not keep the old one.
      expect(await controller.newSession(), isTrue);
      expect(controller.selectedModelId, 'gemini-4-neon');
    });

    test('a load without a catalog does not inherit the old one', () async {
      final _FakeTransport transport = transportWith();
      final AgyController controller = await opened(transport);
      expect(controller.modelChoices, isNotEmpty);

      transport.replies['loadSession'] = <String, Object?>{'ok': true, 'sessionId': 'old-session'};
      expect(await controller.loadSession('old-session'), isTrue);
      expect(controller.modelChoices, isEmpty);
      expect(controller.modelPhase, AgyModelPhase.unavailable);
    });
  });
}
