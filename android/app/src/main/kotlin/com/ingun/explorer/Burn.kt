package com.ingun.explorer

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import java.io.IOException
import java.io.RandomAccessFile

/** Writes images to USB drives. Android has no way to write CDs and DVDs. */
object Burn {
    private const val ALLOWED = "com.ingun.explorer.USB_ALLOWED"

    @Volatile
    var stopped = false

    /** The part of a device that is a drive: mass storage, SCSI, bulk-only. */
    private fun drive(d: UsbDevice): UsbInterface? = (0 until d.interfaceCount).map { d.getInterface(it) }
        .firstOrNull { it.interfaceClass == UsbConstants.USB_CLASS_MASS_STORAGE && it.interfaceSubclass == 6 && it.interfaceProtocol == 0x50 }

    private fun id(d: UsbDevice) = "${d.vendorId}|${d.productId}|${d.deviceName}"

    fun targets(c: Context): List<Map<String, Any>> = c.getSystemService(UsbManager::class.java).deviceList.values.filter { drive(it) != null }.map {
        mapOf(
            "device" to it.deviceName,
            "id" to id(it),
            "name" to listOfNotNull(it.manufacturerName?.trim(), it.productName?.trim()).filter { s -> s.isNotEmpty() }.joinToString(" ").ifEmpty { "USB" },
            // Asking the drive itself would tear it away from Android.
            "size" to 0L,
        )
    }

    /** Has Android ask whether this app may use the drive. */
    fun allow(c: Context, device: String, done: (Boolean) -> Unit) {
        val usb = c.getSystemService(UsbManager::class.java)
        val d = usb.deviceList[device] ?: return done(false)
        if (usb.hasPermission(d)) return done(true)
        val heard = object : BroadcastReceiver() {
            override fun onReceive(x: Context, i: Intent) {
                c.unregisterReceiver(this)
                done(usb.hasPermission(d))
            }
        }
        val filter = IntentFilter(ALLOWED)
        if (Build.VERSION.SDK_INT >= 33) {
            c.registerReceiver(heard, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            c.registerReceiver(heard, filter)
        }
        // Android adds the answer to it, so it has to stay changeable.
        val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
        usb.requestPermission(d, PendingIntent.getBroadcast(c, 0, Intent(ALLOWED).setPackage(c.packageName), flags))
    }

    /** Opens the drive, which takes it away from Android, and asks it for its size. */
    private fun <T> use(c: Context, device: String, id: String, work: (UsbStick) -> T): T {
        val usb = c.getSystemService(UsbManager::class.java)
        val d = usb.deviceList[device]?.takeIf { id(it) == id } ?: throw IOException("The drive is not there any more")
        val part = drive(d)!!
        val ends = (0 until part.endpointCount).map { part.getEndpoint(it) }.filter { it.type == UsbConstants.USB_ENDPOINT_XFER_BULK }
        val out = ends.first { it.direction == UsbConstants.USB_DIR_OUT }
        val into = ends.first { it.direction == UsbConstants.USB_DIR_IN }
        val link = usb.openDevice(d) ?: throw IOException("Android did not open the drive")
        try {
            // Has Android let go of its files.
            if (!link.claimInterface(part, true)) throw IOException("The drive is in use")
            if (part.alternateSetting != 0) link.setInterface(part)
            return work(UsbStick(Line(link, part, out, into)).apply { start() })
        } finally {
            link.releaseInterface(part)
            link.close()
        }
    }

    fun size(c: Context, device: String, id: String): Long = use(c, device, id) { it.size }

    /** [layout]: the list of pieces, for an image whose files go on the drive. */
    fun write(c: Context, path: String, layout: String?, device: String, id: String, check: Boolean, report: (String, Double) -> Boolean): String =
        RandomAccessFile(path, "r").use { image ->
            val own = layout?.let { RandomAccessFile(it, "r") }
            own.use { use(c, device, id) { stick -> writeImage(ImageSource(image, own), stick, check, report) } }
        }

    private class Line(val link: UsbDeviceConnection, val part: UsbInterface, val out: UsbEndpoint, val into: UsbEndpoint) : UsbLine {
        // Slow sticks pause for many seconds while they make room.
        private val wait = 30_000

        override fun send(data: ByteArray, at: Int, count: Int) = link.bulkTransfer(out, data, at, count, wait)

        override fun receive(data: ByteArray, at: Int, count: Int) = link.bulkTransfer(into, data, at, count, wait)

        override fun clear(sending: Boolean) {
            link.controlTransfer(0x02, 0x01, 0, (if (sending) out else into).address, null, 0, 5000)
        }

        override fun reset() {
            link.controlTransfer(0x21, 0xFF, 0, part.id, null, 0, 5000)
            clear(false)
            clear(true)
        }
    }
}
