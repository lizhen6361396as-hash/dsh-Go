package io.github.ccch1mneyyy.dsh_app.phone.background

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.os.Build
import io.github.ccch1mneyyy.dsh_app.phone.PhoneControl
import io.github.ccch1mneyyy.dsh_app.pi.LegacyPi
import io.github.ccch1mneyyy.dsh_app.phone.a11y.A11yKeeper
import kotlin.concurrent.thread

/**
 * One boot opportunity, not a periodic service or an authorization bypass: it only asks the
 * keeper to restore what the person chose to keep. A stopped job's late [jobFinished] is ignored.
 */
class PrivilegedKeepJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Thread({
            try {
                if (wanted(applicationContext) != "off") {
                    A11yKeeper.check(applicationContext)
                    BackgroundControl.get(applicationContext).restoreKeptChannel()?.get()
                }
            } catch (_: Exception) {
                // The keeper reports the observed failure in status, never raw process output.
            } finally {
                jobFinished(params, false)
            }
        }, "dsh-privileged-boot").apply { isDaemon = true }.start()
        return true
    }

    // No retry: the next foreground, task or channel event restores again.
    override fun onStopJob(params: JobParameters): Boolean = false

    class Receiver : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) {
                return
            }
            schedule(context)
            // A reboot or an APK upgrade also ends any Pi-era process an older build recorded (and
            // nothing else): each one is ended only while its pid + kernel start time + uid still
            // match the record and it is still this app's PRoot child. The keep-alive rescheduling
            // above is unchanged.
            //
            // Not on this thread and not after this method returns: the sweep waits on signals, and
            // the main thread of a receiver that outlives ~10 s is an ANR. `goAsync()` keeps the
            // broadcast alive for the worker, and `finish()` releases it on every path (a bounded
            // budget keeps the worker inside the same window).
            val app = context.applicationContext
            val pending = goAsync()
            thread(name = "dsh-legacy-pi-sweep", isDaemon = true) {
                try {
                    runCatching { LegacyPi.sweep(app, "boot-or-upgrade", SWEEP_BUDGET_MS) }
                } finally {
                    runCatching { pending.finish() }
                }
            }
        }
    }

    companion object {
        private const val JOB_ID = 0x44534850

        /**
         * What the Pi-era sweep may spend inside the broadcast. A boot has nothing live left to end and
         * an upgrade usually has one host; the cap is here so a stuck signal can never eat the whole
         * receiver window — a process it cut short stays recorded and the next launch tries again.
         */
        private const val SWEEP_BUDGET_MS = 6_000L

        private fun wanted(context: Context): String {
            if (Build.VERSION.SDK_INT < BackgroundPolicy.MIN_SDK || !PhoneControl.switchedOn(context)) return "off"
            return context.getSharedPreferences("phone-privileged-keep", Context.MODE_PRIVATE)
                .getString("keptMode", "off")?.takeIf { it in PrivilegedKeepState.MODES } ?: "off"
        }
        fun schedule(context: Context) {
            val mode = wanted(context)
            if (mode == "off") return
            val job = JobInfo.Builder(JOB_ID, ComponentName(context, PrivilegedKeepJob::class.java))
            if (mode == "adb") job.setRequiredNetwork(NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI).build())
            runCatching { context.getSystemService(JobScheduler::class.java).schedule(job.build()) }
        }
        fun cancel(context: Context) {
            runCatching { context.getSystemService(JobScheduler::class.java).cancel(JOB_ID) }
        }
    }
}
