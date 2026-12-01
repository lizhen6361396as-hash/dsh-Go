package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationGate
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The per-direction delegation gate.
 *
 * Why this matrix and not "one delegation at a time": with both engines on, the DSH chat and the Pi
 * chat each own a slot. Two slots is the whole point of v30 — but one slot *per direction* is what
 * keeps "one other-child result" true, so the second attempt in the same direction must still be
 * refused with a code instead of queueing.
 */
class DelegationGateTest {

    @Before fun setUp() = DelegationGate.reset()

    @After fun tearDown() = DelegationGate.reset()

    @Test
    fun bothDirectionsCanDelegateAtTheSameTime() {
        assertTrue("the DSH → Pi slot is free", DelegationGate.tryBegin(EngineMode.DSH))
        assertTrue("the Pi → DSH slot is free and must not be blocked by the other direction",
            DelegationGate.tryBegin(EngineMode.PI))
        assertTrue(DelegationGate.busyIn(EngineMode.DSH))
        assertTrue(DelegationGate.busyIn(EngineMode.PI))
        assertTrue("either direction in flight means the app is busy", DelegationGate.busy)
    }

    @Test
    fun theSecondAttemptInTheSameDirectionIsBusy() {
        assertTrue(DelegationGate.tryBegin(EngineMode.DSH))
        assertFalse("a second DSH → Pi delegation is refused, not queued",
            DelegationGate.tryBegin(EngineMode.DSH))
        assertEquals("delegate_busy", DelegationGate.BUSY)
    }

    @Test
    fun endFreesOnlyItsOwnDirection() {
        DelegationGate.tryBegin(EngineMode.DSH)
        DelegationGate.tryBegin(EngineMode.PI)
        DelegationGate.end(EngineMode.DSH)
        assertFalse(DelegationGate.busyIn(EngineMode.DSH))
        assertTrue("ending one direction must not free the other", DelegationGate.busyIn(EngineMode.PI))
        assertTrue(DelegationGate.busy)
        DelegationGate.end(EngineMode.PI)
        assertFalse(DelegationGate.busy)
    }

    @Test
    fun aFreedSlotCanBeTakenAgain() {
        assertTrue(DelegationGate.tryBegin(EngineMode.PI))
        DelegationGate.end(EngineMode.PI)
        assertTrue("after end() the same direction may delegate again",
            DelegationGate.tryBegin(EngineMode.PI))
        DelegationGate.end(EngineMode.PI)
        assertFalse(DelegationGate.busy)
    }

    @Test
    fun endingSomethingThatWasNeverTakenIsHarmless() {
        DelegationGate.end(EngineMode.DSH)
        assertFalse(DelegationGate.busy)
        assertTrue(DelegationGate.tryBegin(EngineMode.DSH))
        DelegationGate.end(EngineMode.DSH)
    }
}
