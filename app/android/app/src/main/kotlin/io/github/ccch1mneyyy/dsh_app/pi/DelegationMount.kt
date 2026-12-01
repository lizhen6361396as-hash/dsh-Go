package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import org.json.JSONObject
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * The master-visible tool: where it is mounted, what it points at, and whether it is really ready.
 *
 * One stdio MCP server ships in the APK (`assets/pi-delegate/mcp-server.cjs`). It **never spawns**
 * anything: it forwards one request to the app over the local Unix socket that [DelegateSocketServer]
 * owns, and the app is the single spawner of a delegated child. That is what keeps a delegated child
 * inside the identity record, the per-direction delegation gate, the turn counter and the cooperative
 * exemption.
 *
 * Two mounts, one server, one mapping — and since v30 **both mounts exist at the same time** whenever
 * delegation is available (both engine switches on):
 *
 *  - DSH side — an overlay inserted into the `dsh web` launch (`--patch`, like the auth overlay):
 *    `/opt/dsh-app/delegate/delegate.patch.yml` + `/opt/dsh-app/delegate/mcp-server.cjs`.
 *  - Pi side — Pi's own MCP configuration: `/root/.pi/agent/mcp.json`.
 *
 * The two files do not conflict (different paths) and the two tools do not conflict (different
 * names: `delegate_to_pi` / `delegate_to_dsh`), so there is no "the other side's mount must go"
 * step any more: each side's file is written and removed **on its own** ([unmount]).
 *
 * Both carry the same three facts: `PI_DELEGATE_MASTER` (which direction), `PI_DELEGATE_ENDPOINT`
 * (where the app publishes its endpoint) and `PI_DELEGATE_POLICY=cooperative`. The tool name is
 * derived from the direction in **one** place ([toolFor]) and the probe compares the server's own
 * `tools/list` against that same value with exactly the environment the mount writes.
 *
 * Availability is proven, not assumed: both switches on **and** the mount files on disk **and** a
 * local `initialize` + `tools/list` probe that advertises exactly this direction's tool (the server
 * only advertises it when the app answers a ping). No network anywhere.
 *
 * The file work itself ([writeMount], [mountReadyAt], [unmountAt], [unmountAllAt]) takes a rootfs
 * directory and no `Context`, so the mount/unmount matrix is a plain JVM test; the `Context` methods
 * are thin wrappers that only add the asset bytes and the app's own rootfs.
 */
object DelegationMount {
    const val GUEST_DIR = "/opt/dsh-app/delegate"
    const val SERVER = "$GUEST_DIR/mcp-server.cjs"
    const val PATCH = "$GUEST_DIR/delegate.patch.yml"

    /** Where Pi's own MCP configuration lives (guest-absolute), inside Pi's agent dir. */
    const val PI_MCP = "${PiLifecycle.AGENT_DIR}/mcp.json"

    /**
     * Where the app publishes its delegation endpoint, inside the guest: a 0600 JSON file with the
     * abstract socket **name** and one random per-boot **token per direction**. The abstract
     * namespace is what makes the endpoint reachable under every launcher (proot, direct-glibc,
     * tawcroot); a filesystem socket is not (direct mode does not translate `AF_UNIX` paths).
     */
    const val ENDPOINT = "/root/.dsh-go/delegate.json"

    /** The MCP client's own call timeout: must cover the app's child timeout, not 60 s. */
    const val TOOL_CALL_TIMEOUT_MS = 600_000

    private const val ASSET = "pi-delegate/mcp-server.cjs"
    private const val SERVER_NAME = "dsh-app-delegate"
    private const val DSH_WEB = "/usr/local/bin/dsh web"
    private const val WEB_PATCH_ARG = "--patch /etc/dsh-app/dsh-web.patch.yml"

    data class Availability(val available: Boolean, val tool: String?, val reason: String?) {
        fun toMap(): Map<String, Any?> = mapOf("available" to available, "tool" to tool, "reason" to reason)
    }

    /** The one mapping: the direction decides the tool. Everything else asks this. */
    fun toolFor(direction: EngineMode): String =
        if (direction == EngineMode.DSH) "delegate_to_pi" else "delegate_to_dsh"

    val PATCH_YAML: String
        get() = """# dsh-app: the delegation tool (available while both engine switches are on). The app rewrites
# this directory when delegation is available and passes this file with --patch on normal launches.
# Edits do not survive.
- insert:
    - id: dsh-app-delegate
      name: '@deepseek-ai/dsh-mcp-client'
      config:
        serverName: $SERVER_NAME
        transport: stdio
        command: /usr/local/bin/node
        args: ['$SERVER']
        env:
          PI_DELEGATE_MASTER: dsh
          PI_DELEGATE_POLICY: cooperative
          PI_DELEGATE_ENDPOINT: $ENDPOINT
        toolCallTimeoutMs: $TOOL_CALL_TIMEOUT_MS
        failOnStartupError: false
"""

    // ── the Context wrappers ────────────────────────────────────────────────────────────

    /**
     * Writes **both** mounts when delegation is available, and removes **both** when it is not.
     *
     * Both, always: the two engines are independent switches, so either side may be the one the
     * person is talking to right now, and a mount that lags behind the other side's switch would be a
     * tool that appears only after a restart.
     */
    fun writeFiles(context: Context, rootfs: File, available: Boolean): Boolean {
        val server = if (available) {
            runCatching { context.assets.open(ASSET).use { it.readBytes() } }.getOrNull()
                ?: return runCatching { unmountAllAt(rootfs) }.getOrDefault(false)
        } else {
            ByteArray(0)
        }
        return writeMount(rootfs, server, available)
    }

    /** [writeFiles] with the app's own rootfs and the current switches. */
    fun writeFiles(context: Context): Boolean =
        writeFiles(context, rootfs(context), AppModeController.delegationAllowed(context))

    /**
     * Removes what this app wrote for [direction] — and **only** that side.
     *
     * This is the defect this signature exists to prevent: an unmount of the DSH side used to remove
     * our entry from Pi's `mcp.json` as well, which silently took the Pi-side tool away from a Pi host
     * that was still running. The DSH overlay and Pi's config are separate files owned by separate
     * sides, so each side's removal is its own call.
     */
    fun unmount(context: Context, direction: EngineMode): Boolean = unmountAt(rootfs(context), direction)

    /** Removes both mounts: used when delegation becomes unavailable or the app stops cooperating. */
    fun unmountAll(context: Context): Boolean = unmountAllAt(rootfs(context))

    /** The overlay file inside [rootfs]. */
    fun file(rootfs: File): File = File(rootfs, PATCH.removePrefix("/"))

    /** The endpoint file (abstract socket name + capability tokens) on the host side. */
    fun endpointFile(context: Context): File = File(rootfs(context), ENDPOINT.removePrefix("/"))

    /** The endpoint as published, or null when it is missing or unreadable. */
    fun endpoint(context: Context): JSONObject? = try {
        val file = endpointFile(context)
        if (!file.isFile) null else JSONObject(file.readText())
    } catch (_: Exception) {
        null
    }

    /** The `--patch` overlay for a `dsh web` launch, or null when [arg] is not that launch. */
    fun launchArg(arg: String): String? {
        val web = arg.indexOf("$DSH_WEB ")
        if (web < 0 || arg.indexOf("$DSH_WEB ", web + 1) >= 0 || arg.contains("--profile")) return null
        val patch = arg.indexOf(WEB_PATCH_ARG, web)
        val at = if (patch >= 0 && arg.indexOf(WEB_PATCH_ARG, patch + 1) < 0) {
            patch + WEB_PATCH_ARG.length
        } else {
            web + DSH_WEB.length
        }
        return arg.substring(0, at) + " --patch $PATCH" + arg.substring(at)
    }

    /** The files are where the mount expects them (cheap; no process). */
    fun mountReady(context: Context, direction: EngineMode): Boolean = mountReadyAt(rootfs(context), direction)

    /**
     * Availability for [direction]: delegation derived from the two switches, the mount on disk, and
     * the probe.
     *
     * The probe is cached per mount fingerprint **and per direction** (two mounts, two answers):
     * `status` is read on the platform thread and must not start a process.
     *
     * A caller that only needs *why* delegation is unavailable must ask [probeVerdict] (a fact, and
     * null when unproven). `allowProbe = false` is not that: it answers "unavailable — readiness has
     * not been proven yet", which is not a defect and used to be shown as one.
     */
    fun availability(
        context: Context,
        direction: EngineMode,
        allowProbe: Boolean = true,
    ): Availability {
        val app = context.applicationContext
        if (!AppModeController.delegationAllowed(app)) {
            return Availability(false, toolFor(direction), "delegation needs both engine switches on")
        }
        if (!mountReady(app, direction)) return Availability(false, toolFor(direction), "the tool is not mounted")
        val cached = cache[direction]
        if (cached != null && cached.first == mountStampAt(rootfs(app), direction)) {
            return Availability(
                cached.second, toolFor(direction),
                if (cached.second) null else "the tool did not answer its readiness probe",
            )
        }
        if (!allowProbe) return Availability(false, toolFor(direction), "readiness has not been proven yet")
        val probed = probe(app, direction)
        cache[direction] = mountStampAt(rootfs(app), direction) to probed
        return Availability(
            probed, toolFor(direction),
            if (probed) null else "the tool did not answer its readiness probe",
        )
    }

    /**
     * The **already known** readiness answer for [direction]: true/false when a probe ran for exactly
     * the files that are on disk now, null when it has not been proven (or the files changed since).
     *
     * Never probes: this is what the `mode` map may read on the platform thread to say *why*
     * delegation is unavailable without inventing a reason.
     */
    fun probeVerdict(context: Context, direction: EngineMode): Boolean? {
        val app = context.applicationContext
        val cached = cache[direction] ?: return null
        if (cached.first != mountStampAt(rootfs(app), direction)) return null
        return cached.second
    }

    fun forgetProbe() {
        cache.clear()
    }

    /**
     * Readiness is a **ping over the endpoint**, not a second server spawned under proot: the probe
     * and the real mount must use the same transport, or "ready" can be true while the master cannot
     * connect (the defect this replaces). The ping is made in [direction], with that direction's token.
     */
    fun probe(context: Context, direction: EngineMode): Boolean = DelegateSocketServer.ping(context, direction)

    /** Kept for the harness: a probe with an explicit command is not the readiness path any more. */
    internal fun probeWith(command: List<String>, direction: EngineMode): Boolean {
        val process = runCatching { ProcessBuilder(command).redirectErrorStream(false).start() }.getOrNull() ?: return false
        val transport = AcpProcessTransport(process)
        return try {
            transport.write("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","clientCapabilities":{}}}""")
            if (transport.read(PROBE_TIMEOUT_MS) == null) return false
            transport.write("""{"jsonrpc":"2.0","method":"notifications/initialized"}""")
            transport.write("""{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}""")
            val listed = transport.read(PROBE_TIMEOUT_MS) ?: return false
            val tools = JSONObject(listed).optJSONObject("result")?.optJSONArray("tools") ?: return false
            if (tools.length() != 1) return false
            tools.getJSONObject(0).optString("name") == toolFor(direction)
        } catch (_: Exception) {
            false
        } finally {
            transport.close()
        }
    }

    // ── the pure file core (no Context: the mount matrix is a JVM test) ─────────────────

    /**
     * Writes the server and both mounts, or removes both when [available] is false.
     *
     * [server] is the asset's bytes (empty when unavailable). One failed write removes what was
     * written, so "not mounted" is never half true.
     */
    fun writeMount(rootfs: File, server: ByteArray, available: Boolean): Boolean {
        if (!available) return unmountAllAt(rootfs)
        return try {
            val dir = File(rootfs, GUEST_DIR.removePrefix("/"))
            if (!dir.isDirectory && !dir.mkdirs()) throw IllegalStateException("no delegate dir")
            writeIfChanged(File(dir, "mcp-server.cjs"), server)
            // Both sides: the DSH overlay and Pi's own config. Neither needs the other removed.
            writeIfChanged(File(rootfs, PATCH.removePrefix("/")), PATCH_YAML.toByteArray())
            writePiConfig(File(rootfs, PI_MCP.removePrefix("/")))
            true
        } catch (_: Exception) {
            runCatching { File(rootfs, PATCH.removePrefix("/")).delete() }
            false
        }
    }

    /** The files of [direction]'s mount are where the mount expects them. */
    fun mountReadyAt(rootfs: File, direction: EngineMode): Boolean {
        if (!File(rootfs, SERVER.removePrefix("/")).isFile) return false
        return when (direction) {
            EngineMode.DSH -> File(rootfs, PATCH.removePrefix("/")).isFile
            EngineMode.PI -> runCatching { piEntryPresent(File(rootfs, PI_MCP.removePrefix("/"))) }.getOrDefault(false)
        }
    }

    /**
     * Removes one side's mount, and only that side's.
     *
     * [EngineMode.DSH] deletes the `--patch` overlay; [EngineMode.PI] removes our own `mcpServers`
     * entry. A file this app cannot parse is left alone (deleting a person's config is worse than a
     * stale entry that a later start cannot use).
     */
    fun unmountAt(rootfs: File, direction: EngineMode): Boolean = when (direction) {
        EngineMode.DSH -> runCatching {
            Files.deleteIfExists(File(rootfs, PATCH.removePrefix("/")).toPath())
            true
        }.getOrDefault(false)
        EngineMode.PI -> runCatching {
            removePiEntry(File(rootfs, PI_MCP.removePrefix("/")))
            true
        }.getOrDefault(false)
    }

    /** Removes both mounts. */
    fun unmountAllAt(rootfs: File): Boolean {
        val patch = unmountAt(rootfs, EngineMode.DSH)
        val pi = unmountAt(rootfs, EngineMode.PI)
        return patch && pi
    }

    // ── Pi's own configuration ──────────────────────────────────────────────────────────

    /**
     * Merges our entry into Pi's `mcp.json`. A file that does not parse is **not** overwritten: the
     * app refuses to write and the policy stays unavailable with that reason, because destroying a
     * user's own MCP configuration is worse than a tool that is not offered.
     */
    private fun writePiConfig(file: File) {
        file.parentFile?.mkdirs()
        val existing = if (file.isFile) JSONObject(file.readText()) else JSONObject()
        val servers = existing.optJSONObject("mcpServers") ?: JSONObject().also { existing.put("mcpServers", it) }
        servers.put(SERVER_NAME, JSONObject().apply {
            // Pi's own keys: the stdio discriminator is `type`, `timeout` is seconds (600 = the
            // child timeout, so the master does not cancel at the 60 s default), and `exposure`
            // "direct" is what makes it a directly callable tool.
            put("type", "stdio")
            put("command", "/usr/local/bin/node")
            put("args", org.json.JSONArray().put(SERVER))
            put("timeout", 600)
            put("exposure", "direct")
            put("env", JSONObject().apply {
                put("PI_DELEGATE_MASTER", "pi")
                put("PI_DELEGATE_POLICY", "cooperative")
                put("PI_DELEGATE_ENDPOINT", ENDPOINT)
            })
        })
        val temp = File.createTempFile(".mcp-", ".json", file.parentFile)
        try {
            temp.writeText(existing.toString(2))
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        } finally {
            temp.delete()
        }
    }

    private fun piEntryPresent(file: File): Boolean {
        if (!file.isFile) return false
        val json = JSONObject(file.readText())
        return json.optJSONObject("mcpServers")?.has(SERVER_NAME) == true
    }

    /** Removes only our own entry; a file that does not parse is left untouched. */
    private fun removePiEntry(file: File) {
        if (!file.isFile) return
        val json = JSONObject(file.readText())
        val servers = json.optJSONObject("mcpServers") ?: return
        if (!servers.has(SERVER_NAME)) return
        servers.remove(SERVER_NAME)
        if (servers.length() == 0) json.remove("mcpServers")
        val temp = File.createTempFile(".mcp-", ".json", file.parentFile)
        try {
            temp.writeText(json.toString(2))
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
        } finally {
            temp.delete()
        }
    }

    // ── plumbing ───────────────────────────────────────────────────────────────────────

    private val cache = java.util.concurrent.ConcurrentHashMap<EngineMode, Pair<String, Boolean>>()

    private fun mountStampAt(rootfs: File, direction: EngineMode): String {
        val files = listOf(
            File(rootfs, SERVER.removePrefix("/")),
            if (direction == EngineMode.DSH) File(rootfs, PATCH.removePrefix("/")) else File(rootfs, PI_MCP.removePrefix("/")),
        )
        return files.joinToString("|") { "${it.length()}:${it.lastModified()}" }
    }

    /** Generated config is the app's own: owner-only, so no other guest process can read or edit it. */
    private fun restrict(file: File) {
        runCatching { file.setReadable(false, false) }
        runCatching { file.setReadable(true, true) }
        runCatching { file.setWritable(false, false) }
        runCatching { file.setWritable(true, true) }
    }

    private fun writeIfChanged(file: File, bytes: ByteArray) {
        if (file.isFile && file.readBytes().contentEquals(bytes)) return
        file.parentFile?.mkdirs()
        val temp = File.createTempFile(".delegate-", ".tmp", file.parentFile)
        try {
            temp.writeBytes(bytes)
            Files.move(temp.toPath(), file.toPath(), StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE)
            restrict(file)
        } finally {
            temp.delete()
        }
    }

    private fun rootfs(context: Context): File = File(context.filesDir, "runtime/rootfs")

    private const val PROBE_TIMEOUT_MS = 8_000L
}
