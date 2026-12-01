package io.github.ccch1mneyyy.dsh_app.agy

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The parts of the ACP host this phone can prove without spawning anything: the fixed launch shape,
 * the environment allowlist, the one-time permission rule, and the lifecycle record's ability to be
 * read back by the engine's existing exemption codec.
 */
class AgyAcpPolicyTest {
    @Test
    fun `guest command is the stock agent over stdio`() {
        val command = AgyAcpPolicy.GUEST_COMMAND
        assertEquals("/usr/bin/env", command.first())
        assertEquals("-i", command[1])
        assertEquals(AgyAcpPolicy.AGENT_GUEST_PATH, command[command.size - 2])
        assertEquals("acp", command.last())
        assertEquals("/root/.local/bin/agy", AgyAcpPolicy.AGENT_GUEST_PATH)
        // No permission-bypassing or tool-limiting flag is ever appended.
        assertTrue(command.none { it.startsWith("-p") || it.startsWith("--") && it != "-i" })
        assertFalse(command.any { it.contains("dangerously") || it.contains("skip") || it.contains("mcp") })
    }

    @Test
    fun `env is a five-variable allowlist`() {
        val env = AgyAcpPolicy.env()
        assertEquals(setOf("HOME", "PATH", "TMPDIR", "TERM", "LANG"), env.keys)
        assertEquals("/root", env["HOME"])
        assertEquals(AgyAcpPolicy.ENV_NAMES.toSet(), env.keys)
        // Nothing that could carry another engine's identity, a token or a state path.
        for (key in env.keys) {
            assertFalse(key.startsWith("DSH"))
            assertFalse(key.startsWith("PI"))
            assertFalse(Regex("(?i)(token|key|secret|credential|auth)").containsMatchIn(key))
        }
        val files = AgyAcpPolicy.GUEST_COMMAND.filter { it.contains('=') }.map { it.substringBefore('=') }
        assertEquals(env.keys.toList(), files)
    }

    @Test
    fun `command matches only with the runtime prefix in front of it`() {
        val proot = listOf("/data/app/libproot.so", "--kill-on-exit", "--rootfs=/x")
        assertTrue(AgyAcpPolicy.commandMatches(proot + AgyAcpPolicy.GUEST_COMMAND))
        // An extra argument is a different program.
        assertFalse(AgyAcpPolicy.commandMatches(proot + AgyAcpPolicy.GUEST_COMMAND + "--dangerously-skip-permissions"))
        // Another binary is a different program.
        val other = AgyAcpPolicy.GUEST_COMMAND.toMutableList()
        other[other.size - 2] = "/usr/bin/dsh"
        assertFalse(AgyAcpPolicy.commandMatches(proot + other))
        // A different mode is a different program.
        val mode = AgyAcpPolicy.GUEST_COMMAND.toMutableList()
        mode[mode.size - 1] = "run"
        assertFalse(AgyAcpPolicy.commandMatches(proot + mode))
        // Truncated argv is not the same program either.
        assertFalse(AgyAcpPolicy.commandMatches(proot + AgyAcpPolicy.GUEST_COMMAND.dropLast(1)))
    }

    @Test
    fun `only one-time permission options are answerable`() {
        for (kind in listOf("allow_once", "reject_once")) {
            assertTrue(kind, AgyAcpPolicy.optionAllowed(kind))
            assertNull(kind, AgyAcpPolicy.optionRefusal(kind))
        }
        for (kind in listOf("allow_always", "reject_always")) {
            assertFalse(kind, AgyAcpPolicy.optionAllowed(kind))
            assertEquals(AgyAcpCodes.PERMISSION_ALWAYS_REFUSED, AgyAcpPolicy.optionRefusal(kind))
        }
        assertEquals(AgyAcpCodes.PERMISSION_UNKNOWN_OPTION, AgyAcpPolicy.optionRefusal(null))
        assertEquals(AgyAcpCodes.PERMISSION_UNKNOWN_OPTION, AgyAcpPolicy.optionRefusal("whatever"))
    }

    @Test
    fun `an answer must belong to the live generation`() {
        assertNull(AgyAcpPolicy.answerReason("7:12", generation = 7, currentGeneration = 7))
        assertEquals(
            AgyAcpCodes.PERMISSION_STALE,
            AgyAcpPolicy.answerReason("6:12", generation = 6, currentGeneration = 7),
        )
        assertEquals(
            AgyAcpCodes.PERMISSION_STALE,
            AgyAcpPolicy.answerReason("7:12", generation = 0, currentGeneration = 7),
        )
        assertEquals(
            AgyAcpCodes.INVALID_ARGUMENT,
            AgyAcpPolicy.answerReason("  ", generation = 7, currentGeneration = 7),
        )
        assertEquals(
            AgyAcpCodes.INVALID_ARGUMENT,
            AgyAcpPolicy.answerReason(null, generation = 7, currentGeneration = 7),
        )
    }

    @Test
    fun `session working directory is guest absolute or the agent home`() {
        assertEquals("default", AgyAcpPolicy.scopeName(null))
        assertEquals("chat-1", AgyAcpPolicy.scopeName("chat-1"))
        assertEquals("chat1", AgyAcpPolicy.scopeName("chat/1"))
        assertEquals("default", AgyAcpPolicy.scopeName("/"))
    }

    @Test
    fun `timeouts are clamped`() {
        assertEquals(5_000L, AgyAcpPolicy.timeout(5_000, AgyAcpPolicy.PROMPT_TIMEOUT_MS))
        assertEquals(AgyAcpPolicy.MIN_TIMEOUT_MS, AgyAcpPolicy.timeout(1, AgyAcpPolicy.PROMPT_TIMEOUT_MS))
        assertEquals(AgyAcpPolicy.MAX_TIMEOUT_MS, AgyAcpPolicy.timeout(10_000_000, 1_000))
        assertEquals(AgyAcpPolicy.PROMPT_TIMEOUT_MS, AgyAcpPolicy.timeout(null, AgyAcpPolicy.PROMPT_TIMEOUT_MS))
    }

    @Test
    fun `lifecycle record round-trips through the engine's exemption codec`() {
        // Exactly the record AgyAcpRecord writes: same codec, same trigger vocabulary, so the
        // engine's cleanup can read it without knowing anything about agy.
        val record = HostRecord(
            identity = HostIdentity(pid = 4242, startTime = "987654", uid = 10123),
            agentDir = AgyAcpPolicy.GUEST_HOME,
            engineHome = "/root/.dsh",
            fingerprint = "io.github.ccch1mneyyy.dsh_app.test|34|runtime|arm64-v8a|/data/x/rootfs",
            startedAtMs = 1_760_000_000_000,
            trigger = Trigger.MANUAL.wire,
        )
        val decoded = HostRecordCodec.decode(HostRecordCodec.encode(record))
        assertEquals(record, decoded)
        assertEquals("/root", decoded?.agentDir)
        assertTrue(decoded?.identity?.valid == true)
    }
}
