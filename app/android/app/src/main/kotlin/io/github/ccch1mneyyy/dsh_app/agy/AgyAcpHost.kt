package io.github.ccch1mneyyy.dsh_app.agy

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyAcpClient
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyAgentInfo
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyCall
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyConfigOption
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyLoadedSession
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyReplay
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyFailure
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyImageContent
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyFault
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyPermissionReply
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyPermissionRequest
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyTurn
import io.github.ccch1mneyyy.dsh_app.agy.acp.AgyUpdate
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import java.io.File
import org.json.JSONObject
import java.util.ArrayDeque
import java.util.concurrent.ConcurrentHashMap

/**
 * The one `agy acp` session this app runs: a **process owner** and a channel adapter, nothing more.
 *
 * Division of labour:
 *
 *  - this object spawns the stock `agy acp` inside the app's own rootfs, keeps its lifecycle
 *    record, stops exactly that identity, and translates the client's typed results and events
 *    onto the Flutter channel;
 *  - `acp.AgyAcpClient` owns the pipes, the JSON-RPC framing, the ACP session state and the pending
 *    permission table. This object never reads the child's stdout, never parses ACP, and has no raw
 *    `send`.
 *
 * What the host still enforces is what a process owner can prove: which **generation** an answer
 * belongs to, and that an approval is **one-time** ([AgyAcpPolicy.optionAllowed]). Nothing is ever
 * approved by default; an unanswered request expires inside the client, which cancels it. A fresh
 * Flutter attachment forgets every pending request, so an approval given before an activity
 * recreation can never be replayed into the next one.
 */
object AgyAcpHost {
    /** One process, one client, one generation. Replaced wholesale; never patched in place. */
    private class Session(
        val generation: Long,
        val owner: AgyAcpProcess,
        val spawned: AgyAcpProcess.Spawned,
        val client: AgyAcpClient,
        val startedAtMs: Long,
    ) {
        /** requestId → (optionId → kind): the host's own copy of the one-time rule. */
        val optionKinds = ConcurrentHashMap<String, Map<String, String>>()

        /**
         * requestId → the opaque id published with that permission.
         *
         * Expiry must repeat the id the card was created with, not build a new one: the client
         * generation in it is the one the answer is checked against, and Flutter reconciles the
         * card by this exact string.
         */
        val permissionIds = ConcurrentHashMap<String, String>()

        @Volatile
        var closing = false
    }

    private val lock = Any()
    private val main = Handler(Looper.getMainLooper())

    /**
     * The application context of the last `start`: an owner release has to stop the child, and the
     * release arrives on the channel's `onCancel`, which carries no context of its own.
     */
    @Volatile
    private var appContext: Context? = null

    /** Who may act and approve: exactly one Flutter entry, and only while the app is on screen. */
    private val access = AgyAcpOwnership()

    @Volatile
    private var live: Session? = null

    @Volatile
    private var starting = false

    @Volatile
    private var stopping = false

    @Volatile
    private var epoch = 0L

    @Volatile
    private var sink: ((Map<String, Any?>) -> Unit)? = null

    /** How the last child ended, when it ended **by itself**: the page reads this, not a stack. */
    @Volatile
    private var lastExit: Int? = null

    /** Why there is no child: `stopped`, `start_failed`, `owner_released`, or null (never ran). */
    @Volatile
    private var stopReason: String? = null

    @Volatile
    private var diedAtMs: Long? = null

    /** True between a child that ended by itself and the next `start`/`stop`. */
    @Volatile
    private var died = false

    /**
     * Bumped by every `stop`. A `start` captures it before spawning and checks it after each slow
     * step: a PRoot spawn plus the ACP handshake is the longest window in this integration, and a
     * person who presses 停止 inside it must end the child, not queue behind it.
     */
    @Volatile
    private var abortEpoch = 0L

    /**
     * The last child's content-free stderr digest and launch shape, kept after the process is gone.
     *
     * The session (and with it the client that holds the raw lines) is dropped the moment the child
     * dies, which is exactly when the page needs the summary; so the digest is snapshotted here and
     * the raw lines never leave this object.
     */
    @Volatile
    private var lastStderr: Map<String, Any?>? = null

    @Volatile
    private var lastArgv: Map<String, Any?>? = null

    @Volatile
    private var lastAgent: AgyAgentInfo? = null

    // ── outbox ───────────────────────────────────────────────────────────────────────
    private val outbox = ArrayDeque<Map<String, Any?>>()
    private var outboxChars = 0
    private var draining = false

    @Volatile
    private var emitted = 0L

    @Volatile
    private var dropped = 0L

    @Volatile
    private var permissionEvents = 0L

    @Volatile
    private var refusedAnswers = 0L

    private const val MAX_EVENTS = 2_048
    private const val MAX_EVENT_CHARS = 1 shl 20

    private val drainRunnable = Runnable { drain() }

    // ── read-only surface ────────────────────────────────────────────────────────────

    fun caps(): Map<String, Any?> = linkedMapOf(
        "protocol" to 1,
        "frame" to "lf",
        "method" to AgyAcpChannel.METHODS,
        "events" to AgyAcpChannel.EVENTS,
        "agent" to AgyAcpPolicy.AGENT_GUEST_PATH,
        "env" to AgyAcpPolicy.ENV_NAMES,
        "permissions" to "explicit",
        "options" to listOf("allow_once", "reject_once"),
        // Resuming only through the client's own `resumeSession`, only for a session the person
        // picked, and only when the agent advertised `session/load`.
        "loadSession" to (lastAgent?.loadSession == true),
        // What the agent said it accepts in a prompt (ACP `promptCapabilities.image`). False until
        // an agent claims it: an image block is never built on a guess.
        "promptImages" to (lastAgent?.promptImages == true),
        // Selectors come from each session's own `configOptions` and are changed with ACP's
        // `session/set_config_option`. No model catalog is kept here: what a session did not
        // advertise is not offered.
        "configOptions" to true,
        "setConfigOption" to true,
        "configCategories" to listOf("model"),
        "timeouts" to linkedMapOf(
            "startMs" to AgyAcpPolicy.START_TIMEOUT_MS,
            "newSessionMs" to AgyAcpPolicy.NEW_SESSION_TIMEOUT_MS,
            "promptMs" to AgyAcpPolicy.PROMPT_TIMEOUT_MS,
            "minMs" to AgyAcpPolicy.MIN_TIMEOUT_MS,
            "maxMs" to AgyAcpPolicy.MAX_TIMEOUT_MS,
        ),
    )

    fun status(): Map<String, Any?> {
        // A child that died without a record on its stdout is still gone: reading the status is a
        // cheap liveness probe, and it retires the session exactly like a fault would.
        live?.let { probeDeath(it) }
        val session = live
        val state = when {
            session != null -> AgyAcpState.RUNNING
            starting -> AgyAcpState.STARTING
            stopping -> AgyAcpState.STOPPING
            // Died by itself: `failed`, not `stopped` — "offline" would hide the exit code.
            died -> AgyAcpState.FAILED
            else -> AgyAcpState.STOPPED
        }
        return linkedMapOf(
            "ok" to true,
            "state" to state,
            "generation" to (session?.generation ?: epoch),
            "pid" to session?.spawned?.identity?.pid,
            "sinceMs" to session?.startedAtMs,
            "sessionId" to session?.client?.sessionId,
            // What the one turn is doing, from the client that owns it: `idle` (nothing running),
            // `prompting`, `cancelling` (a stop is on the wire, the agent has not answered yet) or
            // `stuck` (it ignored the stop past the acknowledgement window). A page that attaches
            // mid-turn reads this instead of guessing from the phase, and `turnId` is what it
            // matches a later `turn` event against.
            "turn" to (session?.client?.pollTurn()?.wire ?: AgyAcpState.TURN_IDLE),
            "turnId" to (session?.client?.turnId() ?: 0L),

            "exitCode" to lastExit,
            "diedAtMs" to diedAtMs,
            "stopReason" to stopReason,
            // Why the child is not there, bounded and content-free: which layer refused (PRoot, the
            // loader, the exec, sign-in, the network, the disk) and how many lines said so. The raw
            // lines stay in the client — an error line may quote a prompt or a credential.
            "stderr" to stderrDigestOf(session),
            "argv" to argvShapeOf(session),
            "owned" to access.hasOwner(),
            "foreground" to access.inForeground(),
            "agent" to lastAgent?.let {
                linkedMapOf(
                    "protocolVersion" to it.protocolVersion,
                    "name" to it.agentName,
                    "loadSession" to it.loadSession,
                    "authMethods" to it.authMethods,
                )
            },
        )
    }

    /**
     * Everything the engine page may show about this channel: no credential, no turn content, no
     * raw stderr, no raw argv — only what decides whether `agy acp` is running and why it is not.
     */
    fun diagnostics(context: Context): Map<String, Any?> = linkedMapOf(
        "ok" to true,
        "agentInstalled" to runCatching {
            val rootfs = File(context.applicationContext.filesDir, "runtime/rootfs")
            File(rootfs, AgyAcpPolicy.AGENT_GUEST_PATH.trimStart('/')).isFile
        }.getOrDefault(false),
        "agentPath" to AgyAcpPolicy.AGENT_GUEST_PATH,
        "running" to (live != null),
        "generation" to (live?.generation ?: epoch),
        "events" to linkedMapOf("emitted" to emitted, "dropped" to dropped),
        "permissions" to linkedMapOf("requests" to permissionEvents, "refused" to refusedAnswers),
        "access" to linkedMapOf("owner" to access.hasOwner(), "foreground" to access.inForeground()),
        "exitCode" to lastExit,
        "diedAtMs" to diedAtMs,
        "stopReason" to stopReason,
        "stderr" to stderrDigestOf(live),
        "argv" to argvShapeOf(live),
    )

    /**
     * One Flutter entry subscribes to this session's events.
     *
     * Exactly one entry owns the session, and only its sink is installed — two entries must never
     * both believe they are looking at the same turn. A background entry cannot take the session
     * from the visible one; the visible one (the app is on screen) may take it from a background
     * entry that attached first. The owner keeps it until it unsubscribes, or the app exits.
     */
    @Synchronized
    fun subscribe(token: Any, listener: (Map<String, Any?>) -> Unit): Boolean {
        val owned = access.claim(token)
        if (owned) {
            sink = listener
            // A new attachment approves nothing that the previous one had pending.
            live?.let { forgetPendingApprovals(it) }
        }
        return owned
    }

    /**
     * An entry detaching from its events.
     *
     * The **owner** is the only entry that may act on the session or approve for it, so its
     * release ends the session in an orderly way: waking the child up for nobody would leave a
     * process that no surface can answer. A non-owner detaching proves nothing about the app and
     * changes nothing.
     */
    @Synchronized
    fun unsubscribe(token: Any) {
        if (!access.isOwner(token)) {
            access.release(token)
            return
        }
        sink = null
        live?.let { forgetPendingApprovals(it) }
        access.release(token)
        // Stopping is what makes the release orderly: the child is reaped here, by the owner
        // that started it, instead of being left for a `stop` that is no longer allowed to act.
        val context = appContext ?: return
        val session = live ?: return
        stopSession(context, session, "owner_released")
    }

    /**
     * Foreground state of the app — and **only** the state of the app.
     *
     * Leaving the foreground retires nothing here: the session's pending approvals, their published
     * ids, their option kinds and their own deadlines stay exactly as they are, so a person who comes
     * back before the deadline can still answer the request that was on screen.
     *
     * Nothing is weakened by that, because the one gate an answer passes is [answer], and it refuses
     * every answer while `!access.inForeground()` — an approval made behind the person's back is not
     * a case this method has to defend against; it is a case [answer] already refuses. This method
     * used to clear `optionKinds` as well, which looked like defence in depth but only made the
     * returning person's request unanswerable (`agy_permission_unknown_option`) while the agent kept
     * waiting for up to `PERMISSION_DEADLINE_MS` — leaving the app claimed a withdrawal the agent
     * never heard, and the deadline it did hear was reported to the person as a denial.
     *
     * Approvals are retired where the session itself is retired ([stopSession], an owner release,
     * a session switch), never on a background trip.
     */
    fun setForeground(value: Boolean) {
        access.setForeground(value)
    }

    /** True while this entry owns the session (diagnostics and the channel's own bookkeeping). */
    fun owns(token: Any?): Boolean = access.isOwner(token)

    // ── lifecycle ────────────────────────────────────────────────────────────────────

    /** Starts the one session. A running or transitioning session is refused, never restarted. */
    fun start(token: Any?, context: Context): Map<String, Any?> {
        // Starting is an act of the owning entry; the first caller may claim an unowned session.
        if (!access.isOwner(token)) {
            if (access.hasOwner()) return notOwner()
            if (token != null) access.claim(token)
        }
        val app = context.applicationContext
        appContext = app
        var startedAt = 0L
        synchronized(lock) {
            if (live != null) {
                return status() + linkedMapOf(
                    "ok" to false,
                    "error" to error(AgyAcpCodes.BUSY, "agy 已经在运行"),
                )
            }
            if (starting || stopping) {
                return status() + linkedMapOf(
                    "ok" to false,
                    "error" to error(AgyAcpCodes.STARTING, "agy 正在切换状态"),
                )
            }
            // Read under the same lock that starts the window: a `stop` that arrives after this point
            // changes the epoch, and a `stop` that arrived before it already made `starting` true.
            startedAt = abortEpoch
            starting = true
        }
        try {
            val manifest = runCatching { RuntimeManifest.load(app) }.getOrNull()
                ?: return fail(AgyAcpCodes.ROOTFS_UNAVAILABLE, "运行时清单不可用")
            val rootfs = File(app.filesDir, "runtime/rootfs")
            val owner = AgyAcpProcess(app, manifest, rootfs)
            val spawned = try {
                owner.start()
            } catch (failure: AgyAcpFailure) {
                return fail(failure.code, "agy 启动失败")
            } catch (_: Exception) {
                return fail(AgyAcpCodes.START_FAILED, "agy 启动失败")
            }
            if (aborted(startedAt)) {
                // 停止 landed while the child was spawning: end exactly that child and say so. It is
                // a stop, not a failure, and there is no published session to retire.
                runCatching { owner.stop(spawned) }
                runCatching { AgyAcpRecord.clear(app) }
                markStopped("stopped")
                publish(
                    linkedMapOf(
                        "type" to "state",
                        "state" to AgyAcpState.STOPPED,
                        "generation" to epoch,
                        "reason" to "stopped",
                    ),
                )
                return stoppedEarly()
            }
            // Recorded before anything else can reap it: the engine's cleanup leaves it alone.
            AgyAcpRecord.write(app, manifest, rootfs, spawned.identity)
            val generation = synchronized(lock) { ++epoch }
            lastExit = null
            diedAtMs = null
            died = false
            stopReason = null
            lastStderr = null
            lastArgv = null
            lastAgent = null
            val session = Session(generation, owner, spawned, createClient(spawned, generation), System.currentTimeMillis())
            // Published before `initialize` so a permission request cannot arrive before its
            // session is known; the client's own generation is the one its events carry.
            live = session
            val call = runCatching { session.client.start() }.getOrNull()
            if (aborted(startedAt)) {
                // 停止 landed during the handshake and already retired this session; the handshake's
                // own failure must not be recorded as the child dying by itself.
                stopSession(app, session, "stopped")
                return stoppedEarly()
            }
            val agent = (call as? AgyCall.Ok<*>)?.value as? AgyAgentInfo
            if (agent == null) {
                // The exit code of a handshake that never completed is the one fact worth keeping:
                // the child died before ACP, and `status` then reads `failed` instead of `stopped`.
                val code = runCatching { session.spawned.process.takeIf { !it.isAlive }?.exitValue() }.getOrNull()
                stopSession(app, session, "start_failed")
                lastExit = code
                // A handshake that never completed is a death, not a stop: the page must read
                // `failed` even when the exit code could not be read.
                died = code != null
                return fail(AgyAcpCodes.START_FAILED, "agy 没有完成握手")
            }
            lastAgent = agent
            publish(
                linkedMapOf(
                    "type" to "state",
                    "state" to AgyAcpState.RUNNING,
                    "generation" to generation,
                    "loadSession" to agent.loadSession,
                ),
            )
            return status()
        } finally {
            synchronized(lock) { starting = false }
        }
    }

    fun stop(token: Any?, context: Context): Map<String, Any?> {
        if (!access.canAct(token)) return notOwner()
        val session = live
        if (session == null) {
            // Nothing is published yet, so the child may be inside spawn or handshake. Ask that
            // start to abort instead of answering "not running" to a person who is waiting for a
            // PRoot spawn to finish.
            if (!starting) return notRunning()
            synchronized(lock) { abortEpoch++; stopReason = "stopping" }
            return linkedMapOf("ok" to true, "state" to AgyAcpState.STOPPING, "error" to null)
        }
        synchronized(lock) { abortEpoch++ }
        stopSession(context.applicationContext, session, "stopped")
        return status()
    }

    /** True when a newer `stop` (or a newer start) made the calling start stale. */
    private fun aborted(startedAt: Long): Boolean = synchronized(lock) {
        abortEpoch != startedAt || !starting
    }

    /** A stop that happened inside `start`: the person's own action, never a death. */
    private fun markStopped(reason: String) {
        synchronized(lock) {
            lastExit = null
            diedAtMs = null
            died = false
            stopReason = reason
        }
    }

    private fun stoppedEarly(): Map<String, Any?> = linkedMapOf(
        "ok" to true,
        "state" to AgyAcpState.STOPPED,
        "cancelled" to true,
        "error" to null,
    )

    /** App exit (activity finishing, engine detached): the child must not outlive the host. */
    fun shutdown(context: Context, reason: String) {
        val session = live ?: return
        stopSession(context.applicationContext, session, reason)
    }

    /** Next app start: reclaim a child whose app process died without stopping it. */
    fun reclaimOnLaunch(context: Context) {
        val app = context.applicationContext
        if (live != null) return
        val reclaimed = runCatching { AgyAcpRecord.reclaim(app) }.getOrDefault(false)
        if (reclaimed) {
            // The previous app process left a child behind: it is dead to this one, and the page
            // must say so instead of reading a running host.
            lastExit = -1
            died = true
        }
    }

    private fun stopSession(context: Context, session: Session, reason: String) {
        synchronized(lock) {
            if (live !== session) return
            live = null
            stopping = true
        }
        session.closing = true
        session.optionKinds.clear()
        // The client closes the pipes and reaps the child; the owner stops the identity it started
        // and escalates only if that process is somehow still alive.
        runCatching { session.client.close() }
        runCatching { session.owner.stop(session.spawned) }
        // A stop is not a death: `lastExit` stays null so the page reads `stopped`, not `failed`.
        synchronized(lock) {
            lastExit = null
            diedAtMs = null
            died = false
            stopReason = reason
        }
        snapshotDetail(session)
        AgyAcpRecord.clear(context)
        publish(
            linkedMapOf(
                "type" to "state",
                "state" to AgyAcpState.STOPPED,
                "generation" to session.generation,
                "reason" to reason,
            ),
        )
        synchronized(lock) { stopping = false }
    }

    /**
     * Records that [session]'s child is gone without anyone stopping it.
     *
     * Reuses the client's own terminal path: `AgyAcpClient.terminate` already reports a fault on
     * stdout EOF or on a protocol/backlog fault, and the status probe below catches a child whose
     * pipes a grandchild keeps open. Both land here, so there is exactly one way to retire a
     * session and no extra `process.waitFor()` thread.
     */
    private fun retire(session: Session, reason: String) {
        val code = runCatching {
            session.spawned.process.takeIf { !it.isAlive }?.exitValue()
        }.getOrNull()
        synchronized(lock) {
            if (live !== session) return
            live = null
            lastExit = code ?: lastExit
            diedAtMs = System.currentTimeMillis()
            died = true
            stopReason = reason
        }
        session.closing = true
        session.optionKinds.clear()
        snapshotDetail(session)
        appContext?.let { runCatching { AgyAcpRecord.clear(it) } }
        publish(
            linkedMapOf(
                "type" to "state",
                "state" to AgyAcpState.FAILED,
                "generation" to session.generation,
                "reason" to reason,
                "exitCode" to code,
            ),
        )
    }

    /** Retires [session] when its process is already gone; a live child is left alone. */
    private fun probeDeath(session: Session) {
        val alive = runCatching { session.spawned.process.isAlive }.getOrDefault(true)
        if (!alive) retire(session, "child_exit")
    }

    /** Keeps the content-free summary of a child that is about to be forgotten. */
    private fun snapshotDetail(session: Session) {
        lastStderr = runCatching {
            AgyStderrDigest.digest(session.client.stderrTail(), session.client.stderrSeenLines())
        }.getOrNull()
        lastArgv = runCatching { AgyStderrDigest.argvShape(session.spawned.argv) }.getOrNull()
    }

    private fun stderrDigestOf(session: Session?): Map<String, Any?> = session
        ?.let {
            runCatching {
                AgyStderrDigest.digest(it.client.stderrTail(), it.client.stderrSeenLines())
            }.getOrNull()
        }
        ?: lastStderr
        ?: AgyStderrDigest.digest(emptyList())

    private fun argvShapeOf(session: Session?): Map<String, Any?>? = session
        ?.let { runCatching { AgyStderrDigest.argvShape(it.spawned.argv) }.getOrNull() }
        ?: lastArgv

    // ── typed operations ─────────────────────────────────────────────────────────────

    /** Creates the agent session the chat will use. No prompt is sent here. */
    fun newSession(token: Any?, context: Context, cwd: String?): Map<String, Any?> {
        if (!access.canAct(token)) return notOwner()
        val session = live ?: return notRunning()
        val directory = cwd?.takeIf { it.startsWith("/") } ?: AgyAcpPolicy.GUEST_HOME
        val call = runCatching { session.client.newSession(directory) }.getOrNull()
            ?: return failure(AgyAcpCodes.STATE, "agy 会话无法创建")
        val id = (call as? AgyCall.Ok<*>)?.value as? String
            ?: return failureOf(call)
        // Replaced only now that the agent answered: a failed `session/new` leaves the previous
        // session, with its pending approvals, exactly as it was.
        forgetPendingApprovals(session)
        // The catalog is the answer's, read back from the client that just adopted the session:
        // an empty list means the agent advertised no selectable option, and Dart says so.
        return linkedMapOf(
            "ok" to true,
            "sessionId" to id,
            "configOptions" to configOptionsJson(session.client.configOptions()),
            "error" to null,
        )
    }

    /**
     * Resumes **one** stored agent session the person picked, through the client's own
     * `resumeSession`. Nothing is generated, edited or replayed: if the agent did not advertise
     * `session/load`, the client refuses and so does the channel.
     */
    fun loadSession(token: Any?, context: Context, sessionId: String?, cwd: String?): Map<String, Any?> {
        if (!access.canAct(token)) return notOwner()
        val session = live ?: return notRunning()
        val id = sessionId?.takeIf { it.isNotBlank() } ?: return invalid("缺少会话标识")
        if (lastAgent?.loadSession != true) {
            return failure(AgyAcpCodes.UNSUPPORTED_CAPABILITY, "agy 没有声明支持恢复会话")
        }
        val directory = cwd?.takeIf { it.startsWith("/") } ?: AgyAcpPolicy.GUEST_HOME
        val call = runCatching { session.client.resumeSession(id, directory) }.getOrNull()
            ?: return failure(AgyAcpCodes.STATE, "agy 无法恢复这个会话")
        val loaded = (call as? AgyCall.Ok<*>)?.value as? AgyLoadedSession
            ?: return failureOf(call)
        // Resuming replaced the session, so its approvals are the only ones that survive.
        forgetPendingApprovals(session)
        // A reattach shows the resumed session's own values: the agent's `session/load` answer is
        // what the client adopted, not anything this page remembered before.
        return linkedMapOf(
            "ok" to true,
            "sessionId" to loaded.sessionId,
            "configOptions" to configOptionsJson(session.client.configOptions()),
            "replay" to replayJson(loaded.replay),
            "error" to null,
        )
    }

    /** One prompt for the visible session. The host never composes, edits or replays prompts. */
    fun prompt(
        token: Any?,
        context: Context,
        sessionId: String?,
        text: String?,
        images: List<Map<String, Any?>> = emptyList(),
    ): Map<String, Any?> {
        if (!access.canAct(token)) return notOwner()
        val session = live ?: return notRunning()
        val prompt = text?.takeIf { it.isNotBlank() }
        // A prompt is text, or an image the agent said it accepts, or both — never nothing.
        val blocks = imageBlocks(session, images)
        if (blocks == null) return invalid("图片格式不被接受")
        if (prompt == null && blocks.isEmpty()) return invalid("提示内容为空")
        sessionId?.takeIf { it.isNotBlank() }?.let { expected ->
            // A prompt belongs to the session the person is looking at: a different id is refused,
            // never redirected into whatever session happens to be current.
            if (session.client.sessionId != null && expected != session.client.sessionId) {
                return invalid("会话标识与当前会话不一致")
            }
        }
        val call = runCatching { session.client.sendPrompt(prompt ?: "", blocks) }.getOrNull()
            ?: return failure(AgyAcpCodes.STATE, "agy 无法接收提示")
        val turn = (call as? AgyCall.Ok<*>)?.value as? AgyTurn
            ?: return failureOf(call)
        return linkedMapOf(
            "ok" to true,
            "sessionId" to session.client.sessionId,
            "stopReason" to turn.stopReason,
            "cancelled" to turn.cancelled,
            "error" to null,
        )
    }

    fun cancel(token: Any?, context: Context): Map<String, Any?> {
        if (!access.canAct(token)) return notOwner()
        val session = live ?: return notRunning()
        val cancelled = runCatching { session.client.cancelTurn() }.getOrDefault(false)
        return linkedMapOf(
            "ok" to true,
            "cancelled" to cancelled,
            // Where the turn stands **after** the instruction: `cancelling` means the agent still
            // owes an answer (the page keeps its busy face), `idle` that there was nothing left to
            // stop, `stuck` that it already ignored one stop. Nothing is killed either way.
            "turn" to session.client.pollTurn().wire,
            "turnId" to session.client.turnId(),
            "error" to null,
        )
    }


    /**
     * Changes one session selector — the model picker is `configId == "model"` — through ACP's
     * `session/set_config_option`.
     *
     * What this never does: touch [AgyAcpState], stop a running turn, or re-open the session. A
     * rejected selection is reported as its own code next to the picker, with the previous value
     * still in force. [sessionId] is checked against the live session first, so a tap that lands
     * after the person switched sessions can only be refused, never applied to the new one.
     */
    fun setConfigOption(
        token: Any?,
        context: Context,
        sessionId: String?,
        configId: String?,
        value: String?,
    ): Map<String, Any?> {
        if (!access.canAct(token)) return notOwner()
        val session = live ?: return notRunning()
        val option = configId?.takeIf { it.isNotBlank() } ?: return invalid("缺少配置项标识")
        val chosen = value?.takeIf { it.isNotBlank() } ?: return invalid("缺少配置项取值")
        val current = session.client.sessionId
        if (current == null) return failure(AgyAcpCodes.NOT_RUNNING, "agy 还没有会话")
        // A session id that is not the live one is stale, not redirected: the choice belonged to a
        // session that is gone.
        if (sessionId != null && sessionId.isNotBlank() && sessionId != current) {
            return failure(AgyAcpCodes.CONFIG_STALE, "这个会话已经更换，模型没有改变")
        }
        val call = runCatching { session.client.setConfigOption(option, chosen) }.getOrNull()
            ?: return failure(AgyAcpCodes.STATE, "agy 当前无法更改这项设置")
        // Only the client's answer decides: on failure nothing here changes, and on success the
        // list is the one the client just adopted from the agent's own complete state.
        return when (call) {
            is AgyCall.Err -> failureOfConfig(call.failure)
            else -> linkedMapOf(
                "ok" to true,
                "sessionId" to session.client.sessionId,
                "configId" to option,
                "configOptions" to configOptionsJson(session.client.configOptions()),
                "error" to null,
            )
        }
    }

    /**
     * Answers one permission request, exactly once, for the generation it was raised in.
     *
     * [requestId] is the opaque `"<generation>:<request id>"` string the permission event carried.
     * A null [optionId] means "no option" — the sheet was dismissed — and is sent as a
     * cancellation, never as an allow. The client keeps the definitive one-time check; the host
     * repeats it so a stale or hand-written channel message cannot get further than a refusal.
     */
    fun answer(token: Any?, context: Context, requestId: String?, optionId: String?, generation: Long): Map<String, Any?> {
        if (!access.isOwner(token)) return notOwner()
        if (!access.inForeground()) return notForeground()
        val session = live ?: return notRunning()
        AgyAcpPolicy.answerReason(requestId, generation, session.generation)?.let { code ->
            refusedAnswers++
            return failure(code, "这次授权已经失效")
        }
        val parts = requestId!!.split(':', limit = 3)
        if (parts.size != 3 || parts[0].toLongOrNull() != session.generation) {
            refusedAnswers++
            return failure(AgyAcpCodes.PERMISSION_STALE, "这次授权已经失效")
        }
        val clientGeneration = parts[1].toLongOrNull()
        val raw = parts[2]
        if (clientGeneration == null || raw.isBlank()) {
            refusedAnswers++
            return failure(AgyAcpCodes.PERMISSION_STALE, "这次授权已经失效")
        }
        if (optionId != null) {
            val kind = session.optionKinds[raw]?.get(optionId)
            AgyAcpPolicy.optionRefusal(kind)?.let { code ->
                refusedAnswers++
                return failure(code, "首版只允许一次性授权")
            }
        }
        val reply = runCatching {
            session.client.answerPermission(raw, optionId, clientGeneration)
        }.getOrNull() ?: return failure(AgyAcpCodes.STATE, "agy 当前无法处理这次授权")
        // One answer per request: the entry goes away whatever the client decided.
        session.optionKinds.remove(raw)
        return when (reply) {
            is AgyPermissionReply.Refused -> {
                refusedAnswers++
                failure(reply.code, "这次授权没有被接受")
            }
            // Selected / Rejected: both are "the client answered the agent"; the channel says which.
            else -> linkedMapOf(
                "ok" to true,
                "decision" to if (reply === AgyPermissionReply.Selected) "selected" else "cancelled",
                "error" to null,
            )
        }
    }

    // ── client wiring ────────────────────────────────────────────────────────────────

    private fun createClient(spawned: AgyAcpProcess.Spawned, generation: Long): AgyAcpClient =
        AgyAcpClient(spawned.process, listenerFor(generation))

    /**
     * The listener maps the client's **typed** callbacks onto the channel's typed events.
     *
     * The generation on every event is the client's own session generation — the one an answer
     * must name — so an approval can only ever land in the session it was raised in.
     */
    private fun listenerFor(sessionGeneration: Long): AgyAcpClient.Listener {
        var seq = 0L
        return object : AgyAcpClient.Listener {
            override fun onUpdate(update: AgyUpdate, sessionId: String, generation: Long) {
                val typed = when (update) {
                    is AgyUpdate.Text -> linkedMapOf(
                        "sessionUpdate" to "agent_message_chunk",
                        "from" to update.from.name.lowercase(),
                        "text" to update.text,
                    )
                    is AgyUpdate.ToolCall -> linkedMapOf(
                        "sessionUpdate" to "tool_call",
                        "toolCallId" to update.toolCallId,
                        "title" to update.title,
                        "kind" to update.kind,
                        "status" to update.status,
                        "content" to toolContentJson(update.content),
                    )
                    is AgyUpdate.Plan -> linkedMapOf(
                        "sessionUpdate" to "plan",
                        "entries" to update.entries,
                    )
                    // The agent's own selector change (ACP `config_option_update`): the page adopts
                    // this list exactly like an answer to its own set.
                    is AgyUpdate.ConfigOptions -> linkedMapOf(
                        "sessionUpdate" to "config_option_update",
                        "configOptions" to configOptionsJson(update.options),
                    )
                    is AgyUpdate.Other -> linkedMapOf(
                        "sessionUpdate" to "other",
                        "kind" to update.kind,
                    )
                }
                publish(
                    linkedMapOf(
                        "type" to "update",
                        "generation" to sessionGeneration,
                        "clientGeneration" to generation,
                        "sessionId" to sessionId,
                        "seq" to ++seq,
                        "update" to typed,
                    ),
                )
            }

            override fun onPermissionRequest(request: AgyPermissionRequest) {
                val session = live ?: return
                // This listener belongs to the session it was made for. A delivery that arrives after
                // that session was replaced must not write its request into the live one: the id and
                // the option kinds would then describe an approval the person cannot answer, and the
                // published card would carry the new epoch for an old agent's question.
                if (session.generation != sessionGeneration) return
                val options = request.options.map { option ->
                    linkedMapOf(
                        "optionId" to option.optionId,
                        "kind" to option.kind,
                        "label" to option.name,
                    )
                }
                session.optionKinds[request.requestId] = request.options.associate { it.optionId to it.kind }
                // Opaque to Flutter: host epoch (a restart can never be replayed into) +
                // client generation (the client's own stamp) + its request id.
                val publishedId = "${session.generation}:${request.generation}:${request.requestId}"
                session.permissionIds[request.requestId] = publishedId
                permissionEvents++
                publish(
                    linkedMapOf(
                        "type" to "permission",
                        "generation" to session.generation,
                        "clientGeneration" to request.generation,
                        "sessionId" to request.sessionId,
                        "requestId" to publishedId,
                        // Title, id and kind are the bounded context a person needs to decide;
                        // nothing is inferred beyond what the agent already said.
                        "toolCall" to linkedMapOf(
                            "toolCallId" to request.toolCallId,
                            "title" to request.title,
                            "kind" to request.kind,
                        ),
                        "options" to options,
                        "durableOptions" to request.durableOptions,
                        "expiresAtMs" to (System.currentTimeMillis() + AgyAcpPolicy.PERMISSION_DEADLINE_MS),
                    ),
                )
            }

            override fun onPermissionExpired(requestId: String) {
                val session = live ?: return
                // Same rule as `onPermissionRequest`: an expiry from a retired session's listener must
                // not clear a raw id that the live session happens to carry.
                if (session.generation != sessionGeneration) return
                session.optionKinds.remove(requestId)
                // The id the card was created with, never a rebuilt one: the client generation in
                // it is what an answer would be checked against, and the card is matched by it.
                val publishedId = session.permissionIds.remove(requestId) ?: return
                publish(
                    linkedMapOf(
                        "type" to "permission_expired",
                        "generation" to session.generation,
                        "requestId" to publishedId,
                    ),
                )
            }

            override fun onUnsupportedRequest(method: String) {
                // A server request this app does not implement (fs, terminal). The method name is
                // a protocol constant, not content, so it is safe to name.
                publish(
                    linkedMapOf(
                        "type" to "unsupported_request",
                        "generation" to sessionGeneration,
                        "method" to method,
                    ),
                )
            }

            override fun onTurnStarted(turnId: Long) {
                val session = live ?: return
                publish(
                    linkedMapOf(
                        "type" to "turn",
                        "generation" to session.generation,
                        "clientGeneration" to sessionGeneration,
                        "sessionId" to session.client.sessionId,
                        "seq" to ++seq,
                        "state" to AgyAcpState.TURN_PROMPTING,
                        "turnId" to turnId,
                        "stopReason" to null,
                    ),
                )
            }

            override fun onTurnSettled(turnId: Long, stopReason: String?) {
                // The session may already be gone (a stop retires it before the answer lands); the
                // page that pressed 停止 does not need an event about a turn it just ended.
                val session = live ?: return
                publish(
                    linkedMapOf(
                        "type" to "turn",
                        "generation" to session.generation,
                        "clientGeneration" to sessionGeneration,
                        "sessionId" to session.client.sessionId,
                        "seq" to ++seq,
                        "state" to AgyAcpState.TURN_IDLE,
                        "turnId" to turnId,
                        // The agent's own word for how it ended (`end_turn`, `cancelled`, …), or null
                        // for a late answer this side had already given up waiting for.
                        "stopReason" to stopReason,
                    ),
                )
            }

            override fun onTurnStuck(turnId: Long) {
                val session = live ?: return
                publish(
                    linkedMapOf(
                        "type" to "turn",
                        "generation" to session.generation,
                        "clientGeneration" to sessionGeneration,
                        "sessionId" to session.client.sessionId,
                        "seq" to ++seq,
                        "state" to AgyAcpState.TURN_STUCK,
                        "turnId" to turnId,
                        "stopReason" to null,
                    ),
                )
            }

            override fun onFault(fault: AgyFault) {
                // The client's terminal path (`terminate`) already reaps the process and reaps the
                // pipes; the host only has to stop believing the session is alive. Otherwise a
                // dead child would read as `running` until someone happened to call `stop`.
                live?.takeIf { it.generation == sessionGeneration }?.let { retire(it, fault.kind.name) }
                publish(
                    linkedMapOf(
                        "type" to "fault",
                        "generation" to sessionGeneration,
                        "code" to AgyAcpCodes.FAULT,
                        // A generic sentence: the fault's own detail stays in the client.
                        "kind" to fault.kind.name,
                        "message" to "agy 协议层报告了错误",
                    ),
                )
            }
        }
    }

    // ── helpers ──────────────────────────────────────────────────────────────────────

    /**
     * The history a `session/load` replayed, as the load answer carries it.
     *
     * `authority` says exactly what this list is: everything the agent replayed **before it answered
     * the load** — not a claim that the agent replayed its whole history. `dropped` counts what did
     * not fit the client's bound, so the page can say "only the recent part came back" instead of
     * pretending, and `permissionsCancelled` records the prompts a load refused on the person's
     * behalf (a load never asks anything interactively).
     */
    private fun replayJson(replay: AgyReplay): Map<String, Any?> = linkedMapOf(
        "authority" to AgyReplay.AUTHORITY,
        "complete" to replay.complete,
        "received" to replay.received,
        "dropped" to replay.dropped,
        "permissionsCancelled" to replay.permissionsCancelled,
        "items" to replay.updates.map { update -> replayItemJson(update) },
    )

    /** One replayed step, in the same vocabulary the live `update` event uses. */
    private fun replayItemJson(update: AgyUpdate): Map<String, Any?> = when (update) {
        is AgyUpdate.Text -> linkedMapOf(
            "sessionUpdate" to if (update.from == AgyUpdate.TextFrom.USER) "user_message_chunk" else "agent_message_chunk",
            "from" to update.from.name.lowercase(),
            "text" to update.text,
        )
        is AgyUpdate.ToolCall -> linkedMapOf(
            "sessionUpdate" to "tool_call",
            "toolCallId" to update.toolCallId,
            "title" to update.title,
            "kind" to update.kind,
            "status" to update.status,
            "content" to toolContentJson(update.content),
        )
        is AgyUpdate.Plan -> linkedMapOf(
            "sessionUpdate" to "plan",
            "entries" to update.entries,
        )
        // A selector the agent changed while replaying is not history: the picker already reads the
        // session's own catalog, and turning it into a row would put a non-message line in the
        // middle of the conversation.
        is AgyUpdate.ConfigOptions -> linkedMapOf("sessionUpdate" to "config_option_update")
        is AgyUpdate.Other -> linkedMapOf("sessionUpdate" to "other", "kind" to update.kind)
    }

    /**
     * A tool call's bounded content, as the channel carries it: `text` and `diff` only.
     *
     * `truncated` is per piece, so the page can say "已截断" without guessing from lengths. Nothing
     * here re-reads the wire: the client already dropped what it does not understand.
     */
    private fun toolContentJson(content: List<AgyUpdate.AgyToolContent>): List<Map<String, Any?>> =
        content.map { piece ->
            when (piece) {
                is AgyUpdate.AgyToolContent.Text -> linkedMapOf(
                    "kind" to "text",
                    "text" to piece.text,
                    "truncated" to piece.truncated,
                )
                is AgyUpdate.AgyToolContent.Diff -> linkedMapOf(
                    "kind" to "diff",
                    "path" to piece.path,
                    "oldText" to piece.oldText,
                    "newText" to piece.newText,
                    "truncated" to piece.truncated,
                )
            }
        }

    /**
     * The channel shape of a session's selectors: only what the agent sent, nothing derived.
     *
     * `category` and `description` stay null when the agent omitted them; `currentValue` stays null
     * when it was not a string, so the page can say "the agent did not say" instead of guessing.
     */
    private fun configOptionsJson(options: List<AgyConfigOption>): List<Map<String, Any?>> =
        options.map { option ->
            linkedMapOf(
                "id" to option.id,
                "name" to option.name,
                "category" to option.category,
                "type" to option.type,
                "description" to option.description,
                "currentValue" to option.currentValue,
                "options" to option.options.map { value ->
                    linkedMapOf(
                        "value" to value.value,
                        "name" to value.name,
                        "description" to value.description,
                    )
                },
            )
        }

    /** Drops every approval the replaced session had pending: none of them may apply to the next. */
    private fun forgetPendingApprovals(session: Session) {
        session.optionKinds.clear()
        session.permissionIds.clear()
    }

    private fun failureOf(call: AgyCall<*>): Map<String, Any?> = when (call) {
        is AgyCall.Ok<*> -> failure(AgyAcpCodes.PROTOCOL, "agy 的响应无法读取")
        is AgyCall.Err -> failureOf(call.failure)
    }

    /**
     * Maps a protocol failure onto the app's vocabulary with one generic sentence.
     *
     * Structural on purpose (the failure's own class name): a `detail` string may carry wire text,
     * and the person needs something they can act on, not a transcript. The client keeps the detail.
     */
    private fun failureOf(failure: Any): Map<String, Any?> {
        val name = failure::class.simpleName.orEmpty()
        val (code, message) = when {
            name.contains("Rejected", ignoreCase = true) -> AgyAcpCodes.REJECTED to "agy 拒绝了这次请求"
            name.contains("Transport", ignoreCase = true) -> AgyAcpCodes.TRANSPORT to "与 agy 的管道已经断开"
            name.contains("Protocol", ignoreCase = true) -> AgyAcpCodes.PROTOCOL to "agy 的响应无法解析"
            name.contains("Timeout", ignoreCase = true) -> AgyAcpCodes.TIMEOUT to "等待 agy 响应超时"
            else -> AgyAcpCodes.STATE to "agy 当前无法执行这个操作"
        }
        return failure(code, message)
    }

    /**
     * A selector-change failure, mapped so Dart can tell "the agent refused this value" (keep the
     * old one, show its reason) from "the connection is gone" (the page's normal fault path).
     */
    private fun failureOfConfig(failure: AgyFailure): Map<String, Any?> {
        val mapped = failureOf(failure)
        val code = (mapped["error"] as? Map<*, *>)?.get("code") as? String
        val message = "模型没有改变"
        return when (code) {
            AgyAcpCodes.REJECTED -> failure(AgyAcpCodes.CONFIG_REJECTED, message)
            AgyAcpCodes.STATE -> failure(AgyAcpCodes.CONFIG_UNAVAILABLE, message)
            else -> failure(code ?: AgyAcpCodes.STATE, message)
        }
    }

    /**
     * The `{type:"image", mimeType, data}` blocks for one prompt, or **null** when the request cannot
     * be honoured (the agent never claimed images, or an entry is not a `{mimeType, data}` pair).
     *
     * Nothing is transcoded, resized or sniffed here: the bytes are the caller's, passed through
     * exactly. A refusal never echoes the image: the channel only ever says "not accepted".
     */
    private fun imageBlocks(session: Session, images: List<Map<String, Any?>>): List<JSONObject>? {
        if (images.isEmpty()) return emptyList()
        // The agent's own claim, and nothing else: an image is never sent to an agent that did not
        // say it takes one.
        if (lastAgent?.promptImages != true) return null
        // Shape, MIME whitelist, per-image and total size and base64 validity all live in one place
        // (`AgyImageContent`), so the same limits hold here and in the composer.
        return when (val parsed = AgyImageContent.parse(images)) {
            is AgyImageContent.Parsed.Ok -> parsed.blocks
            is AgyImageContent.Parsed.Rejected -> null
        }
    }

    private fun notOwner(): Map<String, Any?> =
        linkedMapOf("ok" to false, "error" to error(AgyAcpCodes.NOT_OWNER, "当前界面不持有 agy 会话"))

    private fun notForeground(): Map<String, Any?> =
        linkedMapOf("ok" to false, "error" to error(AgyAcpCodes.NOT_FOREGROUND, "App 不在前台，不能授权"))

    private fun notRunning(): Map<String, Any?> =
        linkedMapOf("ok" to false, "error" to error(AgyAcpCodes.NOT_RUNNING, "agy 没有在运行"))

    private fun invalid(message: String): Map<String, Any?> =
        linkedMapOf("ok" to false, "error" to error(AgyAcpCodes.INVALID_ARGUMENT, message))

    private fun fail(code: String, message: String): Map<String, Any?> =
        status() + linkedMapOf("ok" to false, "error" to error(code, message))

    private fun failure(code: String, message: String): Map<String, Any?> =
        linkedMapOf("ok" to false, "error" to error(code, message))

    private fun error(code: String, message: String): Map<String, Any?> =
        linkedMapOf("code" to code, "message" to message)

    /**
     * Publishes one event, oldest-first when the sink is slower than the agent.
     *
     * A full outbox drops its **oldest** event and counts it (`diagnostics.events.dropped`): a
     * transcript is a stream, and blocking the reader to preserve an ancient chunk would stall the
     * agent instead. Everything dropped is counted, so nothing is lost silently.
     */
    private fun publish(event: Map<String, Any?>) {
        synchronized(outbox) {
            val size = event.toString().length
            while (outbox.isNotEmpty() && (outbox.size >= MAX_EVENTS || outboxChars + size > MAX_EVENT_CHARS)) {
                val evicted = outbox.removeFirst()
                outboxChars -= evicted.toString().length
                dropped++
            }
            outbox.add(event)
            outboxChars += size
        }
        emitted++
        if (!draining) {
            draining = true
            main.post(drainRunnable)
        }
    }

    private fun drain() {
        val events = ArrayList<Map<String, Any?>>()
        synchronized(outbox) {
            while (outbox.isNotEmpty()) events.add(outbox.removeFirst())
            outboxChars = 0
        }
        draining = false
        val target = sink ?: return
        for (event in events) runCatching { target(event) }
    }
}
