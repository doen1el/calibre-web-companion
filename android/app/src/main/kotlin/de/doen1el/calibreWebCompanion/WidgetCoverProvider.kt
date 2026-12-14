package de.doen1el.calibreWebCompanion

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.graphics.Bitmap
import android.net.Uri
import android.os.ParcelFileDescriptor
import java.io.File
import java.io.FileNotFoundException

/**
 * Serves the shelf widget's cover thumbnails to the launcher.
 *
 * Since Android 15 the system turns a widget's RemoteViewsService into one
 * RemoteCollectionItems list and silently drops every item past its bitmap
 * budget, so covers sent as bitmaps cut long shelves off (#233, #238). Covers
 * sent as URIs cost that budget nothing.
 *
 * Read-only, and only for the thumbnails this app writes for the widget.
 */
class WidgetCoverProvider : ContentProvider() {

    override fun onCreate(): Boolean = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        if (mode != "r") throw SecurityException("Read-only")
        val ctx = context ?: throw FileNotFoundException()
        val name = uri.lastPathSegment ?: throw FileNotFoundException()

        val dir = thumbDir(ctx).canonicalFile
        val file = File(dir, name).canonicalFile
        if (file.parentFile != dir || !file.isFile) throw FileNotFoundException(name)

        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    override fun getType(uri: Uri): String = "image/png"

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<out String>?
    ): Int = 0

    companion object {
        private fun thumbDir(context: Context) = File(context.cacheDir, "widget_thumbs")

        /**
         * A scaled, rounded thumbnail of [coverPath] as a content URI. The file
         * name carries the source's modification time, so a changed cover gets a
         * new URI and the launcher does not keep showing the old one.
         */
        fun thumbnailUri(context: Context, coverPath: String, maxDimen: Int, radius: Float): Uri? {
            val source = File(coverPath)
            if (!source.isFile) return null

            val dir = thumbDir(context)
            if (!dir.isDirectory && !dir.mkdirs()) return null

            val name = "t_${source.name.hashCode().toUInt()}_${source.lastModified()}_$maxDimen.png"
            val thumb = File(dir, name)
            if (!thumb.isFile || thumb.length() == 0L) {
                val decoded = WidgetImages.decodeScaledCover(coverPath, maxDimen) ?: return null
                val rounded = WidgetImages.roundBitmap(decoded, radius)
                decoded.recycle()
                val written = runCatching {
                    thumb.outputStream().use { rounded.compress(Bitmap.CompressFormat.PNG, 100, it) }
                }.getOrDefault(false)
                rounded.recycle()
                if (!written) {
                    thumb.delete()
                    return null
                }
            }

            return Uri.Builder()
                .scheme("content")
                .authority("${context.packageName}.widgetcovers")
                .appendPath(name)
                .build()
        }

        fun pruneThumbnails(context: Context, keep: Set<String>) {
            thumbDir(context).listFiles()?.forEach { file ->
                if (file.name !in keep) file.delete()
            }
        }
    }
}
