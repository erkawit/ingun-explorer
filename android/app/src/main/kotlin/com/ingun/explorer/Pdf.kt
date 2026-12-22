package com.ingun.explorer

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import java.io.ByteArrayOutputStream
import java.io.File
import kotlin.math.sqrt

/** Pages of a PDF for the preview. A file with a password throws. */
object Pdf {
    private const val MOST_PIXELS = 16_000_000.0

    private fun <T> open(path: String, use: (PdfRenderer) -> T): T =
        ParcelFileDescriptor.open(File(path), ParcelFileDescriptor.MODE_READ_ONLY).use { fd -> PdfRenderer(fd).use(use) }

    /** Width and height of every page, one after the other, in points. */
    fun pages(path: String): DoubleArray = open(path) { pdf ->
        DoubleArray(pdf.pageCount * 2).also { out ->
            for (i in 0 until pdf.pageCount) pdf.openPage(i).use {
                out[i * 2] = it.width.toDouble()
                out[i * 2 + 1] = it.height.toDouble()
            }
        }
    }

    fun page(path: String, index: Int, width: Int): ByteArray = open(path) { pdf ->
        pdf.openPage(index).use { page ->
            var w = width.toDouble()
            var h = w * page.height / page.width
            if (w * h > MOST_PIXELS) sqrt(MOST_PIXELS / (w * h)).let { w *= it; h *= it }
            val picture = Bitmap.createBitmap(w.toInt().coerceAtLeast(1), h.toInt().coerceAtLeast(1), Bitmap.Config.ARGB_8888)
            picture.eraseColor(Color.WHITE)
            page.render(picture, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
            ByteArrayOutputStream().also { picture.compress(Bitmap.CompressFormat.PNG, 100, it) }.toByteArray().also { picture.recycle() }
        }
    }
}
