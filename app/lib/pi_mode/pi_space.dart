// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): which space this page is allowed to write into.
//
// v5 made the space follow the delegation policy: `independent` used the legacy
// `local` master, `cooperative` used a second master (`coop`), and an unknown
// policy was read-only. v30 retires that: the 「独立 / 协作」 choice is gone, the
// delegation capability is derived and reported by the native side, and there is
// exactly **one** Pi space.
//
// So this file is now a fixed projection: `PiSpace.legacy()` — master
// `PiMaster.local`, dispatch always allowed, no reason — and nothing in the app
// can move it. [PiSpace.resolve] is kept (and answers the same single space) so
// call sites and tests keep one shape to read, and because "resolve a space from
// a wire value" is what a later, differently-shaped policy would look like.
//
// Consequence, stated on purpose: an unresolved native readback no longer blocks
// a Pi prompt. There is no policy authority left to wait for — the switches are
// about whether an engine runs, not about which history it may write.
library;

import 'pi_conversation_store.dart';

/// The space a [PiModeController] writes into, and whether it may write at all.
class PiSpace {
  const PiSpace({required this.master, this.dispatchAllowed = true, this.reason});

  /// The store/master key the conversations are filed under: `PiMaster.local`,
  /// so the conversations and drafts already on the device keep resolving.
  final String master;

  /// Always true now; kept so a caller can read the answer instead of assuming
  /// it, and so a future restriction has a place to land.
  final bool dispatchAllowed;

  /// Why dispatch is refused, in the person's words; null when allowed.
  final String? reason;

  /// The one space.
  ///
  /// [master] is the **record key** this controller writes under — production
  /// always passes [PiMaster.local]; a test may name its own key to keep two
  /// controllers' rows apart. It is not a second space and buys no second
  /// selection: `PiConversationStore` keeps one selected conversation for the
  /// whole app.
  static PiSpace legacy([String master = PiMaster.local]) => PiSpace(master: master);

  /// Projects the (retired) policy onto a space.
  ///
  /// The arguments are accepted and ignored: there is one space, and a wire
  /// value — recognised, unrecognised or null — cannot move the page off it.
  static PiSpace resolve({required String? policyWire, String? modeWire}) => legacy();

  /// The legacy `pi:local` draft always belongs here now: there is no second
  /// space it could disappear from.
  bool get acceptsLegacyDraft => true;

  /// What a caller can check without reaching into the controller.
  Map<String, Object?> report({
    required String conversationId,
    required int keptConversations,
    String? modeWire,
  }) =>
      <String, Object?>{
        'master': master,
        'dispatchAllowed': dispatchAllowed,
        'reason': reason,
        'conversationId': conversationId,
        'keptConversations': keptConversations,
        'mode': modeWire,
      };

  @override
  bool operator ==(Object other) =>
      other is PiSpace && other.master == master && other.dispatchAllowed == dispatchAllowed;

  @override
  int get hashCode => Object.hash(master, dispatchAllowed);

  @override
  String toString() => 'PiSpace($master, ${dispatchAllowed ? 'dispatch' : 'read-only'})';
}
