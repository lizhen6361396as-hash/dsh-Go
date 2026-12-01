package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.files.GuestFiles
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationTurns
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnAccounting
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnBusy
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.IndependentCode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeCode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Verdict
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Flutter seam for exactly one Pi rpc subprocess: MethodChannel `dsh/pi` and EventChannel
 * `dsh/pi/events`.
 *
 * Contract (v2):
 *  - records are newline-delimited JSON in both directions; this class never parses them, so
 *    Pi's message types stay owned by Dart;
 *  - nothing is dropped silently — a full queue or an oversized record stops the session with
 *    `{type:"error", restartable:true}` and an `exit` record;
 *  - raw stderr is never pushed: `status` carries a line count and `diagnostics` returns a short
 *    redacted tail only when the app asks for it;
 *  - `started` is delivered before the `start` result, because both are posted to the platform
 *    thread in that order; an `exit` may arrive before or after a `stop` result.
 *
 * Contract v3 adds the attachment seam and changes nothing about v2:
 *  - `caps` reports the record cap and the staging rules, so Dart bounds a prompt instead of
 *    discovering the limit as a refused write;
 *  - `stageAttachment` writes one picked file into `root/pi-inbox` inside the app's own rootfs
 *    and answers its guest path — Pi 1.7's `prompt` has no file field, its `read` tool does;
 *  - `clearAttachments` empties that directory again. Nothing here reads the phone's storage,
 *    scans a directory for content or uploads anything: the bytes come from Flutter, the path
 *    goes back to Flutter.
 *
 * Lifecycle operations run one at a time on a single worker, so a rapid start/stop sequence is
 * ordered and can never leave two processes behind.
 *
 * Every start goes through `PiLifecycle.authorize` first (independent-host arbitration): a refusal
 * is returned as its own code and nothing is spawned. `start` takes an optional `auto` flag for
 * the automatic path, which uses the verdict the launch path already authorised; without it the
 * call is a manual start. `recover` re-runs the recovery decision, and `status.independent` reports
 * the last verdict, the record and whether the engine's cleanup is leaving the host alone.
 */
class PiPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null

    /**
     * A channel of its own for the mode readback.
     *
     * `dsh/pi/events` belongs to the Pi stdio host: a second listener on one EventChannel replaces
     * the other's sink, so the mode could not be followed while Pi was running — and the host's
     * records could not be followed while it was not. Two channels, one sink each, no interference.
     */
    private var modeEvents: EventChannel? = null
    private var modeSink: EventChannel.EventSink? = null
    private var appContext: Context? = null
    private var sink: EventChannel.EventSink? = null
    private var pi: PiProcess? = null

    private val main = Handler(Looper.getMainLooper())
    private val work: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "pi-lifecycle").apply { isDaemon = true }
    }
    /**
     * The lead buffer this session was sized for ([PiEventBudget.forHeap]), and the queue it applies
     * to. Declared in this order: the limits exist before the queue reads them.
     */
    @Volatile private var queueLimits = PiEventBudget.forHeap(deviceMaxMemory())

    private val queue = PiEvents(queueLimits.records, queueLimits.bytes)

    /** Guards [draining]; the flag itself is only touched under it. */
    private val drainLock = Any()
    @Volatile private var draining = false

    /**
     * The last time the queue ran out of room, for `diagnostics`: how deep it was, how many bytes it
     * held, how long the reader waited, whether anything was listening, and which bound was hit. Facts
     * only — never record content.
     */
    private data class Overflow(
        val depth: Int,
        val bytes: Long,
        val waitedMs: Long,
        val hadSink: Boolean,
        val blocked: String?,
        val atMs: Long,
    )

    @Volatile private var lastOverflow: Overflow? = null

    /**
     * True once this session is being stopped (for overflow, or because the person closed Pi): the
     * reader must not be parked again, because the drain that would release it is not coming. Records
     * still queue while there is room (the backlog keeps its order) and only a full queue falls back to
     * an immediate emit — nothing is dropped, and the stop path never waits.
     */
    @Volatile private var sessionClosing = false

    /**
     * Sizes the lead buffer from the heap this process may use, at the start of a session.
     *
     * Records already queued are kept — only the caps change — so a smaller budget can never drop
     * anything, it only holds the reader back sooner.
     */
    private fun applyEventBudget() {
        val limits = PiEventBudget.forHeap(deviceMaxMemory())
        queueLimits = limits
        queue.configure(limits)
    }

    /** The heap the app may use, or null when the VM will not say (then the fixed fallback applies). */
    private fun deviceMaxMemory(): Long? =
        runCatching { Runtime.getRuntime().maxMemory() }.getOrNull()?.takeIf { it > 0L }

    /**
     * Ends the parking window: from here on the reader is never parked, and anyone already parked is
     * woken. Called for every path that stops the session — including the person's own stop, whose
     * exit record would otherwise wait the whole budget on a queue that nothing will drain again.
     */
    private fun beginStop() {
        sessionClosing = true
        queue.release()
    }

    private fun overflow(offer: PiEvents.Offer): Overflow =
        Overflow(
            depth = offer.depth,
            bytes = offer.bytes,
            waitedMs = offer.waitedMs,
            hadSink = sink != null,
            blocked = offer.blocked,
            atMs = System.currentTimeMillis(),
        ).also { lastOverflow = it }

    /**
     * What the person sees in the engine page, and what a bug report needs: who was (not) reading, how
     * much piled up, which bound was hit, how long the reader waited, and that it is restartable.
     */
    private fun overflowMessage(facts: Overflow): String {
        val reader = if (facts.hadSink) {
            "the chat page stopped reading Pi's output"
        } else {
            "nothing was reading Pi's output (the chat page was not in the foreground or was closed)"
        }
        val bound = when (facts.blocked) {
            PiEvents.BLOCKED_BYTES ->
                "${facts.bytes / (1024 * 1024)} MiB of ${queue.byteLimit / (1024 * 1024)} MiB of buffered records"
            PiEvents.BLOCKED_RECORDS -> "${facts.depth} of ${queue.limit} buffered records"
            else -> "${facts.depth} of ${queue.limit} buffered records"
        }
        return "Pi is still running, but $reader: $bound piled up, and after waiting " +
            "${facts.waitedMs} ms the native layer stopped the session so it would not grow without " +
            "limit. Restart it from the engine page once a chat page is open."
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
        events = EventChannel(binding.binaryMessenger, EVENTS).also { it.setStreamHandler(this) }
        modeEvents = EventChannel(binding.binaryMessenger, MODE_EVENTS).also {
            it.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    modeSink = events
                    // The first frame is the current answer, so a listener never has to ask twice.
                    val context = appContext
                    if (context != null) {
                        val status = AppModeController.status(context)
                        val frame = LinkedHashMap<String, Any?>()
                        frame["type"] = "mode"
                        frame["committed"] = true
                        frame["detail"] = null
                        frame.putAll(status)
                        runCatching { modeSink?.success(frame) }
                    }
                }

                override fun onCancel(arguments: Any?) {
                    modeSink = null
                }
            })
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        methods = null
        events?.setStreamHandler(null)
        events = null
        modeEvents?.setStreamHandler(null)
        modeEvents = null
        modeSink = null
        sink = null
        val current = pi
        pi = null
        if (current != null) {
            // Detaching is a stop too: the exit record must not park on a queue nothing will drain.
            beginStop()
            work.execute { runCatching { current.stop("detach") } }
        }
        appContext = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        // A listener is attached: drain now. A reader thread may be parked in a full queue waiting for
        // exactly this, so the wake-up must not depend on the next record arriving.
        scheduleDrain()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(withIndependent(pi?.status() ?: stoppedStatus()))
            "diagnostics" -> result.success(
                (pi?.diagnostics() ?: emptyDiagnostics()) + ("events" to eventsDiagnostics()),
            )
            "start" -> {
                val auto = call.argument<Boolean>("auto") == true
                work.execute { start(auto, result) }
            }
            "recover" -> work.execute { arbitrate(Trigger.RECOVERY, result) }
            "mode" -> work.execute {
                val context = appContext ?: return@execute replyError(
                    result, PiFailure("no_engine", "the Flutter engine is detached"),
                )
                reply(result, AppModeController.status(context))
            }
            // The two independent switches. One call moves one side; nothing here switches modes.
            "setEngine" -> {
                val engine = EngineMode.parse(call.argument<String>("engine"))
                if (engine == null) {
                    result.error("invalid_engine", "engine must be \"dsh\" or \"pi\"", null)
                    return
                }
                val on = call.argument<Boolean>("on")
                if (on == null) {
                    result.error("invalid_message", "on is required", null)
                    return
                }
                val confirmBusy = call.argument<Boolean>("confirmBusy") == true
                work.execute { setEngine(engine, on, confirmBusy, result) }
            }
            "arbitrate" -> {
                val trigger = Trigger.parse(call.argument<String>("trigger")) ?: Trigger.MANUAL
                work.execute { arbitrate(trigger, result) }
            }
            "turn" -> {
                // A normal root turn: it carries the host's own busy flag *and* the delegation turn
                // binding, so a delegation always belongs to a turn the app knows about. The engine is
                // part of the key: both chats may have a turn open at the same time, and a delegation
                // in one direction must never borrow the other direction's turn.
                val active = call.argument<Boolean>("active") == true
                val turn = call.argument<String>("turn")
                val engine = EngineMode.parse(call.argument<String>("engine"))
                if (engine == null) {
                    result.error("invalid_engine", "engine must be \"dsh\" or \"pi\"", null)
                    return
                }
                // The counter moves exactly once per turn boundary, and never per prompt: see
                // TurnAccounting (v29 leaked one unit per prompt, and interjections multiply it). The
                // engine decides whose count moves: the DSH chat's turn is none of Pi's business — and
                // the token makes a replayed `turn {active:true}` (Dart puts a request back and
                // re-sends it) count once instead of twice.
                TurnAccounting.onTurnCall(engine, turn, active)
                if (active) {
                    DelegationTurns.begin(engine, turn, System.currentTimeMillis())
                } else {
                    // Closing a turn also stops whatever that turn started: a delegated child must
                    // not outlive the turn it belongs to.
                    DelegationCoordinator.cancel(engine, turn)
                    DelegationTurns.end(engine, turn)
                }
                result.success(
                    mapOf(
                        "busy" to TurnBusy.busy,
                        "turn" to DelegationTurns.openFor(engine),
                    ),
                )
            }
            "send" -> {
                val line = call.argument<String>("line")
                if (line == null) {
                    result.error("invalid_message", "line is required", null)
                    return
                }
                work.execute { send(line, result) }
            }
            "stop" -> {
                beginStop()
                work.execute {
                    val current = pi
                    reply(result, current?.stop("user") ?: stoppedStatus())
                }
            }
            "reap" -> work.execute {
                val current = pi
                val killed = current?.reapLeftover() == true
                reply(result, mapOf("killed" to if (killed) 1 else 0))
            }
            // Attachments (contract v4) live in their own handler: another feature adding a
            // channel method (a typed history staging call, say) touches one line of `when` and
            // one function, never the attachment block.
            else -> if (!attachmentCall(call, result)) result.notImplemented()
        }
    }

    // ── operations (single worker) ──────────────────────────────────────────────────────

    private fun start(auto: Boolean, result: MethodChannel.Result) {
        val context = appContext ?: return replyError(result, PiFailure("no_engine", "the Flutter engine is detached"))
        if (sink == null) {
            return replyError(result, PiFailure("no_event_listener", "listen to $EVENTS before starting Pi"))
        }
        val current = pi
        val currentState = current?.status()?.get("state")
        if (currentState == "starting" || currentState == "running" || currentState == "stopping") {
            return replyError(result, PiFailure("already_running", "Pi is $currentState"))
        }
        // The one gate: the independent host's lifecycle decision, before anything is spawned.
        val trigger = if (auto) Trigger.AUTOMATIC else Trigger.MANUAL
        val verdict = if (auto) {
            PiLifecycle.takePendingAutoStart() ?: PiLifecycle.authorize(context, Trigger.AUTOMATIC)
        } else {
            PiLifecycle.authorize(context, Trigger.MANUAL)
        }
        if (verdict.code == IndependentCode.REUSE) {
            // A host this app started is alive but not attached here (its Flutter engine was
            // detached and the stop has not settled). Starting a second one would break the
            // at-most-one rule, and adopting a child we hold no pipes for is not possible.
            return replyError(result, PiFailure(REUSE_UNATTACHED, "an independent Pi host is already running"))
        }
        if (!verdict.allowed) {
            return replyError(result, PiFailure(verdict.code, verdict.notes.lastOrNull() ?: verdict.code))
        }
        val manifest = try {
            RuntimeManifest.load(context)
        } catch (error: Exception) {
            return replyError(result, PiFailure("manifest_unavailable", error.message ?: error.javaClass.simpleName))
        }
        // The lead buffer is sized for this session, from the heap this process may use.
        applyEventBudget()
        val rootfs = File(context.filesDir, "runtime/rootfs")
        // The mounts are reconciled here, where the Pi host actually starts: the engine's launch path
        // may not have run at all (Pi alone is a valid state), and a mount that lags behind the
        // switches would be a tool that only appears after a restart. Both sides are written when
        // delegation is available, both are removed when it is not.
        runCatching { AppModeController.reconcileMount(context) }

        val process = PiProcess(context, manifest, rootfs, listener)
        pi = process
        // A new session gets a fresh backpressure budget, whatever the previous one ended with.
        sessionClosing = false
        queue.reopen()
        try {
            val status = process.start(trigger.wire)
            // `started` is posted before the method result, so Dart sees it first.
            emit(mapOf("type" to "started", "pid" to status["pid"], "executable" to status["executable"]))
            reply(result, status)
        } catch (failure: PiFailure) {
            emit(fault(failure.code, failure.detail))
            replyError(result, failure)
        } catch (error: Exception) {
            val failure = PiFailure("spawn_failed", error.message ?: error.javaClass.simpleName)
            emit(fault(failure.code, failure.detail))
            replyError(result, failure)
        }
    }

    /**
     * One switch, off the platform thread when it has to stop or start something: the engine stop and
     * the Pi host stop are verified, which takes up to ~12 s.
     *
     * The answer carries the switch result (`code`/`detail`/`steps`) *and* the mode read back
     * afterwards, so the UI never has to guess what happened.
     */
    private fun setEngine(
        engine: EngineMode,
        on: Boolean,
        confirmBusy: Boolean,
        result: MethodChannel.Result,
    ) {
        val context = appContext ?: return replyError(result, PiFailure("no_engine", "the Flutter engine is detached"))
        val outcome = try {
            AppModeController.setEngine(context, engine, on, confirmBusy)
        } catch (error: Exception) {
            return replyError(result, PiFailure("engine_switch_failed", error.message ?: error.javaClass.simpleName))
        }
        val committed = outcome.code == ModeCode.ENGINE_STARTED ||
            outcome.code == ModeCode.ENGINE_STOPPED ||
            outcome.code == ModeCode.ENGINE_ALREADY
        emitMode(context, outcome, committed)
        reply(result, mapOf(
            "result" to outcome.toMap(),
            "mode" to AppModeController.status(context),
        ))
    }

    /** A lifecycle decision with no child involved: recovery, or a read of the current state. */
    private fun arbitrate(trigger: Trigger, result: MethodChannel.Result) {
        val context = appContext ?: return replyError(result, PiFailure("no_engine", "the Flutter engine is detached"))
        val verdict = try {
            PiLifecycle.authorize(context, trigger)
        } catch (error: Exception) {
            return replyError(result, PiFailure("arbitration_failed", error.message ?: error.javaClass.simpleName))
        }
        reply(result, verdictMap(verdict))
    }

    private fun verdictMap(verdict: Verdict): Map<String, Any?> = mapOf(
        "code" to verdict.code,
        "allowed" to verdict.allowed,
        "startsChild" to verdict.startsChild,
        "steps" to verdict.steps.map { it.type },
        "notes" to verdict.notes,
    )

    /**
     * One record to the host's stdin.
     *
     * Deliberately **no** `TurnBusy.enter()` here: a prompt is one of several records inside a turn
     * (an interjection is another prompt in the same turn), and the turn itself is already counted by
     * `turn {active:true}`. Entering per prompt leaked one unit per prompt that nothing ever exited —
     * a leak that interjections multiply — which made every later switch report "a turn is in flight".
     */
    private fun send(line: String, result: MethodChannel.Result) {
        val current = pi ?: return replyError(result, PiFailure("not_running", "Pi is not running"))
        try {
            current.send(line)
            // Nothing is buffered natively: the record is written and flushed before this answer.
            reply(result, mapOf("accepted" to true, "queued" to 0))
        } catch (failure: PiFailure) {
            replyError(result, failure)
        }
    }

    private fun stopQuietly(reason: String) {
        beginStop()
        val current = pi
        work.execute { runCatching { current?.stop(reason) } }
    }

    // ── attachments (single worker) ─────────────────────────────────────────────────────

    /**
     * The attachment methods of contract v4, in one place.
     *
     * Returns true when [call] was one of them (answered or refused), so
     * [onMethodCall] can fall through to `notImplemented` for anything else.
     * Keeping them here is deliberate: the channel is shared, and a merge that
     * adds a method must not have to touch the attachment cases.
     */
    private fun attachmentCall(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            // What a prompt may carry, and where a file may be staged. Text and images ride in
            // the `prompt` record; anything else is handed over as a path inside the guest, so
            // nothing but the bytes the person picked ever leaves the app.
            "caps" -> result.success(caps())
            "stageAttachment" -> {
                val name = call.argument<String>("name")
                val bytes = call.argument<ByteArray>("bytes")
                val scope = call.argument<String>("scope")
                val request = call.argument<String>("request")
                if (name == null || bytes == null || scope == null || request == null) {
                    result.error("invalid_message", "name, bytes, scope and request are required", null)
                    return true
                }
                // Prompts Pi has not settled yet: their files must survive this stage.
                val active = call.argument<List<String>>("activeRequests") ?: emptyList()
                work.execute { stageAttachment(name, bytes, scope, request, active, result) }
            }
            // Scoped on purpose: there is no "empty the whole inbox" call, because that would let
            // one conversation delete a file another run is still reading.
            "clearAttachments" -> {
                val scope = call.argument<String>("scope")
                if (scope == null) {
                    result.error("invalid_message", "scope is required", null)
                    return true
                }
                work.execute { reply(result, clearAttachments(scope)) }
            }
            else -> return false
        }
        return true
    }

    /**
     * The numbers Dart must not guess: one command record's byte cap, and the staging rules.
     *
     * Reported rather than duplicated: a prompt with images is one record, so the image budget
     * is whatever is left of [PiWire.MAX_COMMAND_BYTES] after the message and the JSON envelope.
     */
    private fun caps(): Map<String, Any?> = mapOf(
        "version" to 3,
        "maxCommandBytes" to PiWire.MAX_COMMAND_BYTES,
        "maxRecordChars" to PiWire.MAX_RECORD_CHARS,
        "inlineImageBytes" to PiAttachments.inlineImageBytes(),
        "maxAttachmentBytes" to PiAttachments.MAX_FILE_BYTES,
        "maxAttachments" to PiAttachments.MAX_REQUESTS,
        "maxRequests" to PiAttachments.MAX_REQUESTS,
        "inbox" to PiAttachments.GUEST_DIR,
    )

    /**
     * Writes one picked file into the guest's inbox and answers its guest path.
     *
     * Only the bytes the caller handed over are written: no directory is scanned, no other file
     * is read, and the name is reduced to one safe segment inside [PiAttachments.GUEST_DIR].
     * The write is atomic (temp file in the same directory, then rename), so Pi's `read` tool can
     * never see a half-written file.
     */
    private fun stageAttachment(
        name: String,
        bytes: ByteArray,
        scopeRaw: String,
        requestRaw: String,
        activeRequests: List<String>,
        result: MethodChannel.Result,
    ) {
        val context = appContext ?: return replyError(result, PiFailure("no_engine", "the Flutter engine is detached"))
        val scope = PiAttachments.token(scopeRaw)
            ?: return replyError(result, PiFailure("bad_scope", "the conversation token cannot be used as a directory"))
        val request = PiAttachments.token(requestRaw)
            ?: return replyError(result, PiFailure("bad_request", "the request token cannot be used as a directory"))
        val reason = PiAttachments.reason(name, bytes.size)
        if (reason != null) return replyError(result, PiFailure(reason, "$name: $reason"))
        val safe = PiAttachments.safeName(name) ?: return replyError(result, PiFailure("bad_name", "the file name cannot be staged"))
        val rootfs = GuestFiles.rootfs(context)
        if (!rootfs.isDirectory) return replyError(result, PiFailure("rootfs_unavailable", "the runtime rootfs is not installed"))
        val dir = PiAttachments.requestDir(rootfs, scope, request)
        try {
            dir.mkdirs()
            // Only this request's directory is considered for the name, so a follow-on request can
            // never overwrite a file an earlier prompt still names.
            val existing = dir.list()?.toSet() ?: emptySet()
            val staged = PiAttachments.uniqueName(existing, safe)
                ?: return replyError(result, PiFailure("inbox_full", "999 files named like $safe are already staged"))
            val target = File(dir, staged)
            val temp = File.createTempFile(".stage-", ".tmp", dir)
            try {
                temp.writeBytes(bytes)
                Files.move(
                    temp.toPath(), target.toPath(),
                    StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE,
                )
            } finally {
                temp.delete()
            }
            // After the write, never before it: the live request keeps every file, and pruning
            // never leaves this conversation.
            PiAttachments.pruneRequests(
                PiAttachments.scopeDir(rootfs, scope),
                keep = PiAttachments.MAX_REQUESTS - 1,
                currentRequest = request,
                // A queued prompt (`steer`) is still going to read its file: it is protected by
                // name, not only by being the newest.
                activeRequests = activeRequests
                    .mapNotNull { PiAttachments.token(it) }
                    .toSet(),
            )
            reply(
                result,
                mapOf(
                    "name" to staged,
                    "guestPath" to PiAttachments.guestPath(scope, request, staged),
                    "bytes" to bytes.size,
                    "scope" to scope,
                    "request" to request,
                ),
            )
        } catch (error: Exception) {
            replyError(result, PiFailure("stage_failed", error.message ?: error.javaClass.simpleName))
        }
    }

    /**
     * Empties one conversation's staging directory, and nothing else.
     *
     * Called when that conversation is forgotten or Pi is closed for it; a different conversation
     * (or master) keeps its files, because a run there may still be reading them.
     */
    private fun clearAttachments(scopeRaw: String): Map<String, Any?> {
        val context = appContext ?: return mapOf("removed" to 0)
        val scope = PiAttachments.token(scopeRaw) ?: return mapOf("removed" to 0)
        val dir = PiAttachments.scopeDir(GuestFiles.rootfs(context), scope)
        var removed = 0
        for (request in dir.listFiles() ?: return mapOf("removed" to 0)) {
            for (file in request.listFiles() ?: emptyArray()) if (file.isFile && file.delete()) removed++
            request.delete()
        }
        dir.delete()
        return mapOf("removed" to removed)
    }

    // ── records and results ─────────────────────────────────────────────────────────────

    private val listener = object : PiProcess.Listener {
        override fun onRecord(record: Map<String, Any?>) {
            // A settled turn is the end of what a switch would cut in half. These records come from
            // the Pi host, so they settle the **Pi** count and nothing else.
            (record["line"] as? String)?.let { TurnAccounting.onRecord(EngineMode.PI, recordType(it)) }
            // Start (or resume) the drain **before** offering: if the queue is full, the drain is what
            // makes room, and nothing else would wake it up while this thread waits.
            scheduleDrain()
            if (sessionClosing) {
                // This session is already being stopped: never park the reader again (the drain that
                // would release it is not coming). The record still queues while there is room — the
                // backlog keeps its order and a later listener gets all of it — and only a full queue
                // falls back to an immediate emit. Nothing is dropped, and the stop path never waits.
                if (!queue.offer(record)) emit(record)
                return
            }
            // Backpressure, not a discard: the reader blocks here while there is no room, so it stops
            // reading Pi's stdout, the pipe fills, and Pi slows down instead of being killed. This is
            // the ordinary state of a host that runs with no chat page listening — which is why the
            // budget depends on whether anything is listening at all (see PiEventBackpressure).
            val offer = queue.offer(record, PiEventBackpressure.waitBudgetMs(sink != null))
            if (offer.queued) {
                scheduleDrain()
                return
            }
            // Still full after the wait: stop the session, and say what actually happened. A protocol
            // record is never dropped silently — a missing response would strand Dart.
            val facts = overflow(offer)
            beginStop()
            emit(
                fault(
                    "event_overflow",
                    overflowMessage(facts),
                    extra = mapOf(
                        "depth" to facts.depth,
                        "limit" to queue.limit,
                        "bytes" to facts.bytes,
                        "byteLimit" to queue.byteLimit,
                        "waitedMs" to facts.waitedMs,
                        "hadSink" to facts.hadSink,
                        "blocked" to facts.blocked,
                    ),
                ),
            )
            stopQuietly("overflow")
        }

        override fun onFatal(code: String, detail: String) {
            emit(fault(code, detail))
            stopQuietly("overflow")
        }
    }

    /** The record's `type`, when the line is JSON; null for anything this side cannot read. */
    private fun recordType(line: String): String? = try {
        org.json.JSONObject(line).optString("type").takeIf { it.isNotEmpty() }
    } catch (_: Exception) {
        null
    }

    private fun fault(code: String, message: String, extra: Map<String, Any?> = emptyMap()): Map<String, Any?> =
        LinkedHashMap<String, Any?>().apply {
            put("type", "error")
            put("code", code)
            put("message", message)
            put("restartable", true)
            putAll(extra)
        }

    /** Delivered immediately, bypassing the bounded queue: fatal notices must not wait. */
    private fun emit(event: Map<String, Any?>) {
        main.post { runCatching { sink?.success(event) } }
    }

    private fun reply(result: MethodChannel.Result, value: Any?) {
        main.post { runCatching { result.success(value) } }
    }

    private fun replyError(result: MethodChannel.Result, failure: PiFailure) {
        main.post { runCatching { result.error(failure.code, failure.detail, null) } }
    }

    private fun scheduleDrain() {
        val go = synchronized(drainLock) {
            if (draining) false else {
                draining = true
                true
            }
        }
        if (go) main.post { drain() }
    }

    /**
     * One drain tick, **level-triggered**: it looks at the sink and the queue every time instead of
     * relying on the next record to wake it up.
     *
     * That is what makes "nobody is listening" recoverable. v29 returned early when the sink was null
     * and left the flag set, so the queue only grew — and a host that runs with no chat page (a cold
     * start, or entering Pi from the host panel) filled 256 records and was killed. Now: with no sink
     * the records stay queued (nothing is dropped), the flag is released, and the moment a listener
     * attaches — `onListen` schedules this again — the backlog is delivered. A reader parked in a full
     * queue is released by that same tick.
     */
    private fun drain() {
        val target = sink
        if (target != null) {
            val batch = queue.drain(BATCH)
            for (event in batch) runCatching { target.success(event) }
        }
        synchronized(drainLock) { draining = false }
        // Whatever happened while this tick ran (a listener attached, a record arrived), one more look
        // decides — a delayed tick keeps the platform thread free instead of looping here.
        if (sink != null && queue.size() > 0) main.postDelayed({ scheduleDrain() }, DRAIN_INTERVAL_MS)
    }

    /**
     * The switch event: the authoritative readback, pushed the moment a switch settles, so Flutter can
     * move its surfaces without polling.
     *
     * The frame is the `mode` map plus `type`/`committed`/`detail`. `committed = false` means the
     * switch was refused or put back — the fields still describe what the phone is in, and `detail`
     * says why, so the UI never has to guess. Delivered on the dedicated `dsh/pi/mode` channel,
     * bypassing the bounded queue (a switch must not wait behind chat records).
     */
    private fun emitMode(context: Context, outcome: AppModeController.Result, committed: Boolean) {
        val event = LinkedHashMap<String, Any?>()
        event["type"] = "mode"
        event["committed"] = committed
        event["detail"] = outcome.detail
        event.putAll(AppModeController.status(context))
        runCatching { modeSink?.success(event) }
    }

    /** `status` plus the independent host's last decision; never starts or stops anything. */
    private fun withIndependent(status: Map<String, Any?>): Map<String, Any?> {
        val context = appContext ?: return status
        val independent = runCatching { PiLifecycle.status(context) }.getOrNull() ?: return status
        return status + ("independent" to independent)
    }

    private fun stoppedStatus(): Map<String, Any?> = mapOf(
        "state" to "stopped",
        "stage" to "idle",
        "launch" to null,
        "launchNote" to null,
        "session" to "ephemeral",
        "executable" to null,
        "pid" to null,
        "startedAtMs" to null,
        "sent" to 0L,
        "received" to 0L,
        "stderrLines" to 0L,
        "exitCode" to null,
    )

    private fun emptyDiagnostics(): Map<String, Any?> =
        mapOf("stderrTail" to emptyList<String>(), "sent" to 0L, "received" to 0L, "exitCode" to null)

    /**
     * The event queue's own facts: depth now, the cap, whether anything is listening, and the last
     * overflow (depth, wait, whether a sink existed, when). Numbers only — no record content.
     */
    private fun eventsDiagnostics(): Map<String, Any?> {
        val last = lastOverflow
        return mapOf(
            "depth" to queue.size(),
            "limit" to queue.limit,
            "bytes" to queue.bytes(),
            "byteLimit" to queue.byteLimit,
            // Why this phone's buffer is what it is: the algorithm and the heap it was computed from.
            "budget" to queueLimits.toMap(),
            "sink" to (sink != null),
            "backpressureMs" to PiEventBackpressure.waitBudgetMs(sink != null),
            "lastOverflow" to (last?.let {
                mapOf(
                    "depth" to it.depth,
                    "bytes" to it.bytes,
                    "waitedMs" to it.waitedMs,
                    "hadSink" to it.hadSink,
                    "blocked" to it.blocked,
                    "atMs" to it.atMs,
                )
            }),
        )
    }

    companion object {
        const val CHANNEL = "dsh/pi"
        const val EVENTS = "dsh/pi/events"

        /** The mode readback, on its own channel so it never contends with the stdio stream. */
        const val MODE_EVENTS = "dsh/pi/mode"

        /**
         * Plugin-level refusal, not an arbitration code: the record says a host of this build is
         * alive, but this plugin holds no pipes for it, so neither starting nor adopting is
         * honest. A recovery (or the next process) reclaims it by identity.
         */
        const val REUSE_UNATTACHED = "independent_reuse_unattached"

        /** Records per drain tick: a burst cannot stall the platform thread. */
        private const val BATCH = 32
        private const val DRAIN_INTERVAL_MS = 16L

        // The wait budget is not a constant of this class: it depends on whether a chat page is
        // attached (see PiEventBackpressure). A slow consumer is a problem after seconds; a host nobody
        // is looking at is a UI state and waits for minutes.
    }
}
