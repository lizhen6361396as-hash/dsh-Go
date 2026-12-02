package io.github.ccch1mneyyy.dsh_app.runtime

import android.content.Context
import java.io.File

// The real object reads Pi host records and fingerprints the runtime (pi.lifecycle), which this
// probe never compiled; its documented answer with no valid record is the state these cases run in.
object CooperativeExemptions {
    fun exemptions(context: Context, manifest: RuntimeManifest, rootfs: File): Map<Int, String> = emptyMap()
}
