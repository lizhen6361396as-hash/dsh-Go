package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import java.io.File
import java.nio.file.Files
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The mount matrix, on a plain JVM.
 *
 * Two facts are pinned here, and the second one is a defect that was live in v29:
 *
 *  1. delegation available means **both** mounts exist — the DSH `--patch` overlay *and* our entry in
 *     Pi's own `mcp.json` — because either engine may be the one the person is talking to;
 *  2. removing one side removes **only** that side. `unmount(context, DSH)` used to delete our entry
 *     from Pi's `mcp.json` unconditionally, which silently took the Pi-side tool away from a Pi host
 *     that was still running.
 *
 * The "rootfs" is a temporary directory and the server bytes are a literal: nothing here needs a
 * phone, an asset manager or a process.
 */
class DelegationMountTest {
    private lateinit var rootfs: File
    private val serverBytes = "#!/usr/bin/env node\n".toByteArray()

    private val patch: File get() = File(rootfs, DelegationMount.PATCH.removePrefix("/"))
    private val piMcp: File get() = File(rootfs, DelegationMount.PI_MCP.removePrefix("/"))
    private val server: File get() = File(rootfs, DelegationMount.SERVER.removePrefix("/"))

    @Before fun setUp() {
        rootfs = Files.createTempDirectory("delegate-mount").toFile()
    }

    @After fun tearDown() {
        rootfs.deleteRecursively()
    }

    @Test
    fun bothSidesAreMountedAtOnce() {
        assertTrue(DelegationMount.writeMount(rootfs, serverBytes, available = true))
        assertTrue("the server ships with the mount", server.isFile)
        assertTrue("the DSH side gets its --patch overlay", patch.isFile)
        assertTrue("the Pi side gets its own mcp.json entry", piEntryPresent())
        assertTrue(DelegationMount.mountReadyAt(rootfs, EngineMode.DSH))
        assertTrue(DelegationMount.mountReadyAt(rootfs, EngineMode.PI))
    }

    @Test
    fun unmountingDshKeepsThePiEntry() {
        DelegationMount.writeMount(rootfs, serverBytes, available = true)
        assertTrue(DelegationMount.unmountAt(rootfs, EngineMode.DSH))
        assertFalse("the overlay is gone", patch.exists())
        assertTrue("the Pi side's entry must survive a DSH-side unmount", piEntryPresent())
        assertFalse(DelegationMount.mountReadyAt(rootfs, EngineMode.DSH))
        assertTrue(DelegationMount.mountReadyAt(rootfs, EngineMode.PI))
    }

    @Test
    fun unmountingPiKeepsThePatch() {
        DelegationMount.writeMount(rootfs, serverBytes, available = true)
        assertTrue(DelegationMount.unmountAt(rootfs, EngineMode.PI))
        assertFalse("our mcpServers entry is gone", piEntryPresent())
        assertTrue("the DSH overlay must survive a Pi-side unmount", patch.isFile)
        assertFalse(DelegationMount.mountReadyAt(rootfs, EngineMode.PI))
        assertTrue(DelegationMount.mountReadyAt(rootfs, EngineMode.DSH))
    }

    @Test
    fun anUnavailableSwitchPairRemovesBothSides() {
        DelegationMount.writeMount(rootfs, serverBytes, available = true)
        assertTrue(DelegationMount.writeMount(rootfs, ByteArray(0), available = false))
        assertFalse(patch.exists())
        assertFalse(piEntryPresent())
        assertFalse(DelegationMount.mountReadyAt(rootfs, EngineMode.DSH))
        assertFalse(DelegationMount.mountReadyAt(rootfs, EngineMode.PI))
    }

    @Test
    fun unmountAllRemovesBoth() {
        DelegationMount.writeMount(rootfs, serverBytes, available = true)
        assertTrue(DelegationMount.unmountAllAt(rootfs))
        assertFalse(patch.exists())
        assertFalse(piEntryPresent())
    }

    @Test
    fun thePersonsOwnMcpConfigurationIsNeverOverwritten() {
        piMcp.parentFile?.mkdirs()
        piMcp.writeText(
            JSONObject().apply {
                put("mcpServers", JSONObject().apply {
                    put("theirs", JSONObject().apply { put("command", "/usr/local/bin/theirs") })
                })
            }.toString(2),
        )
        assertTrue(DelegationMount.writeMount(rootfs, serverBytes, available = true))
        val json = JSONObject(piMcp.readText())
        val servers = json.getJSONObject("mcpServers")
        assertTrue("our entry is merged in", servers.has("dsh-app-delegate"))
        assertTrue("their entry is untouched", servers.has("theirs"))

        DelegationMount.unmountAt(rootfs, EngineMode.PI)
        val after = JSONObject(piMcp.readText()).getJSONObject("mcpServers")
        assertFalse(after.has("dsh-app-delegate"))
        assertTrue("only our entry is removed", after.has("theirs"))
    }

    @Test
    fun anUnparseableMcpConfigurationIsLeftAlone() {
        piMcp.parentFile?.mkdirs()
        piMcp.writeText("{ this is not json")
        // The write fails as a whole (no half-mounted state), and the person's file is not destroyed.
        assertFalse(DelegationMount.writeMount(rootfs, serverBytes, available = true))
        assertFalse("a failed mount leaves no overlay behind", patch.exists())
        assertTrue(piMcp.readText().contains("this is not json"))
        // Removing the Pi side cannot parse it either, and must not delete it.
        DelegationMount.unmountAt(rootfs, EngineMode.PI)
        assertTrue(piMcp.isFile)
    }

    @Test
    fun theToolNameFollowsTheDirection() {
        assertTrue(DelegationMount.toolFor(EngineMode.DSH) == "delegate_to_pi")
        assertTrue(DelegationMount.toolFor(EngineMode.PI) == "delegate_to_dsh")
        assertTrue("the two tools never collide", DelegationMount.toolFor(EngineMode.DSH) !=
            DelegationMount.toolFor(EngineMode.PI))
    }

    @Test
    fun eachSideGetsItsOwnDirectionInTheEnvironment() {
        DelegationMount.writeMount(rootfs, serverBytes, available = true)
        assertTrue("the DSH overlay says dsh", patch.readText().contains("PI_DELEGATE_MASTER: dsh"))
        val env = JSONObject(piMcp.readText())
            .getJSONObject("mcpServers")
            .getJSONObject("dsh-app-delegate")
            .getJSONObject("env")
        assertTrue("Pi's own config says pi", env.getString("PI_DELEGATE_MASTER") == "pi")
        assertTrue(env.getString("PI_DELEGATE_ENDPOINT") == DelegationMount.ENDPOINT)
    }

    private fun piEntryPresent(): Boolean {
        if (!piMcp.isFile) return false
        return JSONObject(piMcp.readText()).optJSONObject("mcpServers")?.has("dsh-app-delegate") == true
    }
}
