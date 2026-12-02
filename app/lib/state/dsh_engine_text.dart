// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// The engine surface's own words, in the app's two languages.
//
// These are the strings the one remaining engine switch needs: the DSH row, its
// switch, the busy question and the refusal sentence. They lived in
// `pi_mode/pi_mode_strings.dart` while the page carried two engines; with Pi
// gone the DSH half is all of it, so it sits here, in the state layer, where both
// the switch and the page can read it.
library;

import '../l10n/l10n.dart';

abstract final class DshEngineText {
  static bool get _en => AppLocale.isEnglish;

  /// The card's heading.
  static String get engineTitle => _en ? 'Engines' : '对话引擎';

  static String get engineDsh => 'DSH';

  /// The switch's two states, on the row and on the host sheet's sub-row.
  static String get engineOn => _en ? 'On' : '已开启';
  static String get engineOff => _en ? 'Off' : '已关闭';
  static String get engineNotOn => _en ? 'Not on' : '未开启';

  /// A build (or a phone) without the switch.
  static String get engineUnavailable => _en
      ? 'This build has no switch for that engine.'
      : '这个版本没有这个引擎的开关。';

  // A switch the phone refused because a turn is running: a question, asked by a
  // dialog, never an error left on the card.
  static String get engineBusyTitle => _en ? 'This turn has not finished' : '这一轮还没结束';
  static String get engineBusyBody => _en
      ? 'Switching now interrupts the answer being written. Switch anyway?'
      : '现在切换会打断正在生成的回答。仍要切换吗？';
  static String get engineBusyGo => _en ? 'Switch anyway' : '仍然切换';
  static String get engineBusyCancel => _en ? 'Back' : '返回';
}
