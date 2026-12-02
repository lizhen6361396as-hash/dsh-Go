package io.github.ccch1mneyyy.dsh_app.agy

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecordCodec
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import io.github.ccch1mneyyy.dsh_app.runtime.CooperativeExemptions
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import java.io.File
import java.nio.file.Files

/**
 * The lifecycle record of the ACP child: one identity, one build fingerprint, one file.
 *
 * It exists for two reasons and nothing else:
 *
 *  1. **Isolation** — the DSH engine's cleanup reaps processes inside its rootfs. This child is
 *     deliberately not part of that lifecycle, so its identity is recorded where the cleanup looks
 *     for cooperative exemptions (`pi/delegated.child.agy`; the Pi-era names in that directory are no
 *     longer read, and `pi.LegacyPi` ends the processes they name by identity). The record format is
 *     the existing `HostRecordCodec`, the validity rule is the existing fingerprint rule: an APK or
 *     runtime upgrade, or a reset, invalidates it and the engine's normal cleanup applies again.
 *  2. **Recycling** — the record is what lets the next app start reclaim a child whose app process
 *     died without stopping it. Reclaiming means: the same pid **and** start time **and** a cmdline
 *     that is still this agent; anything else is left alone and only the record is removed.
 *
 * Nothing here is a credential, a path into `~/.gemini`, or a copy of the agent's login state.
 */
internal object AgyAcpRecord {
    /** Same directory and shape as the other cooperative exemptions; only the name is new. */
    private const val DIR = "pi"
    private const val NAME = "delegated.child.agy"

    fun file(context: Context): File = File(File(context.filesDir, DIR), NAME)

    fun read(context: Context): HostRecord? = try {
        val file = file(context.applicationContext)
        if (!file.isFile) null else HostRecordCodec.decode(file.readText())
    } catch (_: Exception) {
        null
    }

    fun write(context: Context, manifest: RuntimeManifest, rootfs: File, identity: HostIdentity): Boolean {
        if (!identity.valid) return false
        val app = context.applicationContext
        val record = HostRecord(
            identity = identity,
            agentDir = AgyAcpPolicy.GUEST_HOME,
            engineHome = "/root/.dsh",
            fingerprint = CooperativeExemptions.fingerprint(app, manifest, rootfs),
            startedAtMs = System.currentTimeMillis(),
            trigger = Trigger.MANUAL.wire,
        )
        return try {
            val target = file(app)
            target.parentFile?.mkdirs()
            Files.write(target.toPath(), HostRecordCodec.encode(record).toByteArray(Charsets.UTF_8))
            true
        } catch (_: Exception) {
            false
        }
    }

    fun clear(context: Context) {
        runCatching { Files.deleteIfExists(file(context.applicationContext).toPath()) }
    }

    /**
     * Stops a child left behind by a previous app process, then removes the record.
     *
     * Returns true when this call actually signalled something. A dead pid, a reused pid, or a
     * process whose cmdline is no longer this agent is *not* signalled: the record is simply
     * dropped, which is the safe direction.
     */
    fun reclaim(context: Context): Boolean {
        val app = context.applicationContext
        val record = read(app) ?: return false
        val identity = record.identity
        var signalled = false
        if (AgyAcpProcess.alive(identity) && AgyAcpProcess.describes(identity)) {
            signalled = true
            runCatching { android.system.Os.kill(identity.pid, android.system.OsConstants.SIGQUIT) }
            val deadline = System.nanoTime() + 1_500_000_000L
            while (System.nanoTime() < deadline && AgyAcpProcess.alive(identity)) {
                Thread.sleep(50)
            }
            if (AgyAcpProcess.alive(identity)) {
                runCatching { android.system.Os.kill(identity.pid, android.system.OsConstants.SIGKILL) }
            }
        }
        clear(app)
        return signalled
    }
}
