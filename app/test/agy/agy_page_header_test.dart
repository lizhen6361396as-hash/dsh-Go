// The chat page's chrome at the narrowest phone and the largest type.
//
// Two things a screenshot cannot tell you, and a golden would only tell you once:
// a long engine sentence must never push the page's own controls off screen, and
// it must never squeeze the composer. So this file measures:
//
//   1. 320dp with the system text at 1.0 / 1.3 / 1.5 — the strip's keys keep a
//      non-zero rect, stay inside the screen and stay tappable (one is pressed);
//   2. the sentence itself is what gives way (`maxLines` + the strip's height
//      ceiling), not the controls;
//   3. the composer keeps its own height and its top edge: the strip sits above
//      it, never over it, and the transcript is what gives way.
//
// The transcript is seeded with one row on purpose: on an empty page the strip
// shows its keys only (the body draws its own state card), and this file is about
// what a long sentence does to the layout.
//
// Run inside the app tree: `flutter test test/agy/agy_page_header_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/agy/agy_engine_strip.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A phone that needs the person's sign-in: the strip's longest fixed sentence
/// (`AgyText.authBody`) with two keys, which is the worst case for this layout.
class _Host implements AgyTransport {
  _Host(this.status);

  final AgyJson status;
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();

  @override
  Stream<AgyJson> get events => _events.stream;

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(status),
      'diagnostics' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'agentInstalled': true}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async => _events.close();
}

Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

/// [width] × [height] logical pixels, at the system text scale.
void _phone(WidgetTester tester, {required double width, required double height, required double scale}) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
  tester.view.padding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
}

Future<void> _settle(WidgetTester tester) async {
  for (int i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 16));
  }
}

/// The page with one row already in its transcript. The row is added *after* the
/// page attached: attaching a session is allowed to reset the transcript, and on an
/// empty one the strip shows its keys only.
Future<AgyController> _pumpPage(WidgetTester tester, _Host host) async {
  final AgyController agy = AgyController(transport: host);
  await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
  await _settle(tester);
  for (int i = 0; i < 3; i++) {
    agy.transcript.addUser('第 $i 条：看看这张图');
  }
  agy.notifyListeners();
  await _settle(tester);
  return agy;
}

Rect _rectOf(WidgetTester tester, String label) =>
    tester.getRect(find.ancestor(of: find.text(label), matching: find.byType(TextButton)).first);

const Timeout _budget = Timeout(Duration(minutes: 1));

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  for (final (double width, double height, double scale) in <(double, double, double)>[
    (320, 700, 1.0),
    (320, 700, 1.3),
    (320, 700, 1.5),
    (423, 931, 1.0),
  ]) {
    testWidgets('a long engine sentence keeps the controls usable at ${width.toInt()}dp / ${scale}x', (
      WidgetTester tester,
    ) async {
      _phone(tester, width: width, height: height, scale: scale);
      final _Host host = _Host(const <String, Object?>{'ok': true, 'state': 'auth_required'});
      final AgyController agy = await _pumpPage(tester, host);

      expect(tester.takeException(), isNull, reason: 'no overflow at ${width.toInt()}dp / ${scale}x');
      expect(find.byType(AgyEngineBar), findsOneWidget);

      // The sentence itself, by its key (each key's label is its own Text): it is
      // drawn with a line limit, and the strip has a ceiling, so a long
      // explanation cannot grow the block without end.
      final RenderParagraph message = tester.renderObject<RenderParagraph>(
        find.descendant(of: find.byKey(agyEngineMessageKey), matching: find.byType(RichText)).first,
      );
      expect(message.maxLines, 2, reason: 'the text gives way, not the controls');
      expect(
        tester.getRect(find.byType(AgyEngineBar)).height,
        lessThanOrEqualTo(96),
        reason: 'the strip has a height ceiling',
      );

      // Both keys keep a real, on-screen rect.
      final Size screen = tester.view.physicalSize / tester.view.devicePixelRatio;
      for (final String label in <String>[AgyText.retry, AgyText.diagnostics]) {
        final Rect key = _rectOf(tester, label);
        expect(key.width, greaterThan(0), reason: '「$label」 is drawn');
        expect(key.height, greaterThan(0), reason: '「$label」 keeps its target');
        expect(key.left, greaterThanOrEqualTo(0), reason: '「$label」 is inside the screen');
        expect(key.right, lessThanOrEqualTo(screen.width + 0.5), reason: '「$label」 is not pushed off the edge');
      }

      // Reachable, not merely present: the diagnostics key opens its sheet.
      // The page keeps an indicator animating (the locked composer), so this pumps
      // real frames instead of waiting for a settle that never comes.
      await tester.tap(find.descendant(of: find.byType(AgyEngineBar), matching: find.text(AgyText.diagnostics)));
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 32));
      }
      expect(find.textContaining('agentInstalled'), findsOneWidget, reason: 'one tap, and the details are there');
      await tester.tapAt(const Offset(4, 4));
      for (int i = 0; i < 20; i++) {
        await tester.pump(const Duration(milliseconds: 32));
      }

      await tester.pumpWidget(const SizedBox());
    }, timeout: _budget);

    testWidgets('the strip sits above the composer without moving it at ${width.toInt()}dp / ${scale}x', (
      WidgetTester tester,
    ) async {
      _phone(tester, width: width, height: height, scale: scale);

      // Baseline: the same page, healthy — the one state where the strip draws
      // nothing, so every number below is exactly what the strip takes away.
      await _pumpPage(tester, _Host(const <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'}));
      final Rect quietComposer = tester.getRect(find.byType(Composer));
      final Rect quietThread = tester.getRect(find.byKey(agyTranscriptKey));
      await tester.pumpWidget(const SizedBox());
      await tester.pump();

      // The same page with the long sentence on screen.
      await _pumpPage(tester, _Host(const <String, Object?>{'ok': true, 'state': 'auth_required'}));
      final Rect composer = tester.getRect(find.byType(Composer));
      final Rect strip = tester.getRect(find.byType(AgyEngineBar));
      final Rect thread = tester.getRect(find.byKey(agyTranscriptKey));

      // The composer keeps its own box, anchored where it was: the strip takes the
      // room out of the transcript, never out of the thing that sends.
      expect(composer.height, moreOrLessEquals(quietComposer.height, epsilon: 0.5), reason: 'composer keeps its size');
      expect(composer.bottom, moreOrLessEquals(quietComposer.bottom, epsilon: 0.5), reason: 'and its bottom edge');
      expect(strip.bottom, lessThanOrEqualTo(composer.top), reason: 'the strip never overlaps the composer');
      expect(
        composer.top - strip.bottom,
        moreOrLessEquals(AgyEngineBar.gap, epsilon: 0.5),
        reason: 'the 8dp gap really sits between the two boxes',
      );
      // The strip sits *between* the two, and the transcript is what yields:
      // its bottom edge stops at the strip and it still occupies real space.
      expect(strip.height, greaterThan(0), reason: 'the sentence really is on screen');
      expect(thread.height, greaterThan(0), reason: 'the conversation is still drawn');
      expect(thread.bottom, lessThanOrEqualTo(strip.top + 0.5), reason: 'the transcript never runs under the strip');
      expect(
        quietThread.bottom - thread.bottom,
        moreOrLessEquals(strip.height + AgyEngineBar.gap, epsilon: 1),
        reason: 'the room came out of the transcript, not out of the composer',
      );

      await tester.pumpWidget(const SizedBox());
    }, timeout: _budget);
  }
}
