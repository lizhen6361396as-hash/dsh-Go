package io.github.ccch1mneyyy.dsh_app.paseo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.widget.Toast
import io.github.ccch1mneyyy.dsh_app.R
import io.github.ccch1mneyyy.dsh_app.freeze.Freeze
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import io.github.ccch1mneyyy.dsh_app.runtime.DirectLaunch
import io.github.ccch1mneyyy.dsh_app.runtime.GuestSetup
import io.github.ccch1mneyyy.dsh_app.runtime.PhoneStorage
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.InetSocketAddress
import java.net.Socket
import java.net.URL
import java.net.URLEncoder
import java.util.TimeZone
import java.util.concurrent.CopyOnWriteArraySet
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Lightweight foreground service for Paseo-only mode ("轻启动 Paseo"):
 * skips `dsh web` and Flutter UI, starts only the PhoneControl MCP bridge + Clash US-AI pin +
 * `paseo daemon run` inside PRoot, and stops the whole tree cleanly when dismissed.
 */
class PaseoLiteService : Service() {

    enum class State { STOPPED, STARTING, RUNNING, ERROR }

    data class Snapshot(
        val state: State,
        val clashNote: String,
        val error: String? = null,
    )

    fun interface Listener {
        fun onChanged(snapshot: Snapshot)
    }

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "paseo-lite") }
    @Volatile private var process: Process? = null
    @Volatile private var stopping = false
    @Volatile private var ownsPhoneBridge = false
    @Volatile private var launchGen = 0

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                stopping = true
                val gen = ++launchGen
                worker.execute { stopInternal(gen, stopService = true) }
                return START_NOT_STICKY
            }
            ACTION_RELEASE_BRIDGE -> {
                ownsPhoneBridge = false
                return if (currentState == State.RUNNING || currentState == State.STARTING) START_STICKY else START_NOT_STICKY
            }
            ACTION_OPEN_PASEO -> {
                openPaseoApp(this)
                return if (currentState == State.RUNNING || currentState == State.STARTING) START_STICKY else START_NOT_STICKY
            }
            ACTION_START, null -> {
                val openAfter = intent?.getBooleanExtra(EXTRA_OPEN_PASEO, true) ?: true
                Freeze.thaw(this)
                ensureChannel(this)
                startForegroundCompat(buildNotification(this, starting = true, clashNote = "正在启动…"))
                if (currentState == State.RUNNING && isPortOpen(PASEO_PORT)) {
                    updateNotification(starting = false, clashNote = currentClashNote)
                    if (openAfter) main.post { openPaseoApp(this) }
                    return START_STICKY
                }
                if (currentState == State.STARTING) {
                    return START_STICKY
                }
                stopping = false
                val gen = ++launchGen
                publish(State.STARTING, "正在锁定 Clash 节点…", null)
                worker.execute { startInternal(gen, openAfter) }
                return START_STICKY
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopping = true
        val gen = ++launchGen
        val p = process
        process = null
        if (p != null) {
            runCatching { p.destroy() }
            runCatching { if (!p.waitFor(1500, TimeUnit.MILLISECONDS)) p.destroyForcibly() }
        }
        if (ownsPhoneBridge && !isDshEngineActive()) {
            ownsPhoneBridge = false
            runCatching { PhoneControl.get(applicationContext).onEngineStopped() }
        }
        publish(State.STOPPED, "", null)
        worker.shutdownNow()
        super.onDestroy()
    }

    private fun startInternal(gen: Int, openAfter: Boolean) {
        try {
            val rootfs = File(filesDir, "runtime/rootfs")
            if (!rootfs.isDirectory) {
                fail(gen, "Linux 运行时尚未安装，请先进入一次 DSH-Go 完成初始化")
                return
            }
            val paseoBin = File(rootfs, "usr/local/bin/paseo")
            if (!paseoBin.exists()) {
                fail(gen, "未找到 /usr/local/bin/paseo，请先在 DSH-Go 中安装 Paseo")
                return
            }

            // 1. Pin Clash US Relay AI node (best-effort, never blocks launch).
            val clashResult = pinClashUsAi(rootfs)
            if (stopping || gen != launchGen) return
            publish(State.STARTING, clashResult, null)
            updateNotification(starting = true, clashNote = clashResult)

            // 2. Refresh DNS & mount PhoneControl MCP bridge without starting `dsh web`.
            runCatching { GuestSetup.writeResolvConf(applicationContext, rootfs) }
            val storageGranted = PhoneStorage.isGranted(applicationContext)
            runCatching { PhoneStorage.syncShortcut(rootfs, storageGranted) }
            if (!isDshEngineActive()) {
                val ok = PhoneControl.get(applicationContext).prepareLaunch(rootfs, safe = false) {}
                ownsPhoneBridge = ok
            } else {
                ownsPhoneBridge = false
            }
            if (stopping || gen != launchGen) return

            // 3. Reuse if Paseo daemon is already listening on 6767; else spawn inside PRoot.
            if (!isPortOpen(PASEO_PORT)) {
                val manifest = RuntimeController.get(applicationContext).manifest
                val proc = spawnPaseoInProot(manifest, rootfs, storageGranted)
                process = proc
                drainSilently(proc)
                thread(name = "paseo-lite-wait", isDaemon = true) {
                    val code = runCatching { proc.waitFor() }.getOrDefault(-1)
                    if (process === proc) process = null
                    if (!stopping && gen == launchGen) {
                        val msg = if (code == 0) "Paseo 已退出" else "Paseo 意外退出 (code=$code)"
                        main.post {
                            if (!stopping && gen == launchGen) {
                                if (ownsPhoneBridge && !isDshEngineActive()) {
                                    ownsPhoneBridge = false
                                    runCatching { PhoneControl.get(applicationContext).onEngineStopped() }
                                }
                                publish(State.ERROR, currentClashNote, msg)
                                stopForegroundCompat()
                                stopSelf()
                            }
                        }
                    }
                }

                // Wait for 127.0.0.1:6767 to accept connections (up to 15s).
                val deadline = System.currentTimeMillis() + 15_000L
                while (System.currentTimeMillis() < deadline) {
                    if (stopping || gen != launchGen) return
                    if (process?.isAlive == false) {
                        fail(gen, "Paseo 启动进程提前退出")
                        return
                    }
                    if (isPortOpen(PASEO_PORT)) break
                    Thread.sleep(250)
                }
                if (!isPortOpen(PASEO_PORT)) {
                    fail(gen, "等待 Paseo 6767 端口超时")
                    return
                }
            }

            if (stopping || gen != launchGen) return
            publish(State.RUNNING, clashResult, null)
            updateNotification(starting = false, clashNote = clashResult)
            if (openAfter) {
                main.post {
                    if (!openPaseoApp(this)) {
                        Toast.makeText(this, "Paseo 后台已启动，未检测到官方 Paseo App", Toast.LENGTH_LONG).show()
                    }
                }
            }
        } catch (e: Exception) {
            fail(gen, e.message ?: "轻启动失败")
        }
    }

    private fun stopInternal(gen: Int, stopService: Boolean) {
        val p = process
        process = null
        if (p != null) {
            runCatching { p.destroy() }
            runCatching {
                if (!p.waitFor(2500, TimeUnit.MILLISECONDS)) {
                    p.destroyForcibly()
                }
            }
        }
        // If a daemon was started externally (e.g. from DSH-Go plugin center), stop it gracefully too.
        if (isPortOpen(PASEO_PORT)) {
            runCatching {
                val rootfs = File(filesDir, "runtime/rootfs")
                if (rootfs.isDirectory && File(rootfs, "usr/local/bin/paseo").exists()) {
                    val manifest = RuntimeController.get(applicationContext).manifest
                    val stopProc = spawnGuestCommand(
                        manifest, rootfs, PhoneStorage.isGranted(applicationContext),
                        listOf("/usr/local/bin/paseo", "daemon", "stop", "--home", "/root/.paseo"),
                    )
                    drainSilently(stopProc)
                    stopProc.waitFor(4000, TimeUnit.MILLISECONDS)
                    if (stopProc.isAlive) stopProc.destroyForcibly()
                }
            }
        }
        if (ownsPhoneBridge && !isDshEngineActive()) {
            ownsPhoneBridge = false
            runCatching { PhoneControl.get(applicationContext).onEngineStopped() }
        }
        if (gen == launchGen) {
            publish(State.STOPPED, "", null)
        }
        if (stopService) {
            main.post {
                if (gen == launchGen) {
                    stopForegroundCompat()
                    stopSelf()
                }
            }
        }
    }

    private fun fail(gen: Int, message: String) {
        val p = process
        process = null
        if (p != null) runCatching { p.destroyForcibly() }
        if (ownsPhoneBridge && !isDshEngineActive()) {
            ownsPhoneBridge = false
            runCatching { PhoneControl.get(applicationContext).onEngineStopped() }
        }
        if (gen == launchGen) {
            publish(State.ERROR, currentClashNote, message)
            main.post {
                Toast.makeText(this, "Paseo 轻启动失败：$message", Toast.LENGTH_LONG).show()
                stopForegroundCompat()
                stopSelf()
            }
        }
    }

    private fun spawnPaseoInProot(manifest: RuntimeManifest, rootfs: File, storageGranted: Boolean): Process =
        spawnGuestCommand(
            manifest, rootfs, storageGranted,
            listOf("/usr/local/bin/paseo", "daemon", "run", "--home", "/root/.paseo"),
        )

    private fun spawnGuestCommand(
        manifest: RuntimeManifest,
        rootfs: File,
        storageGranted: Boolean,
        guestCmd: List<String>,
    ): Process {
        val tmp = File(cacheDir, "proot-tmp").apply { mkdirs() }
        val canonicalRoot = rootfs.canonicalPath
        val vars = mapOf(
            "{NATIVE_LIB_DIR}" to applicationInfo.nativeLibraryDir,
            "{ROOTFS}" to canonicalRoot,
            "{TMP}" to tmp.absolutePath,
            "{FILES_DIR}" to filesDir.absolutePath,
            "{PORT}" to "0",
        )
        fun expand(s: String): String = vars.entries.fold(s) { acc, (k, v) -> acc.replace(k, v) }

        val launchArgv = DirectLaunch.prootArguments(rootfs, manifest.launchArgv, direct = false)
        val envIdx = launchArgv.indexOf("/usr/bin/env")
        val prefix = if (envIdx > 1) {
            launchArgv.take(envIdx).map { expand(it) }
        } else {
            listOf(
                File(applicationInfo.nativeLibraryDir, "libproot.so").path,
                "--kill-on-exit", "--link2symlink", "--sysvipc", "-L", "-0",
                "--rootfs=$canonicalRoot",
                "--cwd=/root",
                "-b", "/dev", "-b", "/proc", "-b", "/sys",
                "-b", "$canonicalRoot:$canonicalRoot",
            )
        }

        val sameBind = DirectLaunch.samePathBind(rootfs)
        val extraBinds = if (storageGranted) PhoneStorage.binds().filterNot { it == sameBind } else emptyList()

        val argv = ArrayList<String>(prefix.size + extraBinds.size * 2 + 20)
        argv.addAll(prefix)
        if (prefix.none { it.startsWith("--cwd=") }) argv.add("--cwd=/root")
        for (b in extraBinds) {
            argv.add("-b")
            argv.add(b)
        }
        argv.add("/usr/bin/env")
        argv.add("-i")
        argv.add("HOME=/root")
        argv.add("USER=root")
        argv.add("LOGNAME=root")
        argv.add("SHELL=/bin/bash")
        argv.add("PATH=/root/.local/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin")
        argv.add("LANG=C.UTF-8")
        argv.add("TERM=xterm-256color")
        argv.add("TMPDIR=/tmp")
        argv.add("UV_USE_IO_URING=0")
        argv.add("PASEO_HOME=/root/.paseo")
        argv.add("TZ=${TimeZone.getDefault().id}")
        argv.add("NODE_OPTIONS=${DirectLaunch.prootNodeOptions("--dns-result-order=ipv4first --max-old-space-size=2048")}")
        argv.addAll(guestCmd)

        val builder = ProcessBuilder(argv).directory(filesDir).redirectErrorStream(true)
        val env = builder.environment()
        env.clear()
        env["PATH"] = "/system/bin:/system/xbin"
        env["HOME"] = filesDir.absolutePath
        env["TMPDIR"] = tmp.absolutePath
        env["ANDROID_ROOT"] = System.getenv("ANDROID_ROOT") ?: "/system"
        env["ANDROID_DATA"] = System.getenv("ANDROID_DATA") ?: "/data"
        env["PROOT_TMP_DIR"] = tmp.absolutePath
        manifest.launchEnv.forEach { (k, v) -> env[k] = expand(v) }
        return builder.start()
    }

    private fun drainSilently(proc: Process) {
        thread(name = "paseo-lite-io", isDaemon = true) {
            runCatching {
                proc.inputStream.use { stream ->
                    val buf = ByteArray(4096)
                    while (stream.read(buf) >= 0) {
                        // Drain stdout/stderr so child never blocks on pipe buffer.
                    }
                }
            }
        }
    }

    private fun isDshEngineActive(): Boolean {
        val phase = runCatching { RuntimeController.get(applicationContext).phase }.getOrNull()
        return phase == RuntimeController.Phase.RUNNING || phase == RuntimeController.Phase.STARTING
    }

    private fun startForegroundCompat(notification: Notification) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE)
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun stopForegroundCompat() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) stopForeground(STOP_FOREGROUND_REMOVE)
        else @Suppress("DEPRECATION") stopForeground(true)
    }

    private fun updateNotification(starting: Boolean, clashNote: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        nm.notify(NOTIFICATION_ID, buildNotification(this, starting, clashNote))
    }

    companion object {
        const val ACTION_START = "io.github.ccch1mneyyy.dsh_app.paseo.START"
        const val ACTION_STOP = "io.github.ccch1mneyyy.dsh_app.paseo.STOP"
        const val ACTION_OPEN_PASEO = "io.github.ccch1mneyyy.dsh_app.paseo.OPEN"
        const val ACTION_RELEASE_BRIDGE = "io.github.ccch1mneyyy.dsh_app.paseo.RELEASE_BRIDGE"
        const val EXTRA_OPEN_PASEO = "open_paseo"

        private const val PASEO_PKG = "sh.paseo"
        private const val PASEO_PORT = 6767
        private const val CHANNEL_ID = "paseo-lite"
        private const val NOTIFICATION_ID = 6767
        private const val PREFERRED_NODE = "美国635 中继 AI"
        private const val AI_GROUP = "🤖AI服务"
        private const val FOREIGN_GROUP = "🔰国外流量"

        @Volatile var currentState: State = State.STOPPED
            private set
        @Volatile var currentClashNote: String = ""
            private set
        @Volatile var currentError: String? = null
            private set

        private val mainHandler = Handler(Looper.getMainLooper())
        private val listeners = CopyOnWriteArraySet<Listener>()

        fun snapshot(): Snapshot = Snapshot(currentState, currentClashNote, currentError)

        fun addListener(listener: Listener) {
            listeners.add(listener)
        }

        fun removeListener(listener: Listener) {
            listeners.remove(listener)
        }

        private fun publish(state: State, clashNote: String, error: String?) {
            currentState = state
            currentClashNote = clashNote
            currentError = error
            val snap = Snapshot(state, clashNote, error)
            mainHandler.post {
                for (l in listeners) l.onChanged(snap)
            }
        }

        fun start(context: Context, openPaseo: Boolean = true) {
            val intent = Intent(context, PaseoLiteService::class.java)
                .setAction(ACTION_START)
                .putExtra(EXTRA_OPEN_PASEO, openPaseo)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            if (currentState == State.STOPPED && !isPortOpen(PASEO_PORT)) return
            val intent = Intent(context, PaseoLiteService::class.java).setAction(ACTION_STOP)
            runCatching { context.startService(intent) }
        }

        /** Called when DSH full engine starts and takes ownership of PhoneControl bridge. */
        fun onDshTakingOver(context: Context) {
            if (currentState == State.STOPPED) return
            runCatching {
                context.startService(Intent(context, PaseoLiteService::class.java).setAction(ACTION_RELEASE_BRIDGE))
            }
        }

        fun openPaseoApp(context: Context): Boolean {
            val launch = context.packageManager.getLaunchIntentForPackage(PASEO_PKG) ?: return false
            launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            return runCatching { context.startActivity(launch) }.isSuccess
        }

        fun isPortOpen(port: Int, timeoutMs: Int = 300): Boolean = try {
            Socket().use { s ->
                s.connect(InetSocketAddress("127.0.0.1", port), timeoutMs)
                true
            }
        } catch (_: Exception) {
            false
        }

        private fun ensureChannel(context: Context) {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            val ch = NotificationChannel(CHANNEL_ID, "Paseo 轻启动", NotificationManager.IMPORTANCE_LOW).apply {
                setShowBadge(false)
            }
            nm.createNotificationChannel(ch)
        }

        private fun buildNotification(context: Context, starting: Boolean, clashNote: String): Notification {
            val openPending = PendingIntent.getService(
                context, 1,
                Intent(context, PaseoLiteService::class.java).setAction(ACTION_OPEN_PASEO),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val stopPending = PendingIntent.getService(
                context, 2,
                Intent(context, PaseoLiteService::class.java).setAction(ACTION_STOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val chooserPending = PendingIntent.getActivity(
                context, 3,
                Intent(context, ModeChooserActivity::class.java)
                    .putExtra(ModeChooserActivity.EXTRA_FORCE_SHOW, true)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val title = if (starting) "正在轻启动 Paseo…" else "Paseo 轻启动运行中"
            val text = if (clashNote.isNotEmpty()) {
                "手机操控已就绪 · $clashNote"
            } else {
                "手机操控已就绪 · 未启动 dsh web"
            }
            val openAction = Notification.Action.Builder(null, "打开 Paseo", openPending).build()
            val stopAction = Notification.Action.Builder(null, "一键停止", stopPending).build()
            return Notification.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.ic_stat_dsh)
                .setContentTitle(title)
                .setContentText(text)
                .setOngoing(true)
                .setContentIntent(chooserPending)
                .addAction(openAction)
                .addAction(stopAction)
                .build()
        }

        /** Best-effort Clash Meta pin via local REST API (127.0.0.1:9090). */
        internal fun pinClashUsAi(rootfs: File): String {
            var base = "http://127.0.0.1:9090"
            var secret = ""
            val confFile = File(rootfs, "root/.dsh/dsh-go/plugins/local-clash/clash.json")
            if (confFile.isFile) {
                runCatching {
                    val obj = JSONObject(confFile.readText())
                    obj.optString("url").takeIf { it.isNotEmpty() }?.let { base = it.trimEnd('/') }
                    secret = obj.optString("secret", "")
                }
            }
            return try {
                val cfg = clashRequest(base, secret, "/configs", "GET", null)
                if (cfg?.optString("mode") != "rule") {
                    runCatching { clashRequest(base, secret, "/configs", "PATCH", """{"mode":"rule"}""") }
                }
                val rulesObj = runCatching { clashRequest(base, secret, "/rules", "GET", null) }.getOrNull()
                val independent = hasIndependentAiRules(rulesObj)
                val groups = if (independent) listOf(AI_GROUP) else listOf(AI_GROUP, FOREIGN_GROUP)
                val proxies = clashRequest(base, secret, "/proxies", "GET", null)?.optJSONObject("proxies")
                    ?: return "Clash 未响应"
                var chosen: String? = null
                for (group in groups) {
                    val info = proxies.optJSONObject(group) ?: continue
                    if (info.optString("type") != "Selector") continue
                    val arr = info.optJSONArray("all") ?: continue
                    val candidates = List(arr.length()) { arr.optString(it) }
                    val node = pickUsAiNode(candidates) ?: continue
                    val encoded = URLEncoder.encode(group, "UTF-8").replace("+", "%20")
                    val body = JSONObject().put("name", node).toString()
                    clashRequest(base, secret, "/proxies/$encoded", "PUT", body)
                    chosen = node
                }
                if (chosen != null) {
                    if (independent) "已锁 $chosen (独立分流)" else "已锁 $chosen"
                } else {
                    "未找到美国 AI 节点"
                }
            } catch (_: Exception) {
                "Clash 未连接"
            }
        }

        private fun hasIndependentAiRules(rulesObj: JSONObject?): Boolean {
            val arr = rulesObj?.optJSONArray("rules") ?: return false
            var hasCloudcode = false
            var hasAicode = false
            for (i in 0 until arr.length()) {
                val r = arr.optJSONObject(i) ?: continue
                if (r.optString("proxy") != AI_GROUP) continue
                val payload = r.optString("payload").lowercase()
                if ("cloudcode-pa" in payload) hasCloudcode = true
                if ("aicode.googleapis.com" in payload || payload == "aicode") hasAicode = true
            }
            return hasCloudcode && hasAicode
        }

        private fun pickUsAiNode(candidates: List<String>): String? {
            if (PREFERRED_NODE in candidates) return PREFERRED_NODE
            return candidates.firstOrNull { "美国" in it && "中继" in it && "ai" in it.lowercase() }
                ?: candidates.firstOrNull { "美国" in it && "ai" in it.lowercase() }
        }

        private fun clashRequest(base: String, secret: String, path: String, method: String, body: String?): JSONObject? {
            val conn = (URL(base + path).openConnection() as HttpURLConnection).apply {
                connectTimeout = 2500
                readTimeout = 2500
                requestMethod = method
                setRequestProperty("Content-Type", "application/json")
                if (secret.isNotEmpty()) setRequestProperty("Authorization", "Bearer $secret")
                if (body != null) {
                    doOutput = true
                    outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
                }
            }
            return try {
                val code = conn.responseCode
                if (code !in 200..299) throw IllegalStateException("HTTP $code")
                val text = conn.inputStream.bufferedReader().use { it.readText() }.trim()
                if (text.isEmpty()) null else JSONObject(text)
            } finally {
                conn.disconnect()
            }
        }
    }
}
