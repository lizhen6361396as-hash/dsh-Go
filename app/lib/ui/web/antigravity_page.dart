// 反重力（Google Antigravity）的官方网页端，作为 App 内的一页打开。
//
// 手机用它驱动电脑上的 Antigravity 实例：电脑端在 Settings › Application 打开
// Enable Remote Control，这一页用同一个 Google 账号登录，就能在实例切换器里
// 选中那台机器、看会话、派新任务、过 artifacts。
//
// 登录走 Google 账号，而 Google 拒绝 WebView 的默认 UA（disallowed_useragent：
// 「此浏览器或应用可能不安全」），所以这里换成普通 Chrome 的 UA。万一仍被拦下，
// 页面右上角的「在浏览器打开」（[WebViewPage.allowOpenExternal]）照常可用。

import 'package:flutter/material.dart';

import 'web_view_page.dart';

/// 官方网页端：Remote Control 的实例列表就在这一页。
const antigravityWebUrl = 'https://antigravity.google.com';

/// Google 登录在 WebView 里能接受的浏览器 UA。
const antigravityUserAgent =
    'Mozilla/5.0 (Linux; Android 14; Pixel 8) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/133.0.0.0 Mobile Safari/537.36';

/// 反重力网页端（App 内的 WebView，不是外部浏览器）。
class AntigravityPage extends StatelessWidget {
  const AntigravityPage({super.key});

  @override
  Widget build(BuildContext context) {
    return WebViewPage(
      url: Uri.parse(antigravityWebUrl),
      title: '反重力',
      subtitle: 'Antigravity 网页端',
      allowOpenExternal: true,
      reloadAfterBackground: const Duration(minutes: 10),
      lightBackground: const Color(0xFFF8F9FB),
      darkBackground: const Color(0xFF0F1014),
      userAgent: antigravityUserAgent,
    );
  }
}
