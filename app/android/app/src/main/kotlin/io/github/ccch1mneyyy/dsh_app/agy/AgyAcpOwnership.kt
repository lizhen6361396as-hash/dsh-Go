package io.github.ccch1mneyyy.dsh_app.agy

/**
 * Who may talk to the one session, and when.
 *
 * The app can host more than one Flutter entry (the activity's engine, a background/companion
 * entry): each attaches its own [AgyAcpPlugin] instance to the same process. Exactly one of them is
 * the **owner** of the session's events and of the right to act on it; the others can still read
 * `status`/`caps`, and nothing they do can stop the process or answer its permissions.
 *
 * Two independent conditions guard an approval, because either one alone is not enough:
 *
 *  - **ownership**: the answer must come from the entry that owns the subscription — a background
 *    entry that merely happens to be attached must never approve the visible chat's permission;
 *  - **foreground**: the app must be on screen. A permission sheet nobody can see is not a prompt,
 *    and an approval that arrives after the app went away is stale by definition.
 *
 * Ownership is first-come and sticky: the first entry that subscribes keeps it until it releases it
 * (or the app exits). A later entry cannot take it over, so a background engine attaching while the
 * chat is open cannot steal the turn.
 */
class AgyAcpOwnership {
    @Volatile
    private var owner: Any? = null

    @Volatile
    private var foreground = false

    /**
     * First subscriber becomes the owner.
     *
     * A later entry gets the session only in one case: the app is on screen, which means this claim
     * comes from the entry the person is actually looking at. A background entry that attached
     * first therefore loses to the visible one instead of silently keeping the turn, and a
     * background entry can never take the session from the visible one.
     */
    @Synchronized
    fun claim(token: Any): Boolean {
        val current = owner
        if (current === token) return true
        if (current == null || foreground) {
            owner = token
            return true
        }
        return false
    }

    /** The owner going away leaves no owner: nobody inherits the right to approve. */
    @Synchronized
    fun release(token: Any) {
        if (owner === token) owner = null
    }

    fun isOwner(token: Any?): Boolean = token != null && owner === token

    fun hasOwner(): Boolean = owner != null

    /**
     * True when the value changed.
     *
     * Leaving the foreground retires **nothing** here or in the host: [canApprove] is what refuses a
     * background approval, and a session's approvals keep their ids and deadlines until the session
     * itself is retired. Dropping them on a background trip only made a returning person's request
     * unanswerable while the agent kept waiting for it.
     */
    @Synchronized
    fun setForeground(value: Boolean): Boolean {
        val changed = foreground != value
        foreground = value
        return changed
    }

    fun inForeground(): Boolean = foreground

    /** The one gate for an approval: owner *and* on screen. */
    fun canApprove(token: Any?): Boolean = isOwner(token) && foreground

    /** The one gate for acting on the turn (prompt, session open, resume, cancel, stop). */
    fun canAct(token: Any?): Boolean = isOwner(token)
}
