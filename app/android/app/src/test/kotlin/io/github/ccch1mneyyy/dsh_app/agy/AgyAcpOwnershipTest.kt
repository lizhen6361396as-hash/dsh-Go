package io.github.ccch1mneyyy.dsh_app.agy

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * One session, one owner, and only while the app is on screen.
 *
 * These are the rules that keep a second Flutter entry (a background/companion engine) from
 * quietly acting on — or approving — the turn the person is looking at, and that make an approval
 * issued while the app was away impossible.
 */
class AgyAcpOwnershipTest {
    private val chat = Any()
    private val background = Any()

    @Test
    fun `the first subscriber owns the session and a later one does not`() {
        val access = AgyAcpOwnership()
        assertTrue(access.claim(chat))
        assertTrue(access.isOwner(chat))
        assertFalse(access.isOwner(background))
        // A later entry cannot take the session over.
        assertFalse(access.claim(background))
        assertTrue(access.isOwner(chat))
    }

    @Test
    fun `releasing the owner leaves nobody able to act`() {
        val access = AgyAcpOwnership()
        access.claim(chat)
        access.release(chat)
        assertFalse(access.hasOwner())
        assertFalse(access.isOwner(chat))
        assertFalse(access.canAct(chat))
        assertFalse(access.canApprove(chat))
        // The next entry to attach may own it; nothing was inherited on the way.
        assertTrue(access.claim(background))
        assertFalse(access.canApprove(background))
    }

    @Test
    fun `the visible entry takes the session from a background one`() {
        val access = AgyAcpOwnership()
        // A headless entry attached first.
        assertTrue(access.claim(background))
        // While nothing is on screen it keeps it: a background claim never steals it silently.
        assertFalse(access.claim(chat))
        assertTrue(access.isOwner(background))
        // The app comes to the foreground and the visible entry claims: it owns from then on.
        access.setForeground(true)
        assertTrue(access.claim(chat))
        assertTrue(access.isOwner(chat))
        assertFalse(access.canAct(background))
        // A background claim after that changes nothing.
        access.setForeground(false)
        assertFalse(access.claim(background))
        assertTrue(access.isOwner(chat))
    }

    @Test
    fun `an unrelated entry releasing changes nothing`() {
        val access = AgyAcpOwnership()
        access.claim(chat)
        access.setForeground(true)
        access.release(background)
        assertTrue(access.isOwner(chat))
        assertTrue(access.canApprove(chat))
    }

    @Test
    fun `approval needs both ownership and the foreground`() {
        val access = AgyAcpOwnership()
        access.claim(chat)
        // Owner, but not on screen: no approval.
        assertFalse(access.canApprove(chat))
        assertTrue(access.setForeground(true))
        assertTrue(access.canApprove(chat))
        assertFalse(access.canApprove(background))
        // Off screen again: the same request can no longer be approved.
        assertTrue(access.setForeground(false))
        assertFalse(access.canApprove(chat))
        // Acting on the turn is ownership only: cancel does not need a visible sheet.
        assertTrue(access.canAct(chat))
        assertFalse(access.canAct(background))
    }

    @Test
    fun `setForeground reports only real changes`() {
        val access = AgyAcpOwnership()
        assertTrue(access.setForeground(true))
        assertFalse(access.setForeground(true))
        assertTrue(access.setForeground(false))
        assertFalse(access.inForeground())
    }
}
