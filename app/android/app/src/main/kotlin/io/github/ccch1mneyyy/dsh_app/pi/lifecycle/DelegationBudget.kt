package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * One delegation's time and size budget, shared by both ends.
 *
 * The defect this replaces: the app's child timeout (600 s) could outlive the master's MCP call
 * timeout, so the master gave up while the app kept a child running — an orphan plus a stuck busy
 * flag. The budget is now **one number with an upper bound**, and the caller's value is clamped:
 *
 *  - [MAX_DELEGATION_MS] is the ceiling the app will ever honour, whatever a caller asks for;
 *  - [RESERVE_MS] is held back so the app can stop a child and answer before the master's own
 *    deadline expires (the master must never see a timeout while the child is still alive);
 *  - the prompt and the answer each have a bound, and the answer's bound is reserved out of the
 *    same record buffer the prompt is read into, so a long answer cannot overflow the channel.
 */
object DelegationBudget {
    /** The longest a single delegation may run, in any direction. */
    const val MAX_DELEGATION_MS = 180_000L

    /** Anything shorter is treated as the floor, not as "no timeout". */
    const val MIN_DELEGATION_MS = 1_000L

    /** Held back from the master's timeout so the app can clean up and answer in time. */
    const val RESERVE_MS = 5_000L

    const val MAX_PROMPT_BYTES = 256 * 1024
    const val MAX_ANSWER_BYTES = 256 * 1024

    /** The one place a requested timeout becomes the timeout actually used. */
    fun clamp(requestedMs: Long): Long = when {
        requestedMs <= 0L -> MAX_DELEGATION_MS
        requestedMs < MIN_DELEGATION_MS -> MIN_DELEGATION_MS
        requestedMs > MAX_DELEGATION_MS -> MAX_DELEGATION_MS
        else -> requestedMs
    }

    /**
     * What the app may spend when the master's own timeout is [masterTimeoutMs]: clamped, minus the
     * reserve, never below the floor.
     */
    fun budgetFor(masterTimeoutMs: Long): Long =
        (clamp(masterTimeoutMs) - RESERVE_MS).coerceAtLeast(MIN_DELEGATION_MS)

    /** The deadline for a delegation that started at [startedAtMs]. */
    fun deadline(startedAtMs: Long, budgetMs: Long): Long = startedAtMs + clamp(budgetMs)

    fun promptFits(bytes: Int): Boolean = bytes in 1..MAX_PROMPT_BYTES

    fun answerFits(bytes: Int): Boolean = bytes in 0..MAX_ANSWER_BYTES

    /** Why a request is refused before anything is spawned; null when it fits. */
    fun promptRefusal(bytes: Int): String? = when {
        bytes <= 0 -> "delegate_prompt_missing"
        bytes > MAX_PROMPT_BYTES -> "delegate_prompt_too_long"
        else -> null
    }
}
