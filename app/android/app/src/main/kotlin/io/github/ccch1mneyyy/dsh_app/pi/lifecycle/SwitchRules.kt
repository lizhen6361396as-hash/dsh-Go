package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * The pure rules behind the switch calls and the `mode` map.
 *
 * Both answers below are facts the phone gathers (turns in flight, mounts on disk, socket bound) and
 * a rule that turns them into the one thing the caller asked: "must I ask the person?" and "why is
 * delegation unavailable?". Keeping the rules pure is what lets the matrix — including the two
 * defects they replace — be pinned by a JVM test instead of by a phone.
 */

/**
 * Would moving one engine switch disturb work in flight?
 *
 * v29 asked a single global question, so a DSH turn forced a confirmation for merely flipping the Pi
 * switch **on** — a switch that starts nothing and cuts nothing. The rule is per side:
 *
 *  - the side being moved always counts: its own turn, and a delegation in its own direction;
 *  - turning a side **off** while delegation is available also takes the delegate channel away from
 *    the other side (both mounts and the socket go when the switches stop being both-on), so an
 *    in-flight delegation in the other direction counts too;
 *  - turning a side **on** never touches the other side's work.
 */
object SwitchBusy {
    fun disturbsWork(
        on: Boolean,
        delegateAvailable: Boolean,
        ownBusy: Boolean,
        otherBusy: Boolean,
    ): Boolean = ownBusy || (!on && delegateAvailable && otherBusy)
}

/**
 * Why delegation is unavailable right now — and **null when it is available, or merely unproven**.
 *
 * `delegateAvailable` says only one thing: both switches are on. The reason is the next real fact that
 * stops the tool from working: no socket, a missing mount, or a probe that already failed for the
 * current files. A readiness that simply has not been probed yet is **not** a reason: v29 reported
 * "readiness has not been proven yet" as if it were a defect, and every switch forgot the probe cache,
 * so the UI showed a permanent false problem.
 */
object DelegationAvailability {
    const val NEEDS_BOTH = "delegation needs both engine switches on"
    const val SOCKET_DOWN = "the delegation socket is not running"

    fun notMounted(direction: EngineMode): String = "the tool is not mounted for ${direction.wire}"
    fun probeFailed(direction: EngineMode): String =
        "the tool did not answer its readiness probe (${direction.wire})"

    /**
     * [mounted] and [probeFailed] are keyed by direction; a null [probeFailed] value means "not
     * proven yet", which is not a reason. The order is fixed (DSH then PI) so the message is stable.
     */
    fun reason(
        delegateAvailable: Boolean,
        socketRunning: Boolean,
        mounted: Map<EngineMode, Boolean>,
        probeFailed: Map<EngineMode, Boolean?>,
    ): String? {
        if (!delegateAvailable) return NEEDS_BOTH
        if (!socketRunning) return SOCKET_DOWN
        for (direction in EngineMode.entries) if (mounted[direction] == false) return notMounted(direction)
        for (direction in EngineMode.entries) if (probeFailed[direction] == true) return probeFailed(direction)
        return null
    }
}
