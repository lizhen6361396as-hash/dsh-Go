package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationAvailability
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.SwitchBusy
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The two pure rules behind the switch calls and the `mode` map.
 *
 * Both replaced defects that were only visible with both engines on:
 *
 *  - the busy gate asked one global question, so a DSH turn forced a confirmation for flipping the Pi
 *    switch **on** (a switch that starts nothing and cuts nothing);
 *  - `delegateReason` was derived from an unproven probe, and every switch forgot the probe cache, so
 *    the UI showed a permanent false "readiness has not been proven yet" while everything was fine.
 */
class SwitchRulesTest {

    // ── M2: the busy gate is per side ──────────────────────────────────────────────────

    @Test
    fun turningASideOnNeverAsksAboutTheOtherSidesWork() {
        // The defect: a DSH turn must not force a confirmation for turning Pi on.
        assertFalse(
            SwitchBusy.disturbsWork(
                on = true, delegateAvailable = true, ownBusy = false, otherBusy = true,
            ),
        )
        assertFalse(
            SwitchBusy.disturbsWork(
                on = true, delegateAvailable = false, ownBusy = false, otherBusy = true,
            ),
        )
    }

    @Test
    fun turningASideOnAsksAboutItsOwnWork() {
        assertTrue(
            SwitchBusy.disturbsWork(
                on = true, delegateAvailable = true, ownBusy = true, otherBusy = false,
            ),
        )
    }

    @Test
    fun turningASideOffAsksAboutItsOwnWork() {
        assertTrue(
            SwitchBusy.disturbsWork(
                on = false, delegateAvailable = true, ownBusy = true, otherBusy = false,
            ),
        )
        assertTrue(
            SwitchBusy.disturbsWork(
                on = false, delegateAvailable = false, ownBusy = true, otherBusy = false,
            ),
        )
    }

    @Test
    fun turningASideOffAlsoCountsTheOtherDirectionWhileDelegationIsAvailable() {
        // Turning DSH off while both switches are on takes the socket and both mounts away, which
        // cancels the Pi → DSH delegation too: that is work in flight on the other side.
        assertTrue(
            SwitchBusy.disturbsWork(
                on = false, delegateAvailable = true, ownBusy = false, otherBusy = true,
            ),
        )
        // …but when delegation is already unavailable there is nothing of the other side's to lose.
        assertFalse(
            SwitchBusy.disturbsWork(
                on = false, delegateAvailable = false, ownBusy = false, otherBusy = true,
            ),
        )
    }

    @Test
    fun nothingInFlightIsNeverADisturbance() {
        for (on in listOf(true, false)) {
            for (available in listOf(true, false)) {
                assertFalse(SwitchBusy.disturbsWork(on, available, ownBusy = false, otherBusy = false))
            }
        }
    }

    // ── M3b: the delegate reason names real facts only ─────────────────────────────────

    private fun reason(
        delegateAvailable: Boolean = true,
        socketRunning: Boolean = true,
        dshMounted: Boolean = true,
        piMounted: Boolean = true,
        dshProbeFailed: Boolean? = null,
        piProbeFailed: Boolean? = null,
    ) = DelegationAvailability.reason(
        delegateAvailable = delegateAvailable,
        socketRunning = socketRunning,
        mounted = mapOf(EngineMode.DSH to dshMounted, EngineMode.PI to piMounted),
        probeFailed = mapOf(EngineMode.DSH to dshProbeFailed, EngineMode.PI to piProbeFailed),
    )

    @Test
    fun aReadyChannelHasNoReason() {
        assertNull("everything is in place: there is nothing to report", reason())
        assertNull(
            "an unproven probe is not a reason either (that was the false alarm)",
            reason(dshProbeFailed = null, piProbeFailed = null),
        )
        assertNull("a probe that succeeded is not a reason", reason(dshProbeFailed = false, piProbeFailed = false))
    }

    @Test
    fun oneSwitchOffIsTheReason() {
        assertEquals(DelegationAvailability.NEEDS_BOTH, reason(delegateAvailable = false))
        // Even when the files happen to be there: the switches are the first fact.
        assertEquals(
            DelegationAvailability.NEEDS_BOTH,
            reason(delegateAvailable = false, socketRunning = false, piMounted = false),
        )
    }

    @Test
    fun aMissingSocketIsTheReason() {
        assertEquals(DelegationAvailability.SOCKET_DOWN, reason(socketRunning = false))
    }

    @Test
    fun aMissingMountNamesItsSide() {
        assertEquals(DelegationAvailability.notMounted(EngineMode.DSH), reason(dshMounted = false))
        assertEquals(DelegationAvailability.notMounted(EngineMode.PI), reason(piMounted = false))
        // Both missing: the first one in the fixed order wins, so the message is stable.
        assertEquals(DelegationAvailability.notMounted(EngineMode.DSH), reason(dshMounted = false, piMounted = false))
    }

    @Test
    fun aFailedProbeNamesItsSide() {
        assertEquals(DelegationAvailability.probeFailed(EngineMode.DSH), reason(dshProbeFailed = true))
        assertEquals(DelegationAvailability.probeFailed(EngineMode.PI), reason(piProbeFailed = true))
        // A failed probe on one side while the other is fine is still a real problem.
        assertEquals(
            DelegationAvailability.probeFailed(EngineMode.PI),
            reason(dshProbeFailed = false, piProbeFailed = true),
        )
    }

    @Test
    fun factsAreReportedInAFixedOrder() {
        // socket → mount → probe: a missing mount is reported before a stale probe failure.
        assertEquals(
            DelegationAvailability.SOCKET_DOWN,
            reason(socketRunning = false, dshMounted = false, dshProbeFailed = true),
        )
        assertEquals(
            DelegationAvailability.notMounted(EngineMode.DSH),
            reason(dshMounted = false, dshProbeFailed = true),
        )
    }
}
