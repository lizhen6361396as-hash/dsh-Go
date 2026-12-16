package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.hardware.display.DisplayManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.View
import android.view.WindowManager

/**
 * Dual-host window mounting for phone-control overlays on Android 11-17 / OEM ROMs (e.g. Honor MagicOS):
 * - When SYSTEM_ALERT_WINDOW is granted on API 26+, prefers TYPE_APPLICATION_OVERLAY via a proper
 *   WindowContext so OEM policies that silently hide TYPE_ACCESSIBILITY_OVERLAY for
 *   isAccessibilityTool=false services cannot make the floating bar or confirm cards invisible.
 * - Otherwise (or if TYPE_APPLICATION_OVERLAY addView fails), uses PhoneA11yService.overlayWindowContext()
 *   + TYPE_ACCESSIBILITY_OVERLAY instead of bare AccessibilityService.getSystemService(WindowManager).
 */
internal class ControlWindowHost(private val service: AccessibilityService) {
    private var appWindowCtx: Context? = null
    private val viewOwners = HashMap<View, WindowManager>()

    @Volatile var lastMode: String = "none"
        private set
    @Volatile var lastError: String? = null
        private set

    fun canUseAppOverlay(): Boolean =
        Build.VERSION.SDK_INT >= 26 && runCatching { Settings.canDrawOverlays(service) }.getOrDefault(false)

    fun preferredType(): Int =
        if (canUseAppOverlay()) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY

    fun metricsWindowManager(): WindowManager =
        runCatching { windowManagerFor(preferredType()) }.getOrElse { service.getSystemService(WindowManager::class.java) }

    fun applyCutout(lp: WindowManager.LayoutParams): WindowManager.LayoutParams = lp.apply {
        if (Build.VERSION.SDK_INT >= 28) {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    fun add(view: View, params: WindowManager.LayoutParams): Boolean {
        applyCutout(params)
        val primary = preferredType()
        val order = if (primary == WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY) {
            intArrayOf(
                WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
                WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY,
            )
        } else {
            intArrayOf(WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY)
        }
        for (t in order) {
            params.type = t
            val wm = runCatching { windowManagerFor(t) }.getOrNull() ?: continue
            try {
                wm.addView(view, params)
                viewOwners[view] = wm
                lastMode = if (t == WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY) "app_overlay" else "a11y_overlay"
                lastError = null
                return true
            } catch (e: Exception) {
                lastError = "${e.javaClass.simpleName}: ${e.message}"
                Log.w(TAG, "overlay addView failed (type=$t)", e)
                if (t == WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY) {
                    (service as? PhoneA11yService)?.invalidateOverlayWindowContext()
                }
            }
        }
        return false
    }

    fun update(view: View, params: WindowManager.LayoutParams) {
        val wm = viewOwners[view] ?: return
        try {
            if (view.isAttachedToWindow) wm.updateViewLayout(view, params)
        } catch (e: Exception) {
            Log.w(TAG, "overlay update failed", e)
        }
    }

    fun remove(view: View) {
        val wm = viewOwners.remove(view) ?: service.getSystemService(WindowManager::class.java)
        try { wm.removeView(view) } catch (_: Exception) {}
    }

    private fun windowManagerFor(type: Int): WindowManager {
        if (type == WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY && Build.VERSION.SDK_INT >= 30) {
            appWindowContext().getSystemService(WindowManager::class.java)?.let { return it }
        }
        if (type == WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY && Build.VERSION.SDK_INT >= 30) {
            val a11yCtx = (service as? PhoneA11yService)?.overlayWindowContext()
            if (a11yCtx != null) {
                a11yCtx.getSystemService(WindowManager::class.java)?.let { return it }
            }
        }
        return service.getSystemService(WindowManager::class.java)
    }

    private fun appWindowContext(): Context {
        appWindowCtx?.let { return it }
        val app = service.applicationContext
        val ctx = if (Build.VERSION.SDK_INT >= 30) {
            val display = app.getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY)
            app.createDisplayContext(display).createWindowContext(WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, null)
        } else {
            app
        }
        appWindowCtx = ctx
        return ctx
    }

    companion object {
        private const val TAG = "DshA11y"
    }
}
