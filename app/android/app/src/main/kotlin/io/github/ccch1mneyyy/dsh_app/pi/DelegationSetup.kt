package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import java.io.File

/**
 * What the person has to do when a delegated child has no model of its own.
 *
 * The rule is the same in both directions and it is deliberate: **no credential is copied, symlinked
 * or read** by this app. A child runs on its own engine's authorized configuration when that is
 * possible read-only with separated session state (Pi: its own `--agent-dir` + `--no-session`), and
 * otherwise it runs in an **isolated setup** that the person configures themselves.
 *
 * The note is written into the child's own home so the guidance is where the configuration would go,
 * and `delegate_child_no_model` is returned with it — never a fake answer, never a secret read.
 */
object DelegationSetup {
    const val DSH_CHILD_SETUP = "${DshAcpChild.CHILD_HOME}/README-dsh-app.txt"

    /** The delegated Pi child's own home: never the host's `/root/.pi/agent`. */
    const val PI_CHILD_HOME = "${PiLifecycle.ENGINE_HOME}-pi-child"

    /**
     * Writes the Pi child's setup guidance into its own home. The child is isolated on purpose: it
     * runs with its own agent dir and no MCP, so it needs its own model/credentials configured here
     * (by the person) before a delegation can answer.
     */
    fun notePiChild(context: Context): File? = try {
        val dir = File(File(context.filesDir, "runtime/rootfs"), PI_CHILD_HOME.removePrefix("/"))
        dir.mkdirs()
        val file = File(dir, "README-dsh-app.txt")
        if (!file.isFile) {
            file.writeText(
                """
                This directory is the delegated Pi child's own home.

                It is separate from Pi's own /root/.pi/agent on purpose: a delegation must not run on
                the host's identity, auth or state. Configure the child here (its own agent dir and
                model) if you want this direction to answer:

                  --agent-dir ${PiDelegation.DELEGATED_AGENT}

                Nothing is copied, symlinked, logged in or read by the app. Until a model is
                configured here, a delegation answers "delegate_child_no_model".
                """.trimIndent(),
            )
            file.setReadable(true, true)
            file.setWritable(true, true)
        }
        file
    } catch (_: Exception) {
        null
    }

    fun note(context: Context): File? = try {
        val file = File(File(context.filesDir, "runtime/rootfs"), DSH_CHILD_SETUP.removePrefix("/"))
        file.parentFile?.mkdirs()
        if (!file.isFile) {
            file.writeText(
                """
                This directory is the delegated DSH child's own state home.

                It is separate from the engine's own DSH_HOME on purpose: a delegation must never
                read or write the engine's credentials, sessions or configuration. That also means
                the child has no model until you configure one **here**:

                  DSH_HOME=${DshAcpChild.CHILD_HOME}/scopes/<scope>/.dsh

                Put the child's own credentials and model configuration in that directory (the same
                files the engine uses, e.g. .credentials.yaml), or leave it empty and the delegation
                will answer "delegate_child_no_model".

                Nothing is copied or symlinked by the app.
                """.trimIndent(),
            )
            file.setReadable(true, true)
            file.setWritable(true, true)
        }
        file
    } catch (_: Exception) {
        null
    }
}
