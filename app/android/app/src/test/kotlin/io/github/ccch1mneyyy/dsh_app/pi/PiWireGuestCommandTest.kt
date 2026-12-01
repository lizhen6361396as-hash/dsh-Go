package io.github.ccch1mneyyy.dsh_app.pi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The guest command Pi is started with, pinned.
 *
 * Why this exists: the host-side lookup is rootfs-relative (`File(rootfs, "opt/dsh-go/…")`), but
 * PRoot runs the child with `--cwd=/root`, so a relative guest command resolves *inside the
 * guest* to `/root/opt/dsh-go/…`, which does not exist. The child then dies with 127 before Pi
 * reads a single record, and the only symptom the app can show is "the handshake did not answer".
 * That regression is silent: the start itself succeeds, so these assertions are the only cheap
 * way to catch it without a phone.
 */
class PiWireGuestCommandTest {
    private val relative = "opt/dsh-go/pi/node_modules/.bin/pi"

    @Test fun aRootfsRelativeNameBecomesGuestAbsolute() {
        assertEquals("/opt/dsh-go/pi/node_modules/.bin/pi", PiWire.guestPath(relative))
    }

    @Test fun anAlreadyAbsoluteNameIsLeftAlone() {
        assertEquals("/opt/dsh-go/pi/node_modules/.bin/pi", PiWire.guestPath("/opt/dsh-go/pi/node_modules/.bin/pi"))
    }

    @Test fun theGuestCommandCarriesTheAbsoluteExecutable() {
        val command = PiWire.guestCommand(relative, "/opt/node/bin:/usr/local/bin:/usr/bin:/bin")
        assertEquals("/opt/dsh-go/pi/node_modules/.bin/pi", command[7])
        assertFalse(
            "a bare relative command is what exits 127 under --cwd=/root",
            command.contains(relative),
        )
    }

    @Test fun theGuestCommandKeepsRpcFramingAndAnEphemeralSession() {
        val command = PiWire.guestCommand(relative, "/opt/node/bin:/usr/bin:/bin")
        assertEquals(listOf("/usr/bin/env", "-i"), command.take(2))
        assertTrue(command.contains("HOME=/root"))
        assertTrue(command.contains("PATH=/opt/node/bin:/usr/bin:/bin"))
        // The host keeps MCP support: no --no-mcp on this path (round 5).
        assertEquals(listOf("--mode", "rpc", "--no-session"), command.takeLast(3))
        // Nothing of the app's own environment may leak into the child.
        assertTrue(command.none { it.startsWith("DSH_") })
    }

    @Test fun aDelegatedChildGetsItsOwnAgentDirAndNoMcp() {
        val command = PiWire.guestCommand(relative, "/usr/bin:/bin", agentDir = "/root/.pi-child")
        // The host mounts MCP; the child must not inherit the tool it is driven by.
        assertTrue("child has --no-mcp", command.contains("--no-mcp"))
        val agent = command.indexOf("--agent-dir")
        assertTrue("child has --agent-dir", agent >= 0)
        assertEquals("/root/.pi-child", command[agent + 1])
        assertFalse("host path stays MCP-capable", PiWire.guestCommand(relative, "/usr/bin:/bin").contains("--no-mcp"))
    }

    @Test fun theExecutableIsTheLastThingBeforeTheFlags() {
        val command = PiWire.guestCommand(relative, "/usr/bin:/bin")
        // The merged argv is `<executable> --mode rpc --no-session`.
        assertEquals("/opt/dsh-go/pi/node_modules/.bin/pi", command[command.size - 4])
        assertEquals("--mode", command[command.size - 3])
    }
}
