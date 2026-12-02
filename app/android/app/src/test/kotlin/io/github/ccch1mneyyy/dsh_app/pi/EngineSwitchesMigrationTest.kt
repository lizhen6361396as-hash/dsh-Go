package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationPolicy
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineSwitches
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.PiModeAvailability
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The one-way migration from v29's exclusive mode to v30's two switches.
 *
 * Still worth pinning after the Pi engine's removal: the switches are what an upgraded phone *stored*,
 * and `piOn`/`policy`/`mode` are still read and projected so that file keeps its meaning. The words
 * below describe the store, not a capability — nothing can run Pi any more (see `ModeStore`).
 *
 * This is the only place where getting it wrong is silent and expensive: an upgrade that turns on the
 * wrong engine starts a process the person never asked for (or, worse, hides the one they use every
 * day). The matrix is small enough to pin completely, and it is pure — no `Context`, no preferences.
 */
class EngineSwitchesMigrationTest {

    @Test
    fun theOldPiModeBecomesPiOnly() {
        val migrated = EngineSwitches.migrate(legacyMode = "pi", dshOn = null, piOn = null)
        assertFalse("a v29 Pi app must not come back with DSH on", migrated.dshOn)
        assertTrue("a v29 Pi app must come back with Pi on", migrated.piOn)
        assertFalse("delegation needs both switches", migrated.delegateAvailable)
        assertEquals(EngineMode.PI, migrated.mode)
        assertEquals(DelegationPolicy.INDEPENDENT, migrated.policy)
    }

    @Test
    fun theOldDshModeBecomesDshOnly() {
        val migrated = EngineSwitches.migrate(legacyMode = "dsh", dshOn = null, piOn = null)
        assertTrue("a v29 DSH app must come back with DSH on", migrated.dshOn)
        assertFalse("a v29 DSH app must not start Pi behind their back", migrated.piOn)
        assertFalse(migrated.delegateAvailable)
        assertEquals(EngineMode.DSH, migrated.mode)
    }

    @Test
    fun aMissingModeIsDshOnly() {
        val migrated = EngineSwitches.migrate(legacyMode = null, dshOn = null, piOn = null)
        assertEquals(EngineSwitches(true, false), migrated)
        assertEquals(EngineMode.DSH, migrated.mode)
        assertEquals(DelegationPolicy.INDEPENDENT, migrated.policy)
    }

    @Test
    fun anUnreadableModeIsNotTrusted() {
        // "independent" was never a mode; anything this app cannot parse falls back to v4 behaviour.
        val migrated = EngineSwitches.migrate(legacyMode = "cooperative", dshOn = null, piOn = null)
        assertEquals(EngineSwitches(true, false), migrated)
    }

    @Test
    fun theNewKeysWinOverTheOldProjection() {
        // A v30 tree writes both: `mode` is the projection, so the explicit switches must decide.
        val both = EngineSwitches.migrate(legacyMode = "dsh", dshOn = true, piOn = true)
        assertTrue(both.dshOn)
        assertTrue(both.piOn)
        assertTrue("both on is what makes delegation available", both.delegateAvailable)
        assertEquals(DelegationPolicy.COOPERATIVE, both.policy)
        assertEquals(EngineMode.PI, both.mode)

        val piOnly = EngineSwitches.migrate(legacyMode = "dsh", dshOn = false, piOn = true)
        assertFalse(piOnly.dshOn)
        assertTrue(piOnly.piOn)
        assertFalse(piOnly.delegateAvailable)
    }

    @Test
    fun oneNewKeyIsEnoughAndTheOtherKeepsItsDefault() {
        val dshWritten = EngineSwitches.migrate(legacyMode = "pi", dshOn = true, piOn = null)
        assertTrue(dshWritten.dshOn)
        assertFalse("an absent Pi key is off, not 'whatever the old mode said'", dshWritten.piOn)

        val piWritten = EngineSwitches.migrate(legacyMode = "dsh", dshOn = null, piOn = true)
        assertTrue("an absent DSH key keeps the v4 default", piWritten.dshOn)
        assertTrue(piWritten.piOn)
    }

    @Test
    fun sinceSurvivesTheMigration() {
        val migrated = EngineSwitches.migrate(legacyMode = "pi", dshOn = null, piOn = null, sinceMs = 42L)
        assertEquals(42L, migrated.sinceMs)
    }

    @Test
    fun movingOneSwitchNeverTouchesTheOther() {
        val both = EngineSwitches(dshOn = true, piOn = true, sinceMs = 1L)
        val piOff = both.with(EngineMode.PI, false, nowMs = 2L)
        assertTrue("turning Pi off must leave the engine switch alone", piOff.dshOn)
        assertFalse(piOff.piOn)
        assertEquals(2L, piOff.sinceMs)

        val dshOff = both.with(EngineMode.DSH, false, nowMs = 3L)
        assertFalse(dshOff.dshOn)
        assertTrue("turning the engine off must leave the Pi switch alone", dshOff.piOn)
    }

    @Test
    fun pausingPiDoesNotEnableDshOnAPiOnlyInstall() {
        val legacy = EngineSwitches.migrate(legacyMode = "pi", dshOn = null, piOn = null)
        val explicit = EngineSwitches.migrate(legacyMode = "dsh", dshOn = false, piOn = true)
        for (saved in listOf(legacy, explicit)) {
            assertTrue(PiModeAvailability.keepsOriginalSwitches(saved))
            val effective = PiModeAvailability.effectiveSwitches(saved)
            assertFalse(effective.dshOn)
            assertFalse(effective.piOn)
            assertEquals(EngineMode.DSH, effective.mode)
        }
    }

    @Test
    fun temporaryDshToggleKeepsOriginalPiSwitches() {
        val saved = EngineSwitches(dshOn = false, piOn = true, sinceMs = 19L)
        val effective = PiModeAvailability.effectiveSwitches(saved, dshOverride = true, overrideSinceMs = 20L)
        assertEquals(EngineSwitches(dshOn = true, piOn = false, sinceMs = 20L), effective)
        assertEquals(EngineSwitches(dshOn = false, piOn = true, sinceMs = 19L), saved)
        assertEquals(EngineMode.PI, saved.mode)
        val stopped = PiModeAvailability.effectiveSwitches(saved, dshOverride = false, overrideSinceMs = 21L)
        assertEquals(EngineSwitches(dshOn = false, piOn = false, sinceMs = 21L), stopped)
    }

    @Test
    fun bothOffIsAValidState() {
        val off = EngineSwitches(dshOn = false, piOn = false)
        assertFalse(off.delegateAvailable)
        assertFalse(off.isOn(EngineMode.DSH))
        assertFalse(off.isOn(EngineMode.PI))
        // The projection has to answer something; "no engine owns the chat" projects to DSH, which is
        // what an older build did when nothing was running.
        assertEquals(EngineMode.DSH, off.mode)
    }
}
