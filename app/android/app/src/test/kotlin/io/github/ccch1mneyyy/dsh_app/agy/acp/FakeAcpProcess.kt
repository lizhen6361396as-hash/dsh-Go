package io.github.ccch1mneyyy.dsh_app.agy.acp

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The agent half of the pipes, without a process.
 *
 * A test writes what the agent would write with [agentSends] and reads what the client wrote with
 * [awaitClientRecord]. No PRoot, no rootfs, no file, no network, no credential: everything the ACP
 * layer does is exercised through the same two streams a real child gives it, which is why these
 * tests can pin the framing and the state machine without ever talking to a live agent.
 */
class FakeAcpProcess : Process() {
    private val toClient = LinkedBlockingQueue<ByteArray>()
    private val fromClient = LinkedBlockingQueue<String>()
    @Volatile private var inputClosed = false
    @Volatile private var destroyed = false
    @Volatile private var clientClosedWriteSide = false

    private val input = object : InputStream() {
        private var chunk: ByteArray = ByteArray(0)
        private var index = 0

        /** Blocks until a record arrives or the agent side is closed; never returns early. */
        private fun nextChunk(): ByteArray? {
            while (true) {
                val next = try {
                    toClient.poll(50, TimeUnit.MILLISECONDS)
                } catch (_: InterruptedException) {
                    Thread.currentThread().interrupt()
                    return null
                }
                if (next != null) return next
                if (inputClosed || destroyed) return null
            }
        }

        override fun read(): Int {
            if (index >= chunk.size) {
                val next = nextChunk() ?: return -1
                chunk = next
                index = 0
            }
            return chunk[index++].toInt() and 0xFF
        }

        override fun read(bytes: ByteArray, offset: Int, length: Int): Int {
            if (index >= chunk.size) {
                val next = nextChunk() ?: return -1
                chunk = next
                index = 0
            }
            val count = minOf(length, chunk.size - index)
            System.arraycopy(chunk, index, bytes, offset, count)
            index += count
            return count
        }

        override fun close() {
            inputClosed = true
        }
    }

    private val output = object : OutputStream() {
        private val line = ByteArrayOutputStream()

        override fun write(b: Int) {
            if (b == '\n'.code) {
                fromClient.offer(String(line.toByteArray(), Charsets.UTF_8))
                line.reset()
            } else {
                line.write(b)
            }
        }

        override fun flush() {}

        override fun close() {
            clientClosedWriteSide = true
        }
    }

    fun agentSends(record: String) {
        toClient.offer((record + "\n").toByteArray(Charsets.UTF_8))
    }

    fun agentCloses() {
        inputClosed = true
    }

    fun awaitClientRecord(timeoutMs: Long = 2_000): String? = try {
        fromClient.poll(timeoutMs, TimeUnit.MILLISECONDS)
    } catch (_: InterruptedException) {
        Thread.currentThread().interrupt()
        null
    }

    fun clientRecordOrNull(timeoutMs: Long = 120): String? = awaitClientRecord(timeoutMs)

    fun drainClientRecords(): List<String> {
        val collected = ArrayList<String>()
        while (true) {
            val next = clientRecordOrNull() ?: return collected
            collected.add(next)
        }
    }

    fun recordsMatching(method: String): List<String> =
        drainClientRecords().filter { it.contains("\"$method\"") }

    fun writeSideClosed(): Boolean = clientClosedWriteSide

    fun wasDestroyed(): Boolean = destroyed

    override fun getOutputStream(): OutputStream = output

    override fun getInputStream(): InputStream = input

    override fun getErrorStream(): InputStream = ByteArrayInputStream(ByteArray(0))

    override fun waitFor(): Int = 0

    override fun exitValue(): Int = 0

    override fun destroy() {
        destroyed = true
        inputClosed = true
    }
}
