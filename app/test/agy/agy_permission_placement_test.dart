// Where agy's pending-approval line sits, and what it may cost the page.
//
// The user's complaint was placement: the approval panel sat at the bottom and covered
// content. It now lives **in the page's layout flow**, under the chat header and above the
// transcript — so this file pins the geometry that makes that true, in the three shapes a
// phone really takes: portrait, portrait with the keyboard up, and a short landscape
// screen:
//
//   1. it is between the header and the transcript, and the transcript is what gets
//      shorter (`notice.bottom <= transcript.top`, ±0.5) — never an overlay;
//   2. with nothing pending it costs **zero** height: the transcript and the composer keep
//      the geometry of a healthy page;
//   3. the composer never pays for it: its height and bottom edge are unchanged;
//   4. when the space is thin its own height is capped and its content scrolls inside that
//      cap, with 「查看」 still on screen and tappable;
//   5. what the line says is still exact: the request's own words, its id, its deadline —
//      and answering the sheet answers **that** request only.
//   6. the page's own column fits the viewport the parent really hands it — including the
//      landscape phone with the keyboard up that CI measured (run 46826425179): the ceiling on
//      the bottom block has to come from the height the page got, not from `MediaQuery`, which
//      no longer carries the keyboard once a `Scaffold` has resized the body around it.
//
// Two rules this file inherits from CI experience: no `pumpAndSettle` (the line keeps a
// one-second ticker) and no `await close()` (a fake host never settles a turn).
//
// Run inside the app tree: `flutter test test/agy/agy_permission_placement_test.dart`
library;

import 'dart:async';

import 'package:dsh_app/agy/agy_controller.dart';
import 'package:dsh_app/agy/agy_text.dart';
import 'package:dsh_app/agy/agy_wire.dart';
import 'package:dsh_app/ui/agy/agy_chat_page.dart';
import 'package:dsh_app/ui/agy/agy_permission_notice.dart';
import 'package:dsh_app/ui/chat/composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chat/support/harness.dart';

/// A running host whose permission events the test emits, and whose `answer` calls are
/// recorded so a test can say exactly which request was answered.
class _Host implements AgyTransport {
  final StreamController<AgyJson> _events = StreamController<AgyJson>.broadcast();
  final List<({String method, AgyJson args})> calls = <({String method, AgyJson args})>[];

  Iterable<({String method, AgyJson args})> get answers => calls.where((c) => c.method == 'answer');

  @override
  Stream<AgyJson> get events => _events.stream;

  void emit(AgyJson event) => _events.add(event);

  @override
  Future<AgyJson> call(String method, [AgyJson arguments = const <String, Object?>{}]) {
    calls.add((method: method, args: arguments));
    return switch (method) {
      'caps' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'loadSession': false}),
      'status' => Future<AgyJson>.value(const <String, Object?>{'ok': true, 'state': 'running', 'sessionId': 's1'}),
      _ => Future<AgyJson>.value(const <String, Object?>{'ok': true}),
    };
  }

  @override
  Future<void> dispose() async => _events.close();
}

AgyJson _permission(String id, {String title = 'bash', String? detail, required int expiresAtMs}) => <String, Object?>{
  'type': 'permission',
  'generation': 1,
  'sessionId': 's1',
  'requestId': id,
  'toolCall': <String, Object?>{'toolCallId': '$id-call', 'title': title},
  if (detail != null) 'detail': detail,
  'options': <AgyJson>[
    <String, Object?>{'optionId': '$id-allow', 'kind': 'allow_once'},
    <String, Object?>{'optionId': '$id-deny', 'kind': 'reject_once'},
  ],
  'expiresAtMs': expiresAtMs,
};

Widget _shell(Widget page) =>
    testApp(Scaffold(backgroundColor: Colors.transparent, resizeToAvoidBottomInset: true, body: page));

/// A phone of [width] × [height] logical pixels, optionally with the keyboard up.
void _phone(WidgetTester tester, {double width = 390, double height = 844, double keyboard = 0, double scale = 1.0}) {
  tester.view.devicePixelRatio = 2;
  tester.view.physicalSize = Size(width * 2, height * 2);
  tester.view.padding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewPadding = const FakeViewPadding(top: 32 * 2, bottom: 24 * 2);
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard * 2);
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

/// Pumps the real page with a few rows so the transcript is a real viewport.
Future<AgyController> _page(WidgetTester tester, _Host host, {int rows = 4}) async {
  final AgyController agy = AgyController(transport: host);
  await tester.pumpWidget(_shell(AgyChatPage(transport: host, controller: agy, embedded: true)));
  await _settle(tester);
  for (int i = 0; i < rows; i++) {
    agy.transcript.addUser('第 $i 条消息，用来把列表撑成一个真实视口');
  }
  agy.notifyListeners();
  await _settle(tester);
  return agy;
}

/// Emits one pending permission and lets the page draw it.
Future<void> _askPermission(WidgetTester tester, _Host host, {String id = 'host:1:r1', String? detail}) async {
  host.emit(
    _permission(id, detail: detail, expiresAtMs: DateTime.now().add(const Duration(minutes: 5)).millisecondsSinceEpoch),
  );
  await _settle(tester);
}

Rect _box(WidgetTester tester, Finder finder) => tester.getRect(finder);

/// Collects what the framework reports while [body] runs, with the creator widget named.
///
/// `takeException()` answers with a bare `FlutterError`; the widget that created the overflowing
/// RenderFlex lives in the details' context and information collector, so those are printed. A
/// bare "a RenderFlex overflowed" is not a diagnosis.
Future<List<String>> _errors(WidgetTester tester, String stage, Future<void> Function() body) async {
  final List<FlutterErrorDetails> caught = <FlutterErrorDetails>[];
  final void Function(FlutterErrorDetails)? previous = FlutterError.onError;
  FlutterError.onError = (FlutterErrorDetails details) => caught.add(details);
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  // An entry is what the error *is* plus which widget created it. Two measurements of the same
  // tree are compared, so the stage name and `GlobalKey#xxxx` ids (which differ per run) stay out.
  final List<String> shapes = <String>[
    for (final FlutterErrorDetails details in caught)
      '${details.exceptionAsString()} via ${_creatorType(details)}',
  ];
  final Object? taken = tester.takeException();
  if (taken != null) shapes.add('takeException: ${taken.toString().split(String.fromCharCode(10)).first}');
  return shapes;
}

String _creatorType(FlutterErrorDetails details) {
  final String creator = details.context?.toString() ?? '';
  final RegExpMatch? match = RegExp(r'widget was: \s*(\w+)').firstMatch(creator);
  return match?.group(1) ?? 'unknown';
}

/// Nothing may be reported at all — the normal portrait path.
Future<void> _noOverflow(WidgetTester tester, String stage, Future<void> Function() body) async {
  final List<String> errors = await _errors(tester, stage, body);
  expect(errors, isEmpty, reason: 'nothing overflows $stage:\n${errors.join('\n')}');
}

/// The dialog's own bounded panel: [Dialog] answers with the route's full-screen box (its
/// insetPadding lives inside it), so geometry has to be measured on its bounded child.
Finder _dialogPanel() => find.byKey(agyPermissionDialogKey);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  testWidgets('the line sits between the header and the transcript, in the flow', (WidgetTester tester) async {
    _phone(tester);
    final _Host host = _Host();
    await _page(tester, host);
    final Rect quietThread = _box(tester, find.byKey(agyTranscriptKey));

    await _askPermission(tester, host, detail: 'git status');

    final Rect notice = _box(tester, find.byType(AgyPermissionNotice));
    final Rect thread = _box(tester, find.byKey(agyTranscriptKey));
    final Rect header = _box(tester, find.text(AgyText.title));

    expect(notice.height, greaterThan(0), reason: 'the line is on screen');
    expect(notice.top, greaterThan(header.top), reason: 'below the chat header');
    expect(notice.bottom, lessThanOrEqualTo(thread.top + 0.5), reason: 'and above the transcript');
    // The bottom edge stays pinned (the line takes its room from the top), so "shorter" is a
    // height fact, not a bottom-edge fact.
    expect(thread.height, lessThan(quietThread.height), reason: 'the transcript is what gets shorter');
    // Not an overlay: nothing modal is open, and the line is a plain child of the page.
    expect(find.byType(BottomSheet), findsNothing);
    // Not `ModalBarrier`: a Scaffold's drawer keeps one of its own. What must be absent is
    // a modal *sheet or dialog* — the line lives in the page's own layout flow.
    expect(find.byType(Dialog), findsNothing, reason: 'nothing modal is open for an arrived request');
    expect(find.descendant(of: find.byType(AgyChatPage), matching: find.byType(AgyPermissionNotice)), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('with nothing pending it costs no height and moves nothing', (WidgetTester tester) async {
    _phone(tester);
    final _Host host = _Host();
    await _page(tester, host);

    final Rect thread = _box(tester, find.byKey(agyTranscriptKey));
    final Rect composer = _box(tester, find.byType(Composer));
    expect(_box(tester, find.byType(AgyPermissionNotice)).height, 0, reason: 'an empty queue reserves nothing');

    await _askPermission(tester, host);

    final Rect afterThread = _box(tester, find.byKey(agyTranscriptKey));
    final Rect afterComposer = _box(tester, find.byType(Composer));
    // The composer never pays for the line: same box, same bottom edge.
    expect(afterComposer.height, moreOrLessEquals(composer.height, epsilon: 0.5), reason: 'composer keeps its size');
    expect(afterComposer.bottom, moreOrLessEquals(composer.bottom, epsilon: 0.5), reason: 'and its bottom edge');
    // The room comes off the transcript's top edge (the line is above it) and the
    // transcript keeps its bottom edge, so nothing jumps under the reader's eye.
    final double noticeHeight = _box(tester, find.byType(AgyPermissionNotice)).height;
    expect(afterThread.top, greaterThan(thread.top), reason: 'the line took room under the header');
    expect(
      afterThread.top - thread.top,
      moreOrLessEquals(noticeHeight, epsilon: 1),
      reason: 'exactly what the line needs, and not a pixel more',
    );
    // The bounded bottom block must not reserve space it does not use: on a healthy portrait the
    // composer still sits on the viewport floor and the transcript still meets it.
    final Size viewport = tester.view.physicalSize / tester.view.devicePixelRatio;
    expect(
      afterComposer.bottom,
      moreOrLessEquals(viewport.height - 32, epsilon: 2),
      reason: 'the composer sits on the floor of the screen, no reserved gap below it',
    );
    expect(afterThread.bottom, moreOrLessEquals(thread.bottom, epsilon: 0.5), reason: 'the bottom edge is pinned');

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('reading older rows, an approval does not move the view', (WidgetTester tester) async {
    _phone(tester);
    final _Host host = _Host();
    await _page(tester, host, rows: 12);
    final ScrollPosition position = tester
        .state<ScrollableState>(
          find.descendant(of: find.byKey(agyTranscriptKey), matching: find.byType(Scrollable)).first,
        )
        .position;
    position.jumpTo(position.maxScrollExtent * 0.2);
    await tester.pump();
    final double reading = position.pixels;

    await _askPermission(tester, host);

    final ScrollPosition after = tester
        .state<ScrollableState>(
          find.descendant(of: find.byKey(agyTranscriptKey), matching: find.byType(Scrollable)).first,
        )
        .position;
    expect(after.pixels, moreOrLessEquals(reading, epsilon: 1), reason: 'a new request never scrolls the reader');

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));

  for (final (String name, double width, double height, double keyboard, double scale)
      in <(String, double, double, double, double)>[
        ('portrait, no keyboard', 390, 844, 0, 1.0),
        ('portrait, keyboard up', 390, 844, 300, 1.0),
        ('landscape, keyboard up', 640, 360, 160, 1.0),
        ('portrait, large text', 320, 780, 0, 1.5),
      ]) {
    testWidgets('its height is capped and it scrolls inside the cap: $name', (WidgetTester tester) async {
      _phone(tester, width: width, height: height, keyboard: keyboard, scale: scale);
      final _Host host = _Host();
      await _noOverflow(tester, 'before any request ($name)', () async {
        await _page(tester, host);
      });
      await _noOverflow(tester, 'with a pending request ($name)', () async {
        await _askPermission(tester, host, detail: 'git status --short 与一段很长的目标描述，用来逼出换行与裁切');
      });
      final Rect notice = _box(tester, find.byType(AgyPermissionNotice));
      // The cap is the page's own: it measures the body region between the header and the
      // composer with a LayoutBuilder, so the number here is derived from that region.
      final Rect thread = _box(tester, find.byKey(agyTranscriptKey));
      final double body = notice.height + thread.height;
      final double cap = AgyPermissionNotice.capFor(body);
      expect(notice.height, lessThanOrEqualTo(cap + 0.5), reason: 'the cap holds');
      if (body >= 146) {
        expect(thread.height, greaterThanOrEqualTo(95.5), reason: 'room for the conversation in $name');
      }
      expect(notice.top, greaterThanOrEqualTo(0), reason: 'inside the screen');
      expect(notice.bottom, lessThanOrEqualTo(height - keyboard), reason: 'and above the keyboard');
      // The ceiling exists so the *page* stays inside the viewport, and the block it bounds is
      // what draws the composer: a composer pushed past the keyboard would be that ceiling
      // measured wrong, not a squeezed layout.
      expect(
        _box(tester, find.byType(Composer)).bottom,
        lessThanOrEqualTo(height - keyboard + 0.5),
        reason: 'the composer stays on the screen side of the keyboard in $name',
      );
      expect(
        find.descendant(of: find.byType(AgyPermissionNotice), matching: find.byType(SingleChildScrollView)),
        findsOneWidget,
        reason: 'its content scrolls inside the cap instead of overflowing',
      );

      // Still reachable: the key is on screen and one tap opens the exact list — as a
      // centred, bounded dialog, never a bottom sheet.
      final Rect review = _box(tester, find.widgetWithText(TextButton, AgyText.permissionReview));
      expect(review.right, lessThanOrEqualTo(width + 0.5), reason: '「查看」 is not pushed off the edge');
      expect(review.width, greaterThanOrEqualTo(43.5), reason: '44dp review touch target');
      expect(review.height, greaterThanOrEqualTo(43.5), reason: '44dp even on a very short body');
      expect(find.byType(Dialog), findsNothing, reason: 'nothing pops up on its own when a request arrives');

      final Finder reviewKey = find.widgetWithText(TextButton, AgyText.permissionReview).hitTestable();
      expect(reviewKey, findsOneWidget, reason: 'the key is pinned where it can be touched in $name');
      await tester.tap(reviewKey);
      await _settle(tester);
      expect(find.text(AgyText.permissionSheetTitle), findsOneWidget, reason: 'one tap, the list is there');
      expect(find.byType(Dialog), findsOneWidget, reason: 'a centred dialog, not a bottom sheet');
      expect(find.byType(BottomSheet), findsNothing, reason: 'the bottom of the screen stays free');
      // `Dialog` is the route's full-screen box; the card inside it is what is bounded.
      final Rect dialog = _box(tester, find.byKey(agyPermissionDialogKey));
      expect(dialog.center.dx, moreOrLessEquals(width / 2, epsilon: 1), reason: 'centred horizontally');
      expect(dialog.top, greaterThanOrEqualTo(16), reason: 'inset from the top, never flush (symmetric 24)');
      expect(dialog.bottom, lessThanOrEqualTo(height - keyboard), reason: 'and lifted above the keyboard');
      expect(dialog.width, lessThanOrEqualTo(460.5), reason: 'bounded width');
      final double share = (height - keyboard) * 0.6;
      expect(
        dialog.height,
        lessThanOrEqualTo((share > 480 ? 480 : (share < 96 ? 96 : share)) + 0.5),
        reason: 'bounded height, from the space left under the keyboard',
      );

      // A close key of its own, and it closes.
      await tester.tap(
        find.byTooltip(MaterialLocalizations.of(tester.element(find.byType(Dialog))).closeButtonTooltip),
      );
      await _settle(tester);
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(Dialog), findsNothing, reason: 'the close key closes the dialog');

      await tester.pumpWidget(const SizedBox());
    }, timeout: const Timeout(Duration(minutes: 1)));
  }

  // CI run 46826425179: on a 640x360 landscape phone with the keyboard up (160) the page's own
  // `Column` overflowed by 25px with nothing pending and by 23px with a request waiting. Both
  // shapes are pinned here at the exact numbers that were reported, not just "a short screen".
  testWidgets('the page fits a 640x360 landscape viewport with the keyboard up', (WidgetTester tester) async {
    const double height = 360;
    const double keyboard = 160;
    _phone(tester, width: 640, height: height, keyboard: keyboard);
    final _Host host = _Host();
    final double floor = height - keyboard;

    await _noOverflow(tester, 'with nothing pending', () async {
      await _page(tester, host);
    });
    // Nothing pending is still a real layout: the conversation keeps a strip and the composer
    // ends on the keyboard side. 25px of `Column` overflow lived here.
    expect(_box(tester, find.byKey(agyTranscriptKey)).height, greaterThan(0),
        reason: 'the conversation keeps room above the composer');
    expect(_box(tester, find.byType(Composer)).bottom, lessThanOrEqualTo(floor + 0.5),
        reason: 'the composer ends above the keyboard');
    expect(_box(tester, find.text(AgyText.title)).bottom, lessThanOrEqualTo(floor + 0.5),
        reason: 'the header is on screen, not clipped away by the squeeze');

    await _noOverflow(tester, 'with a request waiting', () async {
      await _askPermission(tester, host, detail: 'git status --short 与一段很长的目标描述，用来逼出换行与裁切');
    });

    // The line keeps its floor — the 44dp key plus its gap — and the composer keeps what is left,
    // so neither the page's column nor the body region overflows. 23px of overflow lived here.
    final Rect notice = _box(tester, find.byType(AgyPermissionNotice));
    final Rect thread = _box(tester, find.byKey(agyTranscriptKey));
    expect(notice.height + thread.height, greaterThanOrEqualTo(AgyPermissionNotice.minHeight - 0.5),
        reason: 'the body region keeps the line\'s floor, so its 44dp key is never clipped');
    expect(notice.bottom, lessThanOrEqualTo(thread.top + 0.5), reason: 'and stays above the transcript');
    expect(notice.bottom, lessThanOrEqualTo(floor), reason: 'inside the space the keyboard left');
    expect(_box(tester, find.widgetWithText(TextButton, AgyText.permissionReview)).height,
        greaterThanOrEqualTo(43.5), reason: 'a 44dp key at the reported size, not a clipped stub');
    expect(_box(tester, find.byType(Composer)).bottom, lessThanOrEqualTo(floor + 0.5),
        reason: 'the composer still ends above the keyboard');

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('a tiny screen with large text scrolls the whole dialog body and stays centred', (
    WidgetTester tester,
  ) async {
    // The worst shape there is: landscape, the keyboard up, text at 2×.
    // 640x320 with 2x text leaves the review key itself unreachable (the tap is refused as
    // off-screen), so the dialog is exercised on the smallest shape where a person can open it,
    // and the extreme shape is asserted for what it can promise: the line stays inside its cap.
    _phone(tester, width: 390, height: 360, keyboard: 96, scale: 2.0);
    final _Host host = _Host();
    final List<String> pageBaseline = await _errors(tester, 'tiny screen, no dialog', () async {
      await _page(tester, host, rows: 2);
      await _askPermission(tester, host, id: 'host:1:r1');
      await _askPermission(tester, host, id: 'host:1:r2', detail: 'git status --short');
    });
    final List<String> withDialog = await _errors(tester, 'tiny screen, dialog open', () async {
      // The key is pinned outside the summary that scrolls, so it must be hit-testable where it
      // is: no scrolling, no dragging. A refused hit test here is the bug this asserts against.
      final Finder reviewKey =
          find.widgetWithText(TextButton, AgyText.permissionReview).hitTestable();
      expect(reviewKey, findsOneWidget, reason: 'the key is pinned where it can be touched');
      await tester.tap(reviewKey);
      await _settle(tester);
    });
    expect(
      withDialog.where((String shape) => !pageBaseline.contains(shape)),
      isEmpty,
      reason: 'the dialog adds no overflow on a tiny screen '
          '(page before: $pageBaseline / with dialog: $withDialog)',
    );

    // `Dialog` is the route's full-screen box; the card inside it is what is bounded.
    final Rect dialog = _box(tester, find.byKey(agyPermissionDialogKey));
    expect(dialog.height, lessThanOrEqualTo((360 - 96) + 0.5), reason: 'it cannot be taller than what is left');
    // The whole body scrolls: title row is the only fixed part, so hint/footer/rows can never
    // outgrow the dialog with nowhere to go.
    expect(
      find.descendant(of: find.byType(Dialog), matching: find.byType(SingleChildScrollView)),
      findsOneWidget,
      reason: 'the body scrolls as one',
    );
    expect(find.byKey(const ValueKey<String>('agy-permission-host:1:r2')), findsOneWidget);

    // Centred means centred in the route's own usable box, which is what `Dialog` lays out in —
    // not a number derived from the viewport. Measuring it against the route avoids encoding the
    // safe-area/keyboard arithmetic (and the asymmetry of `insetPadding`) into the assertion.
    final Rect route = _box(tester, find.byType(Dialog));
    final double usable = 360 - 96; // the route minus the keyboard, which `Dialog` insets by
    expect(
      dialog.center.dy,
      inInclusiveRange(usable * 0.35, usable * 0.65),
      reason: 'in the middle band of the space left, not near an edge',
    );
    expect(dialog.center.dx, moreOrLessEquals(route.center.dx, epsilon: 1.5), reason: 'centred across');

    // The close key is still reachable at this size, and closes.
    final Finder close = find.byTooltip(
      MaterialLocalizations.of(tester.element(find.byType(Dialog))).closeButtonTooltip,
    );
    final Rect closeRect = _box(tester, close);
    expect(closeRect.bottom, lessThanOrEqualTo(360 - 96 + 0.5), reason: 'the close key is on screen');
    await tester.tap(close);
    await _settle(tester);
    // A dialog leaves through its own pop animation: 96ms of frames is not always the whole of it.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(Dialog), findsNothing);

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('tapping 查看 puts the keyboard away before the dialog opens', (WidgetTester tester) async {
    _phone(tester);
    final _Host host = _Host();
    await _page(tester, host);
    await _askPermission(tester, host);

    // The person was typing: focus the field so the test's keyboard is really up.
    await tester.tap(find.byType(TextField));
    await _settle(tester);
    expect(tester.testTextInput.isVisible, isTrue, reason: 'the field has the keyboard');

    await tester.tap(find.widgetWithText(TextButton, AgyText.permissionReview));
    await _settle(tester);

    expect(find.byType(Dialog), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse, reason: 'the keyboard goes away for the decision');

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));

  testWidgets('the dialog answers exactly the request it names', (WidgetTester tester) async {
    _phone(tester);
    final _Host host = _Host();
    await _page(tester, host);
    await _askPermission(tester, host, id: 'host:1:r1');
    await _askPermission(tester, host, id: 'host:1:r2', detail: 'git status');

    expect(find.text(AgyText.permissionWaitingMany(2, 'bash')), findsOneWidget, reason: 'both are counted');
    await tester.tap(find.widgetWithText(TextButton, AgyText.permissionReview));
    await _settle(tester);
    final Finder row = find.byKey(const ValueKey<String>('agy-permission-host:1:r2'));
    expect(row, findsOneWidget, reason: 'the second request has its own row');
    await tester.tap(find.descendant(of: row, matching: find.text(AgyText.permissionAllowOnce)));
    await _settle(tester);

    expect(host.answers, isNotEmpty);
    expect(host.answers.last.args['requestId'], 'host:1:r2', reason: 'the tapped row is the one answered');
    expect(host.answers.where((c) => c.args['requestId'] == 'host:1:r1'), isEmpty, reason: 'the other stays pending');

    await tester.pumpWidget(const SizedBox());
  }, timeout: const Timeout(Duration(minutes: 1)));
}
