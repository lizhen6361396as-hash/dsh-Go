package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * The identity of one app-managed guest host: PID, the kernel's start time for that PID, and the uid
 * that owns it.
 *
 * A PID alone is not an identity on Android (PIDs are reused), so every record in this file carries
 * the start time and every comparison is a three-field match. Nothing here ever signals a process
 * that does not match all three fields.
 *
 * Who reads this now: the **agy ACP session** (`agy.AgyAcpRecord` / `agy.AgyAcpProcess`), the runtime's
 * cleanup (`runtime.CooperativeExemptions`), and the Pi-era record reaper
 * ([io.github.ccch1mneyyy.dsh_app.pi.LegacyPi]) — the Pi engine itself is gone, and this file is kept
 * because those callers' records and identities are exactly what it describes.
 */
data class HostIdentity(val pid: Int, val startTime: String, val uid: Int) {
    val valid: Boolean
        get() = pid > 0 && startTime.isNotEmpty() && startTime.all { it in '0'..'9' } && uid >= 0

    fun sameAs(other: HostIdentity?): Boolean =
        other != null && other.pid == pid && other.startTime == startTime && other.uid == uid

    /** Diagnostics only: never parsed back. */
    override fun toString(): String = "$pid/$startTime/$uid"
}

/** What the app must remember about the guest host it started, and nothing else. */
data class HostRecord(
    val identity: HostIdentity,
    /** The host's own agent dir, guest-absolute (Pi's was `/root/.pi/agent`): its identity home. */
    val agentDir: String,
    /** The DSH engine's state home, guest-absolute (`/root/.dsh`): it must never write here. */
    val engineHome: String,
    /** [RuntimeFingerprint] at the time of the start; a mismatch invalidates the record. */
    val fingerprint: String,
    val startedAtMs: Long,
    /** `manual` or `automatic`; recorded so recovery can tell a person's choice from a guess. */
    val trigger: String,
)

/**
 * The on-disk form of a [HostRecord].
 *
 * One `key=value` per line, versioned, and strictly decoded: a record this app cannot read in
 * full is treated as *no* record, which is the safe direction (a missing record means "reclaim by
 * identity, then start fresh"; a half-understood record would mean "adopt a process you cannot
 * describe"). Values are guest paths and decimal numbers, so `\n` and `=` cannot occur in them;
 * [encode] still rejects them rather than writing an ambiguous file.
 */
object HostRecordCodec {
    const val VERSION = "v2"

    private val KEYS = listOf("pid", "start", "uid", "agent", "home", "fp", "at", "trigger")

    fun encode(record: HostRecord): String {
        require(record.identity.valid) { "invalid identity" }
        for (value in listOf(record.agentDir, record.engineHome, record.fingerprint, record.trigger)) {
            require(value.isNotEmpty() && '\n' !in value && '\r' !in value) { "unwritable record field" }
        }
        return buildString {
            appendLine(VERSION)
            appendLine("pid=${record.identity.pid}")
            appendLine("start=${record.identity.startTime}")
            appendLine("uid=${record.identity.uid}")
            appendLine("agent=${record.agentDir}")
            appendLine("home=${record.engineHome}")
            appendLine("fp=${record.fingerprint}")
            appendLine("at=${record.startedAtMs}")
            appendLine("trigger=${record.trigger}")
        }
    }

    /** null for anything that is not exactly one complete, current-version record. */
    fun decode(text: String?): HostRecord? {
        if (text.isNullOrBlank()) return null
        val lines = text.trim().split('\n').map { it.trimEnd('\r') }
        if (lines.firstOrNull() != VERSION) return null
        val values = LinkedHashMap<String, String>()
        for (line in lines.drop(1)) {
            if (line.isEmpty()) continue
            val at = line.indexOf('=')
            if (at <= 0) return null
            val key = line.substring(0, at)
            if (key !in KEYS || values.containsKey(key)) return null
            values[key] = line.substring(at + 1)
        }
        if (values.keys.toList().sorted() != KEYS.sorted()) return null
        val identity = HostIdentity(
            pid = values.getValue("pid").toIntOrNull() ?: return null,
            startTime = values.getValue("start"),
            uid = values.getValue("uid").toIntOrNull() ?: return null,
        )
        if (!identity.valid) return null
        return HostRecord(
            identity = identity,
            agentDir = values.getValue("agent").takeIf { it.isNotEmpty() } ?: return null,
            engineHome = values.getValue("home").takeIf { it.isNotEmpty() } ?: return null,
            fingerprint = values.getValue("fp").takeIf { it.isNotEmpty() } ?: return null,
            startedAtMs = values.getValue("at").toLongOrNull() ?: return null,
            trigger = values.getValue("trigger").takeIf { it in TRIGGERS } ?: return null,
        )
    }

    private val TRIGGERS = setOf(Trigger.MANUAL.wire, Trigger.AUTOMATIC.wire)
}

/**
 * Why a guest host was started, as the record words it.
 *
 * Moved here with the Pi engine's removal: `agy.AgyAcpRecord` writes `manual`, and the codec below
 * validates against these two words, so the vocabulary outlives the arbitration that used to produce
 * all four values.
 */
enum class Trigger(val wire: String) {
    MANUAL("manual"),
    AUTOMATIC("automatic"),
    RECOVERY("recovery"),
    PROCESS_REPLACED("process_replaced");

    companion object {
        fun parse(value: String?): Trigger? = entries.firstOrNull { it.wire == value }
    }
}

/**
 * Everything a record is only valid *for*: the installed app build, the runtime it ships and the
 * rootfs the host runs in.
 *
 * This is what keeps DSH recovery and APK upgrade behaviour intact. An APK upgrade changes the
 * version code, a runtime upgrade changes the runtime version, and a reset removes the rootfs:
 * in all three cases an older record stops matching, so the engine's own cleanup applies again
 * instead of a stale exemption hiding a process nobody owns any more.
 */
object RuntimeFingerprint {
    fun of(packageName: String, versionCode: Long, runtimeVersion: String, abi: String, rootfs: String): String =
        listOf(packageName, versionCode.toString(), runtimeVersion, abi.ifEmpty { "unknown" }, rootfs).joinToString("|")

    /** True only when both are non-empty and equal; an empty fingerprint never matches. */
    fun matches(recorded: String?, current: String?): Boolean =
        !recorded.isNullOrEmpty() && !current.isNullOrEmpty() && recorded == current
}

/** Guest-path containment, used for the "never write the other side's state" rules. */
object GuestPaths {
    private fun norm(path: String?): String? {
        if (path.isNullOrEmpty()) return null
        val trimmed = path.trimEnd('/')
        return trimmed.ifEmpty { "/" }
    }

    /** [path] is [root] itself or below it. Both are guest-absolute. */
    fun within(path: String?, root: String?): Boolean {
        val target = norm(path) ?: return false
        val base = norm(root) ?: return false
        if (target == base) return true
        return if (base == "/") target.startsWith("/") else target.startsWith("$base/")
    }

    /** Either direction overlaps: one side's state dir contains the other's. */
    fun overlaps(a: String?, b: String?): Boolean = within(a, b) || within(b, a)
}
