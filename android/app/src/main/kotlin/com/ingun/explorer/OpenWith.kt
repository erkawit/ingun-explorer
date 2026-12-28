package com.ingun.explorer

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ResolveInfo
import android.graphics.Bitmap
import android.graphics.Canvas
import java.io.ByteArrayOutputStream

/** Apps that open a kind of file. An empty id is the one Android itself would use. */
object OpenWith {
    private const val ICON = 96

    fun view(c: Context, path: String, type: String = Files.mime(path)): Intent =
        Intent(Intent.ACTION_VIEW).setDataAndType(Files.uri(c, path), type).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)

    private fun id(r: ResolveInfo) = ComponentName(r.activityInfo.packageName, r.activityInfo.name).flattenToShortString()

    private fun info(c: Context, r: ResolveInfo, id: String): Map<String, Any?> {
        val pm = c.packageManager
        val icon = try {
            val b = Bitmap.createBitmap(ICON, ICON, Bitmap.Config.ARGB_8888)
            r.loadIcon(pm).apply { setBounds(0, 0, ICON, ICON) }.draw(Canvas(b))
            ByteArrayOutputStream().also { b.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray()
        } catch (_: Exception) {
            null
        }
        return mapOf("id" to id, "name" to r.loadLabel(pm).toString(), "icon" to icon)
    }

    /** Android's own choice, or null where it would ask each time. */
    private fun usual(c: Context, path: String, among: List<ResolveInfo>): ResolveInfo? {
        val r = c.packageManager.resolveActivity(view(c, path), PackageManager.MATCH_DEFAULT_ONLY) ?: return null
        // Its "which app?" window is not one of the apps.
        return r.takeIf { x -> among.any { id(it) == id(x) } }
    }

    private fun query(c: Context, i: Intent) = c.packageManager.queryIntentActivities(i, PackageManager.MATCH_DEFAULT_ONLY)
        .filter { it.activityInfo.exported && it.activityInfo.packageName != c.packageName }

    fun appFor(c: Context, path: String, id: String): Map<String, Any?>? {
        if (id.isEmpty()) return usual(c, path, query(c, view(c, path)))?.let { info(c, it, "") }
        val own = ComponentName.unflattenFromString(id) ?: return null
        return c.packageManager.resolveActivity(Intent().setComponent(own), 0)?.let { info(c, it, id) }
    }

    fun appsFor(c: Context, path: String, all: Boolean): List<Map<String, Any?>> {
        val fit = query(c, view(c, path))
        val usual = usual(c, path, fit)?.let(::id)
        // Some apps list several screens, which would all look the same here.
        val known = fit.map { it.activityInfo.packageName }.toSet()
        val more = if (!all) emptyList() else query(c, view(c, path, "*/*"))
            .filter { it.activityInfo.packageName !in known }
            .distinctBy { it.activityInfo.packageName }
            .sortedBy { it.loadLabel(c.packageManager).toString().lowercase() }
        return (fit.sortedByDescending { id(it) == usual } + more).map { info(c, it, if (id(it) == usual) "" else id(it)) }
    }

    fun open(a: Activity, path: String, id: String): Boolean {
        val own = ComponentName.unflattenFromString(id) ?: return false
        if (Share.isEditor(own.packageName)) return Share.edit(a, path)
        return try {
            a.startActivity(view(a, path).setComponent(own))
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            // An update can close a screen that used to be open to others.
            false
        }
    }
}
