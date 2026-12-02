// Antigravity (agy) — the phone-local CLI's own conversation, in the app's two
// languages.
//
// Kept in Dart rather than lib/l10n/parts/*.arb on purpose: this integration is
// additive, and adding arb keys would mean regenerating lib/l10n/gen for a
// dozen strings. Same reason as `pi_mode_strings.dart`.
library;

import '../l10n/l10n.dart';
import 'agy_turn_draft.dart' show AgyTurnDelivery;

abstract final class AgyText {
  static bool get _en => AppLocale.isEnglish;

  // Entry: an engine row under 本机 in the host sheet, plus 全部功能.
  static String get title => 'agy';

  /// The stock binary the app is allowed to start, guest-absolute (same constant the host uses).
  static const String engineAgentPath = '/root/.local/bin/agy';
  static String get entryTitle => _en ? 'Antigravity' : 'Antigravity';
  static String get entrySubtitle => _en ? 'Local Antigravity CLI' : '本机 Antigravity CLI';
  static String get entryNote => _en ? 'ACP session' : 'ACP 会话';
  static String get continued => _en ? 'Session kept' : '会话保留';
  static String get featureSummary => _en
      ? 'Talk to the Antigravity CLI installed on this phone, in its own session.'
      : '和这台手机上的 Antigravity CLI 对话，使用它自己的会话。';
  static String get featureBody => _en
      ? 'A separate ACP session: nothing here becomes a DSH prompt, a provider, or a subagent.'
      : '独立的 ACP 会话：这里的内容不会变成 DSH 提示、模型渠道或子代理。';

  // Header.
  static String get subtitle => _en ? 'Local ACP session' : '本机会话';
  static String get statusConnecting => _en ? 'Starting agy…' : '正在启动 agy…';
  static String get statusReady => _en ? 'agy ready' : 'agy 就绪';
  static String get statusBusy => _en ? 'agy working…' : 'agy 生成中';
  static String get statusStopped => _en ? 'agy offline' : 'agy 未启动';
  static String get statusUnavailable => _en ? 'agy unavailable' : 'agy 不可用';
  static String get statusAuth => _en ? 'agy needs a sign-in' : 'agy 需要登录';
  static String get statusFailed => _en ? 'agy failed' : 'agy 出错';

  /// The child is up but the session did not open: the row must not read like a dead engine.
  static String get statusFailedRunning => _en ? 'agy failed · child still running' : 'agy 出错 · 子进程仍在运行';

  /// A **session**-stage failure, with the host's own code kept and the step named.
  ///
  /// The generic [failedBody] claims the child is gone; when the child is still up that claim is
  /// wrong, and the person needs the recovery that actually exists (stop it, or retry the session)
  /// rather than a start the host would refuse. The code is the host's fixed vocabulary — never
  /// stderr, argv or a prompt.
  static String sessionFailedStage({required String code, required bool childUp, bool resume = false}) {
    final String why = switch (code) {
      'agy_timeout' => _en ? 'agy did not answer in time' : 'agy 没有在超时前应答',
      'agy_transport' => _en ? 'the pipe to agy broke' : '和 agy 的管道断开了',
      'agy_rejected' => _en ? 'agy refused the request' : 'agy 拒绝了这次请求',
      'agy_protocol' => _en ? "agy's answer could not be read" : 'agy 的应答无法解析',
      'agy_not_owner' => _en ? 'another screen holds this agy session' : '另一个页面正持有这个 agy 会话',
      'agy_not_running' => _en ? 'the agy child is not running' : 'agy 子进程不在运行',
      'agy_invalid_argument' => _en ? 'agy did not accept the request' : 'agy 不接受这个会话参数',
      'agy_start_failed' => _en ? 'agy did not finish starting' : 'agy 没有完成启动',
      _ => _en ? 'agy did not open a session' : 'agy 没能建立会话',
    };
    final String next = childUp
        ? (_en
              ? 'The agy child is still running: use Stop agy to end it, or Retry to open the session again.'
              : 'agy 子进程仍在运行：点「停止 agy」可以结束它，点「重试」再建一次会话。')
        : (_en ? 'The agy child is gone: use Start agy to begin again.' : 'agy 子进程已不在运行：点「启动 agy」重新开始。');
    final String step = resume
        ? (_en ? 'The session could not be resumed' : '恢复会话失败')
        : (_en ? 'The session could not be opened' : '新建会话失败');
    return _en ? '$step: $why ($code). $next' : '$step：$why（$code）。$next';
  }

  /// The child is up, but this page has no session yet (a fresh attach to an agy
  /// someone else left running). Not 「就绪」 — there is nothing to send to — and the
  /// recovery is a session, never a second child.
  static String get sessionMissingBody => _en
      ? 'agy is running, but this page has no session yet. Press 重试 to open one — the child is not restarted.'
      : 'agy 在运行，但这个页面还没有会话。按「重试」开一个会话——不会重启子进程。';

  /// A stop the host refused: the page must not claim the child ended.
  static String stopRefused(String code) => _en
      ? 'The stop did not take effect ($code). Open the agy chat and press 停止 agy there.'
      : '停止没有生效（$code）。回到 agy 对话页再按一次「停止 agy」。';

  // Composer.
  /// A reopened conversation whose replay the host cut short: what the page says
  /// once, right after the switch. `count` is what came back — never 「完整」, because
  /// a host that dropped nothing may still have replayed only part of its history.
  static String replayTruncated(int count) =>
      _en ? 'Only the latest $count row(s) came back; this device kept the rest.' : '只回来了最近 $count 行，更早的内容仍留在这台设备上。';

  /// The floating key that returns to the newest row.
  static String get jumpToLatest => _en ? 'Jump to latest' : '回到最新'; // l10n:keep agy-local copy
  static String get placeholder => _en ? 'Message agy…' : '给 agy 发消息…';
  static String get newSession => _en ? 'New session' : '新会话';
  static String get sessionLabel => _en ? 'Session' : '会话';
  static String get noSession => _en ? 'No session' : '还没有会话';
  static String get resumeSession => _en ? 'Resume session' : '恢复会话';
  static String get resumeUnsupported => _en
      ? 'This agy does not advertise official session/load, so old sessions cannot be reopened.'
      : '这个 agy 没有声明官方 session/load，旧会话无法恢复。';
  static String get sessionCurrent => _en ? 'Current' : '当前';

  // The drawer's list: the agy conversations this device remembers.
  static String get conversationsTitle => _en ? 'agy conversations' : 'agy 会话';
  static String get noSessions => _en ? 'No agy conversations yet' : '还没有 agy 会话';

  /// A conversation that cannot be reopened is still readable: the rows are this
  /// device's copy. This is the label, never a claim that it can continue.
  static String get localRecordTitle => _en ? 'This device only' : '仅本机记录';
  static String get localRecordNote => _en
      ? 'This agy does not advertise official session/load, so this conversation can be read here but not continued.'
      : '这个 agy 没有声明官方 session/load：这条会话只能在这里查看，无法继续。';
  static String get localRecordStopped => _en
      ? 'agy is not running: these are this device\'s lines. Start agy, then reopen the session from the chat page to continue it.'
      : 'agy 未启动：下面只是本机保存的内容。启动 agy 后，在对话页可以恢复这一会话继续。';

  /// A reopen that switched the session but brought no lines back: the host
  /// answered `session/load`, and this client has not adopted the replay yet.
  /// Said plainly, so an empty page is never mistaken for an empty conversation.
  static String get localRecordReopened => _en
      ? 'agy switched to this session, but the conversation did not come back with it. Below is what this device kept.'
      : 'agy 已切到这一会话，但对话内容没有跟着回来。下面是本机保存的内容。';

  static String get localRecordEmpty =>
      _en ? 'No lines were kept for this conversation on this device.' : '这个会话在本机没有保存下来内容。';

  /// While a turn streams the session owns the page: switching would drop it.
  static String get switchWhileBusy =>
      _en ? 'agy is still answering. Wait for this turn to end, then switch conversations.' : 'agy 还在回答这一轮：等它结束再切换会话。';
  static String get newSessionWhileBusy =>
      _en ? 'agy is still answering. Stop the turn before starting a new session.' : 'agy 还在回答这一轮：先停止这一轮，再开新会话。';
  static String get newSessionNeedsStart => _en
      ? 'agy is not running. Start it from the chat page, then a new session can begin.'
      : 'agy 未启动：先在对话页启动 agy，才能开新会话。';

  /// A resume the host refused: said as such, never as "the conversation moved".
  static String get resumeFailed =>
      _en ? 'agy did not reopen that session. Nothing here was sent.' : 'agy 没能打开那条会话，这里没有发送任何内容。';

  // Forgetting one remembered conversation.
  static String get forgetTitle => _en ? 'Forget this conversation?' : '忘记这条会话？';
  static String forgetBody(String title) => _en
      ? '“$title” will leave this drawer and the local copy of its lines goes with it. The agy session itself belongs to agy.'
      : '「$title」会从抽屉里消失，本机保存的内容也一起删掉。agy 那边的会话不受影响。';
  static String get forgetConversation => _en ? 'Forget' : '忘记';

  // Model picker. Every sentence here describes the live session's own ACP
  // `configOptions`; none of them names a model this app did not receive.
  static String get modelPickerTitle => _en ? 'Model' : '模型';
  static String get modelLoading => _en ? 'Reading models…' : '读取模型中…';
  static String get modelUnavailable => _en ? 'No model list' : '没有模型列表';

  /// The session answered without a usable `model` selector.
  static String get modelReasonNotAdvertised => _en
      ? 'This agy session did not offer a model selector, so there is nothing to choose here.'
      : '这个 agy 会话没有提供模型选择项，这里没有可选项。';
  static String get modelReasonLoading => _en ? 'Waiting for this session\'s model list.' : '正在等这个会话给出模型列表。';
  static String get modelReasonNoSession =>
      _en ? 'No agy session yet: the model list belongs to a session.' : '还没有 agy 会话：模型列表属于某个会话。';
  static String get modelReasonNoCurrentValue =>
      _en ? 'agy did not say which model this session is using.' : 'agy 没有说明这个会话正在用哪个模型。';

  /// A tap on a value the session did not list: refused here, never sent.
  static String get modelNotListed => _en ? 'That model is not one this session offered.' : '这个模型不在当前会话提供的选项里。';
  static String get modelSwitchFailed =>
      _en ? 'agy did not change the model. The previous one is still in use.' : 'agy 没有切换模型，仍在用上一个。';
  static String modelSwitched(String name) => _en ? 'Model: $name' : '模型：$name';

  /// The running turn is untouched by a picker: this says so where the tap happened.
  static String get modelBusyHint =>
      _en ? 'A turn is running. The model change applies to the next message.' : '这一轮还在生成，切换会在下一条消息生效。';

  static String get executionModeTitle => _en ? 'Agent execution mode' : 'Agent 执行模式';
  static String get executionModeHint => _en
      ? 'agy applies its permission rules. Requests it sends still need your approval.'
      : '由 agy 执行权限规则。它发出的授权请求仍由你逐条确认。';
  static String get executionModeUnconfirmed => _en ? 'agy did not confirm this mode change.' : 'agy 未确认这次模式切换。';

  static String executionModeLabel(String value) => switch (value) {
    'default' => _en ? 'Default' : '默认（逐项审查）',
    'accept-edits' => _en ? 'Accept edits' : '接受工作区编辑',
    'auto' => _en ? 'Auto' : '自动判断',
    'plan' => _en ? 'Plan' : '规划',
    _ => value,
  };

  static String executionModeDescription(String value) => switch (value) {
    'default' => _en ? 'Review edits and terminal commands.' : '审查文件修改和终端命令。',
    'accept-edits' => _en ? 'Accept workspace edits and review terminal commands.' : '工作区编辑自动通过，终端命令仍需审查。',
    'auto' => _en ? 'agy evaluates commands and asks about risky actions.' : '由 agy 判断命令风险，高风险操作会请求确认。',
    'plan' => _en ? 'Explore and draft a plan before editing.' : '先探索并拟定计划，再开始编辑。',
    _ => '',
  };

  // Permission: one-time only, per request — and more than one can be pending at
  // once, because ACP never promised otherwise. The count is always the queue's.
  static String get permissionTitle => _en ? 'agy wants to run a tool' : 'agy 想运行一个工具';
  static String permissionWaitingOne(String action) =>
      _en ? 'agy needs approval: $action' : 'agy 等你授权：$action';
  static String permissionWaitingMany(int count, String action) =>
      _en ? '$count approvals waiting · ${action}' : '$count 项待授权 · $action';
  static String get permissionReview => _en ? 'Review' : '查看';
  static String get permissionSheetTitle => _en ? 'Waiting for your approval' : '等待你授权的请求';
  static String get permissionSheetHint =>
      _en ? 'Each one is answered on its own. Nothing is granted for you.' : '每条单独确认，这里不会代你批准。';
  static String get permissionNoPending => _en ? 'Nothing is waiting any more.' : '当前没有待处理的授权。';
  static String permissionLeft(String clock) => _en ? '$clock left' : '剩 $clock';
  static String get permissionOverdue => _en ? 'expired' : '已过期';
  /// The stop was accepted, so the approvals are gone. It says nothing about the **turn**: an
  /// accepted cancel is not a settle, and the agent may still be generating. Never claim a stop the
  /// host has not confirmed.
  static String get permissionCancelledNotice => _en
      ? 'The pending approvals were cancelled; the turn itself may still be running.'
      : '未处理的授权请求已取消（本轮可能仍在生成，尚未确认结束）。';
  static String get permissionSessionChangedNotice => _en
      ? 'The session changed, so its pending approvals were cleared.'
      : '会话已切换，未处理的授权请求已清空。';
  static String get permissionManyExpiredNotice => _en
      ? 'Those permission requests expired. Nothing was approved.'
      : '这些授权请求已过期，没有授权任何操作。';
  static String permissionFor(String tool) => _en ? 'Allow $tool once?' : '允许运行 $tool？';
  static String get permissionAllowOnce => _en ? 'Allow once' : '允许这一次';
  static String get permissionReject => '拒绝';
  static String get permissionExpired =>
      _en ? 'This request expired. Nothing was approved.' : '这条请求已过期，没有授权任何操作。';
  static String get permissionNoOption =>
      _en ? 'agy offered no one-time option. Nothing was sent.' : 'agy 没有给一次性选项，这里不会代你授权。';
  static String get permissionExpiredNotice =>
      _en ? 'That permission request expired. Nothing was approved.' : '这次授权请求已过期，没有授权任何操作。';
  /// The page is gone and the cards went with it. It says only that: dropping a card is **not** a
  /// cancellation, so this sentence never claims one — the wire cancellation has its own notice
  /// ([permissionCancelledNotice]), added only when the host acknowledged it.
  static String get permissionDropped => _en
      ? 'This page closed, so its pending request left the screen. Nothing was approved; agy retires it at its own deadline.'
      : '这一页已关闭，挂起的授权请求已从界面移除；没有授权任何操作，agy 会在到期时自行作废。';
  static String get permissionOnceOnly =>
      _en ? 'Only this request. agy has to ask again next time.' : '只对这一次有效；下次 agy 还要再问。';

  // Login guidance. Nothing here reads, shows or forwards a credential.
  static String get authTitle => _en ? 'agy is not signed in' : 'agy 还没有登录';
  static String get authBody => _en
      ? 'Finish the Antigravity sign-in once, then come back and retry. This page never reads or stores your credential.'
      : '先在 agy 里完成一次登录，再回来重试。这个页面不读取、不保存你的凭据。';
  static String get authHint =>
      _en ? 'In a terminal: run `agy` and follow its sign-in prompt.' : '在终端里运行 `agy`，按它的提示完成登录。';
  static String get authRetry => _en ? 'I signed in — retry' : '我已登录，重试';

  // Failure / unavailable.
  static String get unavailableTitle => _en ? 'agy is not available here' : '这台设备上用不了 agy';
  static String get unavailableBody => _en
      ? 'This build needs the Antigravity CLI in the phone\'s local environment. Nothing was sent.'
      : '这个版本需要手机本机环境里的 Antigravity CLI。这里不会发送任何内容。';
  static String get retry => _en ? 'Retry' : '重试';
  static String get failedTitle => _en ? 'agy stopped' : 'agy 没能继续';
  static String get failedBody =>
      _en ? 'The session ended before answering. Your text stayed in this page.' : '会话在回答前结束了；你输入的文字还留在这个页面里。';
  static String get sendFailed => _en ? 'agy did not accept that message' : 'agy 没有收到这条消息';
  static String get notReady => _en ? 'agy is not ready yet.' : 'agy 还没就绪。';
  static String get emptyTranscript => _en ? 'Say something to start this agy session.' : '说点什么，开始这个 agy 会话。';

  // Turn notices.
  static String get turnCancelled => _en ? 'Stopped.' : '已停止。';
  static String get turnMaxTokens => _en ? 'agy hit its output limit.' : 'agy 到了输出上限。';
  static String get turnRefused => _en ? 'agy declined this turn.' : 'agy 拒绝了这一轮。';
  static String get turnFailed => _en ? 'This turn failed.' : '这一轮失败了。';

  // Stopping one turn: the key answers the finger, the agent answers later (or does not).
  //
  // Three sentences, because there are three different states and only one of them is a wait:
  // 「正在停止」 (the stop is on the wire), the timeout notice (the host's window closed while the
  // agent may still be generating), and the escalation (it ignored the stop — nothing is killed,
  // the person may stop the process).

  /// The stop was asked for; the agent has not settled yet. Shown on the stop key and the header.
  static String get stopping => _en ? 'Stopping agy…' : '正在停止 agy…';

  /// The host's turn window closed with no answer: a stop was sent, the turn is not over.
  static String get turnTimeoutStopping => _en
      ? 'agy did not answer in time. Sent one stop and waiting for it to finish.'
      : 'agy 没有在时限内回答，已发送一次停止，等它收尾。';

  /// The agent ignored the stop past the bounded wait. Not a failure of the turn — a decision point.
  static String get stopEscalatedHint => _en
      ? 'agy has not stopped yet. Nothing was killed — you can end the whole agy process.'
      : 'agy 还没停下来。这里不会自动结束它，你可以结束整个 agy 进程。';

  // The engine control: the chat card and the engine page's own row.
  static String get startAgy => _en ? 'Start agy' : '启动 agy';
  static String get stopAgy => _en ? 'Stop agy' : '停止 agy';
  static String get diagnostics => _en ? 'Diagnostics' : '诊断';
  static String get hideDiagnostics => _en ? 'Hide diagnostics' : '收起诊断';

  /// A child that ended on its own: the exit code, and nothing it printed.
  static String processExited(int code) => _en ? 'agy exited by itself (exit $code).' : 'agy 子进程已退出（exit $code）。';
  static String get processExitedUnknown => _en ? 'agy exited by itself.' : 'agy 子进程自己退出了。';

  /// stderr as a count and a fixed vocabulary, never as text.
  static String stderrSummary(int lines) => _en ? 'stderr: $lines line(s)' : 'stderr：$lines 行';

  // The engine page's row.
  static String get engineRowTitle => _en ? 'Antigravity (agy)' : 'Antigravity（agy）';
  static String get enterChat => _en ? 'Open chat' : '进入对话';
  static String get inChat => _en ? 'In chat' : '正在对话';
  static String get enterChatHint => _en ? 'Show agy\'s conversation. Nothing is started.' : '切换到 agy 的对话。这里不启动任何东西。';

  // The triple's header cell: one short word, at most three CJK glyphs, so a
  // 320dp phone with large text still draws it on one line (no ellipsis).
  static String get cellReady => _en ? 'Ready' : '就绪';
  static String get cellBusy => _en ? 'Working' : '生成中';
  static String get cellConnecting => _en ? 'Starting' : '启动中';
  static String get cellOffline => _en ? 'Offline' : '未启动';
  static String get cellFailed => _en ? 'Failed' : '出错';
  static String get cellAuth => _en ? 'Sign in' : '需登录';
  static String get cellUnavailable => _en ? 'N/A' : '不可用';

  // Putting a failed turn back in the composer. The copy is the person's own words and
  // pictures; nothing here sends anything, and nothing here overwrites a draft.
  static String get restoreToComposer => _en ? 'Back to composer' : '恢复到输入框';

  /// After the copy landed, and the one promise that matters: it was not sent.
  static String get restoredToComposer => _en ? 'Back in the composer. Nothing was sent.' : '已恢复到输入框，没有自动发送。';

  /// The composer already holds something: the sheet that asks, never a silent overwrite.
  static String get restoreConflictTitle => _en ? 'The composer already has something' : '输入框里已经有内容';
  static String get restoreConflictBody => _en
      ? 'Restoring this turn would touch what you are typing. Choose what happens — Cancel leaves both sides exactly as they are.'
      : '恢复这一轮会动到你正在输入的内容。请选一个：取消则两边都保持原样。';
  static String get restoreReplace => _en ? 'Replace what I typed' : '替换我输入的内容';
  static String get restoreAppend => _en ? 'Put it after what I typed' : '接在我输入的内容后面';
  static String get restoreCancel => _en ? 'Cancel' : '取消';

  /// What the copy carries, read from the copy itself.
  static String restoreContents({required bool hasText, required int pictures}) {
    if (hasText && pictures > 0) return _en ? 'The message and $pictures picture(s).' : '原文和 $pictures 张图片。';
    if (pictures > 0) return _en ? '$pictures picture(s).' : '$pictures 张图片。';
    return _en ? 'The message.' : '原文。';
  }

  /// How far agy got with the failed turn, plus the side effects a resend could repeat.
  ///
  /// The two facts the person needs before pressing send are whether sending repeats
  /// something, and whether tools already ran. Both come from the host's own answer
  /// (`AgyTurnDelivery`), never from a guess about what agy usually does.
  static String restoreDelivery({required AgyTurnDelivery delivery, int tools = 0}) {
    final String head = switch (delivery) {
      AgyTurnDelivery.rejected =>
        _en ? 'agy never received this message, so sending it again repeats nothing.' : 'agy 没收到这条消息，再发一次不会重复。',
      AgyTurnDelivery.accepted =>
        _en ? 'agy did receive this turn: it may already have answered.' : 'agy 已经收到这一轮：它可能已经回答。',
      AgyTurnDelivery.unknown =>
        _en
            ? 'It is not clear whether agy received this turn: if it did, sending it again may repeat it.'
            : '不确定 agy 有没有收到这一轮：如果收到了，再发一次可能重复。',
    };
    if (tools <= 0) return head;
    return _en ? '$head $tools tool call(s) ran during it.' : '$head 这一轮运行过 $tools 次工具。';
  }

  /// Pictures the copy carried that the composer's own budget would not hold.
  static String restorePicturesLost(int count) =>
      _en ? '$count picture(s) did not fit in the composer.' : '有 $count 张图片放不进输入框。';

  // The drawer's conversation list strings live above, next to the session
  // labels they belong with (one declaration each: this file is edited by
  // several agents, so a second copy is a compile error, not a merge).
}
