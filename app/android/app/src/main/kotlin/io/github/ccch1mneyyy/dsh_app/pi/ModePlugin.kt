package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeCode
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * The only seam this build still owns on the Pi-era channel: the **DSH on/off switch**.
 *
 * The Pi engine is removed from this build, so `dsh/pi` no longer carries a subprocess, an rpc stream,
 * a turn count or an attachment staging area. What survives is the one thing the switch page still
 * needs, kept on the channel name it always had so the Flutter side keeps its one client:
 *
 *  - `mode` reads the switches: `{dshOn, piOn:false, delegateAvailable:false, delegateReason:null,
 *    dshPhase, piPhase:null, busyTurn:false, since}`;
 *  - `setEngine {engine:'dsh'|'pi', on, confirmBusy?}` moves one switch and answers
 *    `{result:{code,detail,steps[]}, mode:<the map above>}`;
 *  - `dsh/pi/mode` pushes the same map as `{type:'mode', committed, detail, …}`, once when a listener
 *    attaches and again after every switch attempt.
 *
 * `piOn`/`piPhase`/`delegateAvailable`/`delegateReason`/`busyTurn` stay in the map with fixed values
 * instead of being dropped: the frame a reader parses is a *shape*, and a reader that requires both
 * switch fields would otherwise throw the whole answer away. `engine:'pi'` is answered, never
 * obeyed — [ModeCode.ENGINE_UNAVAILABLE] with no process, no mount and no delegation behind it.
 *
 * Everything else (`start`, `stop`, `send`, `turn`, `status`, `diagnostics`, `recover`, `arbitrate`,
 * `reap`, `caps`, `stageAttachment`, `clearAttachments`, and the `dsh/pi/events` stdio stream) is
 * gone: `notImplemented` is the honest answer, because this build cannot provide it.
 */
class ModePlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private var appContext: Context? = null
    private var methods: MethodChannel? = null

    /** The mode readback keeps its own channel: it never contended with the stdio stream and it
     *  still must not contend with anything else's sink. */
    private var modeEvents: EventChannel? = null
    private var modeSink: EventChannel.EventSink? = null

    private val main = Handler(Looper.getMainLooper())

    /** One switch at a time: a start that is verified for up to ~20 s cannot overlap its stop. */
    private val work: ExecutorService = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "dsh-mode-switch").apply { isDaemon = true }
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, CHANNEL).also { it.setMethodCallHandler(this) }
        modeEvents = EventChannel(binding.binaryMessenger, MODE_EVENTS).also {
            it.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                    modeSink = events
                    // The first frame is the current answer, so a listener never has to ask twice.
                    val context = appContext ?: return
                    emit(context, committed = true, detail = null)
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
        modeEvents?.setStreamHandler(null)
        modeEvents = null
        modeSink = null
        appContext = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val context = appContext ?: return result.error(
            "no_engine", "the Flutter engine is detached", null,
        )
        when (call.method) {
            "mode" -> result.success(AppModeController.status(context))
            "setEngine" -> {
                val engine = EngineMode.parse(call.argument<String>("engine"))
                if (engine == null) {
                    return result.error("invalid_engine", "engine must be \"dsh\" or \"pi\"", null)
                }
                val on = call.argument<Boolean>("on")
                if (on == null) return result.error("invalid_message", "on is required", null)
                val confirmBusy = call.argument<Boolean>("confirmBusy") == true
                // A switch verifies the engine afterwards, so it must not run on the platform thread.
                work.execute {
                    val outcome = try {
                        AppModeController.setEngine(context, engine, on, confirmBusy)
                    } catch (error: Exception) {
                        return@execute reply(
                            result,
                            null,
                            "engine_switch_failed",
                            error.message ?: error.javaClass.simpleName,
                        )
                    }
                    emit(context, outcome.committed(), outcome.detail)
                    reply(
                        result,
                        mapOf(
                            "result" to outcome.toMap(),
                            "mode" to AppModeController.status(context),
                        ),
                        null,
                        null,
                    )
                }
            }
            // Everything the Pi engine used to own. Answering notImplemented is what lets the other
            // side tell "this build has no Pi" from "the call was wrong".
            else -> result.notImplemented()
        }
    }

    /** The switch event: the authoritative readback, pushed the moment a switch settles. */
    private fun emit(context: Context, committed: Boolean, detail: String?) {
        val frame = LinkedHashMap<String, Any?>()
        frame["type"] = "mode"
        frame["committed"] = committed
        frame["detail"] = detail
        frame.putAll(AppModeController.status(context))
        main.post { runCatching { modeSink?.success(frame) } }
    }

    /** Method results belong on the platform thread; the work above does not run there. */
    private fun reply(
        result: MethodChannel.Result,
        value: Any?,
        errorCode: String?,
        errorDetail: String?,
    ) {
        main.post {
            runCatching {
                if (errorCode != null) result.error(errorCode, errorDetail, null) else result.success(value)
            }
        }
    }

    companion object {
        /** Unchanged on purpose: the switch page's client is built on this name. */
        const val CHANNEL = "dsh/pi"

        /** The mode readback, on its own channel so it never shares a sink with anything else. */
        const val MODE_EVENTS = "dsh/pi/mode"
    }
}
