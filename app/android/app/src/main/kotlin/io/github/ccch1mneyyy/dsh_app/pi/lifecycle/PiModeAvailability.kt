package io.github.ccch1mneyyy.dsh_app.pi.lifecycle

/** Fixed for this build; must agree with Flutter's piModeAvailableProvider. */
object PiModeAvailability {
    const val ENABLED = false

    /** Only old Pi-on installations need separate DSH writes during the pause. */
    fun keepsOriginalSwitches(saved: EngineSwitches): Boolean = !ENABLED && saved.piOn

    fun effectiveSwitches(
        saved: EngineSwitches,
        dshOverride: Boolean? = null,
        overrideSinceMs: Long = 0L,
    ): EngineSwitches {
        if (!keepsOriginalSwitches(saved)) return saved
        return saved.copy(
            dshOn = dshOverride ?: saved.dshOn,
            piOn = false,
            sinceMs = if (dshOverride != null) overrideSinceMs else saved.sinceMs,
        )
    }
}
