package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import java.io.File

// Baseline-only stubs: at this commit DshProcess imports these Pi delegation objects and the
// startup-policy compile set never included them. Same shape as the CooperativeExemptions stub the
// Pi removal later needed; the probe itself is unchanged, so a failing case here is the probe's own
// baseline at ad200db8, not a policy change from the removal.
object AppModeController {
    fun delegationAllowed(context: Context): Boolean = false
}

object DelegationMount {
    fun writeFiles(context: Context, rootfs: File, available: Boolean): Boolean = false
    fun file(rootfs: File): File = File(rootfs, "missing-delegate-overlay")
    fun launchArg(arg: String): String? = null
}
