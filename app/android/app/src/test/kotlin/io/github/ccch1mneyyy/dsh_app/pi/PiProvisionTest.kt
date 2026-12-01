package io.github.ccch1mneyyy.dsh_app.pi

import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.security.MessageDigest
import java.util.zip.GZIPOutputStream
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The staging decision and the payload reader, on a plain JVM.
 *
 * Nothing here touches a phone: the payload is a synthetic archive built in the test, and the
 * "rootfs" is a temporary directory. That is deliberate — the whole point of [PiProvisioner] is a
 * set of *refusals* (do not overwrite an install, do not stage during an engine upgrade, do not
 * escape the tree, do not publish a tree whose digest differs), and refusals are cheap to pin here
 * and expensive to discover on a device that has just been reset.
 */
class PiProvisionTest {
    private lateinit var base: File
    private lateinit var rootfs: File

    private val entry = "node_modules/.bin/pi"
    private val entryTarget = "../@earendil-works/pi-coding-agent/dist/bundle/cli.js"
    private val cli = "node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js"

    @Before fun setUp() {
        base = Files.createTempDirectory("pi-provision").toFile()
        rootfs = File(base, "rootfs")
        File(rootfs, "opt/node/bin").mkdirs()
        File(rootfs, "opt/node/bin/node").writeText("#!/bin/sh\n")
    }

    @After fun tearDown() {
        base.deleteRecursively()
    }

    // ── the happy path ──────────────────────────────────────────────────────────────────

    @Test fun stagesThePayloadIntoAnEmptyGuest() {
        val payload = standardPayload()
        val result = PiProvisioner.ensure(rootfs, source(payload), now = 1_700_000_000_000)

        assertEquals(result.detail, PiProvisionOutcome.STAGED, result.outcome)
        assertTrue(result.staged)
        val tree = File(rootfs, PiProvisioner.GUEST_PATH)
        assertTrue("the entry point must exist", File(tree, entry).exists())
        assertTrue(File(tree, "node_modules/@earendil-works/pi-coding-agent/dist/bundle/cli.js").isFile)
        assertTrue("the entry must stay a symlink", Files.isSymbolicLink(File(tree, entry).toPath()))
        assertEquals(entryTarget, Files.readSymbolicLink(File(tree, entry).toPath()).toString())
        // No staging directory survives a successful publish.
        assertEquals(listOf("pi"), File(rootfs, "opt/dsh-go").list()!!.toList())
    }

    @Test fun recordsWhatItStagedWithoutTouchingRuntimeProvenance() {
        val payload = standardPayload()
        File(rootfs, "rootfs.version").writeText("r15-test\n")
        File(base, "engine.done").writeText("")
        PiProvisioner.ensure(rootfs, source(payload), now = 1_700_000_000_000)

        val record = JSONObject(File(rootfs, "${PiProvisioner.GUEST_PATH}/${PiProvisioner.PROVENANCE}").readText())
        assertEquals(1, record.getInt("schema"))
        assertEquals(PiProvisioner.PACKAGE, record.getString("name"))
        assertEquals("1.7.0", record.getString("version"))
        assertEquals(payload.sha256, record.getString("payloadSha256"))
        assertEquals(1_700_000_000_000, record.getLong("stagedAtMs"))

        // The runtime's own markers are exactly as they were.
        assertEquals("r15-test\n", File(rootfs, "rootfs.version").readText())
        assertTrue(File(base, "engine.done").isFile)
    }

    @Test fun aSecondCallIsANoOp() {
        val payload = standardPayload()
        val first = PiProvisioner.ensure(rootfs, source(payload))
        assertEquals(first.detail, PiProvisionOutcome.STAGED, first.outcome)
        val second = PiProvisioner.ensure(rootfs, source(payload))
        assertEquals(PiProvisionOutcome.PRESENT, second.outcome)
        assertFalse(second.staged)
    }

    @Test fun anInstallByHandIsNeverReplaced() {
        // A user's own `npm i` in the fallback location: the payload must not even be considered.
        val manual = File(rootfs, "tmp/pi-phone/node_modules/.bin/pi")
        manual.parentFile.mkdirs()
        manual.writeText("hand installed\n")

        val result = PiProvisioner.ensure(rootfs, source(standardPayload()))

        assertEquals(PiProvisionOutcome.PRESENT, result.outcome)
        assertEquals("hand installed\n", manual.readText())
        assertFalse("nothing may be staged next to a hand install", File(rootfs, PiProvisioner.GUEST_PATH).exists())
    }

    @Test fun theGuestHomeIsNeverTouched() {
        val models = File(rootfs, "root/.pi/models.json")
        models.parentFile.mkdirs()
        models.writeText("{\"model\":\"kept\"}\n")
        val credentials = File(rootfs, "root/.pi/auth.json")
        credentials.writeText("{\"token\":\"kept\"}\n")

        PiProvisioner.ensure(rootfs, source(standardPayload()))

        assertEquals("{\"model\":\"kept\"}\n", models.readText())
        assertEquals("{\"token\":\"kept\"}\n", credentials.readText())
        assertEquals(listOf(".pi"), File(rootfs, "root").list()!!.toList())
    }

    // ── the refusals ───────────────────────────────────────────────────────────────────

    @Test fun anEngineUpgradeInFlightBlocksStaging() {
        File(base, "engine.upgrade").mkdirs()
        val result = PiProvisioner.ensure(rootfs, source(standardPayload()))
        assertEquals(PiProvisionOutcome.UPGRADE_PENDING, result.outcome)
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
    }

    @Test fun anApkWithoutThePayloadStagesNothing() {
        val result = PiProvisioner.ensure(rootfs, null)
        assertEquals(PiProvisionOutcome.NO_ASSET, result.outcome)
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
    }

    @Test fun aRuntimeWithoutItsBundledNodeIsRefused() {
        File(rootfs, "opt/node/bin/node").delete()
        val result = PiProvisioner.ensure(rootfs, source(standardPayload()))
        assertEquals(PiProvisionOutcome.NO_RUNTIME, result.outcome)
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
    }

    @Test fun anUninstalledRuntimeIsRefused() {
        rootfs.deleteRecursively()
        assertEquals(PiProvisionOutcome.NO_RUNTIME, PiProvisioner.ensure(rootfs, source(standardPayload())).outcome)
    }

    @Test fun aDigestMismatchPublishesNothing() {
        val payload = standardPayload()
        val lying = payload.copy(manifestJson = payload.manifest(sha256 = "0".repeat(64)))
        val result = PiProvisioner.ensure(rootfs, source(lying))
        assertEquals(PiProvisionOutcome.FAILED, result.outcome)
        assertTrue(result.detail.contains("digest"))
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
        assertNoStagingLeft()
    }

    @Test fun aPathTraversalIsRefusedAndLeavesNothingOutside() {
        val payload = payload(
            listOf(
                Tar.entry("package.json", "{}"),
                Tar.entry("node_modules/.bin/pi", "#!/usr/bin/env node\n", mode = 0x1ED),
                Tar.entry("../escaped.txt", "nope"),
            ),
        )
        val result = PiProvisioner.ensure(rootfs, source(payload))
        assertEquals(PiProvisionOutcome.FAILED, result.outcome)
        assertFalse(File(base, "escaped.txt").exists())
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
        assertNoStagingLeft()
    }

    @Test fun aSymlinkThatEscapesTheTreeIsRefused() {
        val payload = payload(
            listOf(
                Tar.entry("package.json", "{}"),
                Tar.link("node_modules/.bin/pi", "../../../../etc/passwd"),
            ),
        )
        assertEquals(PiProvisionOutcome.FAILED, PiProvisioner.ensure(rootfs, source(payload)).outcome)
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
    }

    @Test fun anAbsoluteSymlinkIsRefused() {
        val payload = payload(
            listOf(
                Tar.entry("package.json", "{}"),
                Tar.link("node_modules/.bin/pi", "/etc/passwd"),
            ),
        )
        assertEquals(PiProvisionOutcome.FAILED, PiProvisioner.ensure(rootfs, source(payload)).outcome)
    }

    @Test fun aHardlinkIsRefused() {
        val payload = payload(
            listOf(
                Tar.entry("package.json", "{}"),
                Tar.hardlink("node_modules/.bin/pi", "package.json"),
            ),
        )
        assertEquals(PiProvisionOutcome.FAILED, PiProvisioner.ensure(rootfs, source(payload)).outcome)
    }

    @Test fun aPayloadWithoutItsEntryPointIsRefused() {
        val payload = payload(listOf(Tar.entry("package.json", "{}")))
        val result = PiProvisioner.ensure(rootfs, source(payload))
        assertEquals(PiProvisionOutcome.FAILED, result.outcome)
        assertTrue(result.detail, result.detail.contains(entry))
        assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
    }

    @Test fun everyMalformedManifestIsRefused() {
        val payload = standardPayload()
        val bad = listOf(
            payload.manifest(schema = 2),
            payload.manifest(entry = "node_modules/.bin/other"),
            payload.manifest(asset = "../../escape.tar.gz"),
            payload.manifest(format = "tar"),
            payload.manifest(payloadBytes = 0),
            payload.manifest(name = "@someone/else"),
        )
        for (manifest in bad) {
            val result = PiProvisioner.ensure(rootfs, source(payload.copy(manifestJson = manifest)))
            assertEquals("manifest was accepted: $manifest", PiProvisionOutcome.FAILED, result.outcome)
            assertFalse(File(rootfs, PiProvisioner.GUEST_PATH).exists())
        }
    }

    /** The pin names `.tgz` now (AAPT2 decompresses a `.gz` asset); the old name still parses. */
    @Test fun bothPayloadAssetSuffixesAreAccepted() {
        for (asset in listOf("pi-1.7.0-arm64.tgz", "pi-1.7.0-arm64.tar.gz")) {
            val parsed = PiPayloadManifest.parse(
                standardPayload().manifest(asset = asset).toString(),
            )
            assertEquals(asset, parsed.asset)
        }
    }

    // ── archive shapes the builder actually writes ─────────────────────────────────────

    @Test fun aGnuLongNameIsAccepted() {
        val long = "node_modules/@earendil-works/pi-coding-agent/dist/" + "nested/".repeat(12) + "cli.js"
        val payload = payload(
            listOf(
                Tar.entry("package.json", "{}"),
                Tar.entry(cli, "#!/usr/bin/env node\n"),
                Tar.entry(long, "#!/usr/bin/env node\n"),
                Tar.link(entry, entryTarget),
            ),
        )
        val result = PiProvisioner.ensure(rootfs, source(payload))
        assertEquals(result.detail, PiProvisionOutcome.STAGED, result.outcome)
        assertTrue(File(rootfs, "${PiProvisioner.GUEST_PATH}/$long").isFile)
    }

    @Test fun explicitDirectoryEntriesWithTrailingSlashesAreAccepted() {
        // The builder's tar carries `node_modules/` and its subdirectories as their own entries.
        val payload = payload(
            listOf(
                Tar.entry("package.json", "{}"),
                Tar.directory("node_modules/"),
                Tar.directory("node_modules/.bin/"),
                Tar.entry(cli, "#!/usr/bin/env node\n"),
                Tar.link(entry, entryTarget),
            ),
        )
        val result = PiProvisioner.ensure(rootfs, source(payload))
        assertEquals(result.detail, PiProvisionOutcome.STAGED, result.outcome)
        assertTrue(File(rootfs, "${PiProvisioner.GUEST_PATH}/node_modules").isDirectory)
    }

    @Test fun describeTellsAnInstallByHandFromAStagedOne() {
        assertEquals("not installed", PiProvisioner.describe(rootfs))
        val manual = File(rootfs, "tmp/pi-phone/node_modules/.bin/pi")
        manual.parentFile.mkdirs()
        manual.writeText("hand installed\n")
        assertEquals("installed (not by this app)", PiProvisioner.describe(rootfs))

        rootfs.deleteRecursively()
        File(rootfs, "opt/node/bin").mkdirs()
        File(rootfs, "opt/node/bin/node").writeText("")
        PiProvisioner.ensure(rootfs, source(standardPayload()))
        assertEquals("installed 1.7.0", PiProvisioner.describe(rootfs))
    }

    // ── fixtures ───────────────────────────────────────────────────────────────────────

    private fun assertNoStagingLeft() {
        val leftovers = File(rootfs, "opt/dsh-go").list()?.filter { it.startsWith(".pi-stage-") } ?: emptyList()
        assertTrue("staging directories left behind: $leftovers", leftovers.isEmpty())
    }

    private data class Payload(val manifestJson: String, val bytes: ByteArray, val sha256: String) {
        fun manifest(
            schema: Int = 1,
            name: String = PiProvisioner.PACKAGE,
            entry: String = "node_modules/.bin/pi",
            asset: String = "pi-1.7.0-arm64.tgz",
            format: String = "tar.gz",
            payloadBytes: Long = bytes.size.toLong(),
            sha256: String = this.sha256,
        ) = JSONObject()
            .put("schema", schema)
            .put("name", name)
            .put("version", "1.7.0")
            .put("license", "MIT")
            .put("entry", entry)
            .put("payload", JSONObject().put("asset", asset).put("format", format).put("bytes", payloadBytes).put("sha256", sha256))
            .put("tree", JSONObject().put("files", 2).put("dirs", 1).put("symlinks", 1))
            .toString()
    }

    private class Source(private val payload: Payload) : PiPayloadSource {
        override fun manifestText(): String? = payload.manifestJson
        override fun openPayload(asset: String): InputStream = ByteArrayInputStream(payload.bytes)
    }

    private fun source(payload: Payload): PiPayloadSource = Source(payload)

    private fun standardPayload(): Payload = payload(
        listOf(
            Tar.entry("package.json", "{\"name\":\"pi-local\"}\n"),
            Tar.entry(cli, "#!/usr/bin/env node\n"),
            Tar.link(entry, entryTarget),
        ),
    )

    private fun payload(entries: List<ByteArray>): Payload {
        val archive = Tar().apply { entries.forEach { add(it) } }.build()
        val digest = MessageDigest.getInstance("SHA-256").digest(archive).joinToString("") { "%02x".format(it) }
        val empty = Payload("", archive, digest)
        return empty.copy(manifestJson = empty.manifest())
    }

    /** A minimal, correct tar writer: enough to produce what `runtime/pi/build-pi-asset.mjs` emits. */
    private class Tar {
        private val out = ByteArrayOutputStream()

        fun add(block: ByteArray) {
            out.write(block)
        }

        fun build(): ByteArray {
            // Two zero blocks end the archive, once, after every entry.
            out.write(ByteArray(1024))
            val raw = out.toByteArray()
            val gzipped = ByteArrayOutputStream()
            GZIPOutputStream(gzipped).use { it.write(raw) }
            return gzipped.toByteArray()
        }

        companion object {
            fun entry(name: String, content: String, mode: Int = 0x1A4): ByteArray =
                record(name, content.toByteArray(Charsets.UTF_8), mode, '0')

            fun directory(name: String): ByteArray = record(name, ByteArray(0), 0x1ED, '5')

            fun link(name: String, target: String): ByteArray =
                record(name, ByteArray(0), 0x1FF, '2', target)

            fun hardlink(name: String, target: String): ByteArray =
                record(name, ByteArray(0), 0x1A4, '1', target)

            private fun record(
                name: String,
                content: ByteArray,
                mode: Int,
                type: Char,
                link: String = "",
            ): ByteArray {
                val out = ByteArrayOutputStream()
                if (name.toByteArray(Charsets.UTF_8).size > 100) {
                    // GNU long name: an 'L' record carrying the name, then the entry under a short alias.
                    val long = name.toByteArray(Charsets.UTF_8) + 0
                    out.write(header("././@LongLink", long.size.toLong(), 0x1A4, 'L'))
                    out.write(long)
                    out.write(ByteArray((512 - long.size % 512) % 512))
                }
                val short = if (name.toByteArray(Charsets.UTF_8).size > 100) name.take(90) else name
                out.write(header(short, content.size.toLong(), mode, type, link))
                out.write(content)
                out.write(ByteArray((512 - content.size % 512) % 512))
                return out.toByteArray()
            }

            private fun header(
                name: String,
                size: Long,
                mode: Int,
                type: Char,
                link: String = "",
            ): ByteArray {
                val header = ByteArray(512)
                put(header, 0, name)
                put(header, 100, "%07o".format(mode))
                put(header, 108, "0000000")
                put(header, 116, "0000000")
                put(header, 124, "%011o".format(size))
                put(header, 136, "%011o".format(0))
                for (index in 148 until 156) header[index] = ' '.code.toByte()
                header[156] = type.code.toByte()
                put(header, 157, link)
                put(header, 257, "ustar")
                put(header, 263, "00")
                var checksum = 0L
                for (byte in header) checksum += (byte.toInt() and 0xFF)
                put(header, 148, "%06o".format(checksum) + "\u0000 ")
                return header
            }

            private fun put(header: ByteArray, offset: Int, value: String) {
                val bytes = value.toByteArray(Charsets.UTF_8)
                bytes.copyInto(header, offset, 0, minOf(bytes.size, 512 - offset))
            }
        }
    }
}
