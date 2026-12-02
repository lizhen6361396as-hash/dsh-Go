package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import android.content.SharedPreferences
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineSwitches
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.ModeState
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.PiModeAvailability

/**
 * Where the person's two engine switches live: one app-private preference, written with `commit()`.
 *
 * It has to be durable *before* anything is stopped, so a crash in the middle of a switch leaves the
 * app with the switches the person asked for, not with a half-applied one. Both sides are stored
 * separately (`dsh_on`, `pi_on`) because they are independent: the default is "DSH on, Pi off",
 * which is what every earlier build did, so an app that never chose keeps v4 behaviour.
 *
 * **One-way migration.** A v29 tree stored a single exclusive `mode`. [EngineSwitches.migrate] reads
 * it once: `mode == "pi"` comes back as Pi only, anything else as DSH only.
 *
 * **Rollback projection.** The old keys are still *written* on every change (`mode` = the Pi switch,
 * `policy` = both switches) so a build from before v30 — or a downgrade — reads a state that matches
 * what is actually running. `previous` is only ever *read*: it belonged to the switch transaction
 * that no longer exists.
 */
object ModeStore {
    private const val PREFS = "dsh-app-mode"

    /** v30: one key per engine, independent of each other. */
    private const val K_DSH_ON = "dsh_on"
    private const val K_PI_ON = "pi_on"

    /** v29 and earlier: projected on write, migrated on read. */
    private const val K_MODE = "mode"
    private const val K_POLICY = "policy"
    private const val K_PREVIOUS = "previous"

    private const val K_SINCE = "since"

    // DSH switch changes while Pi is paused. This leaves the saved Pi/DSH pair
    // and its legacy projection available when Pi is re-enabled.
    private const val K_DSH_WHILE_PI_DISABLED = "dsh_on_while_pi_disabled"
    private const val K_SINCE_WHILE_PI_DISABLED = "since_while_pi_disabled"

    fun read(context: Context): ModeState {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        val switches = readSaved(prefs)
        val dshOverride = if (prefs.contains(K_DSH_WHILE_PI_DISABLED)) {
            prefs.getBoolean(K_DSH_WHILE_PI_DISABLED, true)
        } else {
            null
        }
        return ModeState(
            PiModeAvailability.effectiveSwitches(switches, dshOverride, prefs.getLong(K_SINCE_WHILE_PI_DISABLED, 0L)),
            EngineMode.parse(prefs.getString(K_PREVIOUS, null)),
        )
    }

    private fun readSaved(prefs: SharedPreferences): EngineSwitches =
        EngineSwitches.migrate(
            legacyMode = prefs.getString(K_MODE, null),
            dshOn = if (prefs.contains(K_DSH_ON)) prefs.getBoolean(K_DSH_ON, true) else null,
            piOn = if (prefs.contains(K_PI_ON)) prefs.getBoolean(K_PI_ON, false) else null,
            sinceMs = prefs.getLong(K_SINCE, 0L),
        )

    /** false when the write could not be made durable: the caller must not act on it. */
    fun write(context: Context, switches: EngineSwitches): Boolean {
        val prefs = context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        return runCatching {
            if (PiModeAvailability.keepsOriginalSwitches(readSaved(prefs))) {
                return@runCatching prefs.edit()
                    .putBoolean(K_DSH_WHILE_PI_DISABLED, switches.dshOn)
                    .putLong(K_SINCE_WHILE_PI_DISABLED, switches.sinceMs)
                    .commit()
            }
            prefs.edit()
                .putBoolean(K_DSH_ON, switches.dshOn)
                .putBoolean(K_PI_ON, switches.piOn)
                // The projection, so an older build reads the truth instead of a stale exclusive mode.
                .putString(K_MODE, switches.mode.wire)
                .putString(K_POLICY, switches.policy.wire)
                .putLong(K_SINCE, switches.sinceMs)
                .commit()
        }.getOrDefault(false)
    }
}
