package de.doen1el.calibreWebCompanion

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import es.antonborri.home_widget.HomeWidgetPlugin
import org.json.JSONArray

private const val COVER_DIMEN = 256

class ShelfWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory =
        ShelfRemoteViewsFactory(applicationContext)
}

private data class ShelfItem(
    val uuid: String,
    val title: String,
    val authors: String,
    val cover: String,
    val coverUri: Uri? = null
)

private class ShelfRemoteViewsFactory(private val context: Context) :
    RemoteViewsService.RemoteViewsFactory {

    private var items: List<ShelfItem> = emptyList()
    private var palette: WidgetTheming.Palette? = null

    override fun onCreate() = Unit

    override fun onDataSetChanged() {
        val data = HomeWidgetPlugin.getData(context)
        palette = WidgetTheming.palette(context, data)

        // Thumbnails are made here, off the host's thread, so getViewAt only
        // hands out URIs (#238).
        val radius = 8f * context.resources.displayMetrics.density
        items = parse(data.getString("sh_json", "") ?: "").map { item ->
            if (item.cover.isEmpty()) {
                item
            } else {
                item.copy(
                    coverUri = runCatching {
                        WidgetCoverProvider.thumbnailUri(context, item.cover, COVER_DIMEN, radius)
                    }.getOrNull()
                )
            }
        }
        WidgetCoverProvider.pruneThumbnails(
            context,
            items.mapNotNull { it.coverUri?.lastPathSegment }.toSet()
        )
    }

    override fun onDestroy() {
        items = emptyList()
    }

    override fun getCount(): Int = items.size

    override fun getViewAt(position: Int): RemoteViews {
        val views = RemoteViews(context.packageName, R.layout.widget_shelf_item)
        val item = items.getOrNull(position) ?: return views

        views.setTextViewText(R.id.item_title, item.title)
        views.setTextViewText(R.id.item_authors, item.authors)
        views.setContentDescription(R.id.item_cover, item.title)

        val coverUri = item.coverUri
        if (coverUri != null) {
            views.setImageViewUri(R.id.item_cover, coverUri)
        } else {
            views.setImageViewResource(R.id.item_cover, R.drawable.widget_cover_placeholder)
        }

        palette?.let { p ->
            views.setTextColor(R.id.item_title, p.onBackground)
            views.setTextColor(R.id.item_authors, WidgetTheming.muted(p.onBackground))
        }

        val target = "calibrewebcompanion://widget/book?uuid=${item.uuid}"
        views.setOnClickFillInIntent(
            R.id.item_root,
            Intent()
                .setData(Uri.parse(target))
                .putExtra(MainActivity.EXTRA_WIDGET_URI, target)
        )

        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.toLong()

    override fun hasStableIds(): Boolean = true

    private fun parse(json: String): List<ShelfItem> {
        if (json.isEmpty()) return emptyList()
        return runCatching {
            val array = JSONArray(json)
            (0 until array.length()).mapNotNull { index ->
                val entry = array.optJSONObject(index) ?: return@mapNotNull null
                ShelfItem(
                    uuid = entry.optString("uuid"),
                    title = entry.optString("title"),
                    authors = entry.optString("authors"),
                    cover = entry.optString("cover")
                )
            }
        }.getOrDefault(emptyList())
    }
}
