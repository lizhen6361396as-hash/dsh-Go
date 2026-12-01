package io.github.ccch1mneyyy.dsh_app.agy

/**
 * The channel names and the stable codes of the ACP seam.
 *
 * The Flutter side speaks to [AgyAcpHost] through one MethodChannel and follows it through one
 * EventChannel. Records never cross the channel: only typed operations, typed events and these
 * codes do. The ACP itself (framing, methods, permission options) belongs to
 * `io.github.ccch1mneyyy.dsh_app.agy.acp.AgyAcpClient`.
 */
object AgyAcpChannel {
    const val METHODS = "dsh/agy_acp"
    const val EVENTS = "dsh/agy_acp/events"
}

/**
 * Stable refusal codes. They are the app's own vocabulary: a protocol failure is mapped onto one
 * of these with a safe, generic message, never with a raw wire detail.
 */
object AgyAcpCodes {
    const val PROTOCOL_UNAVAILABLE = "agy_protocol_unavailable"
    const val BUSY = "agy_busy"
    const val STARTING = "agy_starting"
    const val NOT_RUNNING = "agy_not_running"
    const val START_FAILED = "agy_start_failed"
    const val IDENTITY_UNKNOWN = "agy_identity_unknown"
    const val ROOTFS_UNAVAILABLE = "agy_rootfs_unavailable"
    const val AGENT_NOT_INSTALLED = "agy_not_installed"
    const val PROGRAM_MISMATCH = "agy_program_mismatch"
    const val EVENT_OVERFLOW = "agy_event_overflow"
    const val PERMISSION_STALE = "agy_permission_stale"
    const val PERMISSION_ALWAYS_REFUSED = "agy_permission_always_refused"
    const val PERMISSION_UNKNOWN_OPTION = "agy_permission_unknown_option"
    const val INVALID_ARGUMENT = "agy_invalid_argument"

    /**
     * `session/set_config_option` (the model picker included) was answered with an error by the
     * agent. The session is untouched: the previous value still applies and any running turn keeps
     * running, so the page reports this next to the picker and never as an engine fault.
     */
    const val CONFIG_REJECTED = "agy_config_rejected"

    /**
     * The session did not advertise the option, or not with this value. Nothing was written —
     * this app never sends a config id or a value the live session did not list.
     */
    const val CONFIG_UNAVAILABLE = "agy_config_unavailable"

    /** The person's session has already been replaced: that selection belongs to another session. */
    const val CONFIG_STALE = "agy_config_stale"

    /** The capability exists in ACP but this build does not offer it yet (e.g. resume). */
    const val UNSUPPORTED_CAPABILITY = "agy_unsupported_capability"

    /** Another Flutter entry owns this session: it may read status, but not act or approve. */
    const val NOT_OWNER = "agy_not_owner"

    /** The app is not on screen: a prompt nobody can see cannot be approved. */
    const val NOT_FOREGROUND = "agy_not_foreground"

    /** Transport/protocol/state/timeout/refusal, each mapped to one generic message. */
    const val REJECTED = "agy_rejected"
    const val TRANSPORT = "agy_transport"
    const val PROTOCOL = "agy_protocol"
    const val STATE = "agy_state"
    const val TIMEOUT = "agy_timeout"
    const val FAULT = "agy_fault"
}

/** One state value, as `status` reports it and as `state` events carry it. */
object AgyAcpState {
    const val STOPPED = "stopped"
    const val STARTING = "starting"
    const val RUNNING = "running"
    const val STOPPING = "stopping"

    /**
     * The child exited **by itself** (not through `stop`): the page must say so instead of
     * pretending the session is merely offline. `status.exitCode` carries how it went.
     */
    const val FAILED = "failed"

    /**
     * The turn values `status.turn` and a `turn` event carry.
     *
     * A turn is not the process and not the session: `running` may hold a turn that timed out and
     * is still generating, so the page reads these instead of inferring one from the other.
     */
    const val TURN_IDLE = "idle"
    const val TURN_PROMPTING = "prompting"
    const val TURN_CANCELLING = "cancelling"
    const val TURN_STUCK = "stuck"
}
