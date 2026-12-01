package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * What a rootfs rewrite (reset / reinstall) owes the Pi host.
 *
 * The Pi host runs **on the rootfs the engine's reset deletes**, and the engine's own cleanup leaves
 * it alone on purpose ([CooperativeOwnership]): that exemption is what keeps a delegated/independent
 * Pi process alive across an engine restart. Nothing else, then, would stop it — so with both switches
 * on, "reset the runtime" used to delete the files under a live Pi host. The arbitration refuses a
 * *new* Pi start while the rootfs is being rewritten (rule 7), which says nothing about the host that
 * is already running.
 *
 * The order is therefore a fact, not a comment: stop the host, wait for it to be gone, and only then
 * delete. A host that will not stop **refuses** the rewrite with a code instead of destroying the tree
 * underneath it — the person can retry, and nothing is half-deleted.
 */
object ResetGuard {
    const val STOP_HOST = "stop-pi-host"
    const val WAIT_HOST_GONE = "wait-pi-host-gone"
    const val REWRITE = "rewrite-rootfs"

    /** The rewrite was refused because the Pi host is still running. */
    const val HOST_STILL_RUNNING = "runtime_reset_pi_host_running"

    /** The ordered steps a rewrite performs. A Pi host only exists while the Pi switch is on. */
    fun steps(piOn: Boolean): List<String> =
        if (piOn) listOf(STOP_HOST, WAIT_HOST_GONE, REWRITE) else listOf(REWRITE)

    /** null when the rewrite may proceed; [HOST_STILL_RUNNING] when the host would not stop. */
    fun refusal(piOn: Boolean, hostGone: Boolean): String? =
        if (piOn && !hostGone) HOST_STILL_RUNNING else null
}
