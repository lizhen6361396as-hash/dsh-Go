package io.github.ccch1mneyyy.dsh_app.pi

import java.io.File
import java.io.IOException
import java.io.InputStream
import java.nio.file.Files
import java.nio.file.Path
import java.nio.file.Paths
import java.nio.file.attribute.PosixFilePermission
import java.security.DigestInputStream
import java.security.MessageDigest
import java.util.zip.GZIPInputStream

/**
 * The strict tar.gz reader for the Pi payload.
 *
 * `runtime/TarExtractor` is the runtime installer's reader: it restores device files, turns
 * hardlinks into copies and reaches for `android.system.Os`, none of which belongs here. The Pi
 * payload is an archive this project builds itself (`runtime/pi/build-pi-asset.mjs`) out of an npm
 * production install, so this reader accepts exactly what that builder writes — directories,
 * regular files, in-tree symlinks, GNU long names and pax path overrides — and refuses everything
 * else. That makes the failure modes narrow and, more usefully, testable on a plain JVM: the whole
 * class is `java.nio.file` and `java.util.zip`, so a unit test can feed it a synthetic archive.
 *
 * What it guarantees before the caller publishes anything:
 *  - the SHA-256 of the *compressed* bytes is returned and compared with the manifest by the caller;
 *  - no entry can land outside the extraction root (absolute names, `..`, empty components and
 *    escaping symlink targets are refused, not sanitised);
 *  - no entry can be a hardlink, device, FIFO or unknown type;
 *  - per-entry and total sizes are bounded, so a corrupted archive cannot fill the phone.
 */
internal class PiPayloadTar(private val root: File) {

    data class Read(val sha256: String, val files: Int, val dirs: Int, val symlinks: Int, val bytes: Long)

    private val rootPath: Path = root.canonicalFile.toPath()

    fun extract(input: InputStream, manifest: PiPayloadManifest): Read {
        val messageDigest = MessageDigest.getInstance("SHA-256")
        val digest = DigestInputStream(input, messageDigest)
        var files = 0
        var dirs = 0
        var symlinks = 0
        var total = 0L
        val tar = GZIPInputStream(digest, BUFFER)
        try {
            val header = ByteArray(BLOCK)
            var longName: String? = null
            var longLink: String? = null
            var paxPath: String? = null
            var paxLink: String? = null
            var paxSize: Long? = null
            var zeroBlocks = 0
            while (true) {
                if (!readFully(tar, header)) break
                if (header.all { it.toInt() == 0 }) {
                    if (++zeroBlocks >= 2) break
                    continue
                }
                zeroBlocks = 0
                verifyChecksum(header)
                val type = header[TYPE].toInt().toChar()
                val size = paxSize ?: number(header, SIZE, 12)
                when (type) {
                    'L' -> { longName = text(tar, size); continue }
                    'K' -> { longLink = text(tar, size); continue }
                    'x' -> {
                        val pax = pax(text(tar, size))
                        paxPath = pax["path"] ?: paxPath
                        paxLink = pax["linkpath"] ?: paxLink
                        paxSize = pax["size"]?.toLongOrNull() ?: paxSize
                        continue
                    }
                    'g' -> { skip(tar, padded(size)); continue }
                }
                val name = paxPath ?: longName ?: headerName(header)
                val link = paxLink ?: longLink ?: text(header, LINKNAME, 100)
                longName = null
                longLink = null
                paxPath = null
                paxLink = null
                paxSize = null
                val mode = number(header, MODE, 8).toInt() and 0xFFF
                val target = resolve(name)
                if (target == null) {
                    skip(tar, padded(size))
                    continue
                }
                when (type) {
                    '5' -> {
                        makeDirectory(target)
                        dirs++
                    }
                    '2' -> {
                        symlink(target, link)
                        symlinks++
                    }
                    '0', '\u0000' -> {
                        require(size in 0..MAX_ENTRY_BYTES) { "entry too large: $name" }
                        require(total + size <= MAX_TOTAL_BYTES) { "payload too large" }
                        write(target, tar, size, mode)
                        total += size
                        files++
                    }
                    else -> throw IOException("refused entry type '$type' for $name")
                }
                skip(tar, padded(size) - if (type == '0' || type == '\u0000') size else 0)
            }
            // Trailing bytes after the gzip member belong to the asset's digest as well.
            val tail = ByteArray(BUFFER)
            while (digest.read(tail) >= 0) {}
        } finally {
            runCatching { tar.close() }
        }
        return Read(messageDigest.digest().joinToString("") { "%02x".format(it) }, files, dirs, symlinks, total)
    }

    /** Maps an archive name under the root, or null for the root itself; refuses anything else. */
    private fun resolve(name: String): File? {
        var clean = name.trim()
        while (clean.startsWith("./")) clean = clean.substring(2)
        // Directory entries end with '/' — that is how tar writes them, not a path component.
        clean = clean.trimEnd('/')
        if (clean.isEmpty() || clean == ".") return null
        require(!clean.startsWith("/")) { "absolute name in payload: $clean" }
        require(clean.length <= MAX_PATH) { "path too long in payload" }
        require(clean.none { it == '\u0000' || it == '\\' }) { "bad character in payload name" }
        require(clean.split('/').none { it.isEmpty() || it == "." || it == ".." }) { "bad path component: $clean" }
        val file = File(root, clean)
        require(file.canonicalFile.toPath().startsWith(rootPath)) { "escapes the payload root: $clean" }
        return file
    }

    private fun makeDirectory(dir: File) {
        require(dir.toPath().normalize().startsWith(rootPath)) { "escapes the payload root" }
        if (dir.isDirectory) return
        Files.createDirectories(dir.toPath())
        permissions(dir, DIRECTORY)
    }

    private fun write(file: File, input: InputStream, size: Long, mode: Int) {
        val parent = file.parentFile ?: throw IOException("no parent for ${file.name}")
        Files.createDirectories(parent.toPath())
        Files.deleteIfExists(file.toPath())
        file.outputStream().use { out ->
            var left = size
            val buffer = ByteArray(BUFFER)
            while (left > 0) {
                val read = input.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
                if (read < 0) throw IOException("truncated entry: ${file.name}")
                out.write(buffer, 0, read)
                left -= read
            }
        }
        permissions(file, if (mode and 0x49 != 0) EXECUTABLE else FILE) // 0x49 = 0111
    }

    private fun symlink(entry: File, link: String) {
        require(link.isNotEmpty()) { "empty symlink target for ${entry.name}" }
        require(!link.startsWith("/")) { "absolute symlink target for ${entry.name}" }
        val parent = entry.parentFile ?: throw IOException("no parent for ${entry.name}")
        Files.createDirectories(parent.toPath())
        // The link text is written exactly as the payload has it; only the resolved location is checked.
        val resolved = Paths.get(parent.path, link).normalize().toFile()
        require(resolved.toPath().startsWith(rootPath)) { "symlink escapes the payload root: ${entry.name}" }
        Files.deleteIfExists(entry.toPath())
        Files.createSymbolicLink(entry.toPath(), Paths.get(link))
    }

    private fun permissions(file: File, set: Set<PosixFilePermission>) {
        runCatching { Files.setPosixFilePermissions(file.toPath(), set) }
    }

    private fun verifyChecksum(header: ByteArray) {
        val stored = number(header, CHECKSUM, 8)
        var unsigned = 0L
        var signed = 0L
        for (index in header.indices) {
            val byte = if (index in CHECKSUM until CHECKSUM + 8) SPACE else header[index].toInt() and 0xFF
            unsigned += byte
            signed += if (byte > 127) byte - 256 else byte
        }
        require(stored == unsigned || stored == signed) { "tar header checksum mismatch" }
    }

    private fun headerName(header: ByteArray): String {
        val name = text(header, NAME, 100)
        val magic = String(header, MAGIC, 5, Charsets.US_ASCII)
        val prefix = if (magic == "ustar") text(header, PREFIX, 155) else ""
        return if (prefix.isEmpty()) name else "$prefix/$name"
    }

    /** Reads a NUL-terminated field, keeping it inside its own boundary. */
    private fun text(header: ByteArray, offset: Int, length: Int): String {
        var end = offset
        while (end < offset + length && header[end].toInt() != 0) end++
        return String(header, offset, end - offset, Charsets.UTF_8)
    }

    private fun text(input: InputStream, size: Long): String {
        require(size in 0..MAX_ENTRY_BYTES) { "extended header too large" }
        val buffer = ByteArray(size.toInt())
        if (!readFully(input, buffer)) throw IOException("truncated extended header")
        skip(input, padded(size) - size)
        var end = buffer.size
        while (end > 0 && buffer[end - 1].toInt() == 0) end--
        return String(buffer, 0, end, Charsets.UTF_8)
    }

    private fun number(header: ByteArray, offset: Int, length: Int): Long {
        if (header[offset].toInt() and 0x80 != 0) { // GNU base-256
            var value = header[offset].toLong() and 0x7F
            for (index in offset + 1 until offset + length) value = (value shl 8) or (header[index].toLong() and 0xFF)
            return value
        }
        val raw = text(header, offset, length).trim()
        return if (raw.isEmpty()) 0 else raw.toLong(8)
    }

    private fun pax(record: String): Map<String, String> {
        val out = HashMap<String, String>()
        val bytes = record.toByteArray(Charsets.UTF_8)
        var index = 0
        while (index < bytes.size) {
            var space = index
            while (space < bytes.size && bytes[space] != ' '.code.toByte()) space++
            val length = String(bytes, index, space - index, Charsets.US_ASCII).toIntOrNull() ?: break
            if (length <= 0 || index + length > bytes.size) break
            val entry = String(bytes, space + 1, length - (space - index) - 2, Charsets.UTF_8)
            val equals = entry.indexOf('=')
            if (equals > 0) out[entry.substring(0, equals)] = entry.substring(equals + 1)
            index += length
        }
        return out
    }

    private fun padded(size: Long): Long = (size + BLOCK - 1) / BLOCK * BLOCK

    private fun readFully(input: InputStream, buffer: ByteArray): Boolean {
        var offset = 0
        while (offset < buffer.size) {
            val read = input.read(buffer, offset, buffer.size - offset)
            if (read < 0) {
                if (offset == 0) return false
                throw IOException("truncated tar block")
            }
            offset += read
        }
        return true
    }

    private fun skip(input: InputStream, count: Long) {
        var left = count
        val buffer = ByteArray(BUFFER)
        while (left > 0) {
            val read = input.read(buffer, 0, minOf(buffer.size.toLong(), left).toInt())
            if (read < 0) throw IOException("truncated tar padding")
            left -= read
        }
    }

    private companion object {
        const val BLOCK = 512
        const val BUFFER = 1 shl 16

        const val NAME = 0
        const val MODE = 100
        const val SIZE = 124
        const val CHECKSUM = 148
        const val TYPE = 156
        const val LINKNAME = 157
        const val MAGIC = 257
        const val PREFIX = 345
        const val SPACE = 0x20

        const val MAX_PATH = 1024
        const val MAX_ENTRY_BYTES = 64L * 1024 * 1024
        const val MAX_TOTAL_BYTES = 512L * 1024 * 1024

        val DIRECTORY: Set<PosixFilePermission> = setOf(
            PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_WRITE, PosixFilePermission.OWNER_EXECUTE,
            PosixFilePermission.GROUP_READ, PosixFilePermission.GROUP_EXECUTE,
            PosixFilePermission.OTHERS_READ, PosixFilePermission.OTHERS_EXECUTE,
        )
        val FILE: Set<PosixFilePermission> = setOf(
            PosixFilePermission.OWNER_READ, PosixFilePermission.OWNER_WRITE,
            PosixFilePermission.GROUP_READ, PosixFilePermission.OTHERS_READ,
        )
        val EXECUTABLE: Set<PosixFilePermission> = FILE + setOf(
            PosixFilePermission.OWNER_EXECUTE, PosixFilePermission.GROUP_EXECUTE, PosixFilePermission.OTHERS_EXECUTE,
        )
    }
}
