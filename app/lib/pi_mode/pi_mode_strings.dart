// SPDX-FileCopyrightText: 2026 CikeSeven
// SPDX-License-Identifier: AGPL-3.0
// Pi 模式 (Pi mode): its text, in the app's two languages.
//
// Kept in Dart rather than lib/l10n/parts/*.arb on purpose: this integration is
// additive, and adding arb keys would mean regenerating lib/l10n/gen — a diff
// in generated files for two dozen strings. Follow-up: move these into
// parts/pi_mode_{zh,en}.arb once the feature lands, then switch to
// `context.l10n.piModeTitle` and friends.
library;

import '../l10n/l10n.dart';

abstract final class PiText {
  static bool get _en => AppLocale.isEnglish;

  // Where Pi shows up: the engine page's two switches and the chat page's title.
  static String get title => _en ? 'Pi mode' : 'Pi 模式';
  static String get engineTitle => _en ? 'Engines' : '对话引擎';
  static String get engineDsh => 'DSH';
  static String get enginePi => 'Pi';

  // The two switches. Both may be on at once; neither is a "mode".
  static String get engineOn => _en ? 'On' : '已开启';
  static String get engineOff => _en ? 'Off' : '已关闭';
  static String get engineUnavailable => _en
      ? 'This build has no switch for that engine.'
      : '这个版本没有这个引擎的开关。';

  // Which engine the chat page and the drawer show. v30 only had "tap the row",
  // which nothing on screen said out loud.
  static String get enterConversation => _en ? 'Open chat' : '进入对话';
  static String get inConversation => _en ? 'In chat' : '正在对话';
  static String get enterConversationHint => _en
      ? 'Show this engine\'s conversations in the chat page and the drawer.'
      : '在对话页和抽屉里显示这个引擎的会话。';
  static String get inConversationHint => _en
      ? 'The chat page is showing this engine.'
      : '对话页现在显示的就是这个引擎。';
  static String get enterNeedsEngine => _en
      ? 'Turn this engine on first.'
      : '先把这个引擎打开。';
  // The host sheet's sub-rows: an engine that is off says so, and tapping it
  // turns it on before entering.
  static String get engineNotOn => _en ? 'Not on' : '未开启';

  // Delegation is derived by the native side, never chosen: one line says what
  // the two switches mean together.
  static String get delegateBothOn => _en
      ? 'Both engines are on, so they can call each other.'
      : '两个引擎都开着，可以互相调用。';
  static String get delegateOneOnly => _en
      ? 'Only one engine is on, so they cannot call each other.'
      : '只开了一个引擎，不能互相调用。';
  static String get delegateNoReason => _en ? 'reason not reported' : '原因未报告';
  static String delegateNotReady(String reason) => _en
      ? 'Both engines are on, but the engine did not report delegation: $reason'
      : '两个引擎都开着，但引擎没有报告可委派：$reason';

  // A switch the phone refused because a turn is running: a question, asked by a
  // dialog, never an error left on the card.
  static String get engineBusyTitle => _en ? 'This turn has not finished' : '这一轮还没结束';
  static String get engineBusyBody => _en
      ? 'Switching now interrupts the answer being written. Switch anyway?'
      : '现在切换会打断正在生成的回答。仍要切换吗？';
  static String get engineBusyGo => _en ? 'Switch anyway' : '仍然切换';

  // The header's kernel line: which kernel is online, said plainly. `online`
  // is only ever Pi's own `get_state` answer — never the DSH engine's state.
  static String get kernelOnline => _en ? 'Pi online' : 'Pi 在线';
  static String get kernelOnlineNoModels => _en ? 'Pi online · no models' : 'Pi 在线 · 无可用模型';
  static String get kernelStarting => _en ? 'Starting local Pi…' : '正在启动本机 Pi…';
  static String get kernelOffline => _en ? 'Pi offline' : 'Pi 未在线';
  static String get kernelFailed => _en ? 'Pi did not come up' : 'Pi 没能起来';

  // Pi's own state, in the engine page's row.
  static String get connecting => _en ? 'Starting local Pi…' : '正在启动本机 Pi…';
  static String get ready => _en ? 'Ready' : '就绪';
  static String get idle => _en ? 'Idle' : '空闲';
  static String get streaming => _en ? 'Working…' : '生成中';
  static String get stopped => _en ? 'Stopped' : '已停止';
  static String get failedTitle => _en ? 'Pi is not available' : 'Pi 没能起来';
  static String get noModel => _en ? 'No model configured' : '未配置模型';

  // The engine page's Pi row.
  static String get startPi => _en ? 'Start Pi' : '启动 Pi';
  static String get stopPi => _en ? 'Stop Pi' : '停止 Pi';
  static String get restartPi => _en ? 'Restart Pi' : '重启 Pi';
  static String get cancelPi => _en ? 'Cancel' : '取消';
  static String get cancellingPi => _en ? 'Cancelling Pi…' : '正在取消启动 Pi…';
  static String get stoppingPi => _en ? 'Stopping Pi…' : '正在停止 Pi…';

  static String get attachmentsUnavailable => _en
      ? 'Attachments need a running Pi: start Pi first.'
      : '附件要等 Pi 连上以后才能加。';
  static String get attachmentsNeedText => _en
      ? 'Write what Pi should do with the attachment first.'
      : '先写一句要 Pi 做什么，附件会跟着这条消息一起发。';
  static String get attachmentsImageUnsupported => _en
      ? 'This model declares no image input: Pi would replace the image with a placeholder.'
      : '当前模型不支持图片输入：Pi 会把图片换成占位文字。';
  static String get attachmentDroppedOnSwitch => _en
      ? 'The conversation changed while picking: the file was not added. Pick it again here.'
      : '选文件时切换了会话，这次选择没有加入；请在这个会话里重新选。';
  static String get attachmentsLocalInbox => _en
      ? 'A staged file is written to /root/pi-inbox inside this app\'s own rootfs and only named in the prompt. That rootfs is shared with the DSH engine, so its agent could read it too.'
      : '交接的文件写在本 App 自己 rootfs 的 /root/pi-inbox，提示里只给路径。该 rootfs 与 DSH 引擎共用，引擎那边的智能体也读得到。';
  static String get commandsUnavailable => _en
      ? 'Pi mode has no / commands: the DSH ones belong to the DSH engine.'
      : 'Pi 模式没有 / 命令，那些属于 DSH 引擎。';
  // The model pill and its picker. Pi owns the list (`get_available_models`)
  // and the switch (`set_model`); the app never reads Pi's credentials.
  static String get pickModel => _en ? 'Choose model' : '选择模型';
  static String get modelPickerTitle => _en ? 'Choose a model' : '选择模型';
  static String get modelPickerNote => _en
      ? 'Pi\'s own model list. Switching changes this Pi session only; no credential is read, copied or sent from here.'
      : '来自本机 Pi 自己的模型列表。切换只改这个 Pi 会话；这里不读取、不复制、不外发任何凭据。';
  static String get modelsLoading => _en ? 'Reading Pi\'s models…' : '正在读取 Pi 的模型列表…';
  static String get modelsFailed => _en ? 'Could not read Pi\'s models' : '读不到 Pi 的模型列表';
  static String get modelSwitchFailed => _en ? 'Pi refused that model' : 'Pi 没有切到那个模型';
  static String get reloadModels => _en ? 'Read again' : '重新读取';
  static String get selectModelFirst => _en
      ? 'Choose a model first: Pi has models, none is selected.'
      : '先选一个模型：Pi 有可用模型，但还没选中。';
  static String get noModelAtAll => _en
      ? 'Pi is online but has no model: configure one in Pi itself.'
      : 'Pi 在线，但没有可用模型：要在 Pi 自己的配置里配一个。';
  static String get modelsCount => _en ? 'models' : '个模型';

  // Pi online, nothing to pick: the one honest, actionable card.
  static String get emptyTitle => _en ? 'Pi is online, with no model' : 'Pi 已连上，但没有可用模型';
  static String get emptyBody => _en
      ? 'Pi has no model configured, and nothing is sent without one.'
      : 'Pi 没有配置模型，没有模型就不发消息。';
  static String get setupTitle => _en ? 'Set a model up in Pi' : '在 Pi 里配一个模型';
  static List<String> get setupSteps => _en
      ? const <String>[
          'Open the local terminal, run `pi`, then `/login` and pick a provider: which method works is Pi\'s own (browser/device OAuth sign-in, or its own API key).',
          'Google / Gemini goes through Pi\'s built-in Google sign-in only — the Google entry in `/login`. An API key stays an API key: it is not a subscription or account login.',
          'Pi 1.7.0 has no built-in Google account sign-in: `/login` offers only Anthropic, OpenAI, GitHub Copilot, xAI, Kimi, Meta and OpenRouter. Gemini account login is therefore unavailable in this build — there is no other channel.',
          'A compatible endpoint in `~/.pi/agent/models.json` is for OpenAI/Anthropic-compatible providers; it is not Google account auth.',
          'Come back here and press 「Read again」: the list is Pi\'s own get_available_models.',
        ]
      : const <String>[
          '打开本机终端，运行 `pi`，再执行 `/login` 选一个模型提供商：用哪种登录由 Pi 自己决定（浏览器 / 设备 OAuth 账号登录，或它自己的 API key）。',
          'Google / Gemini 只走 Pi 官方内置的 Google 登录，也就是 `/login` 里 Google 那一条。API key 就是 API key，不当作订阅 / 账号授权。',
          'Pi 1.7.0 没有内置 Google 账号登录：`/login` 里只有 Anthropic、OpenAI、GitHub Copilot、xAI、Kimi、Meta、OpenRouter 这几家。所以 Gemini 账号登录在这个版本里用不了 —— 这里没有别的通道。',
          '`~/.pi/agent/models.json` 里的兼容端点只适用于 OpenAI / Anthropic 兼容渠道，不能当作 Google 账号授权。',
          '回到这里点「重新读取」：列表就是 Pi 自己报告的 get_available_models。',
        ];
  static String get setupFooter => _en
      ? 'Pi keeps its credentials in its own config. This app never reads, copies or sends them, and never calls a provider on your behalf.'
      : '凭据只存在 Pi 自己的配置里。这个 App 不读取、不复制、不外发，也不代你调用任何提供商。';
  static String get autoApproveUnavailable => _en
      ? 'Pi mode has no approvals to auto-answer.'
      : 'Pi 模式没有需要自动批准的审批。';
  static String get sessionActionsUnavailable => _en
      ? 'Pi mode is not a DSH session: no fork, rename or delete.'
      : 'Pi 模式不是 DSH 会话，不能分支、重命名或删除。';
  static String get notReady => _en ? 'Pi is not ready yet.' : 'Pi 还没就绪。';
  /// Pi answered a switch it cannot vouch for: nothing is sent until it is
  /// restarted (a fresh process is a known conversation).
  static String get unverifiedTitle => _en ? 'Pi\'s conversation is unconfirmed' : 'Pi 的会话没能确认';
  static String get unverifiedBody => _en
      ? 'Restart Pi before sending: the next prompt would otherwise go into a conversation this app cannot name.'
      : '重启 Pi 之后再发：否则这条提问会发进一个无法确认的会话。';
  /// A handover is running: the send key waits for it, and says so.
  static String get handoverBusy => _en ? 'Switching conversation — send after it lands.' : '正在切换对话，稍后再发。';
  static String get unverifiedSendBlocked => _en
      ? 'Restart Pi first: its conversation is unconfirmed.'
      : '先重启 Pi：它的会话没能确认。';

  // Failure and recovery (the engine page's row and the chat page's notice).
  /// Pi's output had no reader: the chat page was not in front (or was closed),
  /// so the native side queued it, waited, and stopped the child when the queue
  /// filled. The words say *why* and *what to do next* — the earlier
  /// 「输出积压，原生层已中止 Pi」 only said what happened to Pi, which read like
  /// an opaque crash. Restarting is still the fix, so it stays in the sentence.
  static String get overflowTitle => _en
      ? 'Nothing was reading Pi\'s output (the chat page was not in front, or was closed), '
            'the backlog hit its limit and Pi was stopped — restart it once the chat page is open.'
      : 'Pi 的输出没有人接收（聊天页不在前台或已关闭），积压超过上限，已中止 · 可在聊天页打开后重启。';
  static String get exitedTitle => _en ? 'Pi exited unexpectedly' : 'Pi 意外退出';
  static String get incomplete => _en
      ? 'Records were lost: this answer is incomplete. Restart and ask again.'
      : '有记录丢失，这条回答不完整。重启后再问一次。';
  static String get retry => _en ? 'Try again' : '重试';

  // Kept history on screen while Pi is not running (a restart, or the engine
  // chosen at launch). These rows are this device's copy; Pi has not been given
  // them yet, so the card says exactly that instead of calling it "resumed".
  static String get offlineHistoryTitle => _en ? 'Kept history · Pi not running' : '本机保存的历史 · Pi 未运行';
  static String get startAndLoad => _en ? 'Start Pi and load' : '启动 Pi 并载入';

  // Pi is running but did not take the history: say it plainly, offer a retry,
  // and never let a prompt go out as if the rows above it were in context.
  static String get historyNotLoadedTitle => _en ? 'Pi does not have this history' : 'Pi 没有载入这段历史';
  static String get retryLoad => _en ? 'Load into Pi again' : '再交给 Pi 载入一次';
  // What Pi actually got, said exactly: text only (tool cards and notices are
  // not a valid Pi context on their own), and how much made it when the byte
  // ceiling dropped the oldest turns.
  static String contextLoadedNote(int rows) => _en
      ? 'Pi loaded $rows messages of history (text only): the next prompt continues from them.'
      : 'Pi 已载入 $rows 条历史（只有文字，工具输出与提示不在其中），接下来的提问会从这些内容继续。';
  static String contextLoadedTruncatedNote(int rows, int dropped) => _en
      ? 'Pi loaded the newest $rows messages (text only); $dropped older ones did not fit and were left out.'
      : 'Pi 只载入了最近 $rows 条（只有文字），更早的 $dropped 条放不下，没有载入。';
  static String get textOnlyNote => _en
      ? 'History is staged as text only: tool calls, tool output and notices are not part of it.'
      : '历史以纯文字载入：工具调用、工具输出与提示都不在其中。';
  static String get consentTitle => _en ? 'Send without the history?' : '不带历史发送？';
  static String get consentBody => _en
      ? 'Pi does not have the rows above, so the model would see only what you type now. Send anyway, or go back and load the history into Pi first.'
      : 'Pi 没有上面的这些内容，模型只会看到你接下来输入的东西。可以照样发送，或先返回把历史载入 Pi。';
  static String get consentSend => _en ? 'Send without history' : '不带历史发送';
  static String get consentCancel => _en ? 'Back' : '返回';

  // Kept conversations. Pi itself keeps nothing (`--no-session`), so these rows
  // are this device's copy — the sheet says that rather than implying Pi
  // remembers the conversation.
  static String get conversationsTitle => _en ? 'Pi conversations' : 'Pi 对话';
  static String get noConversations => _en ? 'Nothing kept yet.' : '还没有保存下来的对话。';
  static String get untitledConversation => _en ? 'Untitled' : '未命名对话';
  static String get forgetConversation => _en ? 'Delete' : '删除';
  static String get today => _en ? 'Today' : '今天';
  static String get monthDay => _en ? '/' : '月';
  static String get day => _en ? '' : '日';
  static String conversationMeta(int rows, String when) =>
      _en ? '$rows rows · $when' : '$rows 条 · $when';
  /// A kept conversation whose oldest rows were dropped to stay in bounds.
  static String conversationMetaTruncated(int rows, String when) => _en
      ? '$rows rows (older ones were dropped to stay in bounds) · $when'
      : '$rows 条（更早的已按上限丢弃）· $when';
  static String get forgetTitle => _en ? 'Delete this conversation?' : '删除这条对话？';
  static String forgetBody(String title) => _en
      ? '“$title” is kept on this device only. Deleting it removes its history here; Pi\'s own session is separate and is not touched unless it is the one on screen.'
      : '「$title」只保存在本机。删除会清掉这里的历史；Pi 自己的会话是另一回事，只有正在使用的那个才会先向 Pi 要一个新会话。';

  // The composer (the chat page's own placeholder stays; these are hints).
  static String get composerHint => _en ? 'Message Pi…' : '给 Pi 发消息…';
  static String get composerDisabled => _en ? 'Pi is not ready' : 'Pi 还没就绪';
}
