package io.github.ccch1mneyyy.dsh_app.agy

import android.content.Context
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import kotlin.concurrent.thread

/**
 * The Flutter seam for the `agy acp` session: MethodChannel [AgyAcpChannel.METHODS] and
 * EventChannel [AgyAcpChannel.EVENTS].
 *
 * The seam is **typed**: the app sends operations (`start`, `newSession`, `prompt`, `cancel`,
 * `answer`, `stop`, `loadSession`, `setConfigOption`) and receives typed events (`update`,
 * `permission`, `permission_expired`, `unsupported_request`, `fault`, `state`). No raw ACP record crosses it in
 * either direction — the protocol client owns the wire, the host owns the process.
 *
 * Two pools, deliberately:
 *
 *  - `turn` is a single thread, so `start` / `newSession` / `prompt` are ordered and one prompt is
 *    in flight at a time;
 *  - `control` is separate, so `cancel` and `answer` run **while** a blocking prompt waits. Sharing
 *    one executor would make an approval impossible exactly when the agent is asking for it.
 *
 * Results are always `{ok, sessionId?, stopReason?, error?:{code,message}}`; a refusal is a normal
 * result, not a platform error, so Dart has one shape to read.
 */
class AgyAcpPlugin : FlutterPlugin, MethodChannel.MethodCallHandler, EventChannel.StreamHandler {
    private var methods: MethodChannel? = null
    private var events: EventChannel? = null
    private var appContext: Context? = null

    @Volatile
    private var sink: EventChannel.EventSink? = null

    /**
     * This engine's identity for the session. The host grants the session to exactly one entry:
     * an unrelated engine detaching can neither stop the child nor authorize its turn, because it
     * never owned it in the first place.
     */
    private val token = Any()

    private val turn: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "agy-acp-turn").apply { isDaemon = true }
    }

    private val control: ExecutorService = Executors.newCachedThreadPool { runnable ->
        Thread(runnable, "agy-acp-control").apply { isDaemon = true }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val context = binding.applicationContext
        appContext = context
        methods = MethodChannel(binding.binaryMessenger, AgyAcpChannel.METHODS).also {
            it.setMethodCallHandler(this)
        }
        events = EventChannel(binding.binaryMessenger, AgyAcpChannel.EVENTS).also {
            it.setStreamHandler(this)
        }
        // A child left behind by an app process that died is reclaimed here, by identity, off the
        // main thread — the app must not adopt what it cannot talk to and must not leak it either.
        thread(name = "agy-acp-reclaim", isDaemon = true) {
            runCatching { AgyAcpHost.reclaimOnLaunch(context) }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods?.setMethodCallHandler(null)
        events?.setStreamHandler(null)
        methods = null
        events = null
        sink = null
        // An engine going away proves nothing about the app: the child outlives an unrelated
        // entry, and the app-exit path (MainActivity) owns the actual shutdown.
        AgyAcpHost.unsubscribe(token)
        appContext = null
    }

    override fun onListen(arguments: Any?, sink: EventChannel.EventSink?) {
        val owned = AgyAcpHost.subscribe(token) { event ->
            // The host already publishes on the main thread; a sink that went away is simply gone.
            runCatching { this.sink?.success(event) }
        }
        // A second entry keeps its channel but receives nothing: two entries must never both
        // believe they are looking at the same turn.
        this.sink = if (owned) sink else null
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        AgyAcpHost.unsubscribe(token)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = appContext
        when (call.method) {
            "caps" -> result.success(AgyAcpHost.caps())
            "status" -> result.success(AgyAcpHost.status())
            "diagnostics" -> result.success(
                AgyAcpHost.diagnostics(context ?: return result.error("agy", "Flutter 引擎已经断开", null)),
            )
            "start" -> control.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.start(token, app)
                }
            }
            "stop" -> control.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.stop(token, app)
                }
            }
            "newSession" -> turn.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.newSession(token, app, call.argument<String>("cwd"))
                }
            }
            "prompt" -> turn.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.prompt(
                        token,
                        app,
                        call.argument<String>("sessionId"),
                        call.argument<String>("text"),
                        call.argument<List<Map<String, Any?>>>("images") ?: emptyList(),
                    )
                }
            }
            "cancel" -> control.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.cancel(token, app)
                }
            }
            "answer" -> control.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    val requestId = call.argument<String>("requestId")
                    if (requestId.isNullOrBlank()) return@reply invalid("缺少 requestId")
                    AgyAcpHost.answer(
                        token,
                        app,
                        requestId,
                        call.argument<String>("optionId"),
                        call.argument<Number>("generation")?.toLong() ?: 0L,
                    )
                }
            }
            // Not on the `turn` thread: ACP allows a selector change while the agent is
            // generating, and a change pressed during a turn must not queue behind that turn.
            "setConfigOption" -> control.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.setConfigOption(
                        token,
                        app,
                        call.argument<String>("sessionId"),
                        call.argument<String>("configId"),
                        call.argument<String>("value"),
                    )
                }
            }
            "loadSession" -> control.execute {
                reply(result) {
                    val app = context ?: return@reply invalid("Flutter 引擎已经断开")
                    AgyAcpHost.loadSession(
                        token,
                        app,
                        call.argument<String>("sessionId"),
                        call.argument<String>("cwd"),
                    )
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun reply(result: MethodChannel.Result, block: () -> Map<String, Any?>) {
        val answer = try {
            block()
        } catch (_: Throwable) {
            linkedMapOf(
                "ok" to false,
                "error" to linkedMapOf("code" to AgyAcpCodes.STATE, "message" to "agy 当前无法执行这个操作"),
            )
        }
        runCatching { result.success(answer) }
    }

    private fun invalid(message: String): Map<String, Any?> = linkedMapOf(
        "ok" to false,
        "error" to linkedMapOf("code" to AgyAcpCodes.INVALID_ARGUMENT, "message" to message),
    )
}
