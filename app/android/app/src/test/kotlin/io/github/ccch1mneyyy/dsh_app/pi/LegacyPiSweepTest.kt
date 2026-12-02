package io.github.ccch1mneyyy.dsh_app.pi

import java.io.File
import java.nio.file.Files
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The three rules the Pi-era sweep must not lose, pinned on a plain JVM (no `/proc`, no signals).
 *
 *  1. **the signal sequence.** A recorded host is a PRoot child, and PRoot only lets go of its
 *     tracees on `SIGQUIT`; `SIGTERM` it ignores, and a `SIGKILL` on proot alone leaves the guest
 *     running with no record pointing at it. The removed `PiProcess.stop` and the live
 *     `agy.AgyAcpRecord.reclaim` both end proot with `SIGQUIT` → `SIGKILL`; this pins that order here
 *     so the sweep cannot drift back to `SIGTERM`;
 *  2. **the confirmation is an argv entry, not a substring.** `--rootfs=<this app's rootfs>` as the
 *     same directory — never a bind of that directory, a sibling tree, or an unrelated argument that
 *     merely contains the word `rootfs`;
 *  3. **"not clean" includes "could not confirm".** A live identity that matches the record but cannot
 *     be confirmed as this app's own child is skipped, and a runtime rewrite must treat it as a
 *     refusal instead of retiring the tree it may still be running on.
 */
class LegacyPiSweepTest {
    // ── 1. signals ─────────────────────────────────────────────────────────────────────

    @Test
    fun aRecordedProotChildIsEndedWithQuitThenKill() {
        // Order and membership: SIGQUIT must come first (it is the only one that takes proot and its
        // tracees together), SIGKILL only as the last resort, and SIGTERM must not appear at all.
        assertEquals(
            listOf(LegacyPi.StopSignal.QUIT, LegacyPi.StopSignal.KILL),
            LegacyPi.stopSequence.map { it.first },
        )
        for ((_, waitMs) in LegacyPi.stopSequence) {
            assertTrue("each step needs a bounded wait, got $waitMs", waitMs in 1L..10_000L)
        }
    }

    // ── 2. exact rootfs argv ───────────────────────────────────────────────────────────

    private fun roots(): Pair<File, File> {
        val root = Files.createTempDirectory("legacy-pi-args").toFile()
        val rootfs = File(root, "files/runtime/rootfs").apply { mkdirs() }
        return root to rootfs
    }

    @Test
    fun theAppsOwnRootfsArgumentConfirmsTheChild() {
        val (root, rootfs) = roots()
        try {
            // What `GuestLaunch.prefix` actually puts in argv: the flag as its own argument.
            val args = LegacyProcArgs.args(
                "${rootfs.parentFile.parentFile.path}/libproot.so\u0000--kill-on-exit\u0000" +
                    "--link2symlink\u0000--rootfs=${rootfs.path}\u0000-b\u0000/dev\u0000/usr/bin/env\u0000",
            )
            assertTrue(LegacyProcArgs.hasExactRootfs(args, rootfs))
            assertTrue(LegacyProcArgs.hasExactRootfs(args, rootfs.path))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun aTrailingSeparatorIsTheSameDirectory() {
        val (root, rootfs) = roots()
        try {
            assertTrue(LegacyProcArgs.hasExactRootfs(listOf("--rootfs=${rootfs.path}/"), rootfs))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun aSymlinkedEquivalentPathIsTheSameDirectory() {
        val (root, rootfs) = roots()
        try {
            val link = File(root, "rootfs-link")
            Files.createSymbolicLink(link.toPath(), rootfs.toPath())
            assertTrue("the same tree through another name", LegacyProcArgs.hasExactRootfs(listOf("--rootfs=${link.path}"), rootfs))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun aBindOfTheRootfsIsNotTheRootfsArgument() {
        val (root, rootfs) = roots()
        try {
            // The engine's own cleanup treats `-b <rootfs>:<rootfs>` as "inside this rootfs"; that is a
            // bind, not the `--rootfs=` the host was started with. A substring test accepted this.
            val args = listOf("-b", "${rootfs.path}:${rootfs.path}", "/usr/bin/env", "pi")
            assertFalse(LegacyProcArgs.hasExactRootfs(args, rootfs))
            // ... and neither is an argument that merely ends with the word.
            assertFalse(LegacyProcArgs.hasExactRootfs(listOf("--cwd=${rootfs.path}"), rootfs))
            assertFalse(LegacyProcArgs.hasExactRootfs(listOf("--patch=${rootfs.path}/rootfs.yml"), rootfs))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun anotherTreeIsNotThisTree() {
        val (root, rootfs) = roots()
        try {
            val sibling = File(root, "files/runtime/rootfs2").apply { mkdirs() }
            val parent = rootfs.parentFile
            assertFalse("a sibling whose name only starts the same", LegacyProcArgs.hasExactRootfs(listOf("--rootfs=${sibling.path}"), rootfs))
            assertFalse("the directory above", LegacyProcArgs.hasExactRootfs(listOf("--rootfs=${parent.path}"), rootfs))
            assertFalse("below", LegacyProcArgs.hasExactRootfs(listOf("--rootfs=${rootfs.path}/inner"), rootfs))
            assertFalse("nothing to match", LegacyProcArgs.hasExactRootfs(listOf("/usr/bin/env", "pi"), rootfs))
        } finally {
            root.deleteRecursively()
        }
    }

    @Test
    fun argvIsSplitOnTheNullTerminatorAndStopsAtTheTrailingOne() {
        assertEquals(listOf("a", "b", "c"), LegacyProcArgs.args("a\u0000b\u0000c\u0000"))
        assertEquals(listOf("--rootfs=/x"), LegacyProcArgs.args("--rootfs=/x\u0000"))
        assertEquals(emptyList<String>(), LegacyProcArgs.args(""))
        assertEquals(emptyList<String>(), LegacyProcArgs.args("\u0000"))
    }

    // ── 3. what the sweep decides ──────────────────────────────────────────────────────

    @Test
    fun onlyAConfirmedLiveIdentityIsSignalled() {
        assertEquals(
            LegacyPi.Decision.STOP,
            LegacyPi.decide(LegacyIdentity.Verdict.STOP, gone = false, confirmed = true),
        )
    }

    @Test
    fun aLiveIdentityThatCannotBeConfirmedIsSkippedNotCleared() {
        // No signal (the argument cannot be verified), and — the point — not "nothing left" either:
        // the record stays and the report is not clean, so a rewrite refuses instead of deleting the
        // tree this process may still be running on.
        assertEquals(
            LegacyPi.Decision.SKIP,
            LegacyPi.decide(LegacyIdentity.Verdict.STOP, gone = false, confirmed = false),
        )
        val report = LegacyPi.Report(considered = 1, skipped = listOf("independent.host"))
        assertFalse(report.clean)
    }

    @Test
    fun aDeadOrReusedIdentityIsAStaleRecordNotARefusal() {
        // Stopped or a zombie still listed in /proc: nothing to end, and nothing to refuse a rewrite for.
        assertEquals(
            LegacyPi.Decision.CLEAR,
            LegacyPi.decide(LegacyIdentity.Verdict.STOP, gone = true, confirmed = false),
        )
        for (verdict in listOf(
            LegacyIdentity.Verdict.GONE,
            LegacyIdentity.Verdict.RECYCLED,
            LegacyIdentity.Verdict.NOT_OURS,
        )) {
            assertEquals(verdict.name, LegacyPi.Decision.CLEAR, LegacyPi.decide(verdict, gone = true, confirmed = false))
            // A stale record never becomes a signal because a confirmation was (incorrectly) reported.
            assertEquals(verdict.name, LegacyPi.Decision.CLEAR, LegacyPi.decide(verdict, gone = false, confirmed = true))
        }
    }

    @Test
    fun aCleanReportMeansNeitherSurvivingNorSkipped() {
        assertTrue(LegacyPi.Report().clean)
        assertTrue(LegacyPi.Report(considered = 2, stopped = listOf(1), cleared = listOf("independent.host")).clean)
        assertFalse(LegacyPi.Report(surviving = listOf(42)).clean)
        assertFalse("an unconfirmed live owner is not clean", LegacyPi.Report(skipped = listOf("pi/pi.pid")).clean)
    }

    // ── 4. a budget can cut the wait short, never past it ──────────────────────────────

    @Test
    fun aStepNeverWaitsLongerThanTheBudgetAllows() {
        // Unbounded (the rewrite path): the step's own wait.
        assertEquals(2_000L, LegacyPi.waitMs(2_000L, Long.MAX_VALUE))
        // A budget part-way through: what is left of it.
        assertEquals(1_200L, LegacyPi.waitMs(2_000L, 1_200L))
        // A budget already spent: no wait at all, and the identity is reported as surviving.
        assertEquals(0L, LegacyPi.waitMs(2_000L, 0L))
        assertEquals(0L, LegacyPi.waitMs(2_000L, -5L))
    }
}
