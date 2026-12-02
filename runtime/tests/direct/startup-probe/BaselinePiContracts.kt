package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import java.io.File

// Baseline-only stubs: at this commit DshProcess imports the Pi delegation objects, and the
// startup-policy compile set never included them. Same shape as the CooperativeExemptions stub
// the removal later needed — the probe is otherwise unchanged, so a failing case here is the
// probe's own baseline, not a policy change.
object DelegationMount {
    fun writeFiles(context: Context, rootfs: File, available: Boolean): Boolean = false
    fun file(rootfs: File): File = File(rootfs, "missing-delegate-overlay")
    fun launchArg(arg: String): String? = null
}
