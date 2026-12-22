package com.ingun.explorer

import android.app.Activity
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Bundle
import android.os.Environment
import android.provider.DocumentsContract
import java.io.File

/** Turns another app's request for a folder into one for our window, then goes away. */
class OpenFolder : Activity() {
    companion object {
        const val PATH = "ingun.path"

        fun isOn(c: Context) =
            c.packageManager.getComponentEnabledSetting(ComponentName(c, OpenFolder::class.java)) == PackageManager.COMPONENT_ENABLED_STATE_ENABLED

        fun set(c: Context, on: Boolean) = c.packageManager.setComponentEnabledSetting(
            ComponentName(c, OpenFolder::class.java),
            if (on) PackageManager.COMPONENT_ENABLED_STATE_ENABLED else PackageManager.COMPONENT_ENABLED_STATE_DEFAULT,
            PackageManager.DONT_KILL_APP,
        )

        /** Only folders of the phone's own storage have a path; others open the start page. */
        private fun path(u: Uri?): String {
            if (u == null) return ""
            if (u.scheme == "file") return u.path ?: ""
            if (u.authority != "com.android.externalstorage.documents") return ""
            val id = try {
                if (DocumentsContract.isTreeUri(u)) DocumentsContract.getTreeDocumentId(u) else u.pathSegments.getOrNull(1) ?: ""
            } catch (_: IllegalArgumentException) {
                return ""
            }
            val volume = id.substringBefore(':')
            val root = if (volume == "primary") Environment.getExternalStorageDirectory() else File("/storage", volume)
            return File(root, id.substringAfter(':', "")).path
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        startActivity(
            Intent(this, MainActivity::class.java)
                .putExtra(PATH, path(intent.data))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        )
        finish()
    }
}
