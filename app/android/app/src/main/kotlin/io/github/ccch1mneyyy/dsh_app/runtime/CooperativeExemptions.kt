package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.CooperativeOwnership
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.RuntimeFingerprint
import java.io.File

/**
 * The engine's read-only view of the records that name a process it must leave alone.
 *
 * The records are written by the side that started the host (`agy.AgyAcpRecord` for the agy ACP
 * session) and only read here. This object never creates, rewrites or deletes one: an engine
 * start/stop/reset must not be able to hand itself an exemption, and must not be able to destroy the
 * evidence of one either. A record that does not parse, or that belongs to another build or runtime,
 * yields an empty map — which is exactly the engine's behaviour without a record.
 *
 * The Pi host's record (`pi/independent.host`) is deliberately **not** read any more: the Pi engine is
 * gone, so a Pi-era process must not stay exempt from the cleanup that would end it (the recorded ones
 * are ended by `pi.LegacyPi`, by verified identity).
 */
object CooperativeExemptions {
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
     * The delegated child of the agy ACP session: the tool path's child is the app's child, so the
     * engine's cleanup must leave it alone exactly like the host.
     *
     * Only `delegated.child.agy` is read. The Pi-era names (`delegated.child.dsh`,
     * `delegated.child.pi`, and v29's single `delegated.child`) are no longer exemptions: those
     * delegations do not exist in this build, and a file left behind by an upgrade must not be able to
     * hide a process from the cleanup. `pi.LegacyPi` ends the recorded ones by identity instead.
     */
    fun delegatedRecords(context: Context): List<HostRecord> {
        val dir = File(context.filesDir, "pi")
        // "delegated.child.agy" is the agy ACP session's record (written by agy.AgyAcpRecord):
        // same codec, same fingerprint rule, one more identity the cleanup must leave alone.
        return listOf("delegated.child.agy")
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
        for (delegated in delegatedRecords(context)) {
            exemptions.putAll(CooperativeOwnership.exemptions(delegated, current))
        }
        return exemptions
    }
}
