package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.net.LocalServerSocket
import android.net.LocalSocket
import android.net.LocalSocketAddress
import android.os.Process as AndroidProcess
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegateProtocol
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationTurns
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import org.json.JSONObject
import java.io.File
import java.security.SecureRandom

/**
 * The app's side of the delegation channel: the **only** place a delegated child is started.
 *
 * Transport: an **abstract** Unix socket (`LocalServerSocket(name)`, random `dsh-app.delegate.<hex>`),
 * the same shape the phone bridge already uses in this tree. The abstract namespace is what makes the
 * endpoint reachable under every launcher — proot passes abstract addresses through untranslated, and
 * direct-glibc never has to translate an `AF_UNIX` path — whereas a filesystem socket inside the
 * rootfs is unreachable in direct mode. There is no TCP listener and no network socket.
 *
 * Authorization is three-layered, and all of it is per direction:
 *
 *  - **peer uid**: a connection from another app's uid is refused before a byte is read;
 *  - **direction**: a request must name the master's side (`dsh` or `pi`); anything else is refused
 *    before a token is looked at (see [DelegateProtocol]);
 *  - **capability token**: one 32-hex random token **per direction**, regenerated per bind, published
 *    only in the endpoint file (`<rootfs>/root/.dsh-go/delegate.json`, mode 0600) as
 *    `{"name":…,"tokens":{"dsh":…,"pi":…}}`. Every guest process runs as the app's uid, so the uid
 *    check alone would let a skill script or a terminal spend a delegation; the token is what makes
 *    the channel belong to the mounted tool — and the per-direction pairing is what stops the Pi-side
 *    tool from spending the DSH side's capability.
 *
 * The app spawns, records, gates and stops the child; the tool server only forwards.
 */
object DelegateSocketServer {
    private const val READ_TIMEOUT_MS = 1_000

    private var server: LocalServerSocket? = null
    private var acceptThread: Thread? = null
    private var endpointFile: File? = null

    @Volatile private var handler: DelegateProtocol.Handler? = null

    /** One token per direction: the DSH tool and the Pi tool never share a capability. */
    @Volatile private var tokens: Map<EngineMode, String> = emptyMap()

    @Volatile var running: Boolean = false
        private set

    /** The abstract socket name for this bind, or null when the server is down. */
    @Volatile var name: String? = null
        private set

    /** Binds the socket, publishes the endpoint file and serves one request per connection. */
    @Synchronized
    fun start(context: Context, handler: DelegateProtocol.Handler): Boolean {
        if (running) return true
        val app = context.applicationContext
        val socketName = "dsh-app.delegate." + hex(4)
        val bound = runCatching { LocalServerSocket(socketName) }.getOrNull() ?: return false
        val capability = mapOf(EngineMode.DSH to hex(16), EngineMode.PI to hex(16))
        this.handler = handler
        this.tokens = capability
        this.name = socketName
        server = bound
        endpointFile = DelegationMount.endpointFile(app).also { file ->
            runCatching {
                file.parentFile?.mkdirs()
                val json = JSONObject().apply {
                    put("name", socketName)
                    // Two tokens, one per direction: each mount gets exactly its own capability.
                    put("tokens", JSONObject().apply {
                        put(EngineMode.DSH.wire, capability.getValue(EngineMode.DSH))
                        put(EngineMode.PI.wire, capability.getValue(EngineMode.PI))
                    })
                    // Which app process owns this endpoint: a stale file is refused by the tool.
                    put("uid", AndroidProcess.myUid())
                    put("pid", AndroidProcess.myPid())
                }
                file.writeText(json.toString())
                file.setReadable(false, false)
                file.setReadable(true, true)
                file.setWritable(false, false)
                file.setWritable(true, true)
            }
        }
        running = true
        acceptThread = Thread({ acceptLoop(bound) }, "dsh-delegate-socket").apply { isDaemon = true }.also { it.start() }
        return true
    }

    @Synchronized
    fun stop() {
        val bound = server ?: return
        server = null
        running = false
        handler = null
        tokens = emptyMap()
        name = null
        runCatching { bound.close() }
        acceptThread = null
        runCatching { endpointFile?.delete() }
        endpointFile = null
    }

    /**
     * The readiness probe: one ping over the same abstract socket the tool uses, with **that
     * direction's** token and direction field. Not a second server under proot — the probe and the
     * mount must share one transport.
     */
    fun ping(context: Context, direction: EngineMode): Boolean {
        val capability = tokens[direction] ?: return false
        val socketName = name ?: return false
        val socket = runCatching {
            LocalSocket().also { it.connect(LocalSocketAddress(socketName, LocalSocketAddress.Namespace.ABSTRACT)) }
        }.getOrNull() ?: return false
        return try {
            socket.soTimeout = READ_TIMEOUT_MS
            val writer = socket.outputStream.bufferedWriter()
            writer.write("""{"op":"ping","direction":"${direction.wire}","token":"$capability"}""")
            writer.write("\n")
            writer.flush()
            val answer = socket.inputStream.bufferedReader().readLine() ?: return false
            val json = JSONObject(answer)
            json.optBoolean("ok", false) &&
                (json.optString("direction").isEmpty() || json.optString("direction") == direction.wire)
        } catch (_: Exception) {
            false
        } finally {
            runCatching { socket.close() }
        }
    }

    private fun acceptLoop(bound: LocalServerSocket) {
        while (running) {
            val socket = runCatching { bound.accept() }.getOrNull() ?: break
            // A connection from another uid is refused before a byte is read.
            val peer = runCatching { socket.peerCredentials.uid }.getOrNull()
            if (peer != null && peer != AndroidProcess.myUid()) {
                runCatching { socket.close() }
                continue
            }
            Thread({ serve(socket) }, "dsh-delegate-conn").apply { isDaemon = true }.start()
        }
    }

    private fun serve(socket: LocalSocket) {
        try {
            socket.soTimeout = READ_TIMEOUT_MS
            val reader = socket.inputStream.bufferedReader()
            val writer = socket.outputStream.bufferedWriter()
            val line = reader.readLine() ?: return
            val answer = DelegateProtocol.handle(line, handler ?: return)
            writer.write(answer)
            writer.write("\n")
            writer.flush()
        } catch (_: Exception) {
            // A dropped connection is a refusal the tool server reports; nothing to log here.
        } finally {
            runCatching { socket.close() }
        }
    }

    /** The handler the socket uses: capability, switches, mount, then the one delegation path. */
    fun handlerFor(context: Context): DelegateProtocol.Handler {
        val app = context.applicationContext
        return object : DelegateProtocol.Handler {
            override fun authorize(token: String?, direction: EngineMode): Boolean {
                val expected = tokens[direction] ?: return false
                return token != null && token.length == expected.length &&
                    token.indices.all { token[it] == expected[it] }
            }

            override fun identity(): Pair<Int, Int> = AndroidProcess.myUid() to AndroidProcess.myPid()

            override fun openTurn(direction: EngineMode): String? = DelegationTurns.openFor(direction)

            override fun isTurnOpen(direction: EngineMode, turn: String?): Boolean =
                DelegationTurns.isOpen(direction, turn)

            override fun cancel(direction: EngineMode, turn: String?): Boolean =
                DelegationCoordinator.cancel(direction, turn)

            override fun tool(direction: EngineMode): String? {
                if (!AppModeController.delegationAllowed(app)) return null
                if (!DelegationMount.mountReady(app, direction)) return null
                return DelegationMount.toolFor(direction)
            }

            override fun delegate(
                direction: EngineMode,
                turn: String,
                prompt: String,
                timeoutMs: Long,
            ): Pair<Boolean, String> {
                if (!AppModeController.delegationAllowed(app)) return false to "delegate_disabled_independent"
                if (!DelegationMount.mountReady(app, direction)) return false to "delegate_unavailable"
                // Fail closed: the master of *this direction* must really be running, and the request
                // must belong to a turn that direction opened (the protocol already checked it, and
                // this is the same turn the child is bound to). A delegation is never "best effort".
                if (!masterRunning(app, direction)) return false to DelegateProtocol.MASTER_UNVERIFIED
                // The manifest is read *before* the claim: a refusal after the claim would leave the
                // turn marked as delegating with nothing to release it.
                val manifest = runCatching { RuntimeManifest.load(app) }.getOrNull()
                    ?: return false to "delegate_unavailable"
                if (!DelegationTurns.claim(direction, turn)) return false to DelegateProtocol.TURN_BUSY
                val rootfs = File(app.filesDir, "runtime/rootfs")
                val answer = try {
                    when (direction) {
                        // DSH chat → Pi child: the app spawns, records and stops the Pi child.
                        EngineMode.DSH -> PiDelegation.delegateChild(
                            context = app,
                            manifest = manifest,
                            rootfs = rootfs,
                            masterIdentity = null,
                            prompt = prompt,
                            timeoutMs = timeoutMs,
                            turn = turn,
                            direction = direction,
                        )
                        // Pi chat → DSH child (`dsh --profile acp` in its own state home).
                        EngineMode.PI -> DshDelegation.delegate(
                            context = app,
                            manifest = manifest,
                            rootfs = rootfs,
                            masterIdentity = PiLifecycle.readRecord(app)?.identity,
                            prompt = prompt,
                            timeoutMs = timeoutMs,
                            scope = "pi:local",
                        )
                    }
                } finally {
                    DelegationTurns.release(direction, turn)
                }
                return if (answer.ok) true to (answer.text ?: "")
                else false to (answer.error ?: "delegate_failed")
            }
        }
    }

    /** The master of [direction] is actually running: DSH phase, or the Pi host's live record. */
    private fun masterRunning(context: Context, direction: EngineMode): Boolean = when (direction) {
        EngineMode.DSH -> runCatching {
            val phase = io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController.get(context).phase
            phase == io.github.ccch1mneyyy.dsh_app.runtime.RuntimeController.Phase.RUNNING
        }.getOrDefault(false)
        EngineMode.PI -> runCatching {
            val record = PiLifecycle.readRecord(context) ?: return@runCatching false
            val identity = record.identity
            val live = java.io.File("/proc/${identity.pid}/stat").readText()
                .substringAfterLast(") ").trim().split(Regex(" +")).getOrNull(19)
            live == identity.startTime
        }.getOrDefault(false)
    }

    /** Serving = bound **and** the endpoint file is still there (a reset can delete it). */
    fun serving(context: Context): Boolean {
        if (!running) return false
        val file = endpointFile ?: return false
        return file.isFile && AppModeController.delegationAllowed(context)
    }

    private fun hex(bytes: Int): String {
        val data = ByteArray(bytes)
        SecureRandom().nextBytes(data)
        return data.joinToString("") { "%02x".format(it) }
    }
}
