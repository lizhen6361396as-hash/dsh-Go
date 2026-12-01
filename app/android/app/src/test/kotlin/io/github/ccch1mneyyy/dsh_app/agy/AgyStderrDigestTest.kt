package io.github.ccch1mneyyy.dsh_app.agy

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The stderr summary the page is allowed to see: a fixed vocabulary and counts, never a line.
 *
 * This is the whole reason the digest exists — an agent's error line can quote a prompt or a
 * credential, so the channel carries the layer that refused, not the words it used.
 */
class AgyStderrDigestTest {
    @Test
    fun `each layer is recognised by its own words`() {
        assertEquals(AgyStderrDigest.LOADER, AgyStderrDigest.kindOf("proot_loader: cannot link"))
        assertEquals(AgyStderrDigest.LOADER, AgyStderrDigest.kindOf("dlopen failed: libproot.so"))
        assertEquals(AgyStderrDigest.PROOT, AgyStderrDigest.kindOf("proot: ptrace attach failed"))
        assertEquals(AgyStderrDigest.EXEC, AgyStderrDigest.kindOf("/root/.local/bin/agy: not found"))
        assertEquals(AgyStderrDigest.EXEC, AgyStderrDigest.kindOf("exec format error"))
        assertEquals(AgyStderrDigest.AUTH, AgyStderrDigest.kindOf("Authentication required"))
        assertEquals(AgyStderrDigest.NETWORK, AgyStderrDigest.kindOf("request timed out"))
        assertEquals(AgyStderrDigest.DISK, AgyStderrDigest.kindOf("write failed: No space left"))
        assertEquals(AgyStderrDigest.SIGNAL, AgyStderrDigest.kindOf("Killed"))
    }

    @Test
    fun `a loader line is never counted as plain proot`() {
        // The loader's own variable contains "proot", so the order of the vocabulary matters:
        // a PRoot loader failure must read as `loader`, which is the layer that has to be fixed.
        assertEquals(AgyStderrDigest.LOADER, AgyStderrDigest.kindOf("PROOT_LOADER is not set"))
    }

    @Test
    fun `anything else is counted, never quoted`() {
        val text = "segmentation fault at 0x0000: conversation went sideways"
        assertEquals(AgyStderrDigest.UNKNOWN, AgyStderrDigest.kindOf(text))
        val digest = AgyStderrDigest.digest(listOf(text))
        assertEquals(1L, digest["lines"])
        assertEquals(1, digest["kept"])
        assertEquals("unknown", digest["lastKind"])
        @Suppress("UNCHECKED_CAST")
        val kinds = digest["kinds"] as Map<String, Int>
        assertEquals(mapOf(AgyStderrDigest.UNKNOWN to 1), kinds)
        // The summary is the whole map: nothing from the line itself came along.
        assertFalse(digest.toString().contains("conversation"))
        assertFalse(digest.toString().contains("segmentation"))
    }

    @Test
    fun `the summary is counts per layer, in the vocabulary's order`() {
        val digest = AgyStderrDigest.digest(
            listOf(
                "proot: ptrace attach failed",
                "no space left on device",
                "proot_loader: cannot link",
                "Authentication required",
            ),
        )
        assertEquals(4L, digest["lines"])
        assertEquals(4, digest["kept"])
        assertEquals("auth", digest["lastKind"])
        @Suppress("UNCHECKED_CAST")
        val kinds = digest["kinds"] as Map<String, Int>
        assertEquals(
            listOf(
                AgyStderrDigest.PROOT,
                AgyStderrDigest.LOADER,
                AgyStderrDigest.AUTH,
                AgyStderrDigest.DISK,
            ),
            kinds.keys.toList(),
        )
        // One proot line and one loader line: the loader is matched before plain proot
        // (`kindOf` returns the first layer whose needle matches), so each lands once.
        assertEquals(1, kinds[AgyStderrDigest.PROOT])
        assertEquals(1, kinds[AgyStderrDigest.LOADER])
        assertEquals(1, kinds[AgyStderrDigest.AUTH])
    }

    @Test
    fun `a child that printed a thousand lines still reports a number`() {
        val tail = listOf("proot: ptrace attach failed")
        val digest = AgyStderrDigest.digest(tail, seen = 1_000L)
        assertEquals(1_000L, digest["lines"])
        assertEquals("only the bounded tail was classified", 1, digest["kept"])
    }

    @Test
    fun `an empty child is an empty summary`() {
        val digest = AgyStderrDigest.digest(emptyList())
        assertEquals(0L, digest["lines"])
        assertEquals(0, digest["kept"])
        assertNull(digest["lastKind"])
        @Suppress("UNCHECKED_CAST")
        val kinds = digest["kinds"] as Map<String, Int>
        assertTrue(kinds.isEmpty())
    }

    @Test
    fun `the launch command is described, not reprinted`() {
        val argv = AgyAcpPolicy.GUEST_COMMAND + "/system/bin/linker"
        val shape = AgyStderrDigest.argvShape(argv)!!
        assertEquals(AgyAcpPolicy.AGENT_GUEST_PATH, shape["program"])
        assertEquals(argv.size, shape["args"])
        assertEquals(false, shape["proot"])
        assertEquals(true, shape["agent"])
        assertNull(AgyStderrDigest.argvShape(null))
        // No element of the real argv (a PRoot prefix may carry home paths) is in the summary.
        assertFalse(shape.toString().contains("/system/bin/linker"))
        assertFalse(shape.toString().contains("TMPDIR"))
    }
}
