// SPDX-License-Identifier: AGPL-3.0
// Pi 模式: attachment staging is per conversation, and a draft cannot leak.
//
// What these pin down:
//   * a scope token can never leave the inbox: separators, `..`, newlines,
//     control characters and NUL are all reduced, and an empty result is
//     refused instead of silently becoming a directory name;
//   * two masters (a local Pi and a collaborative one) and two conversations
//     never share a staging directory, so neither can prune the other's files
//     while its run is still reading them;
//   * request ids sort chronologically, which is what lets the native side keep
//     the newest directories and drop only older ones;
//   * the composer's draft slot follows the conversation, so an attachment
//     picked in one conversation cannot appear — or be sent — in another.
//
// The session-level side of the same rule (a refused send stages nothing and
// dispatches nothing) is in `pi_prompt_attachments_test.dart`.
//
// Run inside the app tree: `flutter test test/pi_mode/pi_attachment_isolation_test.dart`
library;

import 'package:dsh_app/pi_core/attachments/pi_attachment.dart';
import 'package:dsh_app/pi_core/attachments/pi_attachment_host.dart';
import 'package:dsh_app/pi_core/chat/pi_session.dart';
import 'package:dsh_app/pi_core/pi_rpc/bridge_transport.dart';
import 'package:dsh_app/pi_core/pi_rpc/fake_pi_server.dart';
import 'package:dsh_app/pi_core/pi_rpc/pi_rpc_client.dart';
import 'package:dsh_app/pi_mode/pi_conversation_store.dart';
import 'package:dsh_app/pi_mode/pi_mode_controller.dart';
import 'package:dsh_app/pi_mode/pi_runtime_handle.dart';
import 'package:dsh_app/pi_mode/pi_stdio_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// A store backend that never touches the platform.
class _MemoryBackend implements PiConversationBackend {
  String? value;

  @override
  Future<String?> read(String key) async => value;

  @override
  Future<void> write(String key, String value) async => this.value = value;

  @override
  Future<void> remove(String key) async => value = null;
}

/// Records the scopes it is asked to clear, and the scopes it stages into.
class _ScopedHost implements PiAttachmentHost {
  final List<String> cleared = <String>[];
  final List<String> staged = <String>[];

  @override
  Future<PiAttachmentLimits> limits() async => PiAttachmentLimits.fallback;

  @override
  Future<PiAttachmentStage> stage(
    PiAttachment attachment, {
    required String scope,
    required String request,
    List<String> activeRequests = const <String>[],
  }) async {
    staged.add('$scope/$request/${attachment.name}');
    return PiAttachmentStage(
      name: attachment.name,
      guestPath: '/root/pi-inbox/$scope/$request/${attachment.name}',
      bytes: attachment.size,
      scope: scope,
      request: request,
    );
  }

  @override
  Future<void> clear(String scope) async => cleared.add(scope);
}

/// A handle whose session is real (an in-memory transport) and whose staging
/// seam is the recorder above.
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

PiModeController _controller({String master = 'local'}) => PiModeController(
  store: PiConversationStore(backend: _MemoryBackend()),
  master: master,
);

void main() {
  group('scope tokens', () {
    test('a token is accepted as-is or refused, never rewritten', () {
      expect(piStrictToken('pi-1759000000000-1'), 'pi-1759000000000-1');
      expect(piStrictToken('req-1759000000000-1'), 'req-1759000000000-1');
      // Refused rather than flattened: flattening aliases two identifiers onto
      // one directory, which is the failure this seam exists to prevent.
      expect(piStrictToken('../../etc/passwd'), isNull);
      expect(piStrictToken('a/b'), isNull);
      expect(piStrictToken('a\nb'), isNull);
      expect(piStrictToken('  ..  '), isNull);
      expect(piStrictToken(''), isNull);
      expect(piStrictToken('\u0000'), isNull);
      expect(piStrictToken('COOP/Team 7'), isNull);
      expect(piStrictToken('x' * 41), isNull);
      expect(piStrictToken('-leading'), isNull);
    });

    test('two masters and two conversations never share a scope', () {
      final String local = piAttachmentScope(master: 'local', conversationId: 'pi-1-1');
      final String coop = piAttachmentScope(master: 'coop/team-7', conversationId: 'pi-1-1');
      final String other = piAttachmentScope(master: 'local', conversationId: 'pi-2-1');
      expect(local, isNot(coop), reason: 'a master switch is a different directory');
      expect(local, isNot(other), reason: 'another conversation is a different directory');
      expect(local, startsWith('pi-1-1-'));
      for (final String scope in <String>[local, coop, other]) {
        expect(scope, isNot(contains('/')));
        expect(piStrictToken(scope), scope, reason: 'the native side must accept it as-is');
        expect(scope.length, lessThanOrEqualTo(piAttachmentTokenChars));
      }
    });

    test('punctuation cannot alias two identifiers onto one directory', () {
      // The old lossy rule mapped both of these to "coop-team-7".
      final String slashed = piAttachmentScope(master: 'coop/team-7', conversationId: 'pi-1-1');
      final String dashed = piAttachmentScope(master: 'coop-team-7', conversationId: 'pi-1-1');
      expect(slashed, isNot(dashed));
      // Nor can two conversations differing only in punctuation.
      final String a = piAttachmentScope(master: 'local', conversationId: 'pi-1-1');
      final String b = piAttachmentScope(master: 'local', conversationId: 'pi-1-2');
      expect(a, isNot(b));
      // Stable across calls, so a conversation finds its files again.
      expect(piAttachmentScope(master: 'local', conversationId: 'pi-1-1'), a);
    });

    test('request ids sort in the order they were made', () {
      final String first = piAttachmentRequest(1759000000000, 1);
      final String second = piAttachmentRequest(1759000000000, 2);
      final String later = piAttachmentRequest(1759000001000, 1);
      expect(<String>[first, second, later], <String>[...<String>[first, second, later]..sort()]);
      expect(piStrictToken(first), first, reason: 'the native side must accept it as-is');
    });
  });

  group('a draft follows its conversation', () {
    test('two controllers, two masters: different ids, draft keys and scopes', () {
      final PiModeController local = _controller();
      final PiModeController coop = _controller(master: 'coop/team-7');
      expect(local.conversationId, isNot(coop.conversationId));
      expect(local.composerDraftKey, isNot(coop.composerDraftKey));
      expect(local.attachmentScope, isNot(coop.attachmentScope));
      // A DSH slot can never collide with a Pi slot.
      expect(local.composerDraftKey, startsWith('pi:'));
      expect(coop.composerDraftKey, startsWith('pi:'));
      expect(local.attachmentScope, isNot(contains('/')));
    });

    test('forgetting a conversation clears only that conversation', () async {
      final _ScopedHost host = _ScopedHost();
      late PiModeController controller;
      controller = PiModeController(
        store: PiConversationStore(backend: _MemoryBackend()),
        connector: ([PiStartCancellation? cancellation]) async {
          final FakePiServer server = FakePiServer(streamScript: <Map<String, dynamic>>[]);
          final PiSession session = await PiSession.connect(
            server,
            attachmentHost: host,
            attachmentScope: controller.attachmentScope,
          );
          return _Handle(session);
        },
      );
      await controller.open();
      final String scope = controller.attachmentScope;
      // v5.3 contract: Pi confirms the fresh session first, and only a
      // confirmed forget takes the staged files with it.
      final bool forgotten = await controller.forgetConversation(controller.conversationId);
      expect(forgotten, isTrue, reason: 'Pi answered the new_session request');
      expect(host.cleared, <String>[scope]);
      expect(host.cleared, isNot(contains(controller.attachmentScope)),
          reason: 'the next conversation keeps its own directory');
      await controller.close();
    });

    test('a refused forget keeps the staged files', () async {
      final _ScopedHost host = _ScopedHost();
      late PiModeController controller;
      controller = PiModeController(
        store: PiConversationStore(backend: _MemoryBackend()),
        connector: ([PiStartCancellation? cancellation]) async {
          // An extension refuses the fresh session: Pi still holds the rows.
          final FakePiServer server = FakePiServer(
            streamScript: <Map<String, dynamic>>[],
            cancelNewSession: true,
          );
          final PiSession session = await PiSession.connect(
            server,
            attachmentHost: host,
            attachmentScope: controller.attachmentScope,
          );
          return _Handle(session);
        },
      );
      await controller.open();
      final bool forgotten = await controller.forgetConversation(controller.conversationId);
      expect(forgotten, isFalse, reason: 'nothing was forgotten');
      expect(host.cleared, isEmpty,
          reason: 'a conversation that still exists keeps the files it staged');
      await controller.close();
    });

    test('a forget with no live Pi clears only that conversation', () async {
      final List<String> cleaned = <String>[];
      // No open(): Pi was never started (or was stopped), so there is no session
      // and therefore no attachment host. The channel-level cleaner answers.
      final PiModeController controller = PiModeController(
        store: PiConversationStore(backend: _MemoryBackend()),
        attachmentCleaner: (String scope) async => cleaned.add(scope),
      );
      final String forgotten = controller.conversationId;
      final String scope = piAttachmentScope(master: PiMaster.local, conversationId: forgotten);
      final bool forgottenOk = await controller.forgetConversation(forgotten);
      expect(forgottenOk, isTrue, reason: 'an offline conversation is deleted locally');
      expect(cleaned, <String>[scope], reason: 'exactly one scope, the forgotten one');
      expect(cleaned, isNot(contains(controller.attachmentScope)),
          reason: 'the next conversation keeps its own directory');
      await controller.close();
    });

    test('a forget of a conversation that is not on screen clears its own scope', () async {
      final _ScopedHost host = _ScopedHost();
      late PiModeController controller;
      controller = PiModeController(
        store: PiConversationStore(backend: _MemoryBackend()),
        connector: ([PiStartCancellation? cancellation]) async {
          final FakePiServer server = FakePiServer(streamScript: <Map<String, dynamic>>[]);
          final PiSession session = await PiSession.connect(
            server,
            attachmentHost: host,
            attachmentScope: controller.attachmentScope,
          );
          return _Handle(session);
        },
      );
      await controller.open();
      final String other = 'pi-1795848056478-3';
      final String otherScope = piAttachmentScope(master: PiMaster.local, conversationId: other);
      expect(otherScope, isNot(controller.attachmentScope));
      final bool ok = await controller.forgetConversation(other);
      expect(ok, isTrue);
      expect(host.cleared, <String>[otherScope],
          reason: 'the forgotten conversation, not the one on screen');
      await controller.close();
    });

    test('forgetting a conversation moves the slot and the staging directory', () async {
      final PiModeController controller = _controller();
      final String firstKey = controller.composerDraftKey;
      final String firstScope = controller.attachmentScope;
      await controller.forgetConversation(controller.conversationId);
      expect(controller.composerDraftKey, isNot(firstKey));
      expect(controller.attachmentScope, isNot(firstScope),
          reason: 'the next conversation must not inherit the old files');
    });
  });
}
