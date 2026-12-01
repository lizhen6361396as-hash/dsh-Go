// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: one space, and the v29 cooperative space merged into it.
//
// v29 scoped Pi's conversations by the delegation policy (`local` vs `coop`) and
// re-keyed the page on a policy switch. v30 retires the policy: there is one
// space, the delegation capability is derived by the native side, and a device
// that used the cooperative space gets its rows **merged** into `local` instead
// of losing them.
//
// What these pin down:
//   * `PiSpace` answers the one space for every wire value — including null and
//     nonsense — and never blocks a dispatch;
//   * the v4 draft slot is always accepted (there is no second space it could
//     vanish into);
//   * a controller over a v29 document shows the merged conversation, and the
//     selection is the one that was touched last;
//   * a restart lands on the same conversation (nothing is re-keyed);
//   * two controllers keep their own conversation ids, draft slots and staging
//     scopes.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_policy_space_test.dart`
library;

import 'dart:async';
import 'dart:convert';

import 'package:dsh_app/pi_core/attachments/pi_attachment.dart';
import 'package:dsh_app/pi_core/attachments/pi_attachment_host.dart';
import 'package:dsh_app/pi_core/chat/chat_models.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_space.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// One backend for every "restart" in a test.
class _Backend implements PiConversationBackend {
  final Map<String, String> rows = <String, String>{};
  @override
  Future<String?> read(String key) async => rows[key];
  @override
  Future<void> write(String key, String value) async => rows[key] = value;
  @override
  Future<void> remove(String key) async => rows.remove(key);
}

class _NoAttachments implements PiAttachmentHost {
  @override
  Future<PiAttachmentLimits> limits() async => PiAttachmentLimits.fallback;
  @override
  Future<PiAttachmentStage> stage(
    PiAttachment attachment, {
    required String scope,
    required String request,
    List<String> activeRequests = const <String>[],
  }) async =>
      PiAttachmentStage(
        name: attachment.name,
        guestPath: '/root/pi-inbox/$scope/$request/${attachment.name}',
        bytes: attachment.size,
        scope: scope,
        request: request,
      );
  @override
  Future<void> clear(String scope) async {}
}

class _Handle implements PiRuntimeHandle {
  _Handle(this.session);
  @override
  final PiSession session;
  @override
  Stream<PiProcessExit> get exits => const Stream<PiProcessExit>.empty();
  @override
  Stream<PiBridgeFault> get faults => const Stream<PiBridgeFault>.empty();
  @override
  bool get degraded => false;
  @override
  PiBridgeFault? get fault => null;
  @override
  PiStdioStatus get status => const PiStdioStatus(state: PiStdioProtocol.stateRunning);
  @override
  List<String> get notes => const <String>[];
  @override
  Future<void> shutdown() async {}
}

/// A controller over [backend], optionally with a fake Pi that answers.
PiModeController _controller(_Backend backend, {bool withPi = false}) {
  late PiModeController controller;
  controller = PiModeController(
    store: PiConversationStore(backend: backend),
    connector: withPi
        ? ([PiStartCancellation? cancellation]) async {
            final FakePiServer server = FakePiServer(streamScript: <Map<String, dynamic>>[]);
            final PiSession session = await PiSession.connect(
              server,
              attachmentHost: _NoAttachments(),
              attachmentScope: controller.attachmentScope,
            );
            return _Handle(session);
          }
        : null,
  );
  return controller;
}

/// The user rows on screen, in order.
List<String> _texts(PiModeController controller) => <String>[
      for (final ChatItem item in controller.transcript.items)
        if (item is UserMessageItem) item.text,
    ];

/// What v29 wrote when the cooperative policy was on.
String _v29Document({required int localAt, required int coopAt}) => jsonEncode(<String, Object?>{
  'v': 1,
  'selected': <String, Object?>{PiMaster.local: 'pi-local-1', PiMaster.cooperative: 'pi-coop-1'},
  'conversations': <String, Object?>{
    'local/pi-local-1': <String, Object?>{
      'at': localAt,
      'items': <Object?>[
        <String, Object?>{'t': 'u', 'id': 'u-1', 'text': 'local row'},
      ],
    },
    'coop/pi-coop-1': <String, Object?>{
      'at': coopAt,
      'items': <Object?>[
        <String, Object?>{'t': 'u', 'id': 'u-2', 'text': 'coop row'},
      ],
    },
  },
});

void main() {
  group('the projection', () {
    test('every wire value lands on the one space', () {
      for (final String? wire in <String?>[null, '', '   ', 'independent', 'cooperative', 'COOPERATIVE', 'nonsense']) {
        final PiSpace space = PiSpace.resolve(policyWire: wire);
        expect(space.master, PiMaster.local, reason: 'wire: $wire');
        expect(space.dispatchAllowed, isTrue, reason: 'nothing blocks a dispatch any more: $wire');
        expect(space.reason, isNull, reason: 'wire: $wire');
        expect(space.acceptsLegacyDraft, isTrue, reason: 'one space owns the v4 slot: $wire');
      }
    });

    test('an explicit master is the only thing that moves the key', () {
      expect(PiSpace.legacy().master, PiMaster.local);
      expect(PiSpace.legacy('coop/team-7').master, 'coop/team-7');
      expect(PiSpace.legacy() == PiSpace.resolve(policyWire: 'cooperative'), isTrue);
    });

    test('the report names the one space', () {
      final Map<String, Object?> report = PiSpace.legacy().report(
        conversationId: 'pi-1-1',
        keptConversations: 2,
      );
      expect(report['master'], PiMaster.local);
      expect(report['dispatchAllowed'], isTrue);
      expect(report['conversationId'], 'pi-1-1');
      expect(report['keptConversations'], 2);
    });
  });

  group('the merged space', () {
    test('a controller restores the conversation that was touched last', () async {
      // The document v29 wrote is what the controller's store reads.
      final _Backend backend = _Backend()
        ..rows[PiConversationStore.preferenceKey] = _v29Document(localAt: 1000, coopAt: 5000);
      final PiModeController controller = _controller(backend);
      await controller.restoreConversations();
      expect(controller.master, PiMaster.local);
      expect(_texts(controller), <String>['coop row'], reason: 'the newer selection is the one on screen');
      expect(controller.conversationId, 'pi-coop-1');
      expect(controller.conversations.map((PiConversationRecord r) => r.sessionId).toSet(),
          <String>{'pi-local-1', 'pi-coop-1'}, reason: 'both old conversations are in the one space');
      await controller.close();
    });

    test('the local selection wins when it is the newer one', () async {
      final _Backend backend = _Backend()
        ..rows[PiConversationStore.preferenceKey] = _v29Document(localAt: 9000, coopAt: 5000);
      final PiModeController controller = _controller(backend);
      await controller.restoreConversations();
      expect(_texts(controller), <String>['local row']);
      expect(controller.conversationId, 'pi-local-1');
      await controller.close();
    });

    test('a restart lands on the same conversation: nothing is re-keyed', () async {
      final _Backend backend = _Backend()
        ..rows[PiConversationStore.preferenceKey] = _v29Document(localAt: 1000, coopAt: 5000);
      final PiModeController first = _controller(backend);
      await first.restoreConversations();
      final String id = first.conversationId;
      await first.close();

      final PiModeController again = _controller(backend);
      await again.restoreConversations();
      expect(again.conversationId, id);
      expect(_texts(again), <String>['coop row']);
      await again.close();
    });
  });

  group('isolation that is still real', () {
    test('two controllers keep their own conversation, draft slot and scope', () async {
      final _Backend backend = _Backend();
      final PiModeController one = _controller(backend);
      final PiModeController two = _controller(backend);
      expect(one.conversationId, isNot(two.conversationId));
      expect(one.composerDraftKey, isNot(two.composerDraftKey));
      expect(one.attachmentScope, isNot(two.attachmentScope));
      expect(one.composerDraftKey, startsWith('pi:'));
      expect(one.attachmentScope, isNot(contains('/')));
      await one.close();
      await two.close();
    });
  });

  group('a live turn', () {
    test('lands in the one space and is still there after a restart', () async {
      final _Backend backend = _Backend();
      final PiModeController controller = _controller(backend, withPi: true);
      await controller.open();
      expect(await controller.send('问题'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await controller.close();

      final PiModeController again = _controller(backend);
      await again.restoreConversations();
      expect(_texts(again), contains('问题'));
      expect(again.conversations, hasLength(1), reason: 'one space, one conversation');
      await again.close();
    });
  });
}
