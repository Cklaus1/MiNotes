package com.minotes.keepextras

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.RemoteViews

/**
 * 1x4 Home-Screen Quick-Capture Widget for MiNotes.
 *
 * Four tap targets: Note, Checklist, Voice, Photo.
 * Each fires an ACTION_VIEW intent that opens MiNotes with the
 * corresponding ?action= query param so KeepQuickCapture pre-fills
 * and auto-focuses the right mode immediately.
 */
class MiNotesQuickCaptureWidget : AppWidgetProvider() {

    companion object {
        private const val PACKAGE = "com.minotes.app"
        private const val ACTIVITY = "com.minotes.app.MainActivity"
        private const val PREFS = "minotes_widget_prefs"
    }

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
    ) {
        appWidgetIds.forEach { id ->
            appWidgetManager.updateAppWidget(id, buildViews(context, id))
        }
    }

    private fun buildViews(context: Context, widgetId: Int): RemoteViews {
        val rv = RemoteViews(context.packageName, R.layout.widget_quick_capture)

        rv.setOnClickPendingIntent(
            R.id.widget_btn_note,
            tapIntent(context, "note", widgetId),
        )
        rv.setOnClickPendingIntent(
            R.id.widget_btn_checklist,
            tapIntent(context, "checklist", widgetId),
        )
        rv.setOnClickPendingIntent(
            R.id.widget_btn_voice,
            tapIntent(context, "voice", widgetId),
        )
        rv.setOnClickPendingIntent(
            R.id.widget_btn_photo,
            tapIntent(context, "photo", widgetId),
        )
        return rv
    }

    private fun tapIntent(context: Context, action: String, widgetId: Int): android.app.PendingIntent {
        val uri = Uri.parse("minotes://capture?action=$action")
        val intent = Intent(Intent.ACTION_VIEW, uri).apply {
            setClassName(PACKAGE, ACTIVITY)
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, widgetId)
        }
        return android.app.PendingIntent.getActivity(
            context,
            widgetId * 10 + action.hashCode(),
            intent,
            android.app.PendingIntent.FLAG_UPDATE_CURRENT or android.app.PendingIntent.FLAG_IMMUTABLE,
        )
    }
}
