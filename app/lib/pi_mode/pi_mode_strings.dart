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

  // Where Pi shows up: the engine page's selector and the chat page's title.
  static String get title => _en ? 'Pi mode' : 'Pi 模式';
  static String get engineTitle => _en ? 'Conversation engine' : '对话引擎';
  static String get engineDsh => 'DSH';
  static String get enginePi => 'Pi';
  static String get engineDshNote => _en
      ? 'The local DSH engine: its sessions, history and tools stay as they are.'
      : '本机 DSH 引擎：原有会话、历史与工具都保持原样。';
  static String get enginePiNote => _en
      ? 'Pi runs in its own local process with an ephemeral session. Switching does not start, stop or restart the DSH engine.'
      : 'Pi 是本机独立进程，会话是临时的。切换不会启动、停止或重启 DSH 引擎。';
  static String get engineSwitchFailed => _en ? 'Could not switch engine' : '切换引擎失败';
  /// The header's second line while Pi is the engine.
  static String get headerDetail => _en ? 'Local Pi process · ephemeral session' : '本机 Pi 进程 · 临时会话';

  // The header's kernel line: which kernel is online, said plainly. `online`
  // is only ever Pi's own `get_state` answer — never the DSH engine's state.
  static String get kernelOnline => _en ? 'Pi online' : 'Pi 在线';
  static String get kernelOnlineNoModels => _en ? 'Pi online · no models' : 'Pi 在线 · 无可用模型';
  static String get kernelStarting => _en ? 'Starting local Pi…' : '正在启动本机 Pi…';
  static String get kernelOffline => _en ? 'Pi offline' : 'Pi 未在线';
  static String get kernelFailed => _en ? 'Pi did not come up' : 'Pi 没能起来';
  static String get kernelOnlineDetail => _en ? 'Pi only · DSH engine untouched' : '仅 Pi · DSH 引擎不受影响';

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
  static String get piEphemeral => _en
      ? 'A restart opens a new ephemeral session; the previous conversation is not kept.'
      : '重启会开一个新的临时会话，之前的对话不会保留。';
  static String get piIndependent => _en
      ? 'Pi only: the DSH engine is not touched.'
      : '只影响 Pi：DSH 引擎不受影响。';

  // What Pi mode does not do, said plainly where it is refused.
  static String get limitsNote => _en
      ? 'Pi mode: no attachments, no / commands, no queueing. The model comes from Pi\'s own list.'
      : 'Pi 模式：不支持附件、/ 命令与排队插话；模型来自 Pi 自己的模型列表。';
  static String get attachmentsUnavailable => _en
      ? 'Pi mode sends text only: attachments are not supported.'
      : 'Pi 模式只发送文字，不支持附件。';
  static String get commandsUnavailable => _en
      ? 'Pi mode has no / commands: the DSH ones belong to the DSH engine.'
      : 'Pi 模式没有 / 命令，那些属于 DSH 引擎。';
  static String get queueUnavailable => _en
      ? 'Pi mode has no queue or steer: wait for this turn to finish.'
      : 'Pi 模式不支持排队或插话，等这一轮结束再发。';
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
      ? 'Pi answered, so the process is up — but its own configuration offers no model, and Pi mode sends nothing without one.'
      : 'Pi 已经应答，说明进程起来了；但它自己的配置里没有可用模型，没有模型就不发消息。';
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

  // Failure and recovery (the engine page's row and the chat page's notice).
  static String get overflowTitle => _en ? 'Output backed up, Pi was stopped' : '输出积压，原生层已中止 Pi';
  static String get exitedTitle => _en ? 'Pi exited unexpectedly' : 'Pi 意外退出';
  static String get incomplete => _en
      ? 'Records were lost: this answer is incomplete. Restart and ask again.'
      : '有记录丢失，这条回答不完整。重启后再问一次。';
  static String get retry => _en ? 'Try again' : '重试';

  // Kept history on screen while Pi is not running (a restart, or the engine
  // chosen at launch). These rows are this device's copy; Pi has not been given
  // them yet, so the card says exactly that instead of calling it "resumed".
  static String get offlineHistoryTitle => _en ? 'Kept history · Pi not running' : '本机保存的历史 · Pi 未运行';
  static String get offlineHistoryBody => _en
      ? 'These rows are this device\'s copy. Start Pi and the history is handed to it as a session, so the next prompt continues with it in context.'
      : '这些行是本机保存的副本。启动 Pi 后会把历史交给它当会话载入，接下来的提问才带上这些内容。';
  static String get startAndLoad => _en ? 'Start Pi and load' : '启动 Pi 并载入';

  // Pi is running but did not take the history: say it plainly, offer a retry,
  // and never let a prompt go out as if the rows above it were in context.
  static String get historyNotLoadedTitle => _en ? 'Pi does not have this history' : 'Pi 没有载入这段历史';
  static String get historyNotLoadedBody => _en
      ? 'The rows above are this device\'s copy only: a prompt would reach the model without them.'
      : '上面的内容只在本机：这样发出去的提问，模型看不到这些内容。';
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
  static String get conversationsNote => _en
      ? 'Kept on this device: Pi itself runs an ephemeral session and remembers nothing after it exits. Restoring shows the history again — Pi\'s context starts empty.'
      : '这些对话保存在本机：Pi 自己是临时会话，进程结束后不记得任何内容。恢复只是把历史重新显示出来，Pi 的上下文从空的开始。';
  static String get newConversation => _en ? 'New conversation' : '新对话';
  static String get newConversationNote => _en
      ? 'The current one stays kept; Pi starts a fresh session.'
      : '当前对话会保留；Pi 开一个新的临时会话。';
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
