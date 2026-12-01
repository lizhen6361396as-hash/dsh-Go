package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostRecord
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.IndependentArbitration
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.IndependentCode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Observation
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Step
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Trigger
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.Verdict
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The independent host's start decision while **both engines are on**.
 *
 * v29 refused Pi whenever DSH was the selected engine (rule 6) and refused a non-manual start while
 * the engine was `starting`/`stopping` (rule 15). Both rules assumed the engines exclude each other.
 * v30 removes that exclusion, so the matrix that matters is:
 *
 *  - all three start paths work while the engine is on;
 *  - an engine that is starting or stopping no longer refuses Pi;
 *  - a rootfs that is being rewritten still refuses everything (resetting / installing);
 *  - the Pi switch being off is the only "no Pi host" condition, and it still reclaims.
 *
 * Everything else (identity, single host, fingerprint, shared home, strikes, recovery admission) is
 * unchanged and is pinned by the surrounding suite; these tests only cover what moved.
 */
class IndependentArbitrationTest {

    private val engineHome = "/root/.dsh"
    private val agentDir = "/root/.pi/agent"
    private val fingerprint = "io.github.ccch1mneyyy.dsh_app.test|30|runtime-1|arm64|/root/fs"

    private fun observation(
        piOn: Boolean = true,
        phase: String = "running",
        resetting: Boolean = false,
        record: HostRecord? = null,
        observed: HostIdentity? = null,
        observationComplete: Boolean = true,
        liveForeignHosts: Int = 0,
        autoStart: Boolean = true,
        strikes: Int = 0,
        recoveryAllowed: Boolean = true,
        recordedFingerprint: String = fingerprint,
    ) = Observation(
        piOn = piOn,
        phase = phase,
        resetting = resetting,
        record = record,
        observed = observed,
        observationComplete = observationComplete,
        fingerprint = recordedFingerprint,
        agentDir = agentDir,
        engineHome = engineHome,
        liveForeignHosts = liveForeignHosts,
        autoStart = autoStart,
        strikes = strikes,
        recoveryAllowed = recoveryAllowed,
    )

    private fun record(pid: Int = 4242) = HostRecord(
        identity = HostIdentity(pid, "123456", 10000),
        agentDir = agentDir,
        engineHome = engineHome,
        fingerprint = fingerprint,
        startedAtMs = 1_000L,
        trigger = Trigger.MANUAL.wire,
    )

    private fun assertStarts(verdict: Verdict, trigger: Trigger) {
        assertTrue("${trigger.wire} must be allowed while both engines are on: ${verdict.code}",
            verdict.allowed)
        assertTrue("a start verdict carries a start step", verdict.startsChild)
        assertTrue(verdict.steps.any { it.type == Step.CONFIRM_START })
    }

    // ── both engines on: the three start paths ──────────────────────────────────────────

    @Test
    fun allThreeStartPathsWorkWithBothEnginesOn() {
        assertStarts(IndependentArbitration.decide(Trigger.MANUAL, observation()), Trigger.MANUAL)
        assertStarts(IndependentArbitration.decide(Trigger.AUTOMATIC, observation()), Trigger.AUTOMATIC)
        assertStarts(IndependentArbitration.decide(Trigger.RECOVERY, observation()), Trigger.RECOVERY)
    }

    @Test
    fun anEngineThatIsStartingDoesNotRefusePi() {
        // v29's rule 15 refused this for automatic and recovery. Both engines run now, so it cannot.
        for (phase in listOf("starting", "stopping")) {
            assertStarts(
                IndependentArbitration.decide(Trigger.AUTOMATIC, observation(phase = phase)),
                Trigger.AUTOMATIC,
            )
            assertStarts(
                IndependentArbitration.decide(Trigger.RECOVERY, observation(phase = phase)),
                Trigger.RECOVERY,
            )
            val manual = IndependentArbitration.decide(Trigger.MANUAL, observation(phase = phase))
            assertStarts(manual, Trigger.MANUAL)
            assertTrue("a manual start mid-transition is allowed, but noted",
                manual.notes.any { it.startsWith("MANUAL-WHILE-ENGINE-") })
        }
    }

    @Test
    fun aRootfsThatIsBeingInstalledStillRefusesEverything() {
        for (trigger in listOf(Trigger.MANUAL, Trigger.AUTOMATIC, Trigger.RECOVERY)) {
            val verdict = IndependentArbitration.decide(trigger, observation(phase = "installing"))
            assertFalse("${trigger.wire} must be refused while the runtime installs", verdict.allowed)
            assertEquals(IndependentCode.RUNTIME_INSTALLING, verdict.code)
            assertFalse("a refusal never starts a child", verdict.startsChild)
        }
    }

    @Test
    fun aRootfsThatIsBeingResetStillRefusesEverything() {
        for (trigger in listOf(Trigger.MANUAL, Trigger.AUTOMATIC, Trigger.RECOVERY)) {
            val verdict = IndependentArbitration.decide(trigger, observation(resetting = true))
            assertFalse(verdict.allowed)
            assertEquals(IndependentCode.RUNTIME_RESETTING, verdict.code)
            assertFalse(verdict.startsChild)
        }
    }

    // ── the Pi switch is the only "no Pi host" condition ────────────────────────────────

    @Test
    fun thePiSwitchOffRefusesAndReclaims() {
        val identity = HostIdentity(4242, "123456", 10000)
        val verdict = IndependentArbitration.decide(
            Trigger.MANUAL,
            observation(piOn = false, record = record(), observed = identity),
        )
        assertEquals(IndependentCode.PI_OFF, verdict.code)
        assertFalse(verdict.allowed)
        assertFalse(verdict.startsChild)
        assertTrue("a host that exists while Pi is off is reclaimed by identity",
            verdict.steps.any { it.type == Step.RECLAIM_IDENTITY })
        assertTrue(verdict.maySignalRecorded)
    }

    @Test
    fun theDshSwitchBeingOnIsNotARefusal() {
        // The old rule 6 is gone: nothing about the DSH switch refuses Pi any more.
        for (trigger in listOf(Trigger.MANUAL, Trigger.AUTOMATIC, Trigger.RECOVERY)) {
            val verdict = IndependentArbitration.decide(trigger, observation(piOn = true))
            assertTrue("${verdict.code} must not be a mode refusal", verdict.allowed)
            assertFalse(verdict.notes.any { it == "MODE-DSH" })
        }
    }

    // ── the rest of the fail-closed ladder is untouched ─────────────────────────────────

    @Test
    fun aLiveHostOfOursIsReusedNotStarted() {
        val identity = HostIdentity(4242, "123456", 10000)
        val verdict = IndependentArbitration.decide(
            Trigger.MANUAL,
            observation(record = record(), observed = identity),
        )
        assertEquals(IndependentCode.REUSE, verdict.code)
        assertFalse("reuse never starts a second child", verdict.startsChild)
    }

    @Test
    fun aForeignHostStillRefusesTheStart() {
        val verdict = IndependentArbitration.decide(
            Trigger.AUTOMATIC,
            observation(liveForeignHosts = 1),
        )
        assertEquals(IndependentCode.UNOWNED_CHILD, verdict.code)
        assertFalse(verdict.allowed)
    }

    @Test
    fun anAutomaticStartStillNeedsThePreferenceAndTheFailureBar() {
        assertEquals(
            IndependentCode.AUTOSTART_OFF,
            IndependentArbitration.decide(Trigger.AUTOMATIC, observation(autoStart = false)).code,
        )
        assertEquals(
            IndependentCode.CRASH_LOOP,
            IndependentArbitration.decide(
                Trigger.AUTOMATIC,
                observation(strikes = IndependentArbitration.MAX_STRIKES),
            ).code,
        )
        // The same observation is fine for a manual start: the bar is on the automatic path only.
        assertStarts(IndependentArbitration.decide(Trigger.MANUAL, observation(autoStart = false)), Trigger.MANUAL)
    }

    @Test
    fun aRecoveryStillNeedsAdmission() {
        assertEquals(
            IndependentCode.RECOVERY_REFUSED,
            IndependentArbitration.decide(Trigger.RECOVERY, observation(recoveryAllowed = false)).code,
        )
    }

    @Test
    fun aReusedPidIsNeverSignalled() {
        val verdict = IndependentArbitration.decide(
            Trigger.MANUAL,
            observation(record = record(pid = 4242), observed = HostIdentity(4242, "999999", 10000)),
        )
        assertEquals(IndependentCode.UNOWNED_CHILD, verdict.code)
        assertFalse("a PID that now belongs to somebody else is never signalled", verdict.maySignalRecorded)
        assertTrue(verdict.steps.any { it.type == Step.CLEAR_RECORD })
    }

    @Test
    fun anUnreadableProcKeepsTheRecord() {
        val verdict = IndependentArbitration.decide(
            Trigger.MANUAL,
            observation(record = record(), observed = null, observationComplete = false),
        )
        assertEquals(IndependentCode.OBSERVATION_UNAVAILABLE, verdict.code)
        assertFalse("an unreadable /proc is not evidence of a dead host",
            verdict.steps.any { it.type == Step.CLEAR_RECORD })
    }
}
