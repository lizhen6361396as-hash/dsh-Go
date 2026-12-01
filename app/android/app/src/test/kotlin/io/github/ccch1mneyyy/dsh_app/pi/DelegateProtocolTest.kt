package io.github.ccch1mneyyy.dsh_app.pi

import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegateProtocol
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.DelegationTurns
import io.github.ccch1mneyyy.dsh_app.pi.lifecycle.EngineMode
import org.json.JSONObject
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/**
 * The delegation wire: `direction` is mandatory, whitelisted, and decides everything else.
 *
 * With two mounts live at once, the direction is the only thing that says which master is calling —
 * so a request without one, or with a word that is not an engine, is refused **before** a token is
 * looked at. Guessing a direction here would mean spawning the wrong child for the wrong chat.
 */
class DelegateProtocolTest {

    private val dshToken = "0123456789abcdef0123456789abcdef"
    private val piToken = "fedcba9876543210fedcba9876543210"

    @Before fun setUp() = DelegationTurns.reset()

    @After fun tearDown() = DelegationTurns.reset()

    @Test
    fun aRequestCarriesItsDirection() {
        val parsed = DelegateProtocol.parse("""{"op":"ping","direction":"dsh","token":"$dshToken"}""")
        assertEquals(EngineMode.DSH, parsed?.direction)
        val mirrored = DelegateProtocol.parse("""{"op":"delegate","direction":"pi","turn":"t","prompt":"hi"}""")
        assertEquals(EngineMode.PI, mirrored?.direction)
        assertEquals("t", mirrored?.turn)
    }

    @Test
    fun aRequestWithoutADirectionIsRefused() {
        assertNull(
            "no direction: there is no safe default between two live mounts",
            DelegateProtocol.parse("""{"op":"ping","token":"$dshToken"}"""),
        )
        val answer = JSONObject(DelegateProtocol.handle("""{"op":"ping","token":"$dshToken"}""", fake()))
        assertFalse(answer.getBoolean("ok"))
        assertEquals(DelegateProtocol.BAD_REQUEST, answer.getString("error"))
    }

    @Test
    fun anIllegalDirectionIsRefused() {
        for (bad in listOf("", "both", "DSH", "dsh,pi", "node", "independent")) {
            assertNull("direction=[$bad] must not parse", DelegateProtocol.parse(
                """{"op":"ping","direction":"$bad","token":"$dshToken"}""",
            ))
        }
        val answer = JSONObject(DelegateProtocol.handle(
            """{"op":"delegate","direction":"both","turn":"t","prompt":"hi"}""", fake(),
        ))
        assertFalse(answer.getBoolean("ok"))
        assertEquals(DelegateProtocol.BAD_REQUEST, answer.getString("error"))
    }

    @Test
    fun aTokenIsPairedWithItsDirection() {
        val handler = fake()
        // The DSH token used in the Pi direction is refused: the pairing is the point.
        val crossed = JSONObject(DelegateProtocol.handle(
            """{"op":"ping","direction":"pi","token":"$dshToken"}""", handler,
        ))
        assertFalse(crossed.getBoolean("ok"))
        assertEquals(DelegateProtocol.UNAUTHORIZED, crossed.getString("error"))

        val right = JSONObject(DelegateProtocol.handle(
            """{"op":"ping","direction":"pi","token":"$piToken"}""", handler,
        ))
        assertTrue(right.getBoolean("ok"))
    }

    @Test
    fun thePingAnswersTheToolOfItsOwnDirection() {
        val handler = fake()
        val dsh = JSONObject(DelegateProtocol.handle(
            """{"op":"ping","direction":"dsh","token":"$dshToken"}""", handler,
        ))
        assertEquals("delegate_to_pi", dsh.getString("tool"))
        assertEquals("dsh", dsh.getString("direction"))

        val pi = JSONObject(DelegateProtocol.handle(
            """{"op":"ping","direction":"pi","token":"$piToken"}""", handler,
        ))
        assertEquals("delegate_to_dsh", pi.getString("tool"))
        assertEquals("pi", pi.getString("direction"))
    }

    @Test
    fun aDelegationIsRoutedInItsOwnDirection() {
        DelegationTurns.begin(EngineMode.DSH, "dsh-turn", 1L)
        DelegationTurns.begin(EngineMode.PI, "pi-turn", 2L)
        val handler = fake()
        val dsh = JSONObject(DelegateProtocol.handle(
            """{"op":"delegate","direction":"dsh","token":"$dshToken","turn":"dsh-turn","prompt":"one","timeoutMs":1000}""",
            handler,
        ))
        assertTrue(dsh.getBoolean("ok"))
        assertEquals(EngineMode.DSH, handler.lastDirection)
        assertEquals("dsh-turn", handler.lastTurn)
        assertEquals("one", handler.lastPrompt)

        val pi = JSONObject(DelegateProtocol.handle(
            """{"op":"delegate","direction":"pi","token":"$piToken","turn":"pi-turn","prompt":"two","timeoutMs":1000}""",
            handler,
        ))
        assertTrue(pi.getBoolean("ok"))
        assertEquals("the second call is routed in the Pi direction", EngineMode.PI, handler.lastDirection)
    }

    @Test
    fun aTurnOfTheOtherDirectionIsNotAccepted() {
        // The DSH chat's turn is open; a Pi-direction request naming it must be refused.
        DelegationTurns.begin(EngineMode.DSH, "dsh-turn", 1L)
        val answer = JSONObject(DelegateProtocol.handle(
            """{"op":"delegate","direction":"pi","token":"$piToken","turn":"dsh-turn","prompt":"hi"}""",
            fake(),
        ))
        assertFalse(answer.getBoolean("ok"))
        assertEquals(DelegateProtocol.TURN_REQUIRED, answer.getString("error"))
    }

    @Test
    fun anOlderOpenTurnOfTheSameChatStillDelegates() {
        // A chat can have two turns open. The request names its own turn, and that is the turn the
        // delegation is bound to — "the newest open turn" used to be compared with it, which refused
        // a perfectly valid delegation with delegate_turn_required.
        DelegationTurns.begin(EngineMode.DSH, "older", 1L)
        DelegationTurns.begin(EngineMode.DSH, "newer", 2L)
        val handler = fake()
        val answer = JSONObject(DelegateProtocol.handle(
            """{"op":"delegate","direction":"dsh","token":"$dshToken","turn":"older","prompt":"hi"}""",
            handler,
        ))
        assertTrue(answer.getBoolean("ok"))
        assertEquals("older", handler.lastTurn)
    }

    @Test
    fun aCancelIsRoutedInItsOwnDirection() {
        val handler = fake()
        JSONObject(DelegateProtocol.handle(
            """{"op":"cancel","direction":"pi","token":"$piToken","turn":"pi-turn"}""", handler,
        ))
        assertEquals(EngineMode.PI, handler.lastDirection)
        assertEquals("pi-turn", handler.lastCancelled)
    }

    /** The smallest handler that behaves like the app: per-direction token, tool and routing. */
    private fun fake() = object : DelegateProtocol.Handler {
        var lastDirection: EngineMode? = null
        var lastTurn: String? = null
        var lastPrompt: String? = null
        var lastCancelled: String? = null

        override fun authorize(token: String?, direction: EngineMode): Boolean = when (direction) {
            EngineMode.DSH -> token == dshToken
            EngineMode.PI -> token == piToken
        }

        override fun identity(): Pair<Int, Int> = 1000 to 2000

        override fun openTurn(direction: EngineMode): String? = DelegationTurns.openFor(direction)

        override fun isTurnOpen(direction: EngineMode, turn: String?): Boolean =
            DelegationTurns.isOpen(direction, turn)

        override fun cancel(direction: EngineMode, turn: String?): Boolean {
            lastDirection = direction
            lastCancelled = turn
            return true
        }

        // Spelled out here on purpose: this test must not need the mount object at all.
        override fun tool(direction: EngineMode): String? =
            if (direction == EngineMode.DSH) "delegate_to_pi" else "delegate_to_dsh"

        override fun delegate(
            direction: EngineMode,
            turn: String,
            prompt: String,
            timeoutMs: Long,
        ): Pair<Boolean, String> {
            lastDirection = direction
            lastTurn = turn
            lastPrompt = prompt
            return true to "answer:$prompt"
        }
    }
}
