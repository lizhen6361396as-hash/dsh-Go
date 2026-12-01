package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * Which way a single delegation goes.
 *
 * The app's own direction is [TO_PI]: the DSH engine owns the main chat and the model choice, and
 * Pi is the one child it may hand a task to. [TO_DSH] is the mirrored direction, kept here because
 * the same rules have to hold when Pi is the master — the contract is symmetric even though only
 * one direction is wired to a live process in this build.
 */
enum class DelegationDirection(val wire: String) {
    TO_PI("pi"),
    TO_DSH("dsh");

    /** The binary and profile the child must run: fixed here, never supplied by a caller. */
    val childProgram: List<String>
        get() = when (this) {
            TO_PI -> listOf("--mode", "rpc", "--no-session", "--no-mcp")
            TO_DSH -> listOf("--profile", "acp")
        }
}

/** Everything a delegation is allowed to depend on. Filled by the caller, checked by the contract. */
data class DelegationScope(
    val direction: DelegationDirection,
    /** The master's identity, when it is a process this app can see (the engine, or Pi). */
    val masterIdentity: HostIdentity?,
    /** The child host's identity. Required: a delegation to an unidentified process is refused. */
    val childIdentity: HostIdentity?,
    /** The master's state home (guest-absolute): engine home for [DelegationDirection.TO_PI]. */
    val masterHome: String,
    /** The child's state home (guest-absolute). */
    val childHome: String,
    /** The child's own session dir when it retains sessions; null when sessions are ephemeral. */
    val childSessionDir: String?,
    /** The exact argv the child was started with. */
    val childArgs: List<String>,
    /** 1 = a single hop. The child is never given the means to delegate again. */
    val depth: Int,
)

/**
 * The delegation contract: single hop, distinct identities, no cross-session writes.
 *
 * These are the rules the app enforces *before* a prompt is written to the child, and they are
 * deliberately checkable without a process: the phone cannot prove a model answered, but it can
 * prove that the thing it is about to talk to is its own child, on its own state home, one hop
 * away, and unable to reach back into the master's sessions.
 */
object DelegationContract {
    /** One hop. A child that could delegate again would be a second master. */
    const val MAX_DEPTH = 1

    /** The same bound the Pi wire uses for one record; a delegation is a prompt, not a payload. */
    const val MAX_PROMPT_BYTES = 256 * 1024

    const val DEPTH = "delegate_scope_depth"
    const val SAME_IDENTITY = "delegate_same_identity"
    const val SHARED_HOME = "delegate_shared_home"
    const val CROSS_SESSION = "delegate_cross_session_write"
    const val CHILD_MCP = "delegate_child_mcp"
    const val CHILD_PROGRAM = "delegate_child_program"
    const val CHILD_IDENTITY = "delegate_child_identity"
    const val PROMPT_INVALID = "delegate_prompt_invalid"
    const val ENV_CREDENTIAL = "delegate_env_credential"

    private val CREDENTIAL = Regex("(?i)(api[_-]?key|token|secret|password|credential|askpass|authorization)")

    /** null when this delegation may proceed; otherwise a stable refusal code. */
    fun check(scope: DelegationScope): String? {
        if (scope.depth != MAX_DEPTH) return DEPTH

        val child = scope.childIdentity
        if (child == null || !child.valid) return CHILD_IDENTITY

        // Distinct identities: the master and the child are two processes, never one.
        val master = scope.masterIdentity
        if (master != null && master.sameAs(child)) return SAME_IDENTITY

        // Distinct state: neither home may contain the other, so neither can write the other's
        // sessions, profiles or credentials by path.
        if (GuestPaths.overlaps(scope.masterHome, scope.childHome)) return SHARED_HOME
        if (GuestPaths.overlaps(scope.masterHome, scope.childSessionDir)) return CROSS_SESSION
        if (scope.childSessionDir != null && !GuestPaths.within(scope.childSessionDir, scope.childHome)) {
            return CROSS_SESSION
        }

        // The child must be the fixed program for this direction: no caller-supplied argv.
        if (!programMatches(scope.direction, scope.childArgs)) return CHILD_PROGRAM

        // No MCP in the child: the delegation seam is never mounted in the child, so a child can
        // not call back into the master's delegation tool (that is what makes it single-hop).
        if (!isolatedFromMcp(scope.direction, scope.childArgs)) return CHILD_MCP

        return null
    }

    /**
     * The child argv must carry the direction's fixed program, in order, and nothing after it may
     * re-open MCP or point the child at another session dir.
     */
    fun programMatches(direction: DelegationDirection, args: List<String>): Boolean {
        val core = when (direction) {
            DelegationDirection.TO_PI -> listOf("--mode", "rpc")
            DelegationDirection.TO_DSH -> listOf("--profile", "acp")
        }
        val index = indexOfSequence(args, core)
        if (index < 0) return false
        val tail = args.drop(index + core.size)
        return tail.none {
            it == "--mcp" || it.startsWith("--mcp=") || it == "--session-dir" || it.startsWith("--session-dir=")
        }
    }

    /** `--no-mcp` for Pi; an ACP child is started without any `mcpServers` and cannot be given one. */
    fun isolatedFromMcp(direction: DelegationDirection, args: List<String>): Boolean = when (direction) {
        DelegationDirection.TO_PI -> args.contains("--no-mcp")
        DelegationDirection.TO_DSH -> args.none { it == "--mcp" || it.startsWith("--mcp=") || it.contains("mcpServers") }
    }

    /** null when [prompt] may be sent as one record; otherwise a refusal code. */
    fun promptReason(prompt: String): String? {
        if (prompt.isEmpty()) return PROMPT_INVALID
        if (prompt.any { it == '\u0000' }) return PROMPT_INVALID
        if (prompt.toByteArray(Charsets.UTF_8).size > MAX_PROMPT_BYTES) return PROMPT_INVALID
        return null
    }

    /**
     * The child's environment: an allowlist, one home, and one engine state home.
     *
     * A delegation never forwards the master's credentials. A key that looks like a credential is
     * refused outright instead of being forwarded, because the child is a different identity with
     * its own auth (`--agent-dir` for Pi, `DSH_HOME` for DSH) and nothing else.
     */
    fun childEnv(
        base: Map<String, String>,
        home: String,
        tmpDir: String,
        engineHomeKey: String,
        engineHome: String,
    ): Map<String, String> {
        val env = LinkedHashMap<String, String>()
        for (key in ALLOWED) {
            val value = base[key] ?: continue
            if (CREDENTIAL.containsMatchIn(key)) throw IllegalArgumentException(ENV_CREDENTIAL)
            env[key] = value
        }
        for (key in listOf("HOME", "TMPDIR", engineHomeKey)) {
            if (CREDENTIAL.containsMatchIn(key)) throw IllegalArgumentException(ENV_CREDENTIAL)
        }
        env["HOME"] = home
        env["TMPDIR"] = tmpDir
        env[engineHomeKey] = engineHome
        // The child must not inherit a way back into the master's MCP seam or its state dir.
        for (key in base.keys) {
            if (CREDENTIAL.containsMatchIn(key)) continue
            if (key.startsWith("PI_ROLES_") || key.startsWith("DSH_MCP")) throw IllegalArgumentException(ENV_CREDENTIAL)
        }
        return env
    }

    private fun indexOfSequence(args: List<String>, sequence: List<String>): Int {
        if (sequence.isEmpty() || args.size < sequence.size) return -1
        for (start in 0..args.size - sequence.size) {
            if (args.subList(start, start + sequence.size) == sequence) return start
        }
        return -1
    }

    private val ALLOWED = listOf("PATH", "TERM", "LANG", "LC_ALL", "TZ")
}
