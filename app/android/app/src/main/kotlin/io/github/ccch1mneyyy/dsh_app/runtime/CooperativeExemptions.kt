package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.CooperativeOwnership
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.RuntimeFingerprint
import java.io.File

/**
 * The engine's read-only view of the independent Pi host's record.
 *
 * The record is written by the side that started the host (`pi.PiLifecycle`) and only read here.
 * This object never creates, rewrites or deletes it: an engine start/stop/reset must not be able
 * to hand itself an exemption, and must not be able to destroy the evidence of one either. A
 * record that does not parse, or that belongs to another build or runtime, yields an empty map —
 * which is exactly the engine's old behaviour.
 */
object CooperativeExemptions {
    /** Same location `pi.PiLifecycle` writes; both sides read this one path. */
    fun file(context: Context): File = File(context.filesDir, "pi/independent.host")

    fun record(context: Context): HostRecord? = try {
        HostRecordCodec.decode(file(context).takeIf { it.isFile }?.readText())
    } catch (_: Exception) {
        null
    }

    /**
     * The fingerprint a record has to match to be honoured: the installed build, the runtime it
     * ships, and the rootfs the host runs in.
     */
    fun fingerprint(context: Context, manifest: RuntimeManifest, rootfs: File): String {
        val version = try {
            @Suppress("DEPRECATION")
            context.packageManager.getPackageInfo(context.packageName, 0).versionCode.toLong()
        } catch (_: Exception) {
            0L
        }
        return RuntimeFingerprint.of(
            context.packageName, version, manifest.runtimeVersion, manifest.abi, rootfs.canonicalPath,
        )
    }

    /**
     * The delegated children of the delegations running right now: the tool path's child is the app's
     * child, so the engine's cleanup must leave it alone exactly like the host.
     *
     * One record **per direction** (`delegated.child.dsh` / `delegated.child.pi`), because both
     * directions can be in flight at the same time and one file would let the second writer overwrite
     * the first child's exemption. v29's single `delegated.child` is still read, so an upgrade does
     * not lose a child that is already running.
     */
    fun delegatedRecords(context: Context): List<HostRecord> {
        val dir = File(context.filesDir, "pi")
        // "delegated.child.agy" is the agy ACP session's record (written by agy.AgyAcpRecord):
        // same codec, same fingerprint rule, one more identity the cleanup must leave alone.
        return listOf("delegated.child.dsh", "delegated.child.pi", "delegated.child.agy", "delegated.child")
            .mapNotNull { name ->
            try {
                HostRecordCodec.decode(File(dir, name).takeIf { it.isFile }?.readText())
            } catch (_: Exception) {
                null
            }
        }
    }

    /** pid → start time for every process the cleanup must leave alone. Empty means "no exemption". */
    fun exemptions(context: Context, manifest: RuntimeManifest, rootfs: File): Map<Int, String> {
        val current = try {
            fingerprint(context, manifest, rootfs)
        } catch (_: Exception) {
            return emptyMap()
        }
        val exemptions = LinkedHashMap<Int, String>()
        exemptions.putAll(CooperativeOwnership.exemptions(record(context), current))
        for (delegated in delegatedRecords(context)) {
            exemptions.putAll(CooperativeOwnership.exemptions(delegated, current))
        }
        return exemptions
    }
}
