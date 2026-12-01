package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.AcpWire
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationContract
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationGate
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnBusy
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationDirection
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationScope
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.PiRpcWire
import java.util.Collections
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

/**
 * One delegated answer, or one refusal. Never a fabricated success: [ok] is true only when the
 * child's own response said `success`.
 */
data class DelegationAnswer(
    val ok: Boolean,
    /** The child's visible text, best effort. Null when this build cannot read it. */
    val text: String?,
    /** Refusal or child error code; null when [ok]. */
    val error: String?,
    /** True when the child reported the turn over (`agent_settled` / prompt result). */
    val settled: Boolean = false,
    /** How many records arrived while waiting. Diagnostics only. */
    val records: Int = 0,
) {
    fun toMap(): Map<String, Any?> = mapOf(
        "ok" to ok, "text" to text, "error" to error, "settled" to settled, "records" to records,
    )
}

/**
 * The on-device delegation adapters: master → one child, one hop, distinct identities.
 *
 * The app's master is the DSH engine's chat: it owns the model choice and the conversation. A
 * delegation hands **one prompt** to a Pi child and returns its answer. What the adapters enforce
 * before a byte is written:
 *
 *  - the child is the process this app started (pid + start time + uid), not merely "a pi";
 *  - the child is not the master ([DelegationScope.masterIdentity]);
 *  - the child's home and session dir do not overlap the master's home
 *    ([DelegationContract.check]) — the child cannot write the master's sessions;
 *  - the child's argv is the fixed program with no MCP, so the child has no way to delegate again
 *    (single hop);
 *  - the prompt is one bounded record.
 *
 * A refusal returns the contract's code and nothing is sent. Cancellation is the child's own
 * (`abort` / `session/cancel`); a timeout never kills the child.
 */
object PiDelegation {
    /** Longest a delegation waits for the child's own response. */
    const val DEFAULT_TIMEOUT_MS = 600_000L

    /** After a successful response, how long to wait for the turn to settle. */
    private const val SETTLE_GRACE_MS = 2_000L

    private val counter = AtomicLong(0)

    /**
     * The delegated child's own agent dir: **isolated** from the host's `/root/.pi/agent`.
     *
     * A delegation must not run on the host's identity (its auth, its model choice, its state), so
     * the child gets a fresh home and the person sets it up explicitly — `DelegationSetup` writes the
     * guidance there. Nothing is copied, symlinked, logged in or read by this app; a child with no
     * model of its own answers `delegate_child_no_model`.
     */
    const val DELEGATED_AGENT = "${PiLifecycle.ENGINE_HOME}-pi-child/.pi/agent"

    private const val READY_TIMEOUT_MS = 10_000L

    /**
     * The scope for a Pi child of this app. [masterHome] is the engine's state home; the child's
     * home is Pi's own agent dir and its sessions are ephemeral (`--no-session`).
     */
    fun scopeFor(
        child: PiProcess,
        masterIdentity: HostIdentity?,
        masterHome: String = PiLifecycle.ENGINE_HOME,
    ): DelegationScope = DelegationScope(
        direction = DelegationDirection.TO_PI,
        masterIdentity = masterIdentity,
        childIdentity = child.identity,
        masterHome = masterHome,
        childHome = PiLifecycle.AGENT_DIR,
        childSessionDir = null,
        childArgs = child.launchArgv,
        depth = 1,
    )

    /**
     * Sends one prompt to [child] and waits for its answer. Blocking: call it on a worker thread,
     * never on the platform thread.
     */
    fun delegate(
        child: PiProcess,
        masterIdentity: HostIdentity?,
        prompt: String,
        timeoutMs: Long = DEFAULT_TIMEOUT_MS,
        masterHome: String = PiLifecycle.ENGINE_HOME,
        direction: EngineMode = EngineMode.DSH,
    ): DelegationAnswer {
        if (!DelegationGate.tryBegin(direction)) return DelegationAnswer(false, null, DelegationGate.BUSY)
        TurnBusy.enter(direction)
        try {
            return delegateRunning(child, masterIdentity, prompt, timeoutMs, masterHome)
        } finally {
            TurnBusy.exit(direction)
            DelegationGate.end(direction)
        }
    }

    /**
     * DSH master → Pi child, with the child owned by the app.
     *
     * The child is started here, for this one task, with its own agent dir and its own record (not a
     * host record), then stopped when the answer returns. That is the single delegation path: the
     * tool server forwards the request, the app spawns, records, gates and stops.
     */
    fun delegateChild(
        context: android.content.Context,
        manifest: io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest,
        rootfs: java.io.File,
        masterIdentity: HostIdentity?,
        prompt: String,
        timeoutMs: Long = DEFAULT_TIMEOUT_MS,
        /** The master's turn in [direction]: the delegation is cancelled with that turn. */
        turn: String? = null,
        direction: EngineMode = EngineMode.DSH,
    ): DelegationAnswer {
        DelegationContract.promptReason(prompt)?.let { return DelegationAnswer(false, null, it) }
        if (!DelegationGate.tryBegin(direction)) return DelegationAnswer(false, null, DelegationGate.BUSY)
        TurnBusy.enter(direction)
        val listener = object : PiProcess.Listener {
            override fun onRecord(record: Map<String, Any?>) = Unit
            override fun onFatal(code: String, detail: String) = Unit
        }
        val child = PiProcess(
            context, manifest, rootfs, listener,
            agentDir = DELEGATED_AGENT,
            recordAsHost = false,
            delegatedDirection = direction,
        )
        DelegationSetup.notePiChild(context)
        if (turn != null) {
            DelegationCoordinator.register(direction, turn) { runCatching { child.stop("cancelled") } }
        }
        try {
            val started = runCatching { child.start("manual") }.getOrElse { error ->
                return DelegationAnswer(false, null, (error as? PiFailure)?.code ?: "delegate_spawn_failed")
            }
            if (!awaitReady(child, READY_TIMEOUT_MS)) {
                // A Pi child with no model exits before it ever answers: name that, do not report a
                // timeout that sends the person looking for a network problem.
                val noModel = child.exitCode == 1 || child.exitCode == null
                return DelegationAnswer(false, null, if (noModel) "delegate_child_no_model" else "delegate_child_not_ready")
            }
            return delegateRunning(child, masterIdentity, prompt, timeoutMs, PiLifecycle.ENGINE_HOME)
        } finally {
            if (turn != null) DelegationCoordinator.unregister(direction, turn)
            runCatching { child.stop("delegated") }
            TurnBusy.exit(direction)
            DelegationGate.end(direction)
        }
    }

    /** The gated, running-child path: contract first, then one prompt, one answer. */
    private fun delegateRunning(
        child: PiProcess,
        masterIdentity: HostIdentity?,
        prompt: String,
        timeoutMs: Long,
        masterHome: String,
    ): DelegationAnswer {
        DelegationContract.promptReason(prompt)?.let { return DelegationAnswer(false, null, it) }
        DelegationContract.check(scopeFor(child, masterIdentity, masterHome))?.let {
            return DelegationAnswer(false, null, it)
        }
        if (child.state != PiProcess.State.RUNNING) return DelegationAnswer(false, null, "delegate_not_running")

        val id = "d${counter.incrementAndGet()}"
        val response = AtomicReference<String?>(null)
        val responseLatch = CountDownLatch(1)
        val settledLatch = CountDownLatch(1)
        val texts = Collections.synchronizedList(ArrayList<String>())

        child.recordSink = { line ->
            when {
                PiRpcWire.responseFor(line, id) -> {
                    response.compareAndSet(null, line)
                    responseLatch.countDown()
                }
                PiRpcWire.settled(line) -> settledLatch.countDown()
                else -> PiRpcWire.textOf(line)?.let { text -> texts.add(text) }
            }
        }
        try {
            val sent = runCatching { child.send(PiRpcWire.promptRecord(id, prompt)) }
            sent.exceptionOrNull()?.let { failure ->
                return DelegationAnswer(
                    false, null,
                    (failure as? PiFailure)?.code ?: "delegate_send_failed",
                    records = count(texts),
                )
            }
            val deadline = System.nanoTime() + timeoutMs * 1_000_000L
            if (!responseLatch.await(timeoutMs, TimeUnit.MILLISECONDS)) {
                return DelegationAnswer(false, joinText(texts), "delegate_timeout", records = count(texts))
            }
            val record = response.get()
                ?: return DelegationAnswer(false, joinText(texts), "delegate_no_response", records = count(texts))
            if (!PiRpcWire.success(record)) {
                return DelegationAnswer(
                    false, joinText(texts),
                    PiRpcWire.errorOf(record) ?: "delegate_failed",
                    records = count(texts),
                )
            }
            val remaining = ((deadline - System.nanoTime()) / 1_000_000L).coerceIn(0L, SETTLE_GRACE_MS)
            val settled = settledLatch.await(remaining, TimeUnit.MILLISECONDS)
            return DelegationAnswer(true, joinText(texts) ?: PiRpcWire.textOf(record), null, settled, count(texts))
        } finally {
            child.recordSink = null
        }
    }

    /** Waits for the child's own `get_state` answer: a spawned child is not a ready one. */
    private fun awaitReady(child: PiProcess, timeoutMs: Long): Boolean {
        val latch = CountDownLatch(1)
        val previous = child.recordSink
        child.recordSink = { line ->
            runCatching { previous?.invoke(line) }
            if (PiRpcWire.isResponse(line)) latch.countDown()
        }
        return try {
            runCatching { child.send("""{"id":"ready","type":"get_state"}""") }
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } finally {
            child.recordSink = previous
        }
    }

    private fun count(texts: MutableList<String>): Int = synchronized(texts) { texts.size }

    private fun joinText(texts: MutableList<String>): String? = synchronized(texts) {
        texts.joinToString("").takeIf { it.isNotEmpty() }
    }
}

/** The byte transport an ACP child is driven over: one LF-terminated JSON record per call. */
interface AcpTransport {
    /** Writes one record (the transport appends the LF). */
    fun write(record: String)

    /** The next record, or null when [timeoutMs] passed with nothing to read. */
    fun read(timeoutMs: Long): String?

    /** Releases the child; idempotent. */
    fun close()
}

/**
 * Drives `dsh --profile acp` as a child over [AcpTransport].
 *
 * This is the mirrored direction (Pi as master, DSH as child), kept as a real protocol driver so
 * the same contract is enforced both ways: the child's session is created in **its own** state
 * home (`session/new` with the child's cwd, no `mcpServers`), the master's session id is never
 * passed, and a server→client permission request is answered with a one-shot cancellation instead
 * of waiting for a person who is not there.
 *
 * What is deliberately *not* wired in this build: spawning that child on the device. Its identity
 * needs its own `DSH_HOME`, which means its own credentials — a decision that belongs to the auth
 * boundary, not to this adapter. The transport is the seam: a caller that has a verified child
 * supplies it.
 */
class AcpDelegation(
    private val transport: AcpTransport,
    private val scope: DelegationScope,
) {
    private var nextId = 1

    /** One prompt, one answer. Blocking; call on a worker thread. */
    fun delegate(prompt: String, timeoutMs: Long = PiDelegation.DEFAULT_TIMEOUT_MS): DelegationAnswer {
        DelegationContract.promptReason(prompt)?.let { return DelegationAnswer(false, null, it) }
        DelegationContract.check(scope)?.let { return DelegationAnswer(false, null, it) }
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        val texts = ArrayList<String>()
        var records = 0

        val initialized = request("initialize", timeoutMs, texts) { AcpWire.initialize(it) }
        records += initialized.records
        if (initialized.error != null) return DelegationAnswer(false, null, initialized.error, records = records)

        val created = request("session/new", remaining(deadline), texts) { AcpWire.newSession(it, scope.childHome) }
        records += created.records
        val sessionId = created.sessionId
        if (created.error != null || sessionId == null) {
            return DelegationAnswer(false, null, created.error ?: "delegate_no_session", records = records)
        }

        val promptId = nextId
        nextId++
        transport.write(AcpWire.prompt(promptId, sessionId, prompt))
        var error: String? = null
        var answered = false
        while (true) {
            val left = remaining(deadline)
            if (left <= 0) break
            val line = transport.read(left) ?: break
            records++
            if (AcpWire.idOf(line) == promptId) {
                if (AcpWire.isResult(line)) answered = true else error = AcpWire.errorOf(line) ?: "delegate_failed"
                break
            }
            AcpWire.updateOf(line)?.let { params -> AcpWire.updateText(params)?.let { texts.add(it) } }
            val requestId = AcpWire.idOf(line)
            if (requestId != null && AcpWire.methodOf(line) != null) transport.write(AcpWire.cancelled(requestId))
        }
        runCatching { transport.write(AcpWire.close(nextId++, sessionId)) }
        if (error != null) {
            return DelegationAnswer(false, texts.joinToString("").takeIf { it.isNotEmpty() }, error, records = records)
        }
        if (!answered && texts.isEmpty()) return DelegationAnswer(false, null, "delegate_timeout", records = records)
        return DelegationAnswer(true, texts.joinToString("").takeIf { it.isNotEmpty() }, null, settled = answered, records = records)
    }

    private class Exchange(val error: String?, val sessionId: String?, val records: Int)

    private fun request(
        method: String,
        timeoutMs: Long,
        texts: MutableList<String>,
        build: (Int) -> String,
    ): Exchange {
        val id = nextId
        nextId++
        transport.write(build(id))
        var records = 0
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (true) {
            val left = remaining(deadline)
            if (left <= 0) break
            val line = transport.read(left) ?: break
            records++
            if (AcpWire.idOf(line) == id) {
                if (AcpWire.isResult(line)) return Exchange(null, AcpWire.sessionIdOf(line), records)
                return Exchange(AcpWire.errorOf(line) ?: "$method failed", null, records)
            }
            AcpWire.updateOf(line)?.let { params -> AcpWire.updateText(params)?.let { texts.add(it) } }
        }
        return Exchange("delegate_timeout", null, records)
    }

    private fun remaining(deadline: Long): Long = ((deadline - System.nanoTime()) / 1_000_000L).coerceAtLeast(0L)
}
