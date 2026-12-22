package com.ingun.explorer

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.le.AdvertiseCallback
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertiseSettings
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.net.wifi.p2p.WifiP2pConfig
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.os.SystemClock
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * The Android half of lib/core/radio.dart: finds CloudShare devices with
 * Bluetooth, carries short messages to them and opens or joins a temporary
 * Wi-Fi network.
 *
 * A message is written to CALL in pieces, each led by a byte telling whether it
 * is the first (1) and the last (2). The answer is then read from ANSWER, which
 * is empty until the other side has one.
 */
@SuppressLint("MissingPermission") // Every entry checks allowed() first.
class Radio(private val activity: Activity, private val channel: MethodChannel) {
    companion object {
        const val PERMISSIONS = 7
        private val SERVICE: UUID = UUID.fromString("6b1f0001-5c1a-4e0f-9d57-1e6a5f0c1d2e")
        private val CALL: UUID = UUID.fromString("6b1f0002-5c1a-4e0f-9d57-1e6a5f0c1d2e")
        private val ANSWER: UUID = UUID.fromString("6b1f0003-5c1a-4e0f-9d57-1e6a5f0c1d2e")
        private const val BIGGEST = 4096
    }

    private val main = Handler(Looper.getMainLooper())
    private val worker = Executors.newSingleThreadExecutor()
    private val bluetooth = activity.getSystemService(BluetoothManager::class.java)
    private val adapter: BluetoothAdapter? get() = bluetooth?.adapter
    private val wifi = activity.applicationContext.getSystemService(WifiManager::class.java)
    private val links = activity.applicationContext.getSystemService(ConnectivityManager::class.java)

    private var wanted = false
    private var visible = false
    private var front = true
    private var closed = false
    private var pending: MethodChannel.Result? = null

    private val power = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            when (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                BluetoothAdapter.STATE_ON -> if (wanted) tell("state", mapOf("state" to begin()))
                BluetoothAdapter.STATE_TURNING_OFF -> if (wanted) {
                    end()
                    tell("state", mapOf("state" to "off"))
                }
            }
        }
    }

    init {
        channel.setMethodCallHandler(::onCall)
        activity.registerReceiver(power, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
    }

    private fun tell(method: String, args: Map<String, Any?>) = main.post { if (!closed) channel.invokeMethod(method, args) }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "start" -> start(call.argument<Boolean>("visible")!!, call.argument<Boolean>("ask")!!, result)
                "stop" -> {
                    wanted = false
                    end()
                    leave()
                    result.success(null)
                }
                "call" -> {
                    val radio = call.argument<String>("radio")!!
                    val data = call.argument<ByteArray>("data")!!
                    worker.execute {
                        try {
                            val r = talk(radio, data)
                            main.post { result.success(r) }
                        } catch (e: Exception) {
                            main.post { result.error("radio", e.message ?: e.javaClass.simpleName, null) }
                        }
                    }
                }
                "host" -> host(result)
                "join" -> join(call.argument<String>("ssid")!!, call.argument<String>("pass")!!, result)
                "open" -> open(call.argument<String>("ssid")!!, call.argument<String>("pass")!!, result)
                "leave" -> {
                    leave()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("radio", e.message ?: e.javaClass.simpleName, null)
        }
    }

    // ---- permission and power

    private fun needed(): List<String> = when {
        Build.VERSION.SDK_INT >= 33 -> listOf(
            Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_ADVERTISE,
            Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.NEARBY_WIFI_DEVICES,
        )
        Build.VERSION.SDK_INT >= 31 -> listOf(
            Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_ADVERTISE,
            Manifest.permission.BLUETOOTH_CONNECT,
            Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION,
        )
        else -> listOf(Manifest.permission.ACCESS_FINE_LOCATION)
    }

    private fun has(p: String) = activity.checkSelfPermission(p) == PackageManager.PERMISSION_GRANTED

    /** Finding devices works without the location that hotspots need on Android 12. */
    private fun allowed() = needed().all { has(it) || (Build.VERSION.SDK_INT >= 31 && it.contains("LOCATION")) }

    private fun start(visible: Boolean, ask: Boolean, result: MethodChannel.Result) {
        this.visible = visible
        wanted = true
        if (needed().all(::has)) return result.success(begin(ask))
        if (!ask) return result.success(if (allowed()) begin() else "denied")
        pending?.success("denied")
        pending = result
        activity.requestPermissions(needed().toTypedArray(), PERMISSIONS)
    }

    fun answered() {
        val r = pending ?: return
        pending = null
        r.success(if (allowed()) begin(true) else "denied")
    }

    private fun begin(ask: Boolean = false): String {
        val a = adapter
        if (a == null || !activity.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)) return "missing"
        if (!allowed()) return "denied"
        if (!a.isEnabled) {
            if (ask) {
                @Suppress("DEPRECATION")
                activity.startActivityForResult(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), PERMISSIONS)
            }
            return "off"
        }
        if (visible) serve()
        if (front) {
            if (visible) advertise()
            scan()
        }
        return "on"
    }

    /** Looking around only happens while the app is on screen. */
    fun foreground(on: Boolean) {
        front = on
        if (!wanted || adapter?.isEnabled != true || !allowed()) return
        if (on) begin() else quiet()
    }

    private fun quiet() {
        try {
            if (scanning) adapter?.bluetoothLeScanner?.stopScan(scanner)
            if (advertising) adapter?.bluetoothLeAdvertiser?.stopAdvertising(advertiser)
        } catch (_: Exception) {
            // Bluetooth was just switched off.
        }
        scanning = false
        advertising = false
    }

    private fun end() {
        quiet()
        try {
            server?.close()
        } catch (_: Exception) {
        }
        server = null
        inbox.clear()
        outbox.clear()
        worker.execute { hangUp() }
    }

    fun close() {
        closed = true
        wanted = false
        activity.unregisterReceiver(power)
        end()
        leave()
        worker.shutdown()
    }

    // ---- being found

    private var advertising = false
    private val advertiser = object : AdvertiseCallback() {
        override fun onStartFailure(errorCode: Int) {
            advertising = errorCode == ADVERTISE_FAILED_ALREADY_STARTED
        }
    }

    private fun advertise() {
        if (advertising) return
        val a = adapter?.bluetoothLeAdvertiser ?: return
        advertising = true
        a.startAdvertising(
            AdvertiseSettings.Builder()
                .setAdvertiseMode(AdvertiseSettings.ADVERTISE_MODE_BALANCED)
                .setTxPowerLevel(AdvertiseSettings.ADVERTISE_TX_POWER_MEDIUM)
                .setConnectable(true)
                .build(),
            AdvertiseData.Builder().addServiceUuid(ParcelUuid(SERVICE)).build(),
            advertiser,
        )
    }

    private var server: BluetoothGattServer? = null
    private val inbox = ConcurrentHashMap<String, ByteArrayOutputStream>()
    private val outbox = ConcurrentHashMap<String, ByteArray>()

    private fun serve() {
        if (server != null) return
        val s = bluetooth.openGattServer(activity.applicationContext, answering) ?: return
        server = s
        val service = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY)
        service.addCharacteristic(
            BluetoothGattCharacteristic(CALL, BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE),
        )
        service.addCharacteristic(
            BluetoothGattCharacteristic(ANSWER, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ),
        )
        s.addService(service)
    }

    private val answering = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                inbox.remove(device.address)
                outbox.remove(device.address)
            }
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice, requestId: Int, characteristic: BluetoothGattCharacteristic,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?,
        ) {
            val who = device.address
            val ok = characteristic.uuid == CALL && !preparedWrite && offset == 0 && value != null && value.isNotEmpty()
            if (responseNeeded) {
                server?.sendResponse(device, requestId, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_REQUEST_NOT_SUPPORTED, 0, null)
            }
            if (!ok) return
            val flags = value!![0].toInt()
            if (flags and 1 != 0) {
                outbox.remove(who)
                inbox[who] = ByteArrayOutputStream()
            }
            val b = inbox[who] ?: return
            if (b.size() + value.size > BIGGEST) {
                inbox.remove(who)
                return
            }
            b.write(value, 1, value.size - 1)
            if (flags and 2 == 0) return
            inbox.remove(who)
            main.post {
                if (closed) return@post
                channel.invokeMethod(
                    "call", mapOf("data" to b.toByteArray()),
                    object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            outbox[who] = result as? ByteArray ?: "{}".toByteArray()
                        }

                        override fun error(code: String, message: String?, details: Any?) = success(null)
                        override fun notImplemented() = success(null)
                    },
                )
            }
        }

        override fun onCharacteristicReadRequest(
            device: BluetoothDevice, requestId: Int, offset: Int, characteristic: BluetoothGattCharacteristic,
        ) {
            val a = (if (characteristic.uuid == ANSWER) outbox[device.address] else null) ?: ByteArray(0)
            val ok = offset <= a.size
            server?.sendResponse(
                device, requestId, if (ok) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_INVALID_OFFSET, offset,
                if (ok) a.copyOfRange(offset, a.size) else null,
            )
        }
    }

    // ---- finding others

    private var scanning = false
    private val told = HashMap<String, Long>()
    private val scanner = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val who = result.device.address
            val now = SystemClock.elapsedRealtime()
            if (now - (told[who] ?: -9999) < 3000) return
            if (told.size > 500) told.clear()
            told[who] = now
            tell("seen", mapOf("radio" to who))
        }

        override fun onScanFailed(errorCode: Int) {
            scanning = errorCode == SCAN_FAILED_ALREADY_STARTED
        }
    }

    private fun scan() {
        if (scanning) return
        val s = adapter?.bluetoothLeScanner ?: return
        scanning = true
        s.startScan(
            listOf(ScanFilter.Builder().setServiceUuid(ParcelUuid(SERVICE)).build()),
            ScanSettings.Builder().setScanMode(ScanSettings.SCAN_MODE_BALANCED).build(),
            scanner,
        )
    }

    /** One connection, kept for a while because questions come in rows. */
    private inner class Line(val who: String) : BluetoothGattCallback() {
        val events = LinkedBlockingQueue<Triple<String, Int, ByteArray?>>()
        var gatt: BluetoothGatt? = null
        var mtu = 23

        @Volatile
        var up = false

        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            up = newState == BluetoothProfile.STATE_CONNECTED
            events.put(Triple(if (up) "up" else "down", status, null))
        }

        override fun onMtuChanged(g: BluetoothGatt, size: Int, status: Int) {
            if (status == BluetoothGatt.GATT_SUCCESS) mtu = size
            events.put(Triple("mtu", status, null))
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) = events.put(Triple("services", status, null))

        override fun onCharacteristicWrite(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) =
            events.put(Triple("write", status, null))

        @Deprecated("The replacement needs Android 13")
        @Suppress("DEPRECATION")
        override fun onCharacteristicRead(g: BluetoothGatt, c: BluetoothGattCharacteristic, status: Int) =
            events.put(Triple("read", status, c.value))

        fun await(what: String, seconds: Long = 6): Triple<String, Int, ByteArray?> {
            val until = SystemClock.elapsedRealtime() + seconds * 1000
            while (true) {
                val e = events.poll(until - SystemClock.elapsedRealtime(), TimeUnit.MILLISECONDS) ?: throw IOException("No answer over Bluetooth")
                if (e.first == "down") throw IOException("Bluetooth link lost (${e.second})")
                if (e.first == what) return e
            }
        }
    }

    private var line: Line? = null
    private val idle = Runnable { if (!worker.isShutdown) worker.execute { hangUp() } }

    private fun hangUp() {
        val l = line
        line = null
        try {
            l?.gatt?.disconnect()
            l?.gatt?.close()
        } catch (_: Exception) {
        }
    }

    private fun dial(who: String): Line {
        line?.let { if (it.who == who && it.up) return it }
        hangUp()
        val a = adapter
        if (a == null || !a.isEnabled || !allowed()) throw IOException("Bluetooth is off")
        val l = Line(who)
        line = l
        l.gatt = a.getRemoteDevice(who).connectGatt(activity.applicationContext, false, l, BluetoothDevice.TRANSPORT_LE)
        val g = l.gatt ?: throw IOException("Bluetooth is busy")
        l.await("up", 8)
        if (g.requestMtu(247)) l.await("mtu")
        if (!g.discoverServices()) throw IOException("Bluetooth is busy")
        l.await("services")
        return l
    }

    private fun talk(who: String, data: ByteArray): ByteArray {
        main.removeCallbacks(idle)
        try {
            return try {
                say(dial(who), data)
            } catch (e: IOException) {
                // Android's first attempt often fails for no lasting reason.
                hangUp()
                say(dial(who), data)
            }
        } catch (e: IOException) {
            hangUp()
            throw e
        } finally {
            main.postDelayed(idle, 6000)
        }
    }

    @Suppress("DEPRECATION")
    private fun say(l: Line, data: ByteArray): ByteArray {
        val g = l.gatt!!
        val service = g.getService(SERVICE) ?: throw IOException("Not a CloudShare device")
        val call = service.getCharacteristic(CALL)
        val answer = service.getCharacteristic(ANSWER)
        if (call == null || answer == null) throw IOException("Not a CloudShare device")
        l.events.clear()
        val size = l.mtu - 4
        var at = 0
        do {
            val n = minOf(size, data.size - at)
            val flags = (if (at == 0) 1 else 0) or (if (at + n == data.size) 2 else 0)
            call.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            call.value = byteArrayOf(flags.toByte()) + data.copyOfRange(at, at + n)
            if (!g.writeCharacteristic(call)) throw IOException("Bluetooth is busy")
            if (l.await("write").second != BluetoothGatt.GATT_SUCCESS) throw IOException("The device refused the message")
            at += n
        } while (at < data.size)
        repeat(50) {
            if (!g.readCharacteristic(answer)) throw IOException("Bluetooth is busy")
            val r = l.await("read")
            if (r.second != BluetoothGatt.GATT_SUCCESS) throw IOException("The device gave no answer")
            r.third?.let { if (it.isNotEmpty()) return it }
            Thread.sleep(100)
        }
        throw IOException("The device gave no answer")
    }

    // ---- temporary Wi-Fi

    private var hotspot: WifiManager.LocalOnlyHotspotReservation? = null
    private var joined: ConnectivityManager.NetworkCallback? = null

    private fun host(result: MethodChannel.Result) {
        leave()
        wifi.startLocalOnlyHotspot(
            object : WifiManager.LocalOnlyHotspotCallback() {
                override fun onStarted(r: WifiManager.LocalOnlyHotspotReservation) {
                    hotspot = r
                    result.success(credentials(r))
                }

                override fun onStopped() {
                    hotspot = null
                }

                override fun onFailed(reason: Int) = result.error("radio", "Hotspot failed ($reason)", null)
            },
            main,
        )
    }

    private val direct = activity.applicationContext.getSystemService(WifiP2pManager::class.java)
    private var group: WifiP2pManager.Channel? = null

    /**
     * Opens a network with a name and password of our choosing. The hotspot
     * above picks its own, which nobody would want to type.
     */
    private fun open(ssid: String, pass: String, result: MethodChannel.Result) {
        leave()
        val d = direct
        if (Build.VERSION.SDK_INT < 29 || d == null) return result.success(false)
        val c = d.initialize(activity.applicationContext, Looper.getMainLooper(), null) ?: return result.success(false)
        group = c
        val config = WifiP2pConfig.Builder().setNetworkName(ssid).setPassphrase(pass).build()
        var tries = 0
        fun fail() {
            if (group === c) leave()
            result.success(false)
        }
        // The system says yes before the network is up.
        fun check() {
            if (group !== c) return result.success(false)
            d.requestGroupInfo(c) { g ->
                when {
                    g != null && g.networkName == ssid -> result.success(true)
                    ++tries > 30 -> fail()
                    else -> main.postDelayed(::check, 500)
                }
            }
        }
        fun create(again: Boolean) {
            d.createGroup(c, config, object : WifiP2pManager.ActionListener {
                override fun onSuccess() = check()

                // An older group, perhaps another app's, may still be ending.
                override fun onFailure(reason: Int) {
                    if (again && reason == WifiP2pManager.BUSY) main.postDelayed({ create(false) }, 2000) else fail()
                }
            })
        }
        create(true)
    }

    @Suppress("DEPRECATION")
    private fun credentials(r: WifiManager.LocalOnlyHotspotReservation): Map<String, String>? {
        if (Build.VERSION.SDK_INT >= 30) {
            val c = r.softApConfiguration
            val name = if (Build.VERSION.SDK_INT >= 33) {
                // The name in quotes, or its bytes as hex when it is not text.
                c.wifiSsid?.toString()?.removeSurrounding("\"")
            } else {
                c.ssid
            }
            return if (name == null) null else mapOf("ssid" to name, "pass" to (c.passphrase ?: ""))
        }
        val c = r.wifiConfiguration ?: return null
        return mapOf("ssid" to c.SSID.removeSurrounding("\""), "pass" to c.preSharedKey.removeSurrounding("\""))
    }

    private fun join(ssid: String, pass: String, result: MethodChannel.Result) {
        leave()
        if (Build.VERSION.SDK_INT < 29) return result.success(false)
        val spec = WifiNetworkSpecifier.Builder().setSsid(ssid).setWpa2Passphrase(pass).build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            // The network leads to the other device only, not to the internet.
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(spec)
            .build()
        var open = true
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                if (joined !== this) return
                links.bindProcessToNetwork(network)
                if (open) result.success(true)
                open = false
            }

            override fun onUnavailable() {
                if (joined === this) joined = null
                if (open) result.success(false)
                open = false
            }

            override fun onLost(network: Network) {
                if (joined === this) links.bindProcessToNetwork(null)
            }
        }
        joined = cb
        links.requestNetwork(request, cb, main, 50_000)
    }

    private fun leave() {
        hotspot?.close()
        hotspot = null
        group?.let { c ->
            direct?.removeGroup(c, null)
            if (Build.VERSION.SDK_INT >= 27) main.postDelayed({ c.close() }, 1000)
        }
        group = null
        joined?.let {
            links.bindProcessToNetwork(null)
            try {
                links.unregisterNetworkCallback(it)
            } catch (_: IllegalArgumentException) {
                // It already ended by itself.
            }
        }
        joined = null
    }
}
