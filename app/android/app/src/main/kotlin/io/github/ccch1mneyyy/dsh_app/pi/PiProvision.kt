package io.github.ccch1mneyyy.dsh_app.pi

import android.content.res.AssetManager
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import org.json.JSONObject

/** What one provisioning attempt decided or did. Nothing here is a protocol record. */
enum class PiProvisionOutcome {
    /** A Pi tree is already there (bundled earlier, or installed by hand). It is left untouched. */
    PRESENT,

    /** The payload was extracted and published as `opt/dsh-go/pi`. */
    STAGED,

    /** This APK carries no `assets/pi` payload (a build without the private CI asset). */
    NO_ASSET,

    /** The rootfs or its bundled Node is missing: this runtime is not installed (yet). */
    NO_RUNTIME,

    /** An engine upgrade transaction owns `opt/dsh-go` right now; staging waits for the next start. */
    UPGRADE_PENDING,

    /** The payload was there but could not be staged. The detail says why, in one line. */
    FAILED,
}

data class PiProvisionResult(val outcome: PiProvisionOutcome, val detail: String) {
    /** True only when this call changed the guest. */
    val staged: Boolean get() = outcome == PiProvisionOutcome.STAGED

    /** A line for `status` / diagnostics: short, and never a path from the user's home. */
    fun note(): String = "${outcome.name.lowercase()}: $detail"
}

/** Where the payload comes from: the APK's own assets in production, a directory in JVM tests. */
interface PiPayloadSource {
    /** The manifest text, or null when this build has no payload at all. */
    fun manifestText(): String?

    /** The payload bytes named by the manifest. */
    fun openPayload(asset: String): InputStream
}

/** `assets/pi/` of the installed APK, as written by `runtime/pi/build-pi-asset.mjs`. */
class AssetPiPayloadSource(private val assets: AssetManager) : PiPayloadSource {
    override fun manifestText(): String? = try {
        assets.open("${PiProvisioner.ASSET_DIR}/$MANIFEST").bufferedReader().use { it.readText() }
    } catch (_: FileNotFoundException) {
        null
    }

    override fun openPayload(asset: String): InputStream =
        assets.open("${PiProvisioner.ASSET_DIR}/$asset", AssetManager.ACCESS_STREAMING)

    private companion object {
        const val MANIFEST = "manifest.json"
    }
}

/**
 * The payload description written by the builder, re-validated here.
 *
 * Every field the provisioner acts on is checked against a fixed expectation: the guest path and
 * the entry point are constants of this app, the asset name may not walk out of `assets/pi/`, and
 * the digest is the only thing that ties the bytes to the pinned npm tree. A manifest that fails
 * any check is refused whole — a partially trusted payload is not worth staging.
 */
data class PiPayloadManifest(
    val name: String,
    val version: String,
    val license: String,
    val entry: String,
    val asset: String,
    val format: String,
    val bytes: Long,
    val sha256: String,
    val files: Int,
    val dirs: Int,
    val symlinks: Int,
) {
    companion object {
        const val SCHEMA = 1

        /** 64 MiB: the pinned payload is 25 MiB, so this is a ceiling, not a budget. */
        const val MAX_PAYLOAD_BYTES = 64L * 1024 * 1024

        // `.tgz` is what the pin names now (AAPT2 decompresses an asset ending in `.gz`
        // and strips the suffix, so a `.tar.gz` payload arrives as a plain `.tar` and
        // cannot be found); `.tar.gz` stays accepted for manifests built before that.
        private val ASSET_NAME = Regex("[A-Za-z0-9][A-Za-z0-9._-]{0,120}\\.(tgz|tar\\.gz)")
        private val SHA256 = Regex("[0-9a-f]{64}")

        fun parse(text: String): PiPayloadManifest {
            val json = JSONObject(text)
            require(json.getInt("schema") == SCHEMA) { "manifest schema" }
            val payload = json.getJSONObject("payload")
            val tree = json.optJSONObject("tree")
            val asset = payload.getString("asset")
            val manifest = PiPayloadManifest(
                name = json.getString("name"),
                version = json.getString("version"),
                license = json.optString("license"),
                entry = json.getString("entry"),
                asset = asset,
                format = payload.getString("format"),
                bytes = payload.getLong("bytes"),
                sha256 = payload.getString("sha256"),
                files = tree?.optInt("files", 0) ?: 0,
                dirs = tree?.optInt("dirs", 0) ?: 0,
                symlinks = tree?.optInt("symlinks", 0) ?: 0,
            )
            require(manifest.name == PiProvisioner.PACKAGE) { "manifest package" }
            require(manifest.version.isNotBlank()) { "manifest version" }
            require(manifest.entry == PiProvisioner.ENTRY) { "manifest entry" }
            require(ASSET_NAME.matches(manifest.asset)) { "manifest asset name" }
            require(manifest.format == "tar.gz") { "manifest payload format" }
            require(manifest.bytes in 1..MAX_PAYLOAD_BYTES) { "manifest payload size" }
            require(SHA256.matches(manifest.sha256)) { "manifest payload digest" }
            return manifest
        }
    }
}

/**
 * Puts the bundled Pi Coding Agent into the guest, once, where a runtime was just installed or
 * reset — and never anywhere else.
 *
 * Why staging is needed at all: `opt/dsh-go/pi` is not part of the runtime archive, and
 * `ResetKeep` does not keep it, so a fresh install or a reset leaves the guest without Pi. The
 * payload rides in the APK instead (`assets/pi`, produced by `runtime/pi/build-pi-asset.mjs`), so
 * nothing is downloaded on the phone and no credential or model configuration is read, written or
 * moved. What this class must not do, and does not:
 *
 *  - it never writes outside `opt/dsh-go/pi`; the guest home (`/root`, where Pi keeps its models
 *    and credentials) and the engine's own files are not touched;
 *  - it never replaces a tree that is already there, whether this app staged it earlier or the
 *    user installed Pi by hand (`npm i -g`, `npm i` in `opt/dsh-go/pi`, `tmp/pi-phone`);
 *  - it never stages while `engine.upgrade` exists: that transaction owns `opt/dsh-go`, and
 *    writing into it would fight an upgrade that is mid-flight;
 *  - it never publishes a tree that does not match the pinned digest, entry point and shape, and
 *    it publishes by `rename` of a sibling staging directory, so a half-extracted tree can never
 *    be mistaken for a working one.
 *
 * The runtime's own provenance (`rootfs.version`, the engine journals, the manifest digests) is
 * left exactly as it was: staging adds a directory the runtime never describes.
 */
object PiProvisioner {
    /** The package this app bundles. Changing it means changing `runtime/locks/`. */
    const val PACKAGE = "@earendil-works/pi-coding-agent"

    /** APK asset directory holding `manifest.json`, the payload and the notices. */
    const val ASSET_DIR = "pi"

    /** Guest directory the payload is published into, rootfs-relative like every other guest path. */
    const val GUEST_DIR = "opt/dsh-go"
    const val GUEST_PATH = "opt/dsh-go/pi"

    /** The one entry point `PiProcess` resolves; the payload must provide exactly this. */
    const val ENTRY = "node_modules/.bin/pi"

    /**
     * Where a Pi tree can be, in the order `PiProcess` looks: the bundled location first, then the
     * scratch location an earlier integration used. A hit in either one means "do not stage".
     */
    val TRIED: List<String> = listOf("opt/dsh-go/pi/$ENTRY", "tmp/pi-phone/$ENTRY")

    /** Record of what was staged, inside the staged tree. Never read by Pi itself. */
    const val PROVENANCE = ".dsh-app-provision.json"

    /** The bundled Node Pi runs on: the payload carries no interpreter of its own. */
    private const val RUNTIME_NODE = "opt/node/bin/node"

    /** The engine upgrade journal, next to the rootfs. */
    private const val UPGRADE_JOURNAL = "engine.upgrade"

    /**
     * Stages the payload when — and only when — the guest has no Pi at all.
     *
     * [now] is passed in so the provenance record is reproducible in tests.
     */
    fun ensure(rootfs: File, source: PiPayloadSource?, now: Long = System.currentTimeMillis()): PiProvisionResult {
        if (!rootfs.isDirectory) return PiProvisionResult(PiProvisionOutcome.NO_RUNTIME, "no rootfs")
        if (existingEntry(rootfs) != null) {
            return PiProvisionResult(PiProvisionOutcome.PRESENT, "already installed")
        }
        if (File(rootfs.parentFile, UPGRADE_JOURNAL).exists()) {
            return PiProvisionResult(PiProvisionOutcome.UPGRADE_PENDING, "engine upgrade in flight")
        }
        if (!File(rootfs, RUNTIME_NODE).exists()) {
            return PiProvisionResult(PiProvisionOutcome.NO_RUNTIME, "no bundled node")
        }
        val text = source?.manifestText()
            ?: return PiProvisionResult(PiProvisionOutcome.NO_ASSET, "no $ASSET_DIR payload in this APK")
        val manifest = try {
            PiPayloadManifest.parse(text)
        } catch (error: Exception) {
            return PiProvisionResult(PiProvisionOutcome.FAILED, "manifest: ${reason(error)}")
        }
        val target = File(rootfs, GUEST_PATH)
        // Checked again after the manifest: an install that appeared meanwhile wins over the payload.
        if (existingEntry(rootfs) != null || target.exists()) {
            return PiProvisionResult(PiProvisionOutcome.PRESENT, "already installed")
        }
        val parent = target.parentFile ?: return PiProvisionResult(PiProvisionOutcome.FAILED, "no guest directory")
        val stage = File(parent, "$STAGE_PREFIX${System.nanoTime()}")
        return try {
            if (!parent.isDirectory && !parent.mkdirs()) throw IOException("could not create ${GUEST_DIR}")
            stage.mkdirs()
            val read = PiPayloadTar(stage).extract(source.openPayload(manifest.asset), manifest)
            if (read.sha256 != manifest.sha256) throw IOException("payload digest mismatch")
            val entry = File(stage, ENTRY)
            if (!entry.exists()) throw IOException("payload has no $ENTRY")
            if (!File(stage, "node_modules").isDirectory) throw IOException("payload has no node_modules")
            writeProvenance(stage, manifest, now)
            if (target.exists()) {
                // Someone else won the race: keep theirs, drop ours.
                stage.deleteStagingTree()
                return PiProvisionResult(PiProvisionOutcome.PRESENT, "already installed")
            }
            if (!stage.renameTo(target)) throw IOException("could not publish $GUEST_PATH")
            PiProvisionResult(
                PiProvisionOutcome.STAGED,
                "${manifest.name.removePrefix("@")} ${manifest.version} · ${read.files} files",
            )
        } catch (error: Exception) {
            stage.deleteStagingTree()
            PiProvisionResult(PiProvisionOutcome.FAILED, reason(error))
        }
    }

    /** The first of the trees `PiProcess` can run, or null. */
    fun existingEntry(rootfs: File): File? =
        TRIED.map { File(rootfs, it) }.firstOrNull { it.exists() }

    /** One line about the guest state, for the engine page's details sheet. */
    fun describe(rootfs: File): String {
        val entry = existingEntry(rootfs)
        if (entry == null) return "not installed"
        val record = File(rootfs, GUEST_PATH).resolve(PROVENANCE)
        val version = try {
            JSONObject(record.readText()).optString("version")
        } catch (_: Exception) {
            ""
        }
        return if (version.isEmpty()) "installed (not by this app)" else "installed $version"
    }

    private fun writeProvenance(stage: File, manifest: PiPayloadManifest, now: Long) {
        val record = JSONObject()
            .put("schema", 1)
            .put("name", manifest.name)
            .put("version", manifest.version)
            .put("license", manifest.license)
            .put("payloadSha256", manifest.sha256)
            .put("payloadBytes", manifest.bytes)
            .put("stagedAtMs", now)
        val target = File(stage, PROVENANCE)
        val temp = File(stage, ".$PROVENANCE.tmp")
        try {
            temp.writeText(record.toString(2) + "\n")
            Files.move(temp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
        } finally {
            temp.delete()
        }
    }

    /** One short, path-free reason: this string can reach the UI. */
    private fun reason(error: Exception): String = when (error) {
        is FileNotFoundException -> "payload asset missing"
        else -> error.message ?: error.javaClass.simpleName
    }.take(160)

    private const val STAGE_PREFIX = ".pi-stage-"
}

/**
 * Removes a staging directory this class created, without following symlinks.
 *
 * `runtime.deleteRecursivelySafely` does the same for the runtime installer, but it reaches for
 * `android.system.Os` to lift read-only modes; a staging tree here is app-owned and never has any,
 * so this stays on `java.io` and remains usable from a plain JVM test.
 */
private fun File.deleteStagingTree() {
    if (Files.isSymbolicLink(toPath())) {
        delete()
        return
    }
    if (isDirectory) {
        if (!canWrite()) setWritable(true)
        listFiles()?.forEach { it.deleteStagingTree() }
    }
    delete()
}
