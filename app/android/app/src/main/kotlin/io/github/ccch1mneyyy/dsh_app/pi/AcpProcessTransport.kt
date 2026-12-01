package io.github.ccch1mneyyy.dsh_app.pi

import java.io.BufferedReader
import java.io.BufferedWriter
import java.io.InputStreamReader
import java.io.OutputStreamWriter

/**
 * The ACP child's pipes, as a transport.
 *
 * ACP over stdio is LF-framed JSON-RPC (verified against `dsh 0.2.2-rc.1 --profile acp`), so one
 * record is one line in each direction. Reads are bounded by the caller's timeout and never block
 * past it; a closed child returns null, which the driver reports as a timeout/exit rather than
 * hanging the chat.
 *
 * This class is deliberately free of Android: the harness starts a real `dsh --profile acp` process
 * with its own `HOME`/`DSH_HOME` and drives it through here, which is how the Pi-master direction is
 * tested without proot.
 */
class AcpProcessTransport(private val process: Process) : AcpTransport {
    private val reader = BufferedReader(InputStreamReader(process.inputStream, Charsets.UTF_8))
    private val writer = BufferedWriter(OutputStreamWriter(process.outputStream, Charsets.UTF_8))
    @Volatile private var closed = false

    @Synchronized
    override fun write(record: String) {
        if (closed) return
        writer.write(record.trimEnd('\n'))
        writer.write("\n")
        writer.flush()
    }

    override fun read(timeoutMs: Long): String? {
        val deadline = System.nanoTime() + timeoutMs * 1_000_000L
        while (true) {
            if (reader.ready()) {
                val line = reader.readLine() ?: return null
                if (line.isNotBlank()) return line
                continue
            }
            if (!process.isAlive) {
                // Drain what is left after the child exited, then report the end of the stream.
                return if (reader.ready()) reader.readLine()?.takeIf { it.isNotBlank() } else null
            }
            if (System.nanoTime() >= deadline) return null
            try {
                Thread.sleep(READ_POLL_MS)
            } catch (_: InterruptedException) {
                Thread.currentThread().interrupt()
                return null
            }
        }
    }

    override fun close() {
        if (closed) return
        closed = true
        runCatching { writer.close() }
        if (process.isAlive) {
            runCatching { process.destroy() }
            runCatching { if (!process.waitFor(1, java.util.concurrent.TimeUnit.SECONDS)) process.destroyForcibly() }
        }
        runCatching { reader.close() }
    }

    private companion object {
        const val READ_POLL_MS = 10L
    }
}
