package com.ingun.explorer

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipDescription
import android.content.Intent
import android.net.Uri

/** Sends files on to other apps, which use the person's own account there. */
object Share {
    private val apps = mapOf(
        "line" to listOf("jp.naver.line.android"),
        "telegram" to listOf("org.telegram.messenger", "org.telegram.messenger.web", "org.thunderdog.challegram"),
        "compress" to listOf("com.ingun.compress"),
        "editor" to listOf("com.ingunsofttech.texteditor"),
    )

    private fun files(a: Activity, paths: List<String>): Intent {
        val uris = ArrayList(paths.map { Files.uri(a, it) })
        val types = paths.map { Files.mime(it) }.distinct()
        val i = Intent(if (uris.size == 1) Intent.ACTION_SEND else Intent.ACTION_SEND_MULTIPLE)
        i.type = types.singleOrNull() ?: types.map { it.substringBefore('/') }.distinct().singleOrNull()?.let { "$it/*" } ?: "*/*"
        if (uris.size == 1) i.putExtra(Intent.EXTRA_STREAM, uris[0]) else i.putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        // The permission to read travels with the clip.
        i.clipData = ClipData(ClipDescription("files", types.toTypedArray()), ClipData.Item(uris[0])).apply {
            for (u in uris.drop(1)) addItem(ClipData.Item(u))
        }
        return i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }

    private fun start(a: Activity, i: Intent) = try {
        a.startActivity(i)
        true
    } catch (_: ActivityNotFoundException) {
        false
    }

    fun to(a: Activity, app: String, paths: List<String>): String {
        val names = apps[app]!!
        val i = files(a, paths)
        if (names.any { start(a, i.setPackage(it)) }) return "ok"
        val there = names.any { a.packageManager.getLaunchIntentForPackage(it) != null }
        return if (there && paths.size > 1) "single" else "missing"
    }

    fun has(a: Activity, app: String) = apps[app]!!.any { a.packageManager.getLaunchIntentForPackage(it) != null }

    fun isEditor(packageName: String) = packageName in apps["editor"]!!

    /** Unlike the others, the editor may write to the file, also after it was closed in between. */
    fun edit(a: Activity, path: String): Boolean {
        // Always as text: Android takes .ts for a video, which the editor would not be offered.
        val i = Intent(Intent.ACTION_EDIT).setDataAndType(Files.uri(a, path), "text/plain").addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION,
        )
        return apps["editor"]!!.any { start(a, i.setPackage(it)) }
    }

    fun sheet(a: Activity, paths: List<String>) = start(a, Intent.createChooser(files(a, paths), null))

    fun mail(a: Activity, paths: List<String>, to: List<String>, subject: String, text: String): Boolean {
        val i = files(a, paths)
        i.putExtra(Intent.EXTRA_EMAIL, to.toTypedArray())
        i.putExtra(Intent.EXTRA_SUBJECT, subject)
        i.putExtra(Intent.EXTRA_TEXT, text)
        // Leaves only apps that write mail.
        i.selector = Intent(Intent.ACTION_SENDTO, Uri.parse("mailto:"))
        return start(a, i)
    }

    fun url(a: Activity, url: String) = start(a, Intent(Intent.ACTION_VIEW, Uri.parse(url)))
}
