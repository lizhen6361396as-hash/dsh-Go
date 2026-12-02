package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/**
 * The cooperative half of process ownership.
 *
 * The engine's cleanup decides "this process is mine" from a broad rule: a proot child carrying
 * `--rootfs=<rootfs>`, or anything whose cwd/argv lies inside the rootfs, plus every descendant.
 * That rule is right for the engine's own children and wrong for one case: a host the app
 * deliberately runs inside the same rootfs — the agy ACP session. Killing it on every engine
 * start/stop/reset makes the feature impossible; exempting everything would make the cleanup useless.
 *
 * So the exemption is **cooperative** and as narrow as the identity it describes:
 *
 *  - it exists only while the record exists, is readable in full, and matches the *current*
 *    app/runtime fingerprint — an APK upgrade, a runtime upgrade or a reset invalidates it, and
 *    the engine's normal cleanup applies again;
 *  - it covers exactly one identity: the recorded pid **and** its kernel start time (a reused PID
 *    is not exempt), and only that process's descendants — a host's own children are its own;
 *  - it is written by the side that started the host (`agy.AgyAcpRecord`) and read read-only by the
 *    engine. The engine never invents an exemption, never adopts the host, and never writes the record.
 *
 * Everything else — the engine's own proot child, a stale engine process, any other `--rootfs`
 * child — is owned exactly as before. `RuntimeProcessOwnership.owned` takes the map this object
 * produces as an optional argument whose default is empty, so the engine's behaviour without a
 * record is byte-for-byte the old behaviour.
 */
object CooperativeOwnership {
    /** pid → kernel start time. Empty means "no exemption": the engine's cleanup is unchanged. */
    fun exemptions(record: HostRecord?, currentFingerprint: String): Map<Int, String> {
        if (record == null) return emptyMap()
        if (!record.identity.valid) return emptyMap()
        if (!RuntimeFingerprint.matches(record.fingerprint, currentFingerprint)) return emptyMap()
        return mapOf(record.identity.pid to record.identity.startTime)
    }

    /** True only when the record and the live identity describe the same process in this build. */
    fun exempt(record: HostRecord?, currentFingerprint: String, observed: HostIdentity?): Boolean {
        if (record == null || observed == null) return false
        if (!RuntimeFingerprint.matches(record.fingerprint, currentFingerprint)) return false
        return observed.sameAs(record.identity)
    }

    /** Why an exemption is not in force; null when it is. Diagnostics only. */
    fun reason(record: HostRecord?, currentFingerprint: String): String? = when {
        record == null -> "no-record"
        !record.identity.valid -> "invalid-identity"
        !RuntimeFingerprint.matches(record.fingerprint, currentFingerprint) -> "fingerprint-changed"
        else -> null
    }
}
