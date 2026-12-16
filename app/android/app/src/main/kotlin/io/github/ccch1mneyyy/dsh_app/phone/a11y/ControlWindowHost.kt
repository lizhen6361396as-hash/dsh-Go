package io.github.ccch1mneyyy.dsh_app.phone.a11y

import android.accessibilityservice.AccessibilityService
import android.content.Context
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.os.Build
import android.provider.Settings
import android.util.Log
import android.view.Display
import android.view.Gravity
import android.view.View
import android.view.WindowManager

/**
 * Dual-host window mounting for phone-control overlays on Android 11-17 / OEM ROMs (e.g. Honor MagicOS),
 * aligned with [io.github.ccch1mneyyy.dsh_app.pet.PetOverlay]:
 * - Probes TYPE_APPLICATION_OVERLAY directly via a 1x1 view on [appWindowContext] (never trusting
 *   Settings.canDrawOverlays alone on OEM ROMs with vendor switches).
 * - Exposes [uiContext] so every overlay View is constructed from the EXACT SAME WindowContext as
 *   the WindowManager that attaches it (critical on Android 12-17 / MagicOS).
 * - Falls back to PhoneA11yService.overlayWindowContext() + TYPE_ACCESSIBILITY_OVERLAY if
 *   TYPE_APPLICATION_OVERLAY is not permitted.
 */
internal class ControlWindowHost(private val service: AccessibilityService) {
    private var appWindowCtx: Context? = null
    private val viewOwners = HashMap<View, WindowManager>()

    @Volatile var lastMode: String = "none"
        private set
    @Volatile var lastError: String? = null
        private set
    @Volatile var appOverlayAllowed: Boolean = false
        private set

    fun canDrawOverlays(): Boolean =
        Build.VERSION.SDK_INT >= 26 && runCatching { Settings.canDrawOverlays(service) }.getOrDefault(false)

    /**
     * Probes whether TYPE_APPLICATION_OVERLAY actually works right now (like PetOverlay.probe()).
     * Re-run before creating fresh overlay windows so a newly granted permission takes effect immediately.
     */
    fun refreshAppOverlay(): Boolean {
        if (Build.VERSION.SDK_INT < 26) {
            appOverlayAllowed = false
            return false
        }
        val ctx = appWindowContext()
        val wm = ctx.getSystemService(WindowManager::class.java)
        if (wm == null) {
            appOverlayAllowed = false
            return false
        }
        val probe = View(ctx)
        val lp = WindowManager.LayoutParams(
            1, 1,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT,
        ).apply {
            alpha = 0f
            gravity = Gravity.TOP or Gravity.START
        }
        appOverlayAllowed = try {
            wm.addView(probe, lp)
            try { wm.removeViewImmediate(probe) } catch (_: Exception) {}
            true
        } catch (e: Exception) {
            Log.i(TAG, "TYPE_APPLICATION_OVERLAY probe failed: ${e.javaClass.simpleName}: ${e.message}")
            false
        }
        return appOverlayAllowed
    }

    fun preferredType(): Int =
        if (appOverlayAllowed || canDrawOverlays()) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY

    /**
     * Context that MUST be used to construct Views attached by this host so the View's context
     * matches the WindowManager's WindowContext / token (same pattern as PetOverlay).
     */
    fun uiContext(): Context {
        val type = preferredType()
        if (type == WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY && Build.VERSION.SDK_INT >= 30) {
            return appWindowContext()
        }
        if (type == WindowManager.LayoutParams.TYPE_ACCESSIBILITY_OVERLAY && Build.VERSION.SDK_INT >= 30) {
            (service as? PhoneA11yService)?.overlayWindowContext()?.let { return it }
        }
        return service
    }

    fun metricsWindowManager(): WindowManager =
        runCatching { windowManagerFor(preferredType()) }.getOrElse { service.getSystemService(WindowManager::class.java) }

    fun applyCutout(lp: WindowManager.LayoutParams): WindowManager.LayoutParams = lp.apply {
        if (Build.VERSION.SDK_INT >= 28) {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    fun add(view: View, params: WindowManager.LayoutParams): Boolean {
        applyCutout(params)
        // Always try TYPE_APPLICATION_OVERLAY first on API 26+ (even if canDrawOverlays lags on OEM ROMs),
        // then fall back to TYPE_ACCESSIBILITY_OVERLAY.
        val order = if (Build.VERSION.SDK_INT >= 26) {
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
                if (t == WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY) appOverlayAllowed = true
                lastError = null
                return true
            } catch (e: Exception) {
                lastError = "type=$t ${e.javaClass.simpleName}: ${e.message}"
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

    fun isAdded(view: View): Boolean = viewOwners.containsKey(view)

    fun diagnostics(): Map<String, Any?> = linkedMapOf(
        "mode" to lastMode,
        "error" to lastError,
        "canDrawOverlays" to canDrawOverlays(),
        "appOverlayAllowed" to appOverlayAllowed,
        "sdk" to Build.VERSION.SDK_INT,
    )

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
            val display = app.getSystemService(DisplayManager::class.java)?.getDisplay(Display.DEFAULT_DISPLAY)
            if (display != null) {
                app.createDisplayContext(display)
                    .createWindowContext(WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY, null)
            } else {
                app
            }
        } else {
            app
        }
        appWindowCtx = ctx
        return ctx
    }

    companion object {
        private const val TAG = "DshOverlayHost"
    }
}
