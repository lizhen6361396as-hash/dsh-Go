import io.github.ccch1mneyyy.dsh_app.pi.PiPayloadSource
import io.github.ccch1mneyyy.dsh_app.pi.PiProvisionOutcome
import io.github.ccch1mneyyy.dsh_app.pi.PiProvisioner
import java.io.File
import java.io.InputStream
import java.nio.file.Files
import java.security.MessageDigest
import org.json.JSONObject

/**
 * Local proof that the *real* CI payload stages correctly, not just the synthetic archives the
 * committed unit test uses. Not part of the build: run it by hand with the toolchain in
 * /root/work/toolchain after `node runtime/pi/build-pi-asset.mjs`.
 *
 *   args[0] = the built assets/pi directory (manifest.json + payload)
 *   args[1] = an existing Pi tree to compare against (e.g. /opt/dsh-go/pi), optional
 */
private class FileSource(private val dir: File) : PiPayloadSource {
    override fun manifestText(): String? = File(dir, "manifest.json").takeIf { it.isFile }?.readText()
    override fun openPayload(asset: String): InputStream = File(dir, asset).inputStream()
}

private fun sha256(file: File): String =
    MessageDigest.getInstance("SHA-256").digest(file.readBytes()).joinToString("") { "%02x".format(it) }

private fun tree(root: File): Map<String, String> {
    val out = sortedMapOf<String, String>()
    val stack = ArrayDeque(listOf(root))
    while (stack.isNotEmpty()) {
        val dir = stack.removeLast()
        for (entry in dir.listFiles() ?: emptyArray()) {
            val relative = entry.relativeTo(root).path
            when {
                Files.isSymbolicLink(entry.toPath()) -> out[relative] = "link:" + Files.readSymbolicLink(entry.toPath())
                entry.isDirectory -> { out[relative] = "dir"; stack.addLast(entry) }
                else -> out[relative] = sha256(entry)
            }
        }
    }
    return out
}

fun main(args: Array<String>) {
    val assets = File(args[0])
    val reference = args.getOrNull(1)?.let(::File)
    val base = Files.createTempDirectory("pi-real-proof").toFile()
    val rootfs = File(base, "rootfs")
    File(rootfs, "opt/node/bin").mkdirs()
    File(rootfs, "opt/node/bin/node").writeText("#!/bin/sh\n")
    File(rootfs, "rootfs.version").writeText("r15-dsh0.2.2-rc.1\n")
    val home = File(rootfs, "root/.pi/models.json")
    home.parentFile.mkdirs()
    home.writeText("{\"model\":\"kept\"}\n")

    val started = System.currentTimeMillis()
    val first = PiProvisioner.ensure(rootfs, FileSource(assets), now = 1_700_000_000_000)
    val elapsed = System.currentTimeMillis() - started
    println("outcome: ${first.outcome} (${elapsed} ms) · ${first.detail}")
    check(first.outcome == PiProvisionOutcome.STAGED) { "staging failed: ${first.detail}" }

    val tree = File(rootfs, PiProvisioner.GUEST_PATH)
    val entry = File(tree, PiProvisioner.ENTRY)
    println("entry: exists=${entry.exists()} symlink=${Files.isSymbolicLink(entry.toPath())} " +
        "target=${Files.readSymbolicLink(entry.toPath())}")
    val record = JSONObject(File(tree, PiProvisioner.PROVENANCE).readText())
    println("provenance: ${record.toString(0)}")
    println("describe: ${PiProvisioner.describe(rootfs)}")
    println("guest home kept: ${home.readText().trim()}")
    println("rootfs.version kept: ${File(rootfs, "rootfs.version").readText().trim()}")

    val staged = tree(tree)
    println("staged paths: ${staged.size} (files ${staged.count { it.value.length == 64 }}, " +
        "dirs ${staged.count { it.value == "dir" }}, links ${staged.count { it.value.startsWith("link:") }})")

    if (reference != null) {
        val installed = tree(File(reference, "node_modules"))
        val stagedNode = tree(File(tree, "node_modules"))
        val same = installed == stagedNode
        println("staged node_modules == $reference/node_modules: $same (${installed.size} paths)")
        if (!same) {
            val missing = installed.keys - stagedNode.keys
            val extra = stagedNode.keys - installed.keys
            val differing = installed.keys.intersect(stagedNode.keys).count { installed[it] != stagedNode[it] }
            println("  missing ${missing.size}, extra ${extra.size}, differing ${differing}")
            check(false) { "staged tree differs from the reference install" }
        }
    }

    val second = PiProvisioner.ensure(rootfs, FileSource(assets), now = 1_700_000_100_000)
    println("second call: ${second.outcome} · ${second.detail}")

    // A guest whose Pi is already there is never replaced, even with a different payload.
    val manualRoot = File(base, "manual-rootfs")
    val manual = File(manualRoot, "tmp/pi-phone/node_modules/.bin/pi")
    manual.parentFile.mkdirs()
    manual.writeText("hand installed\n")
    File(manualRoot, "opt/node/bin").mkdirs()
    File(manualRoot, "opt/node/bin/node").writeText("")
    val third = PiProvisioner.ensure(manualRoot, FileSource(assets))
    println("hand install: ${third.outcome} · ${third.detail} · kept=${manual.readText().trim()}")

    base.deleteRecursively()
    println("PROOF OK")
}
