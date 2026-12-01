package io.github.ccch1mneyyy.dsh_app.pi

import android.content.Context
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationContract
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationDirection
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationGate
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationScope
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.HostIdentity
import io.github.ccch1mneyyy.dsh_app.runtime.RuntimeManifest
import java.io.File

/**
 * Pi as master, the DSH engine as its one child.
 *
 * This is the mirrored direction of [PiDelegation]: Pi owns the main chat (the person is looking at
 * Pi's transcript), and a delegation starts `dsh --profile acp` in its own state home, hands it one
 * bounded prompt and returns its one answer. The same contract is enforced before a byte is
 * written, and the same app-wide gate makes it one delegation at a time.
 *
 * The child is always stopped when the call returns — a delegated DSH child is not a second engine
 * the app keeps alive; the DSH switch owns "whether the engine runs".
 */
object DshDelegation {
    /** Scopes are plain names (never paths): they become one directory under the child home. */
    private fun safeScope(scope: String): String =
        scope.filter { it.isLetterOrDigit() || it == '-' || it == '_' || it == ':' || it == '.' }.ifEmpty { "default" }

    fun delegate(
        context: Context,
        manifest: RuntimeManifest,
        rootfs: File,
        masterIdentity: HostIdentity?,
        prompt: String,
        timeoutMs: Long = PiDelegation.DEFAULT_TIMEOUT_MS,
        scope: String = "default",
    ): DelegationAnswer {
        val scope = safeScope(scope)
        DelegationContract.promptReason(prompt)?.let { return DelegationAnswer(false, null, it) }
        // Switches first: unless both engines are on there is no child, so nothing is spawned and
        // nothing is sent.
        if (!AppModeController.delegationAllowed(context)) {
            return DelegationAnswer(false, null, "delegate_disabled_independent")
        }
        if (!DelegationGate.tryBegin(EngineMode.PI)) return DelegationAnswer(false, null, DelegationGate.BUSY)

        val child = DshAcpChild(context.applicationContext, manifest, rootfs)
        // The program is checked before a process exists: a wrong argv must cost nothing.
        val planned = runCatching { child.argv(scope) }.getOrNull()
            ?: return DelegationAnswer(false, null, "delegate_spawn_failed").also { DelegationGate.end(EngineMode.PI) }
        if (!DelegationContract.programMatches(DelegationDirection.TO_DSH, planned)) {
            DelegationGate.end(EngineMode.PI)
            return DelegationAnswer(false, null, DelegationContract.CHILD_PROGRAM)
        }
        if (!DelegationContract.isolatedFromMcp(DelegationDirection.TO_DSH, planned)) {
            DelegationGate.end(EngineMode.PI)
            return DelegationAnswer(false, null, DelegationContract.CHILD_MCP)
        }
        var spawned: DshAcpChild.Spawned? = null
        try {
            spawned = try {
                child.start(scope)
            } catch (failure: PiFailure) {
                return DelegationAnswer(false, null, failure.code)
            } catch (error: Exception) {
                return DelegationAnswer(false, null, "delegate_spawn_failed")
            }
            val scope = DelegationScope(
                direction = DelegationDirection.TO_DSH,
                masterIdentity = masterIdentity,
                childIdentity = spawned.identity,
                // The master is Pi: its home is Pi's agent dir, never the child's and never the
                // engine's. `childSessionDir` is null because ACP sessions stay in the child home.
                masterHome = PiLifecycle.AGENT_DIR,
                childHome = DshAcpChild.CHILD_HOME,
                childSessionDir = "${DshAcpChild.CHILD_HOME}/scopes/$scope",
                childArgs = spawned.argv,
                depth = 1,
            )
            DelegationContract.check(scope)?.let { return DelegationAnswer(false, null, it) }
            // Recorded exactly like the Pi child: the engine's cleanup must leave it alone.
            PiLifecycle.onDelegatedChild(context, spawned.identity, DshAcpChild.CHILD_HOME, EngineMode.PI)
            val answer = AcpDelegation(spawned.transport, scope).delegate(prompt, timeoutMs)
            // The child has no model of its own unless the person configured one for it: say so
            // plainly instead of surfacing a raw ACP error.
            if (!answer.ok && looksLikeMissingAuth(answer.error)) {
                // No credential is copied or linked: the child's own home is the isolated setup, and
                // the person configures it there if they want this direction to answer.
                DelegationSetup.note(context)
                return DelegationAnswer(false, null, "delegate_child_no_model", records = answer.records)
            }
            return answer
        } finally {
            runCatching { child.stop(spawned) }
            PiLifecycle.onDelegatedChildExit(context, EngineMode.PI)
            DelegationGate.end(EngineMode.PI)
        }
    }

    /** A child that cannot answer because it has no model/credentials of its own. */
    private fun looksLikeMissingAuth(error: String?): Boolean {
        val text = error?.lowercase() ?: return false
        return listOf("auth", "credential", "api key", "api_key", "no model", "model", "login", "unauthorized", "401")
            .any { text.contains(it) }
    }
}
