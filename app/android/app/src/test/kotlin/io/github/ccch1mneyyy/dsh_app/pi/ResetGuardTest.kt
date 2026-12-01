package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ResetGuard
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * A rootfs rewrite has to stop the Pi host first.
 *
 * The defect: the Pi host runs on the rootfs that `reset` deletes, and the engine's cleanup leaves it
 * alone **on purpose** (that exemption is what keeps it alive across an engine restart). With both
 * switches on, nothing stopped it before `installer.reset()` wiped the tree underneath it. The
 * arbitration refuses a *new* Pi start while the tree is being rewritten; this is the other half — the
 * host that is already running.
 *
 * The decision is pure ([ResetGuard]) so the order and the refusal are pinned here rather than
 * discovered on a phone that has just lost its runtime.
 */
class ResetGuardTest {

    @Test
    fun aResetWithThePiSwitchOnStopsTheHostFirst() {
        val steps = ResetGuard.steps(piOn = true)
        assertEquals(
            listOf(ResetGuard.STOP_HOST, ResetGuard.WAIT_HOST_GONE, ResetGuard.REWRITE),
            steps,
        )
        assertTrue(
            "the host is stopped before the tree is touched",
            steps.indexOf(ResetGuard.STOP_HOST) < steps.indexOf(ResetGuard.REWRITE),
        )
        assertTrue(
            "and the wait is between the two",
            steps.indexOf(ResetGuard.WAIT_HOST_GONE) < steps.indexOf(ResetGuard.REWRITE),
        )
    }

    @Test
    fun aResetWithThePiSwitchOffJustRewrites() {
        assertEquals(listOf(ResetGuard.REWRITE), ResetGuard.steps(piOn = false))
    }

    @Test
    fun aHostThatWillNotStopRefusesTheReset() {
        assertEquals(ResetGuard.HOST_STILL_RUNNING, ResetGuard.refusal(piOn = true, hostGone = false))
    }

    @Test
    fun aStoppedHostLetsTheResetProceed() {
        assertNull(ResetGuard.refusal(piOn = true, hostGone = true))
    }

    @Test
    fun withThePiSwitchOffThereIsNothingToWaitFor() {
        // A stale record is reclaimed by the arbitration, not by this guard: the rewrite proceeds and
        // the host cannot be running because its switch is off.
        assertNull(ResetGuard.refusal(piOn = false, hostGone = false))
        assertNull(ResetGuard.refusal(piOn = false, hostGone = true))
    }

    @Test
    fun theRefusalIsACodeNotASentence() {
        assertTrue(ResetGuard.HOST_STILL_RUNNING.startsWith("runtime_reset_"))
        assertTrue("no spaces: it is a code the UI maps", !ResetGuard.HOST_STILL_RUNNING.contains(' '))
    }
}
