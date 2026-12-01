package io.github.ccch1mneyyy.dsh_app.pi

import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption

/**
 * Pi rpc wire rules, free of Android so they can be checked on the JVM.
 *
 * Pi documents strict JSONL framing (`docs/rpc.md` of `@earendil-works/pi-coding-agent` 1.7.x):
 * one JSON object per record, terminated by LF, and records split on LF only — a reader that
 * also splits on U+2028/U+2029 would cut valid JSON strings. Stdout carries protocol records
 * only; diagnostics go to stderr and are never parsed as protocol data.
 */
object PiWire {
    /** Largest command accepted from Flutter. A prompt is text: this is a memory bound, not a schema. */
    const val MAX_COMMAND_BYTES = 256 * 1024

    /**
     * Largest record accepted from Pi, in UTF-16 chars (at most 3 MiB of UTF-8 for CJK text),
     * which is what actually bounds memory. `get_state` measures 533 bytes on 1.7.x, and the
     * fixed `--no-session` keeps the large session payloads (`get_entries`, `export_html`) out
     * of this MVP.
     */
    const val MAX_RECORD_CHARS = 1024 * 1024

    /** A record above [MAX_RECORD_CHARS] stops the session: truncating it would corrupt chat state. */
    const val OVERFLOW = "stdout_overflow"

    /** null when [command] may be written as one record; otherwise a stable reason code. */
    fun commandReason(command: String): String? {
        if (command.isEmpty()) return "empty"
        if (command.any { it == '\n' || it == '\r' || it == '\u0000' }) return "not_single_line"
        if (command.trimStart().firstOrNull() != '{') return "not_object"
        if (command.toByteArray(Charsets.UTF_8).size > MAX_COMMAND_BYTES) return "too_long"
        return null
    }

    /** One LF-terminated UTF-8 record, exactly as Pi's framing requires. */
    fun record(command: String): ByteArray = (command.trimEnd() + "\n").toByteArray(Charsets.UTF_8)

    /**
     * The guest-absolute form of a name that is rootfs-relative on the host side.
     *
     * The runtime's own PRoot template pins the child to `/root` (`--cwd=/root`, see
     * [io.github.ccch1mneyyy.dsh_app.runtime.TawcrootLaunch]), so a relative guest command is
     * resolved *inside the guest*: `opt/dsh-go/pi/...` becomes `/root/opt/dsh-go/pi/...`, which
     * does not exist, and the child dies with 127 before Pi ever reads stdin. The host-side
     * existence check stays rootfs-relative (`File(rootfs, name)`); only what the guest is told
     * has to be absolute.
     */
    fun guestPath(relative: String): String =
        if (relative.startsWith("/")) relative else "/$relative"

    /**
     * The one fixed guest command Pi runs under PRoot: the runtime's own PRoot prefix comes
     * first (built by `PiProcess`), then exactly this. No shell, no caller-supplied arguments,
     * and `--no-session` keeps Pi's history ephemeral.
     */
    fun guestCommand(bin: String, path: String): List<String> = listOf(
        "/usr/bin/env", "-i",
        "HOME=/root",
        "PATH=$path",
        "TMPDIR=/tmp",
        "TERM=dumb",
        "SHELL=/bin/bash",
        PiWire.guestPath(bin),
        "--mode", "rpc",
        "--no-session",
    )

    private val CREDENTIAL =
        Regex("(?i)(key|token|secret|password|credential|authorization)\\s*[=:]\\s*[^\\s,;]+")

    /** A diagnostics line with credential-looking values removed before it can leave the device. */
    fun redact(text: String): String = CREDENTIAL.replace(text) { it.groupValues[1] + "=***" }
}

/**
 * The bounded queue between Pi's reader threads and the Flutter event sink.
 *
 * It never drops a record: a full queue is a fatal condition the caller turns into an explicit
 * restartable error, because a silently dropped protocol record would leave Dart waiting for a
 * response that will never arrive.
 */
class PiEvents(private val capacity: Int = 256) {
    private val queue = ArrayDeque<Map<String, Any?>>()

    /** false when the queue is full; the caller must stop the session instead of dropping. */
    @Synchronized fun offer(record: Map<String, Any?>): Boolean {
        if (queue.size >= capacity) return false
        queue.addLast(record)
        return true
    }

    @Synchronized fun drain(max: Int): List<Map<String, Any?>> {
        if (queue.isEmpty()) return emptyList()
        val out = ArrayList<Map<String, Any?>>(minOf(max, queue.size))
        while (out.size < max && queue.isNotEmpty()) out.add(queue.removeFirst())
        return out
    }

    @Synchronized fun size(): Int = queue.size
}

/**
 * The exact identity of the proot child this app spawned: its PID together with the kernel's
 * start time (`/proc/<pid>/stat` field 22).
 *
 * A PID alone is not an identity — Android reuses PIDs — so a record left by an earlier run is
 * only actionable while the start time still matches. /proc is scanned exactly once, at start,
 * to learn the PID of the child this process just spawned; nothing is ever signalled because its
 * argv mentions a rootfs.
 */
object PiPidRecord {
    fun write(file: File, pid: Int, startTime: String) {
        file.parentFile?.mkdirs()
        val temp = File.createTempFile(".pi-pid-", ".tmp", file.parentFile)
        try {
            temp.writeText("v1 $pid $startTime\n")
            Files.move(
                temp.toPath(), file.toPath(),
                StandardCopyOption.REPLACE_EXISTING, StandardCopyOption.ATOMIC_MOVE,
            )
        } finally {
            temp.delete()
        }
    }

    fun read(file: File): Pair<Int, String>? {
        return try {
            val parts = file.readText().trim().split(' ')
            val pid = parts.getOrNull(1)?.toIntOrNull()
            val started = parts.getOrNull(2)
            if (parts.getOrNull(0) == "v1" && pid != null && !started.isNullOrEmpty()) pid to started else null
        } catch (_: Exception) {
            null
        }
    }

    fun clear(file: File) {
        runCatching { Files.deleteIfExists(file.toPath()) }
    }
}
