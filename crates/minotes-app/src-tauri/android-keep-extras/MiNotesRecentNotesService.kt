package com.minotes.keepextras

import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray

/**
 * RemoteViewsService feeding the optional Recent Notes list inside the MiNotes
 * Android Home-Screen Widget. Reads up to `recent_count` cached notes from
 * SharedPreferences (`recent_notes_json`, synced from MiNotes or /v1/omnisurface/minotes/widget-feed).
 */
class MiNotesRecentNotesService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        val widgetId = intent.getIntExtra(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        )
        return RecentNotesFactory(applicationContext, widgetId)
    }

    private data class WidgetNoteRow(val id: String, val title: String, val snippet: String)

    private class RecentNotesFactory(
        private val context: Context,
        private val widgetId: Int,
    ) : RemoteViewsFactory {

        private var items: List<WidgetNoteRow> = emptyList()

        override fun onCreate() {}

        override fun onDataSetChanged() {
            val prefs = context.getSharedPreferences(MiNotesQuickCaptureWidget.PREFS, Context.MODE_PRIVATE)
            val limit = MiNotesQuickCaptureWidget.getRecentCount(context, widgetId)
            val raw = prefs.getString(MiNotesQuickCaptureWidget.KEY_RECENT_JSON, "[]") ?: "[]"
            val parsed = mutableListOf<WidgetNoteRow>()
            try {
                val arr = JSONArray(raw)
                val maxItems = minOf(arr.length(), limit)
                for (i in 0 until maxItems) {
                    val obj = arr.optJSONObject(i) ?: continue
                    val id = obj.optString("id", "").trim()
                    val title = obj.optString("title", "Untitled").trim()
                    val snippet = obj.optString("snippet", "").trim()
                    if (id.isNotEmpty()) parsed.add(WidgetNoteRow(id, title, snippet))
                }
            } catch (_: Exception) {
                // Keep empty list gracefully on malformed JSON
            }
            items = parsed
        }

        override fun onDestroy() { items = emptyList() }
        override fun getCount(): Int = items.size
        override fun getLoadingView(): RemoteViews? = null
        override fun getViewTypeCount(): Int = 1
        override fun getItemId(position: Int): Long = position.toLong()
        override fun hasStableIds(): Boolean = true

        override fun getViewAt(position: Int): RemoteViews {
            val rv = RemoteViews(context.packageName, R.layout.widget_recent_note_row)
            val row = items.getOrNull(position) ?: return rv
            rv.setTextViewText(R.id.widget_row_title, row.title)
            rv.setTextViewText(R.id.widget_row_snippet, row.snippet)
            val fillIn = Intent().apply {
                data = Uri.parse("minotes://note?id=${Uri.encode(row.id)}")
            }
            rv.setOnClickFillInIntent(R.id.widget_row_root, fillIn)
            return rv
        }
    }
}
