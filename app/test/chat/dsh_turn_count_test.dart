// SPDX-License-Identifier: AGPL-3.0
// One DSH turn, one turn token — the normal-turn counter the native side keeps
// for delegation.
//
// The native side opens a turn per `turn {active: true}` and refuses a
// delegation outside one. v30 shipped a leak here: every delivery opened a *new*
// token (a steer that joined a running turn included), while the close path only
// ever closed the newest one, so the native counter went up and never came back
// down — after which every engine switch was refused as `engine_busy`.
//
// What these pin down:
//   * several deliveries inside one turn open exactly one turn, and the turn's
//     end closes exactly that one;
//   * a replayed request id (the same text sent again under the id the Host
//     already saw) does not open a second turn;
//   * two turns open and close twice;
//   * a rejected delivery closes the turn it opened, and a rejected steer does
//     not close the turn that is still streaming.
//
// Run inside the app tree: `flutter test test/chat/dsh_turn_count_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/runtime/runtime_bridge.dart';
import 'package:dsh_app/runtime/runtime_state.dart';
import 'package:dsh_app/state/chat_state.dart';
import 'package:dsh_app/state/connection_state.dart';
import 'package:dsh_app/state/dsh_scope_ownership.dart';
import 'package:dsh_app/state/hosts_state.dart';
import 'package:dsh_app/state/phone_state.dart';
import 'package:dsh_app/state/settings_state.dart';
import 'package:dsh_app/state/voice_settings.dart';
import 'package:dsh_app/usage/usage_stats.dart';
import 'package:dsh_client/dsh_client.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _session = 's-turn';

/// The `turn` calls the controller made on `dsh/pi`, as `(active, token)`.
class _TurnCalls {
  final List<({bool active, String token, String? engine})> calls =
      <({bool active, String token, String? engine})>[];

  void clear() => calls.clear();

  int get opens => calls.where((c) => c.active).length;
  int get closes => calls.where((c) => !c.active).length;
}

final _TurnCalls turnCalls = _TurnCalls();

class _PeerTable extends Notifier<Map<HostRef, _Peer>> {
  _PeerTable(this.initial);
  final Map<HostRef, _Peer> initial;
  @override
  Map<HostRef, _Peer> build() => initial;
}

final _peers = NotifierProvider<_PeerTable, Map<HostRef, _Peer>>(() => _PeerTable(const {}));

/// An in-memory transport: RPC results and mux frames, with the real client,
/// watch and `ChatController` on top.
class _Carrier extends DshCarrier {
  final List<(String, Map<String, Object?>)> calls = <(String, Map<String, Object?>)>[];
  final List<_Link> links = <_Link>[];
  final List<(_Link, String)> follows = <(_Link, String)>[];
  Object? promptError;
  int seq = -1;

  List<Map<String, Object?>> argsOf(String endpoint) => <Map<String, Object?>>[
        for (final (String name, Map<String, Object?> args) in calls)
          if (name == endpoint) args,
      ];

  @override
  String get kind => 'fixture';
  @override
  DshTracer? get tracer => null;

  @override
  Future<RpcResult> call(String endpoint, Map<String, Object?> args, {Duration? timeout}) async {
    calls.add((endpoint, args));
    if (endpoint == 'session/prompt') {
      if (promptError case final Object error?) {
        if (error is DshRemoteException) return RpcError(error);
        throw error;
      }
    }
    // Everything else (queue updates, projections, …) is accepted silently: this
    // file is about the turn token, not about the payload.
    return const RpcOk(null);
  }

  @override
  Future<DshMuxLink> openLink(MuxOptions options) async {
    final _Link link = _Link(this);
    links.add(link);
    return link;
  }

  /// Pushes one session-log event, the way the Host's follow stream would.
  void emit(String type, Map<String, Object?> data) {
    final (_Link link, String id) = follows.last;
    link.item(id, <String, Object?>{
      'type': 'event',
      'event': <String, Object?>{'seq': ++seq, 'time': 1800000000000 + seq, 'type': type, 'data': data},
    });
  }

  @override
  Future<void> close() async {}
}

class _Link implements DshMuxLink {
  _Link(this.carrier);
  final _Carrier carrier;
  late DshMuxFrameHandler _onFrame;
  late DshMuxLossHandler _onLost;
  String? _eventsId;
  final Set<String> cancelled = <String>{};
  bool closed = false;

  void item(String id, Object? value) {
    if (!closed && !cancelled.contains(id)) _onFrame(<String, Object?>{'type': 'item', 'streamId': id, 'value': value});
  }

  @override
  void start({required DshMuxFrameHandler onFrame, required DshMuxLossHandler onLost}) {
    _onFrame = onFrame;
    _onLost = onLost;
  }

  @override
  void open(String streamId, String endpoint, Map<String, Object?> payload) {
    if (endpoint == r'$events') {
      _eventsId = streamId;
      scheduleMicrotask(
        () => item(_eventsId!, <String, Object?>{
          'type': 'ready',
          'clientId': 'fixture',
          'host': <String, Object?>{'home': '/root'},
        }),
      );
      return;
    }
    if (endpoint != 'session/follow') throw StateError('unexpected fixture stream $endpoint');
    carrier.follows.add((this, streamId));
    scheduleMicrotask(
      () => item(streamId, <String, Object?>{
        'type': 'snapshot',
        'header': <String, Object?>{'version': 4, 'id': _session, 'createdAt': 1800000000000, 'cwd': '/root'},
        'cursor': -1,
        'records': <Object?>[],
        'hasMore': false,
        'projections': <String, Object?>{'asOfSeq': -1, 'values': <String, Object?>{}},
      }),
    );
  }

  @override
  void cancel(String streamId) => cancelled.add(streamId);
  @override
  void sendItem(String streamId, Object? value) => throw StateError('no uplink in fixture');
  @override
  void endUplink(String streamId) => throw StateError('no uplink in fixture');
  @override
  Future<void> close(int code, String reason) async => closed = true;
}

class _Peer {
  _Peer(this.host) {
    client = DshClient.withCarrier(carrier, muxOptions: const MuxOptions(autoReconnect: false));
  }
  final HostRef host;
  final _Carrier carrier = _Carrier();
  late final DshClient client;
  HostConnection get connection => HostConnection(client: client, isLocal: true);
}

class _Runtime extends LocalRuntimeController {
  @override
  LocalRuntimeState build() => const LocalRuntimeState(loaded: true);
}

class _Settings extends SettingsController {
  @override
  AppSettings build() => const AppSettings(loaded: true);
}

class _Bridge extends RuntimeBridge {
  @override
  Stream<RuntimeEvent> get events => const Stream.empty();
  @override
  Future<List<String>> logs({int lines = 500}) async => const [];
  @override
  Future<RuntimeLogSnapshot> logSnapshot({int lines = 300}) async => const RuntimeLogSnapshot([], 0);
}

class _Phone extends PhoneChannel {
  @override
  Future<PhoneStatus> status() async => const PhoneStatus.notReady();
}

class _Voice extends VoiceSettingsController {
  @override
  VoiceMode build() => VoiceMode.auto;
  @override
  Future<VoiceMode> ready() async => VoiceMode.auto;
}

/// A scope index store that is always empty and always works: these tests are
/// about the turn token, not about ownership persistence.
class _MemoryScopeStore implements DshScopeStore {
  @override
  Future<String?> read() async => null;
  @override
  Future<bool> write(String raw) async => true;
}

class _Usage extends UsageStatsController {
  @override
  UsageStatsState build() => const UsageStatsState(loaded: true, enabled: false);
  @override
  void count(UsageCount count) {}
}

class _Harness {
  _Harness(this.container, this.peers);

  final ProviderContainer container;
  final Map<HostRef, _Peer> peers;

  ChatController get chat => container.read(chatProvider(_session).notifier);
  ChatState get state => container.read(chatProvider(_session));
  _Carrier get carrier => peers[HostRef.local]!.carrier;

  static Future<_Harness> start(WidgetTester tester) async {
    final Map<HostRef, _Peer> peers = <HostRef, _Peer>{HostRef.local: _Peer(HostRef.local)};
    for (final _Peer peer in peers.values) {
      await peer.client.mux.ready();
    }
    final ProviderContainer container = ProviderContainer(
      overrides: [
        _peers.overrideWith(() => _PeerTable(peers)),
        activeConnectionProvider.overrideWith((ref) => AsyncData<HostConnection?>(ref.watch(_peers)[ref.watch(activeHostProvider)]?.connection)),
        // The send path asks the scope gate first, and v30's gate is fail-closed
        // until the native readback resolves. Nothing here starts the engine
        // bootstrap, so the harness says what the phone would: the one space is
        // in force, and the index is empty but trusted.
        dshPolicyWireProvider.overrideWithValue('independent'),
        dshScopeStoreProvider.overrideWithValue(_MemoryScopeStore()),
        localRuntimeProvider.overrideWith(_Runtime.new),
        settingsProvider.overrideWith(_Settings.new),
        runtimeBridgeProvider.overrideWithValue(_Bridge()),
        phoneChannelProvider.overrideWithValue(_Phone()),
        voiceSettingsProvider.overrideWith(_Voice.new),
        usageStatsProvider.overrideWith(_Usage.new),
      ],
    );
    final _Harness h = _Harness(container, peers);
    // The index is read once, at launch; a `send` before that would be refused
    // with 「对话归属索引读不出来」 — which is the product's fail-closed, not a
    // fixture detail.
    await container.read(dshScopeIndexProvider.notifier).ensureReady();
    container.read(activeHostProvider.notifier).select(HostRef.local);
    container.listen(chatProvider(_session), (_, _) {});
    addTearDown(h.close);
    await h.flush(tester);
    expect(h.carrier.follows, hasLength(1), reason: 'the conversation is followed');
    expect(h.state.controlReady, isTrue);
    return h;
  }

  Future<void> flush(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 40));
  }

  void close() {
    container.dispose();
    for (final _Peer peer in peers.values) {
      unawaited(peer.client.close());
    }
  }
}

void main() {
  // The messenger is read while `main` builds the fixtures, before any test body
  // runs: without this the whole file fails to load with
  // 「Binding has not yet been initialized」.
  TestWidgetsFlutterBinding.ensureInitialized();
  const MethodChannel channel = MethodChannel('dsh/pi');
  final TestDefaultBinaryMessenger messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    turnCalls.clear();
    messenger.setMockMethodCallHandler(channel, (MethodCall call) async {
      if (call.method != 'turn') return null;
      final Map<Object?, Object?> args = (call.arguments as Map).cast<Object?, Object?>();
      turnCalls.calls.add((
        active: args['active'] == true,
        token: '${args['turn']}',
        engine: args['engine'] as String?,
      ));
      return <String, Object?>{'busy': false, 'turn': args['turn']};
    });
  });

  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
  });

  testWidgets('two deliveries in one turn open one turn, and its end closes it', (WidgetTester tester) async {
    final _Harness h = await _Harness.start(tester);

    expect(await h.chat.send('第一条'), isTrue);
    expect(turnCalls.opens, 1, reason: 'the first delivery opens the turn');
    expect(turnCalls.calls.single.engine, 'dsh', reason: 'the turn names the DSH engine');
    expect(h.chat.openTurnCount, 1);

    // A second delivery with no turn end in between joins the same turn (this is
    // the steer path: the page is still generating).
    h.carrier.emit('turn/start', <String, Object?>{'turn': 1});
    await h.flush(tester);
    expect(h.state.running, isTrue);
    expect(await h.chat.send('第二条'), isTrue);
    expect(turnCalls.opens, 1, reason: 'a steer reuses the open turn instead of opening a second one');
    expect(h.chat.openTurnCount, 1);

    // The turn ends: exactly one close, and nothing is left open.
    h.carrier.emit('turn/end', <String, Object?>{'turn': 1, 'reason': 'completed'});
    await h.flush(tester);
    expect(turnCalls.closes, 1, reason: 'one settle closes one turn token');
    expect(h.chat.openTurnCount, 0);
    expect(h.state.running, isFalse);
  });

  testWidgets('replaying the same request id does not open a second turn', (WidgetTester tester) async {
    final _Harness h = await _Harness.start(tester);

    expect(await h.chat.send('要发的话'), isTrue);
    expect(turnCalls.opens, 1);
    // The Host already saw this request id: sending it again is the same prompt
    // arriving, not a new turn.
    expect(await h.chat.send('要发的话', originalRequestId: 'r-1'), isTrue);
    expect(turnCalls.opens, 1, reason: 'a replayed request id stays inside the open turn');
    expect(h.chat.openTurnCount, 1);
  });

  testWidgets('two turns open and close twice', (WidgetTester tester) async {
    final _Harness h = await _Harness.start(tester);

    expect(await h.chat.send('第一轮'), isTrue);
    h.carrier.emit('turn/start', <String, Object?>{'turn': 1});
    await h.flush(tester);
    h.carrier.emit('turn/end', <String, Object?>{'turn': 1, 'reason': 'completed'});
    await h.flush(tester);
    expect(h.chat.openTurnCount, 0);

    expect(await h.chat.send('第二轮'), isTrue);
    h.carrier.emit('turn/start', <String, Object?>{'turn': 2});
    await h.flush(tester);
    h.carrier.emit('turn/end', <String, Object?>{'turn': 2, 'reason': 'completed'});
    await h.flush(tester);

    expect(turnCalls.opens, 2, reason: 'each turn opens once');
    expect(turnCalls.closes, 2, reason: 'and each closes once');
    // A turn's open and close name the **same** token — two turns, two tokens.
    // (Asking for four would demand a close that points at another turn, which is
    // the leak this file exists to prevent.)
    final Set<String> opened = <String>{
      for (final ({bool active, String token, String? engine}) call in turnCalls.calls)
        if (call.active) call.token,
    };
    final Set<String> closed = <String>{
      for (final ({bool active, String token, String? engine}) call in turnCalls.calls)
        if (!call.active) call.token,
    };
    expect(opened, hasLength(2), reason: 'two turns, two tokens — a replay cannot re-open an old one');
    expect(closed, opened, reason: 'each close names the turn it opened, never another');
    expect(h.chat.openTurnCount, 0);
  });

  testWidgets('a rejected delivery closes the turn it opened', (WidgetTester tester) async {
    final _Harness h = await _Harness.start(tester);
    h.carrier.promptError = const DshRemoteException('session/writer-held', 'held', <String, Object?>{});

    expect(await h.chat.send('发不出去'), isFalse);
    expect(turnCalls.opens, 1);
    expect(turnCalls.closes, 1, reason: 'a rejected delivery is not a turn');
    expect(h.chat.openTurnCount, 0);
  });

  testWidgets('a rejected steer leaves the running turn open', (WidgetTester tester) async {
    final _Harness h = await _Harness.start(tester);
    expect(await h.chat.send('第一条'), isTrue);
    h.carrier.emit('turn/start', <String, Object?>{'turn': 1});
    await h.flush(tester);
    expect(h.state.running, isTrue);

    h.carrier.promptError = const DshRemoteException('session/writer-held', 'held', <String, Object?>{});
    expect(await h.chat.send('插一句'), isFalse);
    expect(turnCalls.opens, 1, reason: 'the steer did not open a turn of its own');
    expect(turnCalls.closes, 0, reason: 'and its rejection must not close the answer still being written');
    expect(h.chat.openTurnCount, 1);

    // The turn still ends normally, once.
    h.carrier.emit('turn/end', <String, Object?>{'turn': 1, 'reason': 'completed'});
    await h.flush(tester);
    expect(turnCalls.closes, 1);
    expect(h.chat.openTurnCount, 0);
  });
}
