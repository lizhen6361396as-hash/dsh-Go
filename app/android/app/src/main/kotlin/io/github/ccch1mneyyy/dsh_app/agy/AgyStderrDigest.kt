package io.github.ccch1mneyyy.dsh_app.agy

/**
 * The child's stderr, reduced to a **bounded, content-free** summary.
 *
 * Why this exists: a page with a black body needs to know *which layer* refused to come up (PRoot,
 * the loader, the exec, the agent's own sign-in, the network, the disk), not what the agent happened
 * to print. The child's stderr is the one place those layers explain themselves — and also the one
 * place a value from a turn can end up, because an agent may quote a prompt, a path or a credential
 * in an error line. So nothing raw crosses the channel: [digest] answers counts, a fixed vocabulary
 * of layers, and nothing else.
 *
 * Pure data and pure functions: no process, no IO, no Android — the JVM tests cover it directly,
 * and `AgyStderrDigestTest` is the one place the page's whole vocabulary is written down.
 */
object AgyStderrDigest {
    /** PRoot itself: the tracee, the ptrace attach, its own refusal lines. */
    const val PROOT = "proot"

    /** The ELF loader PRoot hands to the kernel (`PROOT_LOADER`, link2symlink). */
    const val LOADER = "loader"

    /** The kernel refused the exec: wrong format, not executable, program not found. */
    const val EXEC = "exec"

    /** The agent's own sign-in state. */
    const val AUTH = "auth"

    /** DNS, sockets, TLS, timeouts. */
    const val NETWORK = "network"

    /** No space, read-only filesystem, quota. */
    const val DISK = "disk"

    /** The child was killed (OOM, SIGKILL, the system's own reaper). */
    const val SIGNAL = "signal"

    /** Nothing matched: still counted, still never shown. */
    const val UNKNOWN = "unknown"

    /** The whole vocabulary, in the order a reader should think about a dead child. */
    val ORDER: List<String> = listOf(PROOT, LOADER, EXEC, AUTH, NETWORK, DISK, SIGNAL, UNKNOWN)

    /**
     * Matching is on lowercase substrings only: the patterns are fixed strings, so a line can never
     * be re-emitted and no expression is built from agent output.
     */
    private val patterns: List<Pair<String, List<String>>> = listOf(
        LOADER to listOf(
            "proot_loader",
            "proot-loader",
            "proot_l2s",
            "link2symlink",
            "dlopen",
            "cannot link",
            "ld-linux",
            "ld.so",
            "elf interpreter",
        ),
        PROOT to listOf(
            "proot",
            "ptrace",
            "tracee",
            "seccomp",
        ),
        EXEC to listOf(
            "exec format",
            "permission denied",
            "no such file",
            "not found",
            "execve",
            "cannot execute",
        ),
        AUTH to listOf(
            "auth",
            "login",
            "logged out",
            "credential",
            "unauthenticated",
            "401",
            "sign in",
        ),
        DISK to listOf(
            "no space",
            "enospc",
            "read-only file system",
            "quota",
        ),
        SIGNAL to listOf(
            "killed",
            "signal",
            "out of memory",
            "oom",
        ),
        NETWORK to listOf(
            "network",
            "econn",
            "socket",
            "timed out",
            "timeout",
            "dns",
            "tls",
            "proxy",
        ),
    )

    /** The one layer a line belongs to. First match in [patterns] wins; never returns null. */
    fun kindOf(line: String): String {
        val lower = line.lowercase()
        for ((kind, needles) in patterns) {
            for (needle in needles) {
                if (lower.contains(needle)) return kind
            }
        }
        return UNKNOWN
    }

    /**
     * `{lines, kept, kinds:{layer: count}, lastKind}` — the whole summary, bounded by the fixed
     * vocabulary and by the client's own caps. No line text, no path, no id, no credential.
     *
     * [seen] is how many lines the child wrote in total; [lines] is only the bounded tail that was
     * classified, so a child that printed a thousand lines still reports a number, not a transcript.
     */
    fun digest(lines: List<String>, seen: Long = lines.size.toLong()): Map<String, Any?> {
        val counts = linkedMapOf<String, Int>()
        var last: String? = null
        for (line in lines) {
            val kind = kindOf(line)
            counts[kind] = (counts[kind] ?: 0) + 1
            last = kind
        }
        val ordered = linkedMapOf<String, Int>()
        for (kind in ORDER) {
            val count = counts[kind] ?: continue
            if (count > 0) ordered[kind] = count
        }
        return linkedMapOf(
            "lines" to seen,
            "kept" to lines.size,
            "kinds" to ordered,
            "lastKind" to last,
        )
    }

    /**
     * The launch command, described rather than reprinted: the program the app is allowed to start
     * and how many arguments carry it. The PRoot prefix's paths stay in the host.
     */
    fun argvShape(argv: List<String>?): Map<String, Any?>? {
        argv ?: return null
        return linkedMapOf(
            "program" to AgyAcpPolicy.AGENT_GUEST_PATH,
            "args" to argv.size,
            "proot" to argv.any { part -> part.contains("proot") },
            "agent" to argv.any { part -> part == "acp" },
        )
    }
}
