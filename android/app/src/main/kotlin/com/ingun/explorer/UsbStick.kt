package com.ingun.explorer

import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** The two one-way lines to a USB drive. */
interface UsbLine {
    /** Bytes moved, or less than 0 when the drive refused. */
    fun send(data: ByteArray, at: Int, count: Int): Int

    fun receive(data: ByteArray, at: Int, count: Int): Int

    /** Makes a line usable again after a refusal. */
    fun clear(sending: Boolean)

    /** Starts over after the two sides lost track of each other. */
    fun reset()
}

/**
 * A USB stick, disk or card reader, spoken to directly: Android gives apps no
 * other way to write a whole drive. This is USB's "bulk-only" protocol, which
 * carries SCSI commands.
 */
class UsbStick(private val line: UsbLine) {
    var blockSize = 0
        private set
    var blocks = 0L
        private set
    val size get() = blocks * blockSize
    private var tag = 0

    /** Waits until the drive answers and asks for its size. */
    fun start() {
        var last: IOException? = null
        for (i in 0 until 20) {
            try {
                command(byteArrayOf(0x00, 0, 0, 0, 0, 0))
                last = null
                break
            } catch (e: IOException) {
                // A drive that was just plugged in first reports that.
                last = e
                Thread.sleep(250)
            }
        }
        last?.let { throw it }
        val r = ByteArray(8)
        command(ByteArray(10).also { it[0] = 0x25 }, r)
        val b = ByteBuffer.wrap(r)
        blocks = (b.getInt().toLong() and 0xFFFFFFFFL) + 1
        blockSize = b.getInt()
        if (blocks == 0x100000000L) {
            // Over 2 TB.
            val more = ByteArray(32)
            command(ByteArray(16).also { it[0] = 0x9E.toByte(); it[1] = 0x10; it[13] = 32 }, more)
            blocks = ByteBuffer.wrap(more).getLong() + 1
        }
        if (blocks <= 0 || blockSize !in 512..4096 || Integer.bitCount(blockSize) != 1) throw IOException("The drive has no usable size")
    }

    /** [count] bytes, whole blocks only, at a position in blocks. */
    fun write(block: Long, data: ByteArray, count: Int) = transfer(0x2A, 0x8A, block, data, count, true)

    fun read(block: Long, data: ByteArray, count: Int) = transfer(0x28, 0x88, block, data, count, false)

    /** Has the drive write down what it still holds in memory. */
    fun flush() {
        try {
            command(ByteArray(10).also { it[0] = 0x35 })
        } catch (_: IOException) {
            // Many sticks do not know this command, because they hold nothing back.
        }
    }

    private fun transfer(short: Int, long: Int, block: Long, data: ByteArray, count: Int, out: Boolean) {
        require(count % blockSize == 0)
        val n = count / blockSize
        val c = if (block + n <= 0xFFFFFFFFL) {
            ByteBuffer.allocate(10).put(short.toByte()).put(0).putInt(block.toInt()).put(0).putShort(n.toShort()).put(0)
        } else {
            ByteBuffer.allocate(16).put(long.toByte()).put(0).putLong(block).putInt(n).putShort(0)
        }
        // The same blocks again do no harm, so a hiccup is tried again.
        for (i in 0..2) {
            try {
                return command(c.array(), data, count, out)
            } catch (e: IOException) {
                if (i == 2) throw e
                Thread.sleep(200)
            }
        }
    }

    private fun command(cmd: ByteArray, data: ByteArray? = null, count: Int = data?.size ?: 0, out: Boolean = false) {
        if (run(cmd, data, count, out)) return
        // Has to be asked for, or some drives refuse everything after it.
        val sense = ByteArray(18)
        run(ByteArray(6).also { it[0] = 0x03; it[4] = 18 }, sense, 18, false)
        val key = sense[2].toInt() and 15
        throw IOException(if (key == 7) "The drive is write-protected" else "The drive reported error $key/${sense[12]}/${sense[13]}")
    }

    /** False when the drive could not do it. */
    private fun run(cmd: ByteArray, data: ByteArray?, count: Int, out: Boolean): Boolean {
        val id = ++tag
        val head = ByteBuffer.allocate(31).order(ByteOrder.LITTLE_ENDIAN)
        head.putInt(0x43425355).putInt(id).putInt(count).put(if (out) 0 else 0x80.toByte()).put(0).put(cmd.size.toByte()).put(cmd)
        if (line.send(head.array(), 0, 31) != 31) {
            line.reset()
            throw IOException("The drive does not answer")
        }
        var done = 0
        while (data != null && done < count) {
            val want = minOf(count - done, PIECE)
            val n = if (out) line.send(data, done, want) else line.receive(data, done, want)
            if (n < 0) {
                line.clear(out)
                break
            }
            done += n
            // Less than asked for is the end.
            if (!out && n < want) break
        }
        val end = ByteArray(13)
        var n = line.receive(end, 0, 13)
        if (n < 0) {
            line.clear(false)
            n = line.receive(end, 0, 13)
        }
        val b = ByteBuffer.wrap(end).order(ByteOrder.LITTLE_ENDIAN)
        if (n != 13 || b.getInt() != 0x53425355 || b.getInt() != id || end[12] > 1) {
            line.reset()
            throw IOException("The drive answered with something else")
        }
        if (end[12].toInt() == 0 && data != null && done < count) throw IOException("The drive stopped in the middle")
        return end[12].toInt() == 0
    }

    companion object {
        /** More at once fails on Android 8 and older. */
        const val PIECE = 16 * 1024
    }
}

/**
 * What goes on the drive, from its first byte to its last: the image as it is,
 * or pieces of it and of a list; see lib/core/usb_layout.dart.
 */
class ImageSource(private val image: RandomAccessFile, private val own: RandomAccessFile? = null) {
    private class Piece(val at: Long, val length: Long, val from: Long, val kind: Long)

    private val pieces = ArrayList<Piece>()
    val inPieces get() = own != null
    var size = 0L
        private set

    init {
        if (own == null) {
            size = image.length()
            pieces.add(Piece(0, size, 0, 1))
        } else {
            val head = numbers(own, 0, 3)
            // "INGUNMAP"
            if (head[0] != 0x50414D4E55474E49L || head[1] !in 1..10_000_000L) damaged()
            val list = numbers(own, 24, head[1].toInt() * 3)
            for (i in list.indices step 3) {
                val p = Piece(size, list[i], list[i + 1], list[i + 2])
                val end = if (p.kind == 1L) image.length() else own.length()
                if (p.kind !in 0..2L || p.length <= 0 || p.length > Long.MAX_VALUE - size) damaged()
                if (p.kind != 0L && (p.from !in 0..end || p.length > end - p.from)) damaged()
                pieces.add(p)
                size += p.length
            }
            if (size != head[2]) damaged()
        }
    }

    private fun damaged(): Nothing = throw IOException("The list of files could not be read")

    private fun numbers(f: RandomAccessFile, at: Long, n: Int): LongArray {
        val b = ByteArray(n * 8)
        f.seek(at)
        f.readFully(b)
        return LongArray(n).also { ByteBuffer.wrap(b).order(ByteOrder.LITTLE_ENDIAN).asLongBuffer().get(it) }
    }

    fun read(at: Long, to: ByteArray, count: Int) {
        // The last piece that starts at or before it.
        var low = 0
        var high = pieces.size - 1
        while (low < high) {
            val mid = (low + high + 1) / 2
            if (pieces[mid].at <= at) low = mid else high = mid - 1
        }
        var done = 0
        while (done < count) {
            val p = pieces[low++]
            val into = at + done - p.at
            val n = minOf((count - done).toLong(), p.length - into).toInt()
            if (p.kind == 0L) {
                to.fill(0, done, done + n)
            } else {
                val f = if (p.kind == 1L) image else own!!
                f.seek(p.from + into)
                f.readFully(to, done, n)
            }
            done += n
        }
    }
}

/**
 * Writes an image over the whole drive and reads it back. Answers "ok",
 * "cancelled" or "different". [report] gets "write" or "check" and 0 to 1;
 * false = stop.
 */
fun writeImage(from: ImageSource, to: UsbStick, check: Boolean, report: (String, Double) -> Boolean): String {
    val length = from.size
    if (length <= 0) throw IOException("The image is empty")
    if (length > to.size) throw IOException("The image is larger than the drive")
    // The list of partitions and the file system count in sectors of 512 bytes.
    if (from.inPieces && to.blockSize != 512) throw IOException("This drive has blocks of ${to.blockSize} bytes, not 512")
    val chunk = 256 * 1024
    val a = ByteArray(chunk)
    fun whole(n: Int) = (n + to.blockSize - 1) / to.blockSize * to.blockSize
    fun fill(at: Long): Int {
        val n = minOf(chunk.toLong(), length - at).toInt()
        from.read(at, a, n)
        a.fill(0, n, chunk)
        return n
    }
    // The start holds the list of partitions. It is cleared first and written
    // last, so a drive that was cut short is plainly empty.
    val head = whole(minOf(chunk.toLong(), length).toInt())
    to.write(0, a, head)
    var at = head.toLong()
    while (at < length) {
        if (!report("write", at.toDouble() / length)) return "cancelled"
        val n = fill(at)
        to.write(at / to.blockSize, a, whole(n))
        at += n
    }
    fill(0)
    to.write(0, a, head)
    to.flush()
    if (check) {
        val b = ByteArray(chunk)
        at = 0
        while (at < length) {
            if (!report("check", at.toDouble() / length)) return "cancelled"
            val n = fill(at)
            to.read(at / to.blockSize, b, whole(n))
            for (i in 0 until n) if (a[i] != b[i]) return "different"
            at += n
        }
    }
    report(if (check) "check" else "write", 1.0)
    return "ok"
}
