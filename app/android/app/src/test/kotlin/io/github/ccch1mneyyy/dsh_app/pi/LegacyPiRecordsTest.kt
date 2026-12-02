package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Which on-disk records the Pi-era cleanup is allowed to look at — the second half of the regression.
 *
 * Two rules are pinned here, because both are silent when they break:
 *
 *  1. the **current** agy ACP session's record is never in the list, so this cleanup can never end a
 *     process the app is using right now;
 *  2. the only paths it can ever delete are the five records under `pi/` — never a preference, never
 *     Pi's own `config`/history, never the packaged assets, never `mcp.json`.
 */
class LegacyPiRecordsTest {
    private val appUid = 10_123
    private val rootfsFingerprint = "io.test|34|rc.5|arm64-v8a|/files/runtime/rootfs"

    private fun hostRecord(pid: Int, start: String, uid: Int = appUid, trigger: Trigger = Trigger.MANUAL): String =
        HostRecordCodec.encode(
            HostRecord(
                identity = io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity(pid, start, uid),
                agentDir = "/root/.pi/agent",
                engineHome = "/root/.dsh",
                fingerprint = rootfsFingerprint,
                startedAtMs = 1_700_000_000_000L,
                trigger = trigger.wire,
            ),
        )

    private fun withRoots(block: (File, File) -> Unit) {
        val root = Files.createTempDirectory("legacy-pi").toFile()
        val filesDir = File(root, "files").apply { mkdirs() }
        val cacheDir = File(root, "cache").apply { mkdirs() }
        try {
            block(filesDir, cacheDir)
        } finally {
            root.deleteRecursively()
        }
    }

    private fun write(dir: File, name: String, text: String): File =
        File(dir, name).apply {
            parentFile?.mkdirs()
            writeText(text)
        }

    @Test
    fun theCurrentAgySessionRecordIsNeverALegacyTarget() = withRoots { filesDir, cacheDir ->
        write(File(filesDir, "pi"), "delegated.child.agy", hostRecord(2_001, "8412391"))
        assertEquals(emptyList<LegacyPi.Record>(), LegacyPi.records(filesDir, cacheDir, appUid))
    }

    @Test
    fun everyPiEraRecordIsFoundAndNothingElseIs() = withRoots { filesDir, cacheDir ->
        val records = File(filesDir, "pi").apply { mkdirs() }
        write(records, "independent.host", hostRecord(2_001, "8412391"))
        write(records, "delegated.child.dsh", hostRecord(2_002, "8412392"))
        write(records, "delegated.child.pi", hostRecord(2_003, "8412393"))
        write(records, "delegated.child.agy", hostRecord(2_004, "8412394"))
        // Pi's own configuration and history: data the cleanup must never reach.
        write(records, "mcp.json", """{"mcpServers":{}}""")
        write(records, "config.json", """{"model":"x"}""")
        write(records, "history/index.json", """[]""")
        // v29's single delegation record (same key=value shape), and the per-child pid record.
        write(records, "delegated.child", "v2\npid=2005\nstart=8412395\nuid=$appUid\nagent=/root/.pi/agent\nhome=/root/.dsh\nfp=$rootfsFingerprint\nat=1700000000000\ntrigger=manual\n")
        write(File(cacheDir, "pi"), "pi.pid", "v1 2006 8412396\n")

        val found = LegacyPi.records(filesDir, cacheDir, appUid)
        assertEquals(
            setOf(
                "independent.host",
                "delegated.child.dsh",
                "delegated.child.pi",
                "delegated.child",
                "pi/pi.pid",
            ),
            found.map { it.name }.toSet(),
        )
        assertEquals(
            listOf(2_001, 2_002, 2_003, 2_005, 2_006),
            found.sortedBy { it.identity.pid }.map { it.identity.pid },
        )
        // Only the records themselves are reachable: no config, no history, no mcp.json, no asset.
        for (record in found) {
            val path = record.file.canonicalPath
            assertTrue(path, path.startsWith(File(filesDir, "pi").canonicalPath) || path.startsWith(File(cacheDir, "pi").canonicalPath))
            assertFalse(path, path.endsWith("mcp.json") || path.endsWith("config.json") || path.endsWith(".agy"))
        }
    }

    @Test
    fun aRecordTheStrictCodecRejectsIsStillReadForItsIdentity() = withRoots { filesDir, cacheDir ->
        // A word this codec no longer accepts (a boot/upgrade record) must not hide a live process.
        write(File(filesDir, "pi"), "independent.host", hostRecord(2_001, "8412391", trigger = Trigger.PROCESS_REPLACED))
        val found = LegacyPi.records(filesDir, cacheDir, appUid)
        assertEquals(listOf(2_001), found.map { it.identity.pid })
        assertEquals("8412391", found.single().identity.startTime)
        assertEquals(appUid, found.single().identity.uid)
    }

    @Test
    fun thePidRecordIsReadAsThisAppsOwnChild() = withRoots { filesDir, cacheDir ->
        write(File(cacheDir, "pi"), "pi.pid", "v1 4242 8412391\n")
        val found = LegacyPi.records(filesDir, cacheDir, appUid)
        assertEquals(1, found.size)
        assertEquals(4_242, found.single().identity.pid)
        assertEquals(appUid, found.single().identity.uid)
        assertTrue(found.single().identity.valid)
    }

    @Test
    fun aBrokenOrForeignRecordIsIgnored() = withRoots { filesDir, cacheDir ->
        val records = File(filesDir, "pi").apply { mkdirs() }
        write(records, "independent.host", "not a record at all\n")
        write(records, "delegated.child.dsh", "v2\npid=zero\nstart=\nuid=$appUid\n")
        write(File(cacheDir, "pi"), "pi.pid", "v2 77 whatever\n")
        assertEquals(emptyList<LegacyPi.Record>(), LegacyPi.records(filesDir, cacheDir, appUid))
    }

    @Test
    fun nothingOnDiskMeansNothingToDo() = withRoots { filesDir, cacheDir ->
        assertEquals(emptyList<LegacyPi.Record>(), LegacyPi.records(filesDir, cacheDir, appUid))
    }
}
