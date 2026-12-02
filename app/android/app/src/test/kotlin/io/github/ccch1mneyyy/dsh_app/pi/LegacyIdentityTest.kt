package io.github.ccch1mneyyy.dsh_app.pi

import org.junit.Assert.assertEquals
import org.junit.Test

/**
 * The safety rule of the Pi-era cleanup, pinned on a plain JVM.
 *
 * This is the regression that matters after the removal: the app still remembers processes it started
 * in an older build, and it must end **only** those. Everything that is not an exact three-field match
 * ends the *record* and touches no process — in particular a reused PID, which is the one way a stale
 * record could otherwise point at somebody else's live process (the current agy ACP child included).
 */
class LegacyIdentityTest {
    private val appUid = 10_123
    private val appPid = 4_242
    private val start = "8412391"

    private fun judge(
        pid: Int = 2_000,
        recordedStart: String = start,
        recordedUid: Int = appUid,
        liveStart: String? = start,
        liveUid: Int? = appUid,
    ) = LegacyIdentity.judge(
        pid = pid,
        recordedStart = recordedStart,
        recordedUid = recordedUid,
        appUid = appUid,
        appPid = appPid,
        liveStart = liveStart,
        liveUid = liveUid,
    )

    @Test
    fun theRecordedProcessIsTheOnlyOneThatMayBeStopped() {
        assertEquals(LegacyIdentity.Verdict.STOP, judge())
    }

    @Test
    fun aReusedPidIsNeverSignalable() {
        // Same pid, different kernel start time: this is a different process now.
        assertEquals(LegacyIdentity.Verdict.RECYCLED, judge(liveStart = "8419999"))
    }

    @Test
    fun aRecordThatNamesAnotherUidIsNotOurs() {
        assertEquals(LegacyIdentity.Verdict.NOT_OURS, judge(recordedUid = 10_000))
        assertEquals(LegacyIdentity.Verdict.NOT_OURS, judge(liveUid = 10_000))
    }

    @Test
    fun theAppsOwnMainProcessAndPidZeroOrOneAreNeverTouched() {
        assertEquals(LegacyIdentity.Verdict.NOT_OURS, judge(pid = appPid))
        assertEquals(LegacyIdentity.Verdict.NOT_OURS, judge(pid = 1))
        assertEquals(LegacyIdentity.Verdict.NOT_OURS, judge(pid = 0))
        assertEquals(LegacyIdentity.Verdict.NOT_OURS, judge(pid = -7))
    }

    @Test
    fun aProcessThatIsGoneOnlyClearsItsRecord() {
        assertEquals(LegacyIdentity.Verdict.GONE, judge(liveStart = null, liveUid = null))
        assertEquals(LegacyIdentity.Verdict.GONE, judge(liveStart = "", liveUid = appUid))
        assertEquals(LegacyIdentity.Verdict.GONE, judge(liveStart = start, liveUid = null))
    }

    @Test
    fun aRecycledPidIsRecycledEvenWhenEverythingElseMatches() {
        // The record is otherwise believable — same uid, plausible pid — and the start time alone
        // decides: the verdict never escalates to STOP from a process that is not the recorded one.
        assertEquals(LegacyIdentity.Verdict.RECYCLED, judge(liveStart = "8420000", liveUid = appUid))
    }
}
