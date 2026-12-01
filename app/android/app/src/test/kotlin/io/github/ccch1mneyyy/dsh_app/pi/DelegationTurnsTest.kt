package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationTurns
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * Turn tokens are keyed by **(engine, turn)**.
 *
 * Both chats can have a turn open at the same time, and the two chats name their turns
 * independently — the same string in both is a coincidence, not the same turn. A delegation in one
 * direction must therefore never find (or claim) the other direction's turn: that would let the Pi
 * chat's tool server spend the DSH chat's open turn.
 */
class DelegationTurnsTest {

    @Before fun setUp() = DelegationTurns.reset()

    @After fun tearDown() = DelegationTurns.reset()

    @Test
    fun eachEngineOpensItsOwnTurn() {
        assertTrue(DelegationTurns.begin(EngineMode.DSH, "t-dsh", 1L))
        assertTrue(DelegationTurns.begin(EngineMode.PI, "t-pi", 2L))
        assertEquals("t-dsh", DelegationTurns.openFor(EngineMode.DSH))
        assertEquals("t-pi", DelegationTurns.openFor(EngineMode.PI))
        assertEquals(setOf("t-dsh"), DelegationTurns.openTurns(EngineMode.DSH))
        assertEquals(setOf("t-pi"), DelegationTurns.openTurns(EngineMode.PI))
    }

    @Test
    fun theSameNameInBothEnginesIsTwoTurns() {
        assertTrue(DelegationTurns.begin(EngineMode.DSH, "t1", 1L))
        assertTrue("the Pi chat may reuse a turn name: the engine is part of the key",
            DelegationTurns.begin(EngineMode.PI, "t1", 2L))
        assertEquals(2, DelegationTurns.activeKeys().size)
        DelegationTurns.end(EngineMode.DSH, "t1")
        assertFalse(DelegationTurns.isOpen(EngineMode.DSH, "t1"))
        assertTrue("closing the DSH turn must not close the Pi one", DelegationTurns.isOpen(EngineMode.PI, "t1"))
    }

    @Test
    fun openTurnForOneEngineDoesNotSeeTheOther() {
        DelegationTurns.begin(EngineMode.PI, "only-pi", 1L)
        assertNull("the DSH chat has no open turn here", DelegationTurns.openFor(EngineMode.DSH))
        assertEquals("only-pi", DelegationTurns.openFor(EngineMode.PI))
    }

    @Test
    fun theOpenTurnIsTheNewestOneNotAnArbitraryOne() {
        // ConcurrentHashMap has no order: an arbitrary pick made a delegation name the wrong turn.
        DelegationTurns.begin(EngineMode.PI, "older", 10L)
        DelegationTurns.begin(EngineMode.PI, "newer", 20L)
        assertEquals("newer", DelegationTurns.openFor(EngineMode.PI))
        // Deterministic even when two turns share a timestamp (tie broken by token, not by hashing).
        DelegationTurns.reset()
        DelegationTurns.begin(EngineMode.PI, "b", 5L)
        DelegationTurns.begin(EngineMode.PI, "a", 5L)
        val first = DelegationTurns.openFor(EngineMode.PI)
        DelegationTurns.reset()
        DelegationTurns.begin(EngineMode.PI, "a", 5L)
        DelegationTurns.begin(EngineMode.PI, "b", 5L)
        assertEquals("the same answer whatever the insertion order", first, DelegationTurns.openFor(EngineMode.PI))
    }

    @Test
    fun bothTurnsOfOneChatStayAddressable() {
        DelegationTurns.begin(EngineMode.DSH, "older", 1L)
        DelegationTurns.begin(EngineMode.DSH, "newer", 2L)
        assertEquals(setOf("older", "newer"), DelegationTurns.openTurns(EngineMode.DSH))
        assertTrue("the older turn is still open, so it may still delegate",
            DelegationTurns.isOpen(EngineMode.DSH, "older"))
        assertTrue(DelegationTurns.claim(EngineMode.DSH, "older"))
        assertTrue(DelegationTurns.claim(EngineMode.DSH, "newer"))
    }

    @Test
    fun aTurnCanOnlyBeClaimedOnce() {
        DelegationTurns.begin(EngineMode.DSH, "t", 1L)
        assertTrue(DelegationTurns.claim(EngineMode.DSH, "t"))
        assertTrue(DelegationTurns.busy(EngineMode.DSH, "t"))
        assertFalse("one delegation per turn", DelegationTurns.claim(EngineMode.DSH, "t"))
        assertFalse("the other engine never claimed anything", DelegationTurns.busy(EngineMode.PI, "t"))
        DelegationTurns.release(EngineMode.DSH, "t")
        assertFalse(DelegationTurns.busy(EngineMode.DSH, "t"))
        assertTrue("a released turn can delegate again", DelegationTurns.claim(EngineMode.DSH, "t"))
    }

    @Test
    fun anUnknownTurnCannotBeClaimed() {
        assertFalse(DelegationTurns.claim(EngineMode.DSH, "never-opened"))
        assertFalse(DelegationTurns.claim(EngineMode.DSH, null))
        assertFalse(DelegationTurns.claim(EngineMode.DSH, ""))
    }

    @Test
    fun aMalformedTurnIsRefused() {
        assertFalse(DelegationTurns.begin(EngineMode.DSH, null, 1L))
        assertFalse(DelegationTurns.begin(EngineMode.DSH, "", 1L))
        assertFalse(DelegationTurns.begin(EngineMode.DSH, "a".repeat(DelegationTurns.MAX_TURN_LENGTH + 1), 1L))
        assertFalse(DelegationTurns.begin(EngineMode.DSH, "has space", 1L))
        assertTrue(DelegationTurns.begin(EngineMode.DSH, "a".repeat(DelegationTurns.MAX_TURN_LENGTH), 1L))
    }

    @Test
    fun aTurnCannotBeOpenedTwice() {
        assertTrue(DelegationTurns.begin(EngineMode.PI, "t", 1L))
        assertFalse(DelegationTurns.begin(EngineMode.PI, "t", 2L))
        DelegationTurns.end(EngineMode.PI, "t")
        assertTrue(DelegationTurns.begin(EngineMode.PI, "t", 3L))
    }
}
