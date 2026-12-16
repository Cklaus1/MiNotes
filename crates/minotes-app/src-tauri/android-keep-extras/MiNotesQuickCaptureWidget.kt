package com.minotes.keepextras

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.View
import android.widget.RemoteViews

/**
 * Resizable Android Home-Screen Widget for MiNotes:
 * - Always renders the 1x4 Google Keep quick-capture bar (Take a note · Checklist · Voice · Photo).
 * - Optionally shows a scrollable list of X most recent notes underneath (`show_recent_notes`
 *   toggle + `recent_count` = 1..15, configured via MiNotesWidgetConfigActivity).
 * - Tapping any recent note opens it directly via `minotes://note?id=<pageId>`.
 */
class MiNotesQuickCaptureWidget : AppWidgetProvider() {

    companion object {
        const val PACKAGE = "com.minotes.app"
        const val ACTIVITY = "com.minotes.app.MainActivity"
        const val PREFS = "minotes_widget_prefs"
        const val KEY_SHOW_RECENT_PREFIX = "show_recent_notes_"
        const val KEY_RECENT_COUNT_PREFIX = "recent_count_"
        const val KEY_RECENT_JSON = "recent_notes_json"

        fun isShowRecentEnabled(context: Context, widgetId: Int): Boolean {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            return prefs.getBoolean(KEY_SHOW_RECENT_PREFIX + widgetId, true)
        }

        fun getRecentCount(context: Context, widgetId: Int): Int {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            return prefs.getInt(KEY_RECENT_COUNT_PREFIX + widgetId, 5).coerceIn(1, 15)
        }

        fun saveWidgetPrefs(context: Context, widgetId: Int, showRecent: Boolean, recentCount: Int) {
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
                .putBoolean(KEY_SHOW_RECENT_PREFIX + widgetId, showRecent)
                .putInt(KEY_RECENT_COUNT_PREFIX + widgetId, recentCount.coerceIn(1, 15))
                .apply()
        }

        fun updateWidget(context: Context, appWidgetManager: AppWidgetManager, widgetId: Int) {
            val rv = RemoteViews(context.packageName, R.layout.widget_quick_capture)

            rv.setOnClickPendingIntent(R.id.widget_btn_note, tapIntent(context, "note", widgetId))
            rv.setOnClickPendingIntent(R.id.widget_btn_checklist, tapIntent(context, "checklist", widgetId))
            rv.setOnClickPendingIntent(R.id.widget_btn_voice, tapIntent(context, "voice", widgetId))
            rv.setOnClickPendingIntent(R.id.widget_btn_photo, tapIntent(context, "photo", widgetId))

            val showRecent = isShowRecentEnabled(context, widgetId)
            val count = getRecentCount(context, widgetId)
            if (showRecent) {
                rv.setViewVisibility(R.id.widget_recent_section, View.VISIBLE)
                val svcIntent = Intent(context, MiNotesRecentNotesService::class.java).apply {
                    putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
                    putExtra("recent_count", count)
                    data = Uri.parse("minotes://widget-list/$widgetId?count=$count")
                }
                rv.setRemoteAdapter(R.id.widget_recent_list, svcIntent)
                rv.setEmptyView(R.id.widget_recent_list, R.id.widget_recent_empty)

                val openNoteTemplate = Intent(Intent.ACTION_VIEW).apply {
                    setClassName(PACKAGE, ACTIVITY)
                }
                val templatePi = PendingIntent.getActivity(
                    context,
                    widgetId * 100 + 7,
                    openNoteTemplate,
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
                )
                rv.setPendingIntentTemplate(R.id.widget_recent_list, templatePi)
            } else {
                rv.setViewVisibility(R.id.widget_recent_section, View.GONE)
            }

            appWidgetManager.updateAppWidget(widgetId, rv)
            if (showRecent) {
                appWidgetManager.notifyAppWidgetViewDataChanged(widgetId, R.id.widget_recent_list)
            }
        }

        private fun tapIntent(context: Context, action: String, widgetId: Int): PendingIntent {
            val uri = Uri.parse("minotes://capture?action=$action")
            val intent = Intent(Intent.ACTION_VIEW, uri).apply {
                setClassName(PACKAGE, ACTIVITY)
                putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
            }
            return PendingIntent.getActivity(
                context,
                widgetId * 10 + action.hashCode(),
                intent,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        appWidgetIds.forEach { id ->
            updateWidget(context, appWidgetManager, id)
        }
    }

    override fun onDeleted(context: Context, appWidgetIds: IntArray) {
        val editor = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
        appWidgetIds.forEach { id ->
            editor.remove(KEY_SHOW_RECENT_PREFIX + id)
            editor.remove(KEY_RECENT_COUNT_PREFIX + id)
        }
        editor.apply()
    }
}
