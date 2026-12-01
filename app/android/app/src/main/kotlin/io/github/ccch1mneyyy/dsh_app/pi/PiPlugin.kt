package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import java.io.File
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
 * Lifecycle operations run one at a time on a single worker, so a rapid start/stop sequence is
 * ordered and can never leave two processes behind.
 */
class PiPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var appContext: Context? = null
    private var sink: EventChannel.EventSink? = null
    private var pi: PiProcess? = null

    private val main = Handler(Looper.getMainLooper())
    private val work: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "pi-lifecycle").apply { isDaemon = true }
    }
    private val queue = PiEvents()
    private var draining = false

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
        events = EventChannel(binding.binaryMessenger, EVENTS).also { it.setStreamHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        methods = null
        events?.setStreamHandler(null)
        events = null
        sink = null
        val current = pi
        pi = null
        if (current != null) work.execute { runCatching { current.stop("detach") } }
        appContext = null
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
        scheduleDrain()
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "status" -> result.success(pi?.status() ?: stoppedStatus())
            "diagnostics" -> result.success(pi?.diagnostics() ?: emptyDiagnostics())
            "start" -> work.execute { start(result) }
            "send" -> {
                val line = call.argument<String>("line")
                if (line == null) {
                    result.error("invalid_message", "line is required", null)
                    return
                }
                work.execute { send(line, result) }
            }
            "stop" -> work.execute {
                val current = pi
                reply(result, current?.stop("user") ?: stoppedStatus())
            }
            "reap" -> work.execute {
                val current = pi
                val killed = current?.reapLeftover() == true
                reply(result, mapOf("killed" to if (killed) 1 else 0))
            }
            else -> result.notImplemented()
        }
    }

    // ── operations (single worker) ──────────────────────────────────────────────────────

    private fun start(result: MethodChannel.Result) {
        val context = appContext ?: return replyError(result, PiFailure("no_engine", "the Flutter engine is detached"))
        if (sink == null) {
            return replyError(result, PiFailure("no_event_listener", "listen to $EVENTS before starting Pi"))
        }
        val current = pi
        val currentState = current?.status()?.get("state")
        if (currentState == "starting" || currentState == "running" || currentState == "stopping") {
            return replyError(result, PiFailure("already_running", "Pi is $currentState"))
        }
        val manifest = try {
            RuntimeManifest.load(context)
        } catch (error: Exception) {
            return replyError(result, PiFailure("manifest_unavailable", error.message ?: error.javaClass.simpleName))
        }

        val process = PiProcess(context, manifest, File(context.filesDir, "runtime/rootfs"), listener)
        pi = process
        try {
            val status = process.start()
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
        val current = pi
        work.execute { runCatching { current?.stop(reason) } }
    }

    // ── records and results ─────────────────────────────────────────────────────────────

    private val listener = object : PiProcess.Listener {
        override fun onRecord(record: Map<String, Any?>) {
            if (queue.offer(record)) {
                scheduleDrain()
                return
            }
            // Never drop a protocol record silently: a missing response would strand Dart.
            emit(fault("event_overflow", "the event queue could not keep up; the session was stopped"))
            stopQuietly("overflow")
        }

        override fun onFatal(code: String, detail: String) {
            emit(fault(code, detail))
            stopQuietly("overflow")
        }
    }

    private fun fault(code: String, message: String): Map<String, Any?> =
        mapOf("type" to "error", "code" to code, "message" to message, "restartable" to true)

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
        if (draining) return
        draining = true
        main.post { drain() }
    }

    private fun drain() {
        val target = sink
        if (target == null) {
            draining = false
            return
        }
        val batch = queue.drain(BATCH)
        for (event in batch) runCatching { target.success(event) }
        if (queue.size() > 0) main.postDelayed({ drain() }, DRAIN_INTERVAL_MS) else draining = false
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

    companion object {
        const val CHANNEL = "dsh/pi"
        const val EVENTS = "dsh/pi/events"

        /** Records per drain tick: a burst cannot stall the platform thread. */
        private const val BATCH = 32
        private const val DRAIN_INTERVAL_MS = 16L
    }
}
