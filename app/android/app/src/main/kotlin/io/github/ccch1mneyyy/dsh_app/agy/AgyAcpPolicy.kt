package io.github.ccch1mneyyy.dsh_app.agy

/**
 * The fixed launch shape of the stock `agy acp`, and the permission rules that guard it.
 *
 * Everything here is pure data and pure functions: no Android, no process, no JSON. That is
 * deliberate — this is the part of the ACP integration the phone can prove without spawning
 * anything, and it is the part the JVM tests cover.
 *
 * The program is **the stock binary, unmodified**: `agy` 1.5.20 shipped at `/root/.local/bin/agy`
 * inside the app's own rootfs, started as `/root/.local/bin/agy acp` over stdio. No extra flag is
 * ever appended, in particular none of the permission-bypassing ones: asking the agent to skip its
 * own permission flow would make every approval rule below meaningless.
 */
object AgyAcpPolicy {
    /** The one agent program this app is allowed to start, guest-absolute. */
    const val AGENT_GUEST_PATH = "/root/.local/bin/agy"

    /** The agent's own home: its login state lives there, and this app never reads it. */
    const val GUEST_HOME = "/root"

    const val GUEST_PATH = "/opt/node/bin:/usr/local/bin:/usr/bin:/bin"

    /**
     * The whole guest command, exactly as it is handed to `/usr/bin/env`:
     *
     * `env -i` is the isolation: the child starts with these six variables and nothing else, so no
     * `DSH_*`, no `PI_*`, no token, no path into another engine's state can reach it.
     */
    val GUEST_COMMAND: List<String> = listOf(
        "/usr/bin/env",
        "-i",
        "HOME=$GUEST_HOME",
        "PATH=$GUEST_PATH",
        "TMPDIR=/tmp",
        "TERM=dumb",
        "LANG=C.UTF-8",
        AGENT_GUEST_PATH,
        "acp",
    )

    /** The variable names the child is started with; the values are in [GUEST_COMMAND]. */
    val ENV_NAMES: List<String> = listOf("HOME", "PATH", "TMPDIR", "TERM", "LANG")

    /**
     * The PRoot variables the runtime's own launch declares, taken from its manifest.
     *
     * The prefix handed to PRoot is the runtime's own argv, and PRoot refuses to exec a guest
     * without them: `PROOT_LOADER` is the loader it opens to run the guest's ELF,
     * `PROOT_L2S_DIR` is its link2symlink directory, `LD_LIBRARY_PATH` is where those two
     * libraries are found, and `PROOT_TMP_DIR` is its own scratch space. A child spawned without
     * them dies before the first ACP message, which reads on the page as "agy 未启动".
     */
    val PROOT_ENV_NAMES: List<String> = listOf(
        "PROOT_LOADER",
        "PROOT_LOADER_32",
        "PROOT_TMP_DIR",
        "PROOT_L2S_DIR",
        "LD_LIBRARY_PATH",
    )

    /** How long a permission prompt may stay unanswered before the client cancels it. */
    const val PERMISSION_DEADLINE_MS = 300_000L

    /**
     * How long a `session/cancel` may go unanswered before the turn is reported as **stuck**.
     *
     * Long enough for an agent that honours the stop inside its current tool call (a build, a
     * format), short enough that a person is not left watching 「正在停止」 on a hung agent. It is a
     * *report*, not an action: nothing is killed when it expires, the page offers 「停止 agy」 and
     * the decision stays with the person.
     */
    const val CANCEL_ACK_TIMEOUT_MS = 15_000L


    /** The environment the child is started with; the allowlist *is* [GUEST_COMMAND]'s list. */
    fun env(): Map<String, String> = linkedMapOf(
        "HOME" to GUEST_HOME,
        "PATH" to GUEST_PATH,
        "TMPDIR" to "/tmp",
        "TERM" to "dumb",
        "LANG" to "C.UTF-8",
    )

    /**
     * True only when the last elements of [args] are [GUEST_COMMAND] verbatim.
     *
     * The PRoot prefix in front of it is the runtime's own ([io.github.ccch1mneyyy.dsh_app.pi.GuestLaunch]),
     * so it is not compared here; what is compared is the part this app decides, and it must match
     * exactly — no extra argument, no different binary, no reordering.
     */
    fun commandMatches(args: List<String>): Boolean {
        if (args.size < GUEST_COMMAND.size) return false
        return args.takeLast(GUEST_COMMAND.size) == GUEST_COMMAND
    }

    /** One record this large is a protocol fault, not a message. Same bound as the DSH ACP seam. */
    const val MAX_RECORD_CHARS = 1024 * 1024

    /** A scope is a plain name; it never becomes a path component inside the agent's home. */
    fun scopeName(raw: String?): String {
        val cleaned = raw.orEmpty().filter { it.isLetterOrDigit() || it == '-' || it == '_' }.take(32)
        return cleaned.ifEmpty { "default" }
    }

    /**
     * The only permission kinds this release answers: one-time, per request.
     *
     * `allow_always` and `reject_always` would persist a decision inside the agent for future
     * turns — a policy change the person did not make in this app. They are refused with
     * [AgyAcpCodes.PERMISSION_ALWAYS_REFUSED].
     */
    private val ONE_TIME_KINDS = setOf("allow_once", "reject_once")

    fun optionAllowed(kind: String?): Boolean = kind != null && kind in ONE_TIME_KINDS

    fun optionRefusal(kind: String?): String? = when {
        kind == null -> AgyAcpCodes.PERMISSION_UNKNOWN_OPTION
        kind in ONE_TIME_KINDS -> null
        kind.endsWith("_always") -> AgyAcpCodes.PERMISSION_ALWAYS_REFUSED
        else -> AgyAcpCodes.PERMISSION_UNKNOWN_OPTION
    }

    /**
     * The host-side gate an answer must pass before it is handed to the protocol client.
     *
     * The host only knows the epoch: which process the Flutter side is talking about. Whether the
     * request id is still pending and whether the option id belongs to it is the protocol
     * instance's business (it parsed the request). Both checks are needed; neither replaces the
     * other.
     */
    fun answerReason(requestId: String?, generation: Long, currentGeneration: Long): String? = when {
        generation <= 0 || generation != currentGeneration -> AgyAcpCodes.PERMISSION_STALE
        requestId.isNullOrBlank() -> AgyAcpCodes.INVALID_ARGUMENT
        else -> null
    }

    /** The one prompt bound the channel accepts, so a typo cannot park a worker for an hour. */
    const val MIN_TIMEOUT_MS = 1_000L
    const val MAX_TIMEOUT_MS = 600_000L

    fun timeout(raw: Long?, fallback: Long): Long = when {
        raw == null -> fallback
        raw < MIN_TIMEOUT_MS -> MIN_TIMEOUT_MS
        raw > MAX_TIMEOUT_MS -> MAX_TIMEOUT_MS
        else -> raw
    }

    const val START_TIMEOUT_MS = 30_000L
    const val NEW_SESSION_TIMEOUT_MS = 30_000L
    const val PROMPT_TIMEOUT_MS = 120_000L
}
