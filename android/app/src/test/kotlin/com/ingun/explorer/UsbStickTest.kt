package com.ingun.explorer

import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.random.Random

/** A stick that follows the rules, and stumbles where it is told to. */
private class FakeStick(size: Int, val block: Int = 512) : UsbLine {
    val data = ByteArray(size) { 0x55 }
    var notReady = 2
    var stall = false
    var protected = false
    var breakAt = -1
    var writes = 0
    var resets = 0
    private var cmd = ByteArray(0)
    private var tag = 0
    private var want = 0
    private var moved = 0
    private var status = 0
    private var sense = 0
    private var halted = false
    private val at get() = ByteBuffer.wrap(cmd).getInt(2) * block

    override fun send(data: ByteArray, at: Int, count: Int): Int {
        if (want > 0 && cmd[0] == 0x2A.toByte()) {
            if (protected) {
                status = 1; sense = 7; want = 0; halted = true
                return -1
            }
            if (++writes == breakAt) {
                want = 0
                cmd = ByteArray(0)
                return -1
            }
            System.arraycopy(data, at, this.data, this.at + moved, count)
            moved += count
            if (moved == want) want = 0
            return count
        }
        assertEquals(31, count)
        val b = ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(0x43425355, b.getInt())
        tag = b.getInt(); want = b.getInt(); moved = 0; status = 0
        cmd = data.copyOfRange(15, 15 + data[14])
        if (cmd[0].toInt() == 0 && notReady > 0) {
            notReady--; status = 1; sense = 6
        }
        if (cmd[0].toInt() == 0x35) {
            status = 1; sense = 5
        }
        if (cmd[0] == 0x2A.toByte() || cmd[0].toInt() == 0x28) {
            assertEquals(want, (ByteBuffer.wrap(cmd).getShort(7).toInt() and 0xFFFF) * block)
            assertTrue(at + want <= this.data.size)
        }
        return count
    }

    override fun receive(data: ByteArray, at: Int, count: Int): Int {
        if (want > 0) {
            val r = when (cmd[0].toInt()) {
                0x25 -> ByteBuffer.allocate(8).putInt(this.data.size / block - 1).putInt(block).array()
                0x03 -> ByteArray(18).also { it[2] = sense.toByte() }
                0x28 -> this.data.copyOfRange(this.at + moved, this.at + moved + count)
                else -> error("Unknown command")
            }
            r.copyInto(data, at)
            moved += r.size
            if (moved >= want) want = 0
            return r.size
        }
        if (stall) {
            stall = false; halted = true
            return -1
        }
        if (halted || cmd.isEmpty()) return -1
        ByteBuffer.wrap(data).order(ByteOrder.LITTLE_ENDIAN).putInt(0x53425355).putInt(tag).putInt(0).put(status.toByte())
        return 13
    }

    override fun clear(sending: Boolean) {
        halted = false
    }

    override fun reset() {
        resets++
        halted = false
    }
}

class UsbStickTest {
    private fun image(size: Int) = File.createTempFile("ingun", ".img").apply {
        deleteOnExit()
        writeBytes(Random(7).nextBytes(size))
    }

    private fun write(f: File, line: UsbLine, report: (String, Double) -> Boolean = { _, _ -> true }) =
        RandomAccessFile(f, "r").use { writeImage(ImageSource(it), UsbStick(line).apply { start() }, true, report) }

    @Test
    fun writesAndChecks() {
        for (block in listOf(512, 4096)) {
            // Not a whole number of blocks, and larger than one step.
            val f = image(700_001)
            val s = FakeStick(1 shl 20, block)
            s.stall = true
            val phases = mutableListOf<String>()
            assertEquals("ok", write(f, s) { p, _ -> phases.add(p) })
            assertArrayEquals(f.readBytes(), s.data.copyOf(700_001))
            // What lies behind it stays, apart from the rest of the last block.
            val end = (700_001 + block - 1) / block * block
            assertTrue(s.data.drop(end).all { it.toInt() == 0x55 })
            assertEquals(listOf("write", "check"), phases.distinct())
        }
    }

    @Test
    fun aHiccupIsTriedAgain() {
        val f = image(700_000)
        val s = FakeStick(1 shl 20)
        s.breakAt = 20
        assertEquals("ok", write(f, s))
        assertArrayEquals(f.readBytes(), s.data.copyOf(700_000))
        assertTrue(s.resets > 0)
    }

    @Test
    fun stopsWithAnEmptyStart() {
        val s = FakeStick(1 shl 20)
        assertEquals("cancelled", write(image(900_000), s) { _, part -> part < 0.5 })
        assertTrue(s.data.take(512).all { it.toInt() == 0 })
    }

    @Test
    fun saysWhatIsWrong() {
        val big = assertThrows(IOException::class.java) { write(image(2 shl 20), FakeStick(1 shl 20)) }
        assertTrue(big.message!!.contains("larger"))
        val locked = FakeStick(1 shl 20).apply { protected = true }
        val e = assertThrows(IOException::class.java) { write(image(1000), locked) }
        assertTrue(e.message!!.contains("write-protected"))
        assertTrue(locked.data.all { it.toInt() == 0x55 })
    }

    @Test
    fun noticesAStickThatForgets() {
        val s = object : UsbLine by FakeStick(1 shl 20) {}
        val inner = FakeStick(1 shl 20)
        val bad = object : UsbLine by inner {
            override fun receive(data: ByteArray, at: Int, count: Int): Int {
                val n = inner.receive(data, at, count)
                if (count > 1000) data[at + 700] = (data[at + 700] + 1).toByte()
                return n
            }
        }
        assertEquals("ok", write(image(5000), s))
        assertEquals("different", write(image(5000), bad))
    }

    @Test
    fun putsPiecesTogether() {
        val image = image(900_000)
        val own = "own bytes".toByteArray()
        // Length, start and source of each: zeros, the image, the list itself.
        val pieces = listOf(Triple(9L, 24L + 5 * 24, 2L), Triple(300_000L, 0L, 0L), Triple(400_003L, 77L, 1L), Triple(1L, 899_999L, 1L), Triple(500L, 0L, 0L))
        fun list(size: Long, of: List<Triple<Long, Long, Long>> = pieces) = File.createTempFile("ingun", ".map").apply {
            deleteOnExit()
            val b = ByteBuffer.allocate(24 + of.size * 24 + own.size).order(ByteOrder.LITTLE_ENDIAN)
            b.put("INGUNMAP".toByteArray()).putLong(of.size.toLong()).putLong(size)
            for ((n, from, kind) in of) b.putLong(n).putLong(from).putLong(kind)
            writeBytes(b.put(own).array())
        }
        val whole = own + ByteArray(300_000) + image.readBytes().let { it.copyOfRange(77, 400_080) + it.last() } + ByteArray(500)
        fun write(list: File, s: FakeStick) = RandomAccessFile(image, "r").use { i ->
            RandomAccessFile(list, "r").use { o -> writeImage(ImageSource(i, o), UsbStick(s).apply { start() }, true) { _, _ -> true } }
        }
        val s = FakeStick(1 shl 20)
        assertEquals("ok", write(list(whole.size.toLong()), s))
        assertArrayEquals(whole, s.data.copyOf(whole.size))
        for (bad in listOf(list(5), list(100, listOf(Triple(100L, 899_950L, 1L))), list(100, listOf(Triple(100L, 0L, 3L))), image)) {
            val t = FakeStick(1 shl 20)
            assertThrows(IOException::class.java) { write(bad, t) }
            assertTrue(t.data.all { it.toInt() == 0x55 })
        }
        assertThrows(IOException::class.java) { write(list(whole.size.toLong()), FakeStick(1 shl 20, 4096)) }
    }
}
