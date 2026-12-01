package io.github.ccch1mneyyy.dsh_app.phone.a11y

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The 悬浮条 settings: defaults and the 30–100 % range (the overlay applies whatever this gives). */
class OverlayPrefsTest {
    @Test fun defaultsKeepTheIslandAsLeftAndFadeTheBallTo70Percent() {
        // 闲置时自动收起 is off unless the person turns it on: the island folds into the ball only by hand.
        // The two preferences that went with the removed 屏幕四边炫光/系统岛 toggles are gone from
        // OverlayPrefs too, so this pins what the overlay still stores.
        val p = OverlayPrefs()
        assertEquals(0.7f, p.idleOpacity)
        assertFalse(p.autoFold)
        assertEquals(mapOf("idleOpacity" to 0.7f.toDouble(), "autoCollapse" to false), p.toMap())
        assertTrue(p.copy(autoFold = true).toMap()["autoCollapse"] as Boolean)
        assertEquals(1f, p.copy(idleOpacity = 1f).toMap()["idleOpacity"] as Double)
    }

    @Test fun opacityStaysWithin30And100Percent() {
        assertEquals(0.3f, OverlayPrefs.clampOpacity(0.05f))
        assertEquals(1f, OverlayPrefs.clampOpacity(1.4f))
        assertEquals(0.55f, OverlayPrefs.clampOpacity(0.55f))
        // Whole percents.
        assertEquals(0.67f, OverlayPrefs.clampOpacity(0.6666f))
        assertEquals(OverlayPrefs.DEFAULT_OPACITY, OverlayPrefs.clampOpacity(Float.NaN))
    }
}
