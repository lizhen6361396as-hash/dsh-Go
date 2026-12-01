package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnAccounting
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.TurnBusy
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The event queue backs up before it gives up — and its bounds are a lead buffer, not a kill switch.
 *
 * The defect this pins: a Pi host that runs with no chat page in front of it (a cold start, or
 * entering Pi from the host panel) filled the 256-record queue and was killed with `event_overflow`.
 * The fix has two halves, and both are asserted here:
 *
 *  - **the bound is generous** (2048 records, 48 MiB) because with backpressure the bound only decides
 *    how far Pi may run ahead — the wait protects the app, not the bound;
 *  - **the wait is what protects it**: the reader parks until there is room, so it stops reading Pi's
 *    stdout and Pi slows down. The wait is short when a chat page is attached (a stalled consumer is a
 *    real problem) and long when nothing is attached (that is a UI state, not a fault).
 *
 * The bottom line these tests must not loosen: no protocol record is ever dropped silently.
 */
class PiEventsBackpressureTest {

    private val record = mapOf<String, Any?>("type" to "message", "line" to "hello")

    private fun bytesOf(line: String): Long =
        PiEvents.sizeOf(mapOf<String, Any?>("type" to "message", "line" to line))

    @Before fun setUp() = TurnBusy.reset()

    @After fun tearDown() = TurnBusy.reset()

    // ── the bound is a lead buffer ─────────────────────────────────────────────────────

    @Test
    fun aQueueWithoutASessionSizedBudgetUsesTheFixedFallback() {
        val events = PiEvents()
        assertEquals(2048, events.limit)
        assertEquals(PiEventBudget.FALLBACK_RECORDS, events.limit)
        assertEquals(48L * 1024 * 1024, events.byteLimit)
        assertEquals(PiEventBudget.FALLBACK_BYTES, events.byteLimit)
    }

    @Test
    fun twoThousandAndFortyEightRecordsFitAndTheNextOneWaits() {
        // 2048 is the fallback lead (the floor of PiEventBudget); a session sizes it from the heap.
        val events = PiEvents()
        repeat(PiEventBudget.FALLBACK_RECORDS) { n ->
            assertTrue("record $n must fit", events.offer(mapOf<String, Any?>("type" to "message", "line" to "n$n")))
        }
        assertEquals(PiEventBudget.FALLBACK_RECORDS, events.size())
        assertTrue("2048 small records are far below the byte budget", events.bytes() < events.byteLimit)

        // The 2049th has to wait, and says which bound it hit.
        val offer = events.offer(record, waitMs = 200L)
        assertFalse(offer.queued)
        assertEquals(PiEvents.BLOCKED_RECORDS, offer.blocked)
        assertEquals(PiEventBudget.FALLBACK_RECORDS, offer.depth)
        assertTrue("it waited for room rather than refusing at once", offer.waitedMs >= 150L)
        assertEquals("nothing was dropped to make room", PiEventBudget.FALLBACK_RECORDS, events.size())
    }

    @Test
    fun theByteBudgetCanBindBeforeTheRecordCount() {
        // One record is 256 + 200*2 = 656 bytes, so a 1000-byte budget holds one of them.
        val events = PiEvents(1000, 1000)
        val line = "x".repeat(200)
        assertEquals(656L, bytesOf(line))

        assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to line)))
        assertEquals(656L, events.bytes())

        val blocked = events.offer(mapOf<String, Any?>("type" to "message", "line" to line), waitMs = 150L)
        assertFalse("the byte budget binds before the record count", blocked.queued)
        assertEquals(PiEvents.BLOCKED_BYTES, blocked.blocked)
        assertEquals("the depth is 1, the record cap is not the reason", 1, blocked.depth)
        assertEquals("and the bytes are reported", 656L, blocked.bytes)
        assertTrue(blocked.waitedMs >= 100L)

        // Draining gives the bytes back exactly, so the queue accepts the same record again.
        assertEquals(1, events.drain(10).size)
        assertEquals(0L, events.bytes())
        assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to line)))
        assertEquals(656L, events.bytes())
    }

    @Test
    fun bytesComeBackExactlyAsRecordsAreDrained() {
        val events = PiEvents()
        val small = "a".repeat(10)
        val large = "b".repeat(1_000)
        repeat(3) { assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to small))) }
        repeat(2) { assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to large))) }
        val total = 3 * bytesOf(small) + 2 * bytesOf(large)
        assertEquals(total, events.bytes())

        val first = events.drain(2)
        assertEquals(2, first.size)
        assertEquals(total - 2 * bytesOf(small), events.bytes())

        events.drain(100)
        assertEquals("an emptied queue holds no bytes", 0L, events.bytes())
        assertEquals(0, events.size())
    }

    // ── the wait: short with a listener, long without ─────────────────────────────────

    @Test
    fun aSlowConsumerGetsTheShortBudgetAndAnAbsentOneTheLongOne() {
        // A chat page is attached but slow: a backlog that lasts seconds is a real problem.
        assertEquals(20_000L, PiEventBackpressure.waitBudgetMs(hasSink = true))
        // Nobody is attached: waiting is the point, so the budget is minutes.
        assertEquals(10L * 60_000L, PiEventBackpressure.waitBudgetMs(hasSink = false))
        assertTrue(
            "a host nobody is looking at must be given much longer than a stalled consumer",
            PiEventBackpressure.waitBudgetMs(false) > 10 * PiEventBackpressure.waitBudgetMs(true),
        )
    }

    @Test
    fun theBudgetIsInjectedSoTheWaitIsTestable() {
        // The policy is a number, the mechanism takes it as a parameter: this is what lets the long
        // budget be exercised in milliseconds instead of ten minutes.
        val events = PiEvents(1, 1L)
        assertTrue(events.offer(record))

        // "no sink" budget, shortened to 250 ms: still a wait, still a reported failure.
        val offer = events.offer(record, waitMs = PiEventBackpressure.waitBudgetMs(false) / 2400)
        assertFalse(offer.queued)
        assertTrue(offer.waitedMs >= 200L)
        assertEquals(PiEvents.BLOCKED_RECORDS, offer.blocked)
    }

    @Test
    fun aDrainDuringTheWaitLetsTheSubmissionThrough() {
        val events = PiEvents(4, Long.MAX_VALUE)
        repeat(4) { n -> assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to "n$n"))) }
        val drained = AtomicReference<List<Map<String, Any?>>>()
        val drainer = Thread {
            Thread.sleep(80)
            drained.set(events.drain(2))
        }
        drainer.isDaemon = true
        drainer.start()

        val offer = events.offer(record, waitMs = 5_000L)
        assertTrue("a drain that makes room lets the waiting record in", offer.queued)
        assertTrue("it waited for that drain", offer.waitedMs >= 50L)
        assertTrue("and it did not wait the whole budget", offer.waitedMs < 4_000L)
        assertNull("nothing blocked it in the end", offer.blocked)
        assertEquals(2, drained.get().size)
        assertEquals("two left + the new one", 3, events.size())
    }

    @Test
    fun anInterruptIsAFailureNotASilentDrop() {
        val events = PiEvents(2, Long.MAX_VALUE)
        repeat(2) { assertTrue(events.offer(record)) }
        val done = CountDownLatch(1)
        val offer = AtomicReference<PiEvents.Offer>()
        val reader = Thread {
            offer.set(events.offer(record, waitMs = 10_000L))
            done.countDown()
        }
        reader.isDaemon = true
        reader.start()
        Thread.sleep(80)
        reader.interrupt()
        assertTrue("the waiter must give up when its thread is interrupted", done.await(5, TimeUnit.SECONDS))
        assertFalse("an interrupted submission is reported as not queued", offer.get().queued)
        assertEquals(PiEvents.INTERRUPTED, offer.get().blocked)
        assertEquals("nothing was dropped", 2, events.size())
    }

    // ── the queue is not a trash can ──────────────────────────────────────────────────

    @Test
    fun recordsSubmittedWhileNobodyDrainsAreKeptAndDeliveredLater() {
        // "No sink" at this level means "nobody is draining": the records must survive it.
        val events = PiEvents(8, Long.MAX_VALUE)
        repeat(5) { n ->
            assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to "n$n"), 50L).queued)
        }
        assertEquals("all five are still queued", 5, events.size())

        // A listener attaches (the equivalent of onListen scheduling a drain): the backlog comes out in
        // one pass, oldest first, and nothing is lost.
        val batch = events.drain(32)
        assertEquals(listOf("n0", "n1", "n2", "n3", "n4"), batch.map { it["line"] })
        assertEquals(0, events.size())
        assertEquals(0L, events.bytes())
    }

    @Test
    fun aStoppingSessionNeverParksTheReader() {
        // The exit record arrives *after* the stop: parking on it would delay the stop for the whole
        // budget, so a stopping session releases the waiters and stops waiting for good.
        //
        // This test caught a real defect (CI v33 #2): release() signalled the condition, but the wait
        // loop only re-checked "is there room?" and "has the clock run out?", so the woken thread
        // simply parked again for the rest of its budget. The loop now re-checks the release flag.
        val events = PiEvents(2, Long.MAX_VALUE)
        repeat(2) { assertTrue(events.offer(record)) }

        val parked = AtomicReference<PiEvents.Offer>()
        val done = CountDownLatch(1)
        val reader = Thread {
            parked.set(events.offer(record, waitMs = 60_000L))
            done.countDown()
        }
        reader.isDaemon = true
        reader.start()
        Thread.sleep(80)
        events.release()

        assertTrue("release must wake a parked reader", done.await(5, TimeUnit.SECONDS))
        assertFalse(parked.get().queued)
        assertEquals(PiEvents.RELEASED, parked.get().blocked)
        assertTrue("it did not wait its budget", parked.get().waitedMs < 5_000L)

        // Later submissions do not park either, and the backlog is still deliverable.
        assertFalse(events.offer(record, waitMs = 60_000L).queued)
        assertEquals(2, events.drain(10).size)

        // A new session may wait again.
        events.reopen()
        val offered = events.offer(record, waitMs = 100L)
        assertTrue("after reopen the queue accepts records again", offered.queued)
    }

    @Test
    fun releaseEndsTheWaitEvenWithTheLongNoSinkBudget() {
        // The exact shape of the defect: the longest budget (no sink attached) must not survive a
        // release. Signalling alone is not enough — the woken caller has to be told to stop waiting.
        val events = PiEvents(2, Long.MAX_VALUE)
        repeat(2) { assertTrue(events.offer(record)) }
        val parked = AtomicReference<PiEvents.Offer>()
        val done = CountDownLatch(1)
        val reader = Thread {
            parked.set(events.offer(record, waitMs = PiEventBackpressure.waitBudgetMs(hasSink = false)))
            done.countDown()
        }
        reader.isDaemon = true
        reader.start()
        Thread.sleep(50)
        events.release()

        assertTrue("a released wait must end at once, not after its budget", done.await(3, TimeUnit.SECONDS))
        assertEquals(PiEvents.RELEASED, parked.get().blocked)
        assertTrue("it did not wait the ten-minute budget", parked.get().waitedMs < 3_000L)
    }

    @Test
    fun aReleasedSessionStillQueuesWhileThereIsRoom() {
        // Releasing ends the *waiting*, not the accepting: the backlog must stay in order, so a record
        // still queues while there is room — and only a full queue answers at once with RELEASED.
        val events = PiEvents(2, Long.MAX_VALUE)
        events.release()
        assertTrue(events.offer(record))
        assertTrue("room left: the record still queues", events.offer(record, waitMs = 60_000L).queued)

        val started = System.nanoTime()
        val blocked = events.offer(record, waitMs = 60_000L)
        val elapsedMs = (System.nanoTime() - started) / 1_000_000L
        assertFalse(blocked.queued)
        assertEquals(PiEvents.RELEASED, blocked.blocked)
        assertTrue("a released session never waits its budget", elapsedMs < 2_000L)

        assertEquals("and the backlog is still deliverable", 2, events.drain(10).size)
    }

    @Test
    fun aSessionBudgetCanBeAppliedWithoutLosingTheBacklog() {
        // The budget is sized per session from the device's heap; applying it must never drop what is
        // already queued — only the caps move.
        val events = PiEvents(4, Long.MAX_VALUE)
        repeat(3) { n -> assertTrue(events.offer(mapOf<String, Any?>("type" to "message", "line" to "n$n"))) }

        events.configure(
            PiEventBudget.Limits(records = 2, bytes = 1_000L, maxMemory = 512L * 1024 * 1024, source = PiEventBudget.SOURCE_HEAP),
        )
        assertEquals(2, events.limit)
        assertEquals(1_000L, events.byteLimit)
        assertEquals("queued records are kept, not dropped", 3, events.size())

        // The new cap holds the reader back: the queue is already over it.
        val blocked = events.offer(record, waitMs = 100L)
        assertFalse(blocked.queued)
        assertEquals(PiEvents.BLOCKED_RECORDS, blocked.blocked)

        // Draining brings it back under the cap, and a bigger budget opens it again.
        assertEquals(3, events.drain(10).size)
        events.configure(
            PiEventBudget.Limits(records = 8, bytes = 10_000L, maxMemory = 1024L * 1024 * 1024, source = PiEventBudget.SOURCE_HEAP),
        )
        assertEquals(8, events.limit)
        assertTrue(events.offer(record, waitMs = 100L).queued)
    }

    @Test
    fun theNonBlockingOfferStillSaysNoRatherThanWaiting() {
        val events = PiEvents(2, Long.MAX_VALUE)
        repeat(2) { assertTrue(events.offer(record)) }
        val started = System.nanoTime()
        assertFalse(events.offer(record))
        val elapsedMs = (System.nanoTime() - started) / 1_000_000L
        assertTrue("the non-blocking call must not wait", elapsedMs < 100L)
        assertEquals(2, events.size())
    }

    @Test
    fun aRecordIsChargedTheSameOnTheWayInAndOut() {
        val line = "é".repeat(500)
        val one = mapOf<String, Any?>("type" to "message", "line" to line)
        assertEquals("sizeOf is a pure function of the record", PiEvents.sizeOf(one), PiEvents.sizeOf(one))
        assertEquals(PiEvents.RECORD_OVERHEAD_BYTES + 1_000L, PiEvents.sizeOf(one))
        val events = PiEvents()
        events.offer(one)
        assertEquals(PiEvents.sizeOf(one), events.bytes())
        events.drain(1)
        assertEquals(0L, events.bytes())
    }

    @Test
    fun theQueueDoesNotTouchTheTurnCounter() {
        // The queue and the busy accounting are separate concerns: a backup must not make the app
        // report a turn in flight (that would refuse switches for the wrong reason), and a settle that
        // arrives through the queue must still be accounted for by TurnAccounting — which the plugin
        // does before offering, so the counter never waits on the queue.
        val events = PiEvents(2, Long.MAX_VALUE)
        repeat(2) { assertTrue(events.offer(record)) }
        assertFalse(events.offer(record, waitMs = 50L).queued)
        assertFalse("queue pressure is not a turn", TurnBusy.busy)

        TurnAccounting.onTurnCall(EngineMode.PI, "t1", active = true)
        assertTrue(TurnBusy.busyIn(EngineMode.PI))
        TurnAccounting.onRecord(EngineMode.PI, TurnAccounting.SETTLED_RECORD)
        assertFalse("a settle is accounted even while the queue is backed up", TurnBusy.busy)
    }
}
