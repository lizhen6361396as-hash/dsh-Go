package io.github.ccch1mneyyy.dsh_app.agy.acp

import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue

/**
 * A scripted agent, a recording listener and a runner for blocking calls.
 *
 * The agent side is written record by record; nothing is started, nothing is fetched. A test can
 * therefore pin the exact bytes the client sends, in order, and answer them the way stock agy would.
 */
class AgyHarness(
    private val config: AgyAcpClient.Config = AgyAcpClient.Config(
        startTimeoutMs = 2_000,
        sessionTimeoutMs = 2_000,
        turnTimeoutMs = 2_000,
        // Short on purpose: the stuck-turn test waits for the real acknowledgement window.
        cancelAckTimeoutMs = 150,
        permissionTimeoutMs = 5_000,
    ),
) {
    val process = FakeAcpProcess()
    val listener = RecordingListener()
    val client = AgyAcpClient(process, listener, config)

    private val worker: ExecutorService = Executors.newCachedThreadPool { runnable ->
        Thread(runnable, "agy-test-worker").apply { isDaemon = true }
    }

    fun <T> async(block: () -> T): Future<T> = worker.submit(java.util.concurrent.Callable { block() })

    /** The next record the client wrote; asserts it is [method] and returns its id. */
    fun expectCall(method: String): Long {
        val record = process.awaitClientRecord() ?: error("the client never wrote $method")
        val json = JSONObject(record)
        assertEquals(AcpCodec.JSONRPC, json.optString("jsonrpc"))
        assertEquals(method, json.optString("method"))
        assertTrue("a request carries an id", json.has("id"))
        return json.getLong("id")
    }

    /** The next record the client wrote; asserts it is the notification [method] with no id. */
    fun expectNotification(method: String): JSONObject {
        val record = process.awaitClientRecord() ?: error("the client never wrote $method")
        val json = JSONObject(record)
        assertEquals(method, json.optString("method"))
        assertTrue("a notification carries no id", !json.has("id"))
        return json.optJSONObject("params") ?: JSONObject()
    }

    fun startAgent(loadSession: Boolean = false, agentName: String? = "Antigravity ACP Server"): AgyAgentInfo {
        val call = async { client.start() }
        val id = expectCall(AcpMessages.METHOD_INITIALIZE)
        process.agentSends(Agent.resultRecord(id, Agent.initializeResult(loadSession, agentName)))
        val reply = call.get(3, TimeUnit.SECONDS)
        check(reply is AgyCall.Ok<*>) { "start() failed: $reply" }
        return (reply as AgyCall.Ok<AgyAgentInfo>).value
    }

    fun openSession(sessionId: String = "s1", cwd: String = "/tmp/repo"): String {
        val call = async { client.newSession(cwd) }
        val id = expectCall(AcpMessages.METHOD_NEW_SESSION)
        process.agentSends(Agent.resultRecord(id, Agent.sessionNew(sessionId)))
        val reply = call.get(3, TimeUnit.SECONDS)
        check(reply is AgyCall.Ok<*>) { "newSession() failed: $reply" }
        return (reply as AgyCall.Ok<String>).value
    }

    fun promptAsync(text: String): Future<AgyCall<AgyTurn>> = async { client.sendPrompt(text) }

    fun waitUntil(timeoutMs: Long = 3_000, condition: () -> Boolean): Boolean {
        val deadline = System.currentTimeMillis() + timeoutMs
        while (System.currentTimeMillis() < deadline) {
            if (condition()) return true
            Thread.sleep(10)
        }
        return condition()
    }

    fun close() {
        client.close()
        worker.shutdownNow()
    }
}

/** What the listener saw, in order, so a test can assert on delivery and its absence. */
class RecordingListener : AgyAcpClient.Listener {
    val updates = CopyOnWriteArrayList<String>()
    val permissions = CopyOnWriteArrayList<AgyPermissionRequest>()
    val expired = CopyOnWriteArrayList<String>()
    val unsupported = CopyOnWriteArrayList<String>()
    val faults = CopyOnWriteArrayList<AgyFault>()

    /** Every turn boundary the client reported, in order: `start:<id>`, `settle:<id>:<why>`, `stuck:<id>`. */
    val turns = CopyOnWriteArrayList<String>()

    /** Lets the backlog test hold the consumer while the reader keeps filling the queue. */
    @Volatile
    var updateDelayMs: Long = 0

    override fun onUpdate(update: AgyUpdate, sessionId: String, generation: Long) {
        if (updateDelayMs > 0) Thread.sleep(updateDelayMs)
        updates.add(describe(update))
    }

    override fun onPermissionRequest(request: AgyPermissionRequest) {
        permissions.add(request)
    }

    override fun onPermissionExpired(requestId: String) {
        expired.add(requestId)
    }

    override fun onUnsupportedRequest(method: String) {
        unsupported.add(method)
    }

    override fun onTurnStarted(turnId: Long) {
        turns.add("start:$turnId")
    }

    override fun onTurnSettled(turnId: Long, stopReason: String?) {
        turns.add("settle:$turnId:${stopReason ?: "-"}")
    }

    override fun onTurnStuck(turnId: Long) {
        turns.add("stuck:$turnId")
    }

    override fun onFault(fault: AgyFault) {
        faults.add(fault)
    }

    private fun describe(update: AgyUpdate): String = when (update) {
        is AgyUpdate.Text -> "${update.from}:${update.text}"
        is AgyUpdate.ToolCall -> "tool:${update.toolCallId}:${update.status ?: "-"}"
        is AgyUpdate.Plan -> "plan:${update.entries.joinToString("|")}"
        is AgyUpdate.ConfigOptions -> "config:" + update.options.joinToString("|") { option ->
            "${option.id}=${option.currentValue ?: "-"}"
        }
        is AgyUpdate.Other -> "other:${update.kind}"
    }
}

/** The records stock agy (and the reference mock) would write, built as typed JSON. */
object Agent {
    fun resultRecord(id: Long, result: JSONObject): String = JSONObject()
        .put("jsonrpc", AcpCodec.JSONRPC)
        .put("id", id)
        .put("result", result)
        .toString()

    fun errorRecord(id: Long, code: Int, message: String): String = JSONObject()
        .put("jsonrpc", AcpCodec.JSONRPC)
        .put("id", id)
        .put(
            "error",
            JSONObject().put("code", code).put("message", message),
        )
        .toString()

    fun initializeResult(loadSession: Boolean = false, agentName: String? = "Antigravity ACP Server"): JSONObject {
        val result = JSONObject()
            .put("protocolVersion", 1)
            .put("agentCapabilities", JSONObject().put("loadSession", loadSession))
        if (agentName != null) result.put("agentInfo", JSONObject().put("name", agentName))
        return result
    }

    fun sessionNew(sessionId: String): JSONObject = JSONObject().put("sessionId", sessionId)

    /** A `session/new` / `session/load` answer that also advertises selectors. */
    fun sessionNewWithOptions(sessionId: String, configOptions: JSONArray): JSONObject =
        JSONObject().put("sessionId", sessionId).put("configOptions", configOptions)

    /** One `select` config option, exactly the shape ACP and stock agy answer with. */
    fun selectOption(
        id: String,
        name: String,
        currentValue: String?,
        category: String? = null,
        values: List<Pair<String, String>> = emptyList(),
    ): JSONObject {
        val array = JSONArray()
        values.forEach { (value, label) ->
            array.put(JSONObject().put("value", value).put("name", label))
        }
        val option = JSONObject().put("id", id).put("name", name).put("type", "select").put("options", array)
        if (currentValue != null) option.put("currentValue", currentValue)
        if (category != null) option.put("category", category)
        return option
    }

    fun options(vararg options: JSONObject): JSONArray {
        val array = JSONArray()
        options.forEach { array.put(it) }
        return array
    }

    /** `{configOptions:[...]}`: the answer to `session/set_config_option`. */
    fun configOptionResult(options: JSONArray): JSONObject = JSONObject().put("configOptions", options)

    /** A `session/update` carrying `config_option_update`. */
    fun configOptionUpdate(options: JSONArray): JSONObject = JSONObject()
        .put("sessionUpdate", "config_option_update")
        .put("configOptions", options)

    fun promptDone(stopReason: String): JSONObject = JSONObject().put("stopReason", stopReason)

    fun updateRecord(sessionId: String, update: JSONObject): String = JSONObject()
        .put("jsonrpc", AcpCodec.JSONRPC)
        .put("method", AcpMessages.METHOD_UPDATE)
        .put(
            "params",
            JSONObject().put("sessionId", sessionId).put("update", update),
        )
        .toString()

    fun agentChunk(text: String): JSONObject = chunk("agent_message_chunk", text)

    fun thoughtChunk(text: String): JSONObject = chunk("agent_thought_chunk", text)

    fun userChunk(text: String): JSONObject = chunk("user_message_chunk", text)

    fun toolCall(toolCallId: String, title: String, kind: String, status: String): JSONObject = JSONObject()
        .put("sessionUpdate", "tool_call")
        .put("toolCallId", toolCallId)
        .put("title", title)
        .put("kind", kind)
        .put("status", status)

    fun toolCallUpdate(toolCallId: String, status: String): JSONObject = JSONObject()
        .put("sessionUpdate", "tool_call_update")
        .put("toolCallId", toolCallId)
        .put("status", status)

    fun permissionRecord(
        id: Long,
        sessionId: String,
        options: List<JSONObject>,
        title: String = "run pwd",
        toolCallId: String = "call-1",
    ): String {
        // Built by hand: the Collection constructor of org.json.JSONArray is not on the Android stub.
        val array = JSONArray()
        options.forEach { array.put(it) }
        return JSONObject()
            .put("jsonrpc", AcpCodec.JSONRPC)
            .put("id", id)
            .put("method", AcpMessages.METHOD_REQUEST_PERMISSION)
            .put(
                "params",
                JSONObject()
                    .put("sessionId", sessionId)
                    .put(
                        "toolCall",
                        JSONObject()
                            .put("toolCallId", toolCallId)
                            .put("title", title)
                            .put("kind", "execute"),
                    )
                    .put("options", array),
            )
            .toString()
    }

    fun option(optionId: String, name: String, kind: String): JSONObject =
        JSONObject().put("optionId", optionId).put("name", name).put("kind", kind)

    private fun chunk(kind: String, text: String): JSONObject = JSONObject()
        .put("sessionUpdate", kind)
        .put("content", JSONObject().put("type", "text").put("text", text))
}
