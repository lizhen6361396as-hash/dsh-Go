// SPDX-License-Identifier: AGPL-3.0
// The native side of the readback: `mode` on `dsh/pi`, and `type: mode` events on
// `dsh/pi/events`.
//
// Kept apart from `engine_policy_watch.dart` so the rules stay testable without a
// channel, and so there is exactly one place that knows the channel names.
//
// The mode events have a channel of their own (`dsh/pi/mode`): the stdio stream
// on `dsh/pi/events` belongs to the Pi host, and a second listener on one
// EventChannel would replace the other's sink. Two channels, one sink each, so
// the mode is followed in every state — Pi running or not.
library;

import 'dart:async';

import 'package:flutter/services.dart';

import 'engine_policy_watch.dart';

class NativeEngineModeTransport implements EngineModeTransport {
  NativeEngineModeTransport({
    MethodChannel? methods,
    EventChannel? events,
    this.piOwnsEvents,
  })  : _methods = methods ?? const MethodChannel('dsh/pi'),
        _events = events ?? const EventChannel('dsh/pi/mode');

  final MethodChannel _methods;
  final EventChannel _events;

  /// Kept for callers that still ask; the mode channel is never shared with the
  /// stdio host, so this is always true now.
  final bool Function()? piOwnsEvents;

  @override
  bool get canListen => true;

  @override
  Future<Object?> read() async {
    try {
      return await _methods.invokeMethod<Object?>('mode');
    } on MissingPluginException {
      // A build without the mode channel (or a lifecycle merge that has not
      // landed yet) is **not** "independent": the caller keeps the policy
      // unresolved and refuses dispatch.
      return null;
    } on PlatformException catch (error) {
      throw StateError('mode readback failed: ${error.code} ${error.message ?? ''}');
    }
  }

  @override
  Stream<Object?> events() => _events.receiveBroadcastStream().where((Object? payload) {
        if (payload is! Map) return false;
        return payload['type'] == 'mode';
      });
}
