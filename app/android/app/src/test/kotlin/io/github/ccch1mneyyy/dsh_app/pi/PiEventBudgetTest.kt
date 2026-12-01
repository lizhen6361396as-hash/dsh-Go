package io.github.ccch1mneyyy.dsh_app.pi

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The lead buffer is sized from the heap the device actually offers.
 *
 * A fixed 2048 records / 48 MiB was wrong at both ends: too small on a phone with a large heap, and on
 * a small-heap device it could ask for more memory than the app has — an out-of-memory kill of the whole
 * app is worse than stopping one session, so the quarter-of-the-heap rule is a **hard** limit and beats
 * the floor.
 *
 * The heap is a parameter, so the whole matrix runs here without a phone.
 */
class PiEventBudgetTest {

    private val mib = 1024L * 1024L

    private fun limitsOfHeapMb(mb: Long) = PiEventBudget.forHeap(mb * mib)

    @Test
    fun aSmallHeapLandsOnTheFloorAndOnTheQuarter() {
        val limits = limitsOfHeapMb(128)
        assertEquals("one eighth of 128 MB is below the floor", PiEventBudget.FLOOR_BYTES, limits.bytes)
        assertEquals("…which is exactly a quarter of the heap", 128 * mib / 4, limits.bytes)
        assertEquals("the record lead never drops below the 2048 of earlier builds", 2048, limits.records)
        assertEquals(PiEventBudget.SOURCE_HEAP, limits.source)
        assertEquals(128 * mib, limits.maxMemory)
    }

    @Test
    fun aHeapBelowFourTimesTheFloorIsLimitedByTheQuarter() {
        // 100 MB / 8 = 12.5 MiB, but a quarter of the heap is 25 MiB: the hard limit wins over the floor.
        val limits = limitsOfHeapMb(100)
        assertEquals(25 * mib, limits.bytes)
        assertTrue("never more than a quarter", limits.bytes <= 100 * mib / 4)
        assertEquals(2048, limits.records)
    }

    @Test
    fun midSizedHeapsTakeAnEighth() {
        for (mb in listOf(256L, 512L, 768L, 1024L)) {
            val limits = limitsOfHeapMb(mb)
            assertEquals("$mb MB takes an eighth", mb * mib / 8, limits.bytes)
            assertTrue("and stays under the quarter", limits.bytes <= mb * mib / 4)
        }
        // 256 MB: an eighth is exactly the floor, so the record lead is still the minimum.
        assertEquals(2048, limitsOfHeapMb(256).records)
        // 512 MB: 64 MiB / 20 KiB = 3276 records.
        assertEquals(3276, limitsOfHeapMb(512).records)
    }

    @Test
    fun largeHeapsAreCappedAtTheCeiling() {
        assertEquals(128 * mib, limitsOfHeapMb(1024).bytes)
        assertEquals("2 GB would be 256 MiB an eighth, capped at the ceiling", 192 * mib, limitsOfHeapMb(2048).bytes)
        assertEquals("and the cap does not grow past it", 192 * mib, limitsOfHeapMb(4096).bytes)
        assertEquals(PiEventBudget.CEILING_BYTES, limitsOfHeapMb(4096).bytes)
    }

    @Test
    fun noHeapInformationFallsBackToTheFixedValues() {
        for (unknown in listOf(null, 0L, -1L)) {
            val limits = PiEventBudget.forHeap(unknown)
            assertEquals(PiEventBudget.FALLBACK_BYTES, limits.bytes)
            assertEquals(PiEventBudget.FALLBACK_RECORDS, limits.records)
            assertEquals(PiEventBudget.SOURCE_FALLBACK, limits.source)
            assertNull("nothing to report as the heap", limits.maxMemory)
        }
        // The fallback is what earlier builds used, so an unknown heap changes no behaviour.
        assertEquals(48L * 1024 * 1024, PiEventBudget.FALLBACK_BYTES)
        assertEquals(2048, PiEventBudget.FALLBACK_RECORDS)
        // …and it is what a queue uses before a session has sized it from the heap.
        val unsized = PiEvents()
        assertEquals(PiEventBudget.FALLBACK_RECORDS, unsized.limit)
        assertEquals(PiEventBudget.FALLBACK_BYTES, unsized.byteLimit)
    }

    @Test
    fun theQuarterOfTheHeapIsAHardLimitOnEveryDevice() {
        var mb = 8L
        while (mb <= 4096L) {
            val limits = limitsOfHeapMb(mb)
            assertTrue(
                "$mb MB: ${limits.bytes} bytes must not exceed a quarter of the heap",
                limits.bytes <= mb * mib / 4,
            )
            assertTrue("$mb MB: a negative budget is never valid", limits.bytes >= 0L)
            assertTrue("$mb MB: the record lead is bounded", limits.records in 2048..16384)
            mb *= 2
        }
    }

    @Test
    fun theRecordCountGrowsWithTheBudgetAndNeverDropsBelowTheLead() {
        assertEquals("the floor budget still gets the 2048 lead", 2048, PiEventBudget.recordsFor(32 * mib))
        assertEquals(3276, PiEventBudget.recordsFor(64 * mib))
        assertEquals(6553, PiEventBudget.recordsFor(128 * mib))
        assertEquals(9830, PiEventBudget.recordsFor(192 * mib))
        assertEquals("the clamp is a guard, not a target", 16384, PiEventBudget.recordsFor(1024L * 1024 * mib))

        var previous = 0
        var mb = 8L
        while (mb <= 4096L) {
            val records = limitsOfHeapMb(mb).records
            assertTrue("$mb MB: the lead never falls below 2048", records >= 2048)
            assertTrue("$mb MB: the lead grows with the budget ($previous -> $records)", records >= previous)
            previous = records
            mb *= 2
        }
    }

    @Test
    fun theLimitsSayWhereTheyCameFrom() {
        val heap = limitsOfHeapMb(512).toMap()
        assertEquals(PiEventBudget.ALGORITHM, heap["algorithm"])
        assertEquals(PiEventBudget.SOURCE_HEAP, heap["source"])
        assertEquals(512 * mib, heap["maxMemory"])
        assertEquals(64 * mib, heap["bytes"])
        assertEquals(3276, heap["records"])

        val fallback = PiEventBudget.forHeap(null).toMap()
        assertEquals(PiEventBudget.SOURCE_FALLBACK, fallback["source"])
        assertNull(fallback["maxMemory"])
        assertEquals(PiEventBudget.FALLBACK_BYTES, fallback["bytes"])
        assertEquals(PiEventBudget.FALLBACK_RECORDS, fallback["records"])
    }

    @Test
    fun theAlgorithmVersionIsReportedSoNumbersCanBeExplained() {
        // "Why is this phone's buffer X?" must be answerable from diagnostics alone.
        assertTrue(PiEventBudget.ALGORITHM.isNotEmpty())
        assertEquals("v33.heap/1", PiEventBudget.ALGORITHM)
    }
}
