package com.ingun.explorer

import android.Manifest
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.ClipData
import android.content.ClipDescription
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.Point
import android.graphics.pdf.PdfRenderer
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.StatFs
import android.os.storage.StorageManager
import android.provider.OpenableColumns
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.view.DragAndDropPermissions
import android.view.DragEvent
import android.view.View
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.nio.charset.Charset
import java.security.KeyStore
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** The Android half of lib/core/native.dart. */
class MainActivity : FlutterActivity() {
    companion object {
        /** Files behind the current drag, so our own windows get real paths. */
        private var dragLabel: String? = null
        private var dragPaths: List<String> = emptyList()
        private var nextToken = 1
        private const val KEY = "ingun-passwords"
    }

    private val pool = Executors.newFixedThreadPool(3)
    private val main = Handler(Looper.getMainLooper())
    private lateinit var channel: MethodChannel
    private var radio: Radio? = null
    private val drops = HashMap<Int, Pair<List<Uri>, DragAndDropPermissions?>>()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ingun/native")
        channel.setMethodCallHandler(::onCall)
        radio = Radio(this, MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ingun/radio"))
    }

    private val mounted = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) = channel.invokeMethod("volumesChanged", null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        openAsked(intent)
    }

    private fun openAsked(i: Intent) {
        val path = i.getStringExtra(OpenFolder.PATH) ?: return
        i.removeExtra(OpenFolder.PATH)
        channel.invokeMethod("openPath", mapOf("path" to path))
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.decorView.setOnDragListener(::onDrag)
        val mounts = IntentFilter().apply {
            for (a in listOf(Intent.ACTION_MEDIA_MOUNTED, Intent.ACTION_MEDIA_EJECT, Intent.ACTION_MEDIA_UNMOUNTED, Intent.ACTION_MEDIA_REMOVED)) addAction(a)
            addDataScheme("file")
        }
        registerReceiver(mounted, mounts)
        if (savedInstanceState == null) openAsked(intent)
    }

    override fun onStart() {
        super.onStart()
        radio?.foreground(true)
    }

    override fun onStop() {
        radio?.foreground(false)
        super.onStop()
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == Radio.PERMISSIONS) radio?.answered()
    }

    override fun onDestroy() {
        unregisterReceiver(mounted)
        radio?.close()
        pool.shutdown()
        super.onDestroy()
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "hasStorage" -> result.success(hasStorage())
                "requestStorage" -> {
                    requestStorage()
                    result.success(null)
                }
                "volumes" -> result.success(volumes())
                // Only the system may unmount, so its own page does it.
                "eject" -> {
                    startActivity(Intent(Settings.ACTION_INTERNAL_STORAGE_SETTINGS))
                    result.success(mapOf("state" to "system"))
                }
                "open" -> result.success(open(call.argument<String>("path")!!))
                "appFor" -> background(result) { OpenWith.appFor(this, call.argument<String>("path")!!, call.argument<String>("app")!!) }
                "appsFor" -> background(result) { OpenWith.appsFor(this, call.argument<String>("path")!!, call.argument<Boolean>("all")!!) }
                "openIn" -> result.success(OpenWith.open(this, call.argument<String>("path")!!, call.argument<String>("app")!!))
                "burnTargets" -> background(result) { Burn.targets(this) }
                "burnAllow" -> Burn.allow(applicationContext, call.argument<String>("device")!!) { ok -> main.post { result.success(ok) } }
                "burnSize" -> background(result) { Burn.size(this, call.argument<String>("device")!!, call.argument<String>("id")!!) }
                "writeImage" -> {
                    Burn.stopped = false
                    // On a thread of its own, because it takes minutes and the
                    // others are for quick work.
                    Thread {
                        val r = try {
                            mapOf("state" to Burn.write(
                                applicationContext, call.argument<String>("path")!!, call.argument<String>("layout"), call.argument<String>("device")!!,
                                call.argument<String>("id")!!, call.argument<Boolean>("check")!!,
                            ) { phase, part ->
                                main.post { channel.invokeMethod("burnProgress", mapOf("phase" to phase, "part" to part)) }
                                !Burn.stopped
                            })
                        } catch (e: Exception) {
                            mapOf("state" to "failed", "why" to (e.message ?: e.javaClass.simpleName))
                        }
                        main.post { result.success(r) }
                    }.start()
                }
                "burnCancel" -> {
                    Burn.stopped = true
                    result.success(null)
                }
                "sevenZip" -> result.success(File(applicationInfo.nativeLibraryDir, "lib7zz.so").takeIf { it.canExecute() }?.path)
                "decodeNames" -> result.success(decodeNames(call.argument<List<ByteArray>>("names")!!, call.argument<String>("language")!!))
                "secondWindow" -> {
                    startActivity(
                        Intent(this, MainActivity::class.java).addFlags(
                            Intent.FLAG_ACTIVITY_LAUNCH_ADJACENT or Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_MULTIPLE_TASK,
                        ),
                    )
                    result.success(null)
                }
                "isDefault" -> result.success(OpenFolder.isOn(this))
                "setDefault" -> {
                    OpenFolder.set(this, call.argument<Boolean>("on") == true)
                    result.success(true)
                }
                "vpnSettings" -> {
                    startActivity(Intent(Settings.ACTION_VPN_SETTINGS))
                    result.success(null)
                }
                "inMultiWindow" -> result.success(isInMultiWindowMode)
                "startDrag" -> {
                    startDrag(call.argument<List<String>>("paths")!!)
                    result.success(null)
                }
                "saveDrop" -> {
                    val drop = drops.remove(call.argument<Int>("token")!!)
                    val dir = call.argument<String>("dir")!!
                    background(result) { saveDrop(drop, dir) }
                }
                "thumb" -> background(result) { thumb(call.argument<String>("path")!!, call.argument<Int>("size")!!) }
                "shareTo" -> result.success(Share.to(this, call.argument<String>("app")!!, call.argument<List<String>>("paths")!!))
                "hasApp" -> result.success(Share.has(this, call.argument<String>("app")!!))
                "editFile" -> result.success(Share.edit(this, call.argument<String>("path")!!))
                "shareSheet" -> result.success(Share.sheet(this, call.argument<List<String>>("paths")!!))
                "mailTo" -> result.success(
                    Share.mail(this, call.argument<List<String>>("paths")!!, call.argument<List<String>>("to")!!, call.argument<String>("subject")!!, call.argument<String>("text")!!),
                )
                "openUrl" -> result.success(Share.url(this, call.argument<String>("url")!!))
                "pdfPages" -> background(result) { Pdf.pages(call.argument<String>("path")!!) }
                "pdfPage" -> background(result) {
                    Pdf.page(call.argument<String>("path")!!, call.argument<Int>("page")!!, call.argument<Int>("width")!!)
                }
                "service" -> {
                    val text = call.argument<String>("text")
                    if (text != null) askNotifications()
                    TransferService.update(applicationContext, text, call.argument<Int>("percent") ?: 0)
                    result.success(null)
                }
                "deviceName" -> result.success(
                    Settings.Global.getString(contentResolver, Settings.Global.DEVICE_NAME) ?: Build.MODEL,
                )
                "protect" -> result.success(protect(call.argument<ByteArray>("data")!!))
                "unprotect" -> result.success(unprotect(call.argument<ByteArray>("data")!!))
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("native", e.message ?: e.javaClass.simpleName, null)
        }
    }

    private fun background(result: MethodChannel.Result, work: () -> Any?) {
        pool.execute {
            try {
                val r = work()
                main.post { result.success(r) }
            } catch (e: Throwable) {
                main.post { result.error("native", e.message ?: e.javaClass.simpleName, null) }
            }
        }
    }

    // ---- storage

    private fun hasStorage() = if (Build.VERSION.SDK_INT >= 30) {
        Environment.isExternalStorageManager()
    } else {
        checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestStorage() {
        if (Build.VERSION.SDK_INT >= 30) {
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION, Uri.parse("package:$packageName")))
            } catch (_: ActivityNotFoundException) {
                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
            }
        } else {
            requestPermissions(arrayOf(Manifest.permission.WRITE_EXTERNAL_STORAGE, Manifest.permission.READ_EXTERNAL_STORAGE), 1)
        }
    }

    private var asked = false

    private fun askNotifications() {
        if (asked || Build.VERSION.SDK_INT < 33) return
        asked = true
        if (checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 2)
        }
    }

    private fun volumes(): List<Map<String, Any>> {
        val sm = getSystemService(StorageManager::class.java)
        // Each volume's app folder starts with the volume's own path; this
        // works on every version, unlike StorageVolume.getDirectory.
        return getExternalFilesDirs(null).filterNotNull().mapNotNull { d ->
            val root = File(d.path.substringBefore("/Android/data"))
            val v = sm.getStorageVolume(d) ?: return@mapNotNull null
            val s = try {
                StatFs(root.path)
            } catch (_: Exception) {
                return@mapNotNull null
            }
            mapOf(
                "path" to root.path,
                "label" to (v.getDescription(this) ?: root.name),
                "free" to s.availableBytes,
                "total" to s.totalBytes,
                "removable" to v.isRemovable,
            )
        }
    }

    // ---- other apps

    private fun open(path: String): Boolean {
        return try {
            startActivity(OpenWith.view(this, path))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private fun clip(paths: List<String>, label: String): ClipData {
        val types = paths.map { Files.mime(it) }.distinct().toTypedArray()
        val c = ClipData(ClipDescription(label, types), ClipData.Item(Files.uri(this, paths[0])))
        for (p in paths.drop(1)) c.addItem(ClipData.Item(Files.uri(this, p)))
        return c
    }

    // ---- drag and drop between windows

    private fun startDrag(paths: List<String>) {
        if (paths.isEmpty()) return
        val label = "ingun:${System.nanoTime()}"
        dragLabel = label
        dragPaths = paths
        // Folders travel only between our own windows; a clip entry still has
        // to exist for the drag to start.
        val files = paths.filter { File(it).isFile }.take(200)
        val data = if (files.isEmpty()) ClipData.newPlainText(label, label) else clip(files, label)
        val name = if (paths.size == 1) File(paths[0]).name else "${File(paths[0]).name}  +${paths.size - 1}"
        window.decorView.startDragAndDrop(
            data,
            Shadow(window.decorView, name),
            null,
            View.DRAG_FLAG_GLOBAL or View.DRAG_FLAG_GLOBAL_URI_READ,
        )
    }

    private class Shadow(view: View, name: String) : View.DragShadowBuilder(view) {
        private val d = view.resources.displayMetrics.density
        private val text = if (name.length > 28) name.take(27) + "…" else name
        private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            textSize = 15 * d
            color = Color.WHITE
        }
        private val back = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = 0xEE0052F5.toInt() }
        private val w = (paint.measureText(text) + 28 * d).toInt()
        private val h = (40 * d).toInt()

        override fun onProvideShadowMetrics(size: Point, touch: Point) {
            size.set(w, h)
            // Above the finger, where it can be read.
            touch.set(w / 2, h + (16 * d).toInt())
        }

        override fun onDrawShadow(canvas: Canvas) {
            canvas.drawRoundRect(0f, 0f, w.toFloat(), h.toFloat(), 10 * d, 10 * d, back)
            canvas.drawText(text, 14 * d, h / 2 + 5 * d, paint)
        }
    }

    private fun onDrag(@Suppress("UNUSED_PARAMETER") v: View, e: DragEvent): Boolean {
        fun at() = hashMapOf<String, Any?>("x" to e.x.toDouble(), "y" to e.y.toDouble())
        when (e.action) {
            DragEvent.ACTION_DRAG_STARTED -> return true
            DragEvent.ACTION_DRAG_LOCATION -> channel.invokeMethod("dragOver", at())
            DragEvent.ACTION_DRAG_EXITED, DragEvent.ACTION_DRAG_ENDED -> channel.invokeMethod("dragLeave", at())
            DragEvent.ACTION_DROP -> {
                val a = at()
                val label = e.clipDescription?.label?.toString()
                if (label != null && label == dragLabel) {
                    a["paths"] = dragPaths
                } else {
                    val c = e.clipData ?: return false
                    val uris = (0 until c.itemCount).mapNotNull { c.getItemAt(it).uri }.filter { it.scheme == "content" }
                    if (uris.isEmpty()) return false
                    val token = nextToken++
                    drops[token] = uris to requestDragAndDropPermissions(e)
                    a["token"] = token
                }
                channel.invokeMethod("dragDrop", a)
            }
        }
        return true
    }

    private fun saveDrop(drop: Pair<List<Uri>, DragAndDropPermissions?>?, dir: String): List<String> {
        val (uris, permission) = drop ?: return emptyList()
        val out = ArrayList<String>()
        try {
            for (u in uris) {
                // The sending app picks the name, so keep only its last part.
                val name = (displayName(u) ?: "file").substringAfterLast('/')
                    .let { if (it.isBlank() || it == "." || it == "..") "file" else it }
                val target = free(File(dir, name))
                val part = File(target.path + ".ingunpart")
                try {
                    val input = contentResolver.openInputStream(u) ?: throw IOException("Cannot read $name")
                    input.use { i -> part.outputStream().use { o -> i.copyTo(o, 256 * 1024) } }
                    if (!part.renameTo(target)) throw IOException("Cannot save $name")
                    out.add(target.path)
                } finally {
                    part.delete()
                }
            }
        } finally {
            main.post { permission?.release() }
        }
        return out
    }

    private fun displayName(u: Uri): String? =
        contentResolver.query(u, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        }

    private fun free(f: File): File {
        if (!f.exists()) return f
        val stem = f.nameWithoutExtension
        val ext = if (f.extension.isEmpty()) "" else ".${f.extension}"
        return generateSequence(2) { it + 1 }.map { File(f.parentFile, "$stem ($it)$ext") }.first { !it.exists() }
    }

    // ---- thumbnails

    private fun thumb(path: String, size: Int): ByteArray? {
        val mime = Files.mime(path)
        val b: Bitmap = when {
            mime == "application/pdf" -> pdfPage(path, size)
            mime.startsWith("video/") -> videoFrame(path, size)
            mime.startsWith("image/") -> {
                val o = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(path, o)
                o.inSampleSize = (maxOf(o.outWidth, o.outHeight) / size).coerceAtLeast(1)
                o.inJustDecodeBounds = false
                BitmapFactory.decodeFile(path, o)
            }
            else -> null
        } ?: return null
        val out = ByteArrayOutputStream()
        b.compress(if (mime == "application/pdf") Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG, 85, out)
        b.recycle()
        return out.toByteArray()
    }

    private fun pdfPage(path: String, size: Int): Bitmap =
        ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { fd ->
            PdfRenderer(fd).use { pdf ->
                pdf.openPage(0).use { page ->
                    val k = size.toFloat() / maxOf(page.width, page.height)
                    val bmp = Bitmap.createBitmap(
                        (page.width * k).toInt().coerceAtLeast(1),
                        (page.height * k).toInt().coerceAtLeast(1),
                        Bitmap.Config.ARGB_8888,
                    )
                    bmp.eraseColor(Color.WHITE)
                    page.render(bmp, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                    bmp
                }
            }
        }

    private fun videoFrame(path: String, size: Int): Bitmap? {
        val r = MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            val b = r.frameAtTime ?: return null
            val k = size.toFloat() / maxOf(b.width, b.height)
            if (k >= 1) return b
            return Bitmap.createScaledBitmap(b, (b.width * k).toInt().coerceAtLeast(1), (b.height * k).toInt().coerceAtLeast(1), true)
        } finally {
            r.release()
        }
    }

    // ---- passwords

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(KEY, null) as? SecretKey)?.let { return it }
        val g = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        g.init(
            KeyGenParameterSpec.Builder(KEY, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .build(),
        )
        return g.generateKey()
    }

    /** Old archives do not say which code page their names are in: the one of the person's language is the best guess. */
    private fun decodeNames(names: List<ByteArray>, language: String): List<String> {
        val page = when (language) {
            "th" -> "x-windows-874"
            "ja" -> "windows-31j"
            "zh" -> "GB18030"
            "ko" -> "x-windows-949"
            "ru" -> "IBM866"
            else -> "IBM850"
        }
        val charset = listOf(page, "TIS-620").firstOrNull { Charset.isSupported(it) }?.let { Charset.forName(it) } ?: Charsets.ISO_8859_1
        return names.map { String(it, charset) }
    }

    private fun protect(data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding").apply { init(Cipher.ENCRYPT_MODE, key()) }
        return c.iv + c.doFinal(data)
    }

    private fun unprotect(data: ByteArray): ByteArray {
        val c = Cipher.getInstance("AES/GCM/NoPadding")
        c.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 0, 12))
        return c.doFinal(data, 12, data.size - 12)
    }
}
