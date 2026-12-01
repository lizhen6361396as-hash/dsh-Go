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
    /**
     * Largest command accepted from Flutter, in UTF-8 bytes.
     *
     * A text prompt is far below this. The reason the bound exists at all is a prompt that
     * carries images inline (`{"type":"prompt","images":[{"data":"<base64>",…}]}`): base64 grows
     * a payload by a third, and the whole record is written and flushed in one call. Dart reads
     * this number from `caps` and refuses — visibly — what would not fit instead of letting the
     * native side reject an already-built record.
     */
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
    fun guestCommand(
        bin: String,
        path: String,
        agentDir: String? = null,
        home: String = "/root",
    ): List<String> = buildList {
        addAll(listOf(
            "/usr/bin/env", "-i",
            // A delegated child's HOME is its own isolated root, so nothing it writes lands in the
            // host's /root by accident. The host keeps /root.
            "HOME=$home",
            "PATH=$path",
            "TMPDIR=/tmp",
            "TERM=dumb",
            "SHELL=/bin/bash",
            PiWire.guestPath(bin),
            "--mode", "rpc",
            "--no-session",
        ))
        // A delegated child gets its own agent dir and no MCP: it must not share the host's identity
        // home, and it must not mount the delegation tool it is being driven by. The host keeps its
        // MCP support — that is what lets the person's own Pi servers (and this app's mount) load.
        if (agentDir != null) addAll(listOf("--no-mcp", "--agent-dir", agentDir))
    }

    private val CREDENTIAL =
        Regex("(?i)(key|token|secret|password|credential|authorization)\\s*[=:]\\s*[^\\s,;]+")

    /** A diagnostics line with credential-looking values removed before it can leave the device. */
    fun redact(text: String): String = CREDENTIAL.replace(text) { it.groupValues[1] + "=***" }
}

/**
 * The bounded queue between Pi's reader thread and the Flutter event sink.
 *
 * **It never drops a record.** Three things follow from that, and they are the whole design:
 *
 *  - a full queue is not a reason to throw a record away — the reader **waits** for room
 *    ([offer] with a timeout). While it waits it is not reading Pi's stdout, so the OS pipe fills and
 *    Pi itself slows down: that is real backpressure, and it is what keeps a host that is running with
 *    no chat page in front of it alive;
 *  - the bounds are a **lead buffer, not a safety threshold**: [PiEventBudget] decides how many records
 *    and bytes Pi may run ahead of the reader before it is held back, from the device's own heap. They are
 *    deliberately generous — the wait is what protects the app, not the bound. The byte budget is the
 *    one that matches real memory (a String is at most 2 bytes per char), and it is what keeps a burst
 *    of huge records from turning backpressure into an out-of-memory kill of the whole app, which
 *    would be worse than stopping one session;
 *  - when even the wait runs out, the caller stops the session with an **explicit, restartable** error
 *    carrying the facts ([Offer]). A silently dropped protocol record would leave Dart waiting for a
 *    response that will never arrive, so the last resort is still a refusal, never a discard.
 *
 * Thread-safe: one reader thread offers, the platform thread drains. [sizeOf] is a pure estimate so the
 * same record always costs the same on the way in and on the way out.
 */
class PiEvents(
    initialCapacity: Int = PiEventBudget.FALLBACK_RECORDS,
    initialByteBudget: Long = PiEventBudget.FALLBACK_BYTES,
) {
    /** The caps are per session: [configure] sizes them from the device's heap. Volatile: read from
     *  diagnostics on the platform thread. */
    @Volatile private var capacity: Int = initialCapacity
    @Volatile private var byteBudget: Long = initialByteBudget

    private val lock = java.util.concurrent.locks.ReentrantLock()
    private val room = lock.newCondition()
    private val queue = ArrayDeque<Map<String, Any?>>()
    private var used = 0L

    /** Set while the session is being stopped: no offer may park the reader any more. */
    private var released = false

    /**
     * What one submission did: whether it landed, how long it waited, and the queue's state at the end.
     * [blocked] is null when the record was queued, else why it was not ([BLOCKED_RECORDS],
     * [BLOCKED_BYTES] or [INTERRUPTED]) — that is what the overflow message reports.
     */
    data class Offer(
        val queued: Boolean,
        val waitedMs: Long,
        val depth: Int,
        val bytes: Long,
        val blocked: String? = null,
    )

    /** The record cap: how many records Pi may run ahead before the reader is held back. */
    val limit: Int get() = capacity

    /** The byte cap: the same lead, measured in the memory the queue actually holds. */
    val byteLimit: Long get() = byteBudget

    /**
     * Applies the lead buffer for a session ([PiEventBudget.forHeap]).
     *
     * Only the caps change: records already queued stay queued (a smaller budget simply holds the
     * reader back sooner), and a waiting reader is woken in case the new cap has room for it.
     */
    fun configure(limits: PiEventBudget.Limits) {
        lock.lock()
        try {
            capacity = limits.records
            byteBudget = limits.bytes
            room.signalAll()
        } finally {
            lock.unlock()
        }
    }

    fun size(): Int {
        lock.lock()
        try {
            return queue.size
        } finally {
            lock.unlock()
        }
    }

    /** Bytes the queue is holding right now, by [sizeOf]'s estimate. */
    fun bytes(): Long {
        lock.lock()
        try {
            return used
        } finally {
            lock.unlock()
        }
    }

    /** Non-blocking: false when there is no room. Prefer the timed [offer] for the reader thread. */
    fun offer(record: Map<String, Any?>): Boolean {
        val size = sizeOf(record)
        lock.lock()
        try {
            if (boundHit(size) != null) return false
            queue.addLast(record)
            used += size
            return true
        } finally {
            lock.unlock()
        }
    }

    /**
     * Offers [record], waiting up to [waitMs] for the drainer to make room.
     *
     * `queued = false` means there was **still** no room after the wait: the caller must stop the
     * session and say so. An interrupt is reported the same way, with the interrupt flag restored, so
     * the caller's stop path still runs instead of the record vanishing.
     */
    fun offer(record: Map<String, Any?>, waitMs: Long): Offer {
        val size = sizeOf(record)
        val startedAt = System.nanoTime()
        try {
            lock.lockInterruptibly()
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
            return Offer(false, 0L, size(), bytes(), INTERRUPTED)
        }
        try {
            var remainingNs = if (waitMs <= 0L) 0L else waitMs * 1_000_000L
            while (true) {
                val blocked = boundHit(size)
                if (blocked == null) {
                    queue.addLast(record)
                    used += size
                    return Offer(true, elapsedMs(startedAt), queue.size, used, null)
                }
                // A released queue is one whose session is being stopped: the drain that would make
                // room is not coming, so returning now is the whole point. (Re-checking only the clock
                // here is what made a parked reader sit out the rest of its budget after release.)
                if (released) return Offer(false, elapsedMs(startedAt), queue.size, used, RELEASED)
                if (remainingNs <= 0L) return Offer(false, elapsedMs(startedAt), queue.size, used, blocked)
                remainingNs = try {
                    room.awaitNanos(remainingNs)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return Offer(false, elapsedMs(startedAt), queue.size, used, INTERRUPTED)
                }
            }
        } finally {
            lock.unlock()
        }
    }

    /**
     * Ends the waiting window: no submission parks any more, and anyone already parked returns at once
     * with [RELEASED].
     *
     * A session that is being stopped must not wait for a drain that will never come: the exit record
     * itself arrives after the stop, and parking on it would delay the stop for the whole budget.
     *
     * Records are **not** refused by this: while there is room they still queue (the backlog stays in
     * order and is delivered by a later drain). Only *waiting* ends — and a waiting caller must be
     * woken *and* told to stop waiting, which is why the wait loop re-checks this flag rather than
     * relying on the signal alone.
     */
    fun release() {
        lock.lock()
        try {
            released = true
            room.signalAll()
        } finally {
            lock.unlock()
        }
    }

    /** A new session may wait again. */
    fun reopen() {
        lock.lock()
        try {
            released = false
        } finally {
            lock.unlock()
        }
    }

    /** Up to [max] records, oldest first. Their bytes leave the budget with them. */
    fun drain(max: Int): List<Map<String, Any?>> {
        if (max <= 0) return emptyList()
        lock.lock()
        try {
            if (queue.isEmpty()) return emptyList()
            val out = ArrayList<Map<String, Any?>>(minOf(max, queue.size))
            while (out.size < max && queue.isNotEmpty()) {
                val record = queue.removeFirst()
                used = (used - sizeOf(record)).coerceAtLeast(0L)
                out.add(record)
            }
            room.signalAll()
            return out
        } finally {
            lock.unlock()
        }
    }

    /**
     * Which bound [size] more bytes would hit, or null when they fit. Caller holds the lock.
     *
     * This is only about room: whether a *waiting* caller may still wait is decided by [released] in
     * [offer], because a released queue keeps accepting records while there is room (the backlog must
     * stay in order) and only stops parking the reader.
     */
    private fun boundHit(size: Long): String? = when {
        queue.size >= capacity -> BLOCKED_RECORDS
        // A single record larger than the whole budget is still admitted into an empty queue: the
        // per-record cap (PiWire.MAX_RECORD_CHARS) is what bounds a record, and refusing it forever
        // would be a deadlock, not a budget.
        size > byteBudget - used && queue.isNotEmpty() -> BLOCKED_BYTES
        else -> null
    }

    private fun elapsedMs(startedAt: Long): Long = (System.nanoTime() - startedAt) / 1_000_000L

    companion object {
        /**
         * A record's own map, its type and its small string fields.
         *
         * The caps themselves are not constants here: a session's lead buffer comes from
         * [PiEventBudget.forHeap] (the device's heap), and [PiEventBudget.FALLBACK_*] is what applies
         * when the VM will not say how much heap there is.
         */
        const val RECORD_OVERHEAD_BYTES = 256L

        const val BLOCKED_RECORDS = "records"
        const val BLOCKED_BYTES = "bytes"
        const val INTERRUPTED = "interrupted"

        /** The session is being stopped: the reader is not parked for a drain that will not come. */
        const val RELEASED = "released"

        /**
         * The size one record occupies, in bytes: its protocol line plus [RECORD_OVERHEAD_BYTES].
         *
         * A Java String costs at most 2 bytes per char (UTF-16; ASCII may be stored compactly), so this
         * never under-counts the memory a queued record holds. Deliberately an estimate rather than a
         * serialization: it runs on Pi's reader thread for every record, and it only has to be good
         * enough to keep a real memory budget — and it must be a pure function of the record, so the
         * same record is credited back exactly when it is drained.
         */
        fun sizeOf(record: Map<String, Any?>): Long {
            val line = record["line"] as? String
            val chars = line?.length?.toLong() ?: 0L
            return RECORD_OVERHEAD_BYTES + chars * 2L
        }
    }
}

/**
 * How big the lead buffer is on **this** device.
 *
 * A fixed 2048 records / 48 MiB was the wrong shape for both ends: too small on a phone with a large
 * heap (a chat page that is a second slow should never overflow), and on a small-heap device it could
 * ask for more memory than the app has. The buffer is therefore sized from the heap the app may use,
 * once per session, by this pure function — the heap is a parameter so the matrix is a JVM test.
 *
 * The rules, in order:
 *
 *  - **share**: one eighth of the heap ([SHARE]), kept inside [FLOOR_BYTES]..[CEILING_BYTES];
 *  - **hard limit**: never more than a quarter of the heap ([HARD_SHARE]), whatever the floor says. On a
 *    128 MB device the floor and the quarter are both 32 MiB; below that the quarter wins, because a
 *    buffer is not worth an out-of-memory kill of the whole app;
 *  - **records** follow the byte budget ([BYTES_PER_RECORD]), kept inside [MIN_RECORDS]..[MAX_RECORDS],
 *    so a small device still has the 2048-record lead and a large one gets thousands more;
 *  - **no heap**: the fixed 48 MiB / 2048 of earlier builds, reported as [SOURCE_FALLBACK] so
 *    diagnostics can say why the numbers are what they are.
 */
object PiEventBudget {
    /** Reported in diagnostics: which rule produced the numbers. Bump when the arithmetic changes. */
    const val ALGORITHM = "v33.heap/1"

    const val SOURCE_HEAP = "heap"
    const val SOURCE_FALLBACK = "fallback"

    /** Used when the VM will not say how much heap there is. */
    const val FALLBACK_BYTES = 48L * 1024 * 1024
    const val FALLBACK_RECORDS = 2048

    /** One eighth of the heap, kept inside these bounds. */
    const val FLOOR_BYTES = 32L * 1024 * 1024
    const val CEILING_BYTES = 192L * 1024 * 1024

    /** …but never more than a quarter of the heap, which is what protects a small device. */
    const val HARD_SHARE = 4L

    const val SHARE = 8L

    /** The average record the record count is derived from: 20 KiB. */
    const val BYTES_PER_RECORD = 20L * 1024

    const val MIN_RECORDS = 2048
    const val MAX_RECORDS = 16384

    /**
     * What one session's queue may hold, and where the numbers came from.
     *
     * [maxMemory] is null for [SOURCE_FALLBACK]; it is kept so diagnostics can answer "why is this
     * phone's buffer X?" without guessing.
     */
    data class Limits(
        val records: Int,
        val bytes: Long,
        val maxMemory: Long?,
        val source: String,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "algorithm" to ALGORITHM,
            "source" to source,
            "maxMemory" to maxMemory,
            "records" to records,
            "bytes" to bytes,
        )
    }

    /** The lead buffer for a heap of [maxMemoryBytes], or the fixed fallback when it is unknown. */
    fun forHeap(maxMemoryBytes: Long?): Limits {
        if (maxMemoryBytes == null || maxMemoryBytes <= 0L) {
            return Limits(FALLBACK_RECORDS, FALLBACK_BYTES, null, SOURCE_FALLBACK)
        }
        val share = maxMemoryBytes / SHARE
        // The quarter is a hard limit, not a preference: on a small heap it wins over the floor.
        val hardLimit = maxMemoryBytes / HARD_SHARE
        val bytes = share.coerceIn(FLOOR_BYTES, CEILING_BYTES).coerceAtMost(hardLimit).coerceAtLeast(0L)
        return Limits(recordsFor(bytes), bytes, maxMemoryBytes, SOURCE_HEAP)
    }

    /**
     * The record cap that goes with [bytes].
     *
     * With the 192 MiB ceiling the practical maximum is 9830 records (the 16384 clamp is a guard, not
     * a target): "tens of thousands" was never the goal, a buffer that never overflows on a big phone
     * was.
     */
    fun recordsFor(bytes: Long): Int =
        (bytes / BYTES_PER_RECORD).coerceIn(MIN_RECORDS.toLong(), MAX_RECORDS.toLong()).toInt()
}

/**
 * How long Pi's reader thread waits for room, and why the answer depends on who is listening.
 *
 * The two cases are not the same event, so they must not share a number:
 *
 *  - **a sink exists** — a chat page is attached and merely slow. A backlog that lasts 20 s is a real
 *    problem (a stalled consumer), so the wait is short and the session is restarted rather than left
 *    silently frozen;
 *  - **no sink** — nobody is looking at Pi's chat (it was opened from the host panel, or the page was
 *    closed). That is a **UI state, not a fault**: the records stay in the queue and the host is held
 *    back for minutes, which is exactly what the person wants — Pi is still running when they come
 *    back. Only a host that overflows even that budget is stopped, and the message says it had no
 *    reader.
 */
object PiEventBackpressure {
    /** A chat page is attached: a backlog this long means the consumer stalled. */
    const val WITH_SINK_MS = 20_000L

    /** Nobody is attached: waiting is the point, so the budget is minutes, not seconds. */
    const val WITHOUT_SINK_MS = 10L * 60_000L

    fun waitBudgetMs(hasSink: Boolean): Long = if (hasSink) WITH_SINK_MS else WITHOUT_SINK_MS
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

/**
 * The one place a prompt attachment may land, and the rules for getting it there.
 *
 * Why files at all: Pi 1.7's rpc `prompt` takes text plus `images` only — there is no file field
 * (`docs/rpc-commands.md`). What Pi *does* have is a `read` tool that runs inside the same proot
 * rootfs this app starts it in, and that tool returns text files as text and images as image
 * content. So an arbitrary file is handed over as a **path inside the guest**, never as a
 * silently inlined blob, and the prompt says so in a line the person can see.
 *
 * The directory is `root/pi-inbox` in the rootfs, which is `/root/pi-inbox` in the guest (proot
 * maps the rootfs onto `/`, and Pi runs with `--cwd=/root`). It is inside the app's private
 * storage: nothing here touches `/sdcard`, no network, no engine upload. The honest limit is that
 * the rootfs is shared with the DSH engine, so the engine's own agent could read those files too;
 * that is stated in the app's own copy rather than hidden.
 *
 * One directory per **conversation** and one per **request** inside it:
 * `root/pi-inbox/<scope>/<request>/<name>`. Why this shape:
 *
 *  * a file a run handed over must stay readable for the whole run — Pi's `read` tool may open it
 *    at any point before the run settles — so nothing may delete it while that request is live;
 *  * two conversations (or two masters: the app can drive a local and a collaborative session)
 *    must never be able to prune each other's files, so pruning never leaves one `<scope>`;
 *  * a follow-on request must never overwrite or rewrite an earlier request's file, because the
 *    earlier prompt still names it and Pi may read it again from history.
 *
 * Pruning therefore happens only inside the scope being written, only for *older* request
 * directories, and never for the request currently being staged.
 */
object PiAttachments {
    /** Guest-absolute directory; `PiProcess` runs Pi with `--cwd=/root`, so this is absolute. */
    const val GUEST_DIR = "/root/pi-inbox"

    /** The same directory, rootfs-relative, for host-side file access. */
    const val HOST_DIR = "root/pi-inbox"

    /**
     * Largest single staged file. A staged file is *read by Pi*, not embedded in a record, so the
     * bound is the phone's patience rather than the command cap; 8 MiB covers a phone photo and
     * still refuses a video by accident.
     */
    const val MAX_FILE_BYTES = 8 * 1024 * 1024

    /**
     * Request directories kept per scope. Staging prunes older ones inside the same scope only,
     * and never the request being staged, so a live run keeps its files and a finished run stays
     * readable while its rows are still on screen. 24 files total was a shared-inbox rule and is
     * gone on purpose: it let one conversation delete another's file.
     */
    const val MAX_REQUESTS = 8

    /** Longest scope or request token, in chars. Keeps a guest path short and predictable. */
    const val MAX_TOKEN_CHARS = 40

    /** Longest staged name, in UTF-16 chars. Keeps the guest path short and the note readable. */
    const val MAX_NAME_CHARS = 80

    /** null when a file of [bytes] may be staged under [name]; otherwise a stable reason code. */
    fun reason(name: String, bytes: Int): String? = when {
        bytes <= 0 -> "empty"
        bytes > MAX_FILE_BYTES -> "too_large"
        safeName(name) == null -> "bad_name"
        else -> null
    }

    /**
     * [name] reduced to one safe path segment, or null when nothing usable is left.
     *
     * Only the last segment is kept (a picker may hand over a full path), control characters and
     * separators are replaced, and a leading dot is dropped: a staged file must never be able to
     * address anything outside [GUEST_DIR], and it must not look like a dotfile Pi's `ls` hides.
     */
    fun safeName(name: String): String? {
        val segment = name.substringAfterLast('/').substringAfterLast('\\').trim()
        if (segment.isEmpty()) return null
        val builder = StringBuilder(segment.length)
        for (char in segment) {
            builder.append(
                when {
                    char == '.' || char == '-' || char == '_' -> char
                    char.isLetterOrDigit() -> char
                    else -> '_'
                },
            )
        }
        var safe = builder.toString().trimStart('.')
        if (safe.isEmpty() || safe.all { it == '_' || it == '-' }) return null
        if (safe.length > MAX_NAME_CHARS) {
            // Keep the extension: it is what Pi's read tool sniffs a media type from.
            val dot = safe.lastIndexOf('.')
            val extension = if (dot in 1 until safe.length - 1) safe.substring(dot).take(16) else ""
            safe = safe.take((MAX_NAME_CHARS - extension.length).coerceAtLeast(1)) + extension
        }
        return safe
    }

    /** [safe] itself when free, else `name-2.ext`, `name-3.ext`, …; null when 999 are taken. */
    fun uniqueName(taken: Set<String>, safe: String): String? {
        if (safe !in taken) return safe
        val dot = safe.lastIndexOf('.')
        val stem = if (dot in 1 until safe.length - 1) safe.substring(0, dot) else safe
        val extension = if (dot in 1 until safe.length - 1) safe.substring(dot) else ""
        for (index in 2..999) {
            val candidate = "$stem-$index$extension"
            if (candidate !in taken) return candidate
        }
        return null
    }

    /**
     * [raw] when it is already a strict token (`[a-z0-9][a-z0-9-]{0,39}`), else null.
     *
     * Strict, and deliberately not lossy: mapping punctuation to `-` would alias
     * `coop/team-7` and `coop-team-7` onto one directory, and two sessions sharing
     * staged files is the failure this seam exists to prevent. Dart builds the
     * scope (with a hash over master + conversation) and sends a token that already
     * matches; anything else is refused with `bad_scope` / `bad_request`.
     */
    fun token(raw: String): String? =
        if (raw.length <= MAX_TOKEN_CHARS && TOKEN.matches(raw)) raw else null

    private val TOKEN = Regex("^[a-z0-9][a-z0-9-]*$")

    /** The guest path a staged [name] is referred to by, as the prompt text spells it. */
    fun guestPath(scope: String, request: String, name: String): String =
        "$GUEST_DIR/$scope/$request/$name"

    /** Host directory for [rootfs]; created on demand by the caller. */
    fun inboxDir(rootfs: File): File = File(rootfs, HOST_DIR)

    /** Host directory of one conversation's staged files. */
    fun scopeDir(rootfs: File, scope: String): File = File(inboxDir(rootfs), scope)

    /** Host directory of one request inside a conversation. */
    fun requestDir(rootfs: File, scope: String, request: String): File = File(scopeDir(rootfs, scope), request)

    /**
     * Deletes request directories of [scopeDir] that are neither [currentRequest], nor in
     * [activeRequests], nor among the [keep] newest — and nothing else: no file of another scope,
     * no file of a live request.
     *
     * [activeRequests] is the honest protection: Pi queues prompts (`steer`), so more than one
     * request can still be running, and each of them may read its file at any moment. "Not the
     * request being staged" alone would let a later stage delete an earlier prompt's file while
     * that prompt is still in flight. Request ids are `req-<13-digit millis>-<n>`, so name order is
     * chronological; last-modified time breaks a tie. Returns how many directories were removed.
     */
    fun pruneRequests(
        scopeDir: File,
        keep: Int,
        currentRequest: String,
        activeRequests: Set<String> = emptySet(),
    ): Int {
        val dirs = scopeDir.listFiles()?.filter { it.isDirectory } ?: return 0
        val others = dirs.filter { it.name != currentRequest && it.name !in activeRequests }
        val ordered = others.sortedWith(
            compareByDescending<File> { it.name }.thenByDescending { it.lastModified() },
        )
        val doomed = ordered.drop(keep.coerceAtLeast(0))
        var removed = 0
        for (dir in doomed) {
            // Only directories this object creates, and only their contents.
            val files = dir.listFiles() ?: continue
            for (file in files) if (file.isFile) file.delete()
            if (dir.delete()) removed++
        }
        return removed
    }

    /** base64 length of [rawBytes]: the reason an inline image is bounded so tightly. */
    fun base64Chars(rawBytes: Int): Int = ((rawBytes + 2) / 3) * 4

    /**
     * How many raw image bytes fit inline in one command that already carries [overheadBytes]
     * (JSON envelope, prompt text, other images).
     *
     * Dart does the exact accounting by encoding the record, because only it knows the message;
     * this is the same arithmetic in one place so the two sides cannot drift, and it is what
     * `caps` reports.
     */
    fun inlineImageBytes(overheadBytes: Int = 512): Int {
        val room = (PiWire.MAX_COMMAND_BYTES - overheadBytes).coerceAtLeast(0)
        return (room / 4) * 3
    }
}
