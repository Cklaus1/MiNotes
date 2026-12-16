package com.minotes.keepextras

import android.app.Activity
import android.appwidget.AppWidgetManager
import android.content.Intent
import android.os.Bundle
import android.widget.Button
import android.widget.CheckBox
import android.widget.RadioGroup

/**
 * Widget configuration screen shown when adding (or reconfiguring) the MiNotes
 * Home-Screen Widget:
 * - Toggle "Show recent notes" (`show_recent_notes`, optional)
 * - Choose how many recent notes to show (3 / 5 / 8 / 10)
 */
class MiNotesWidgetConfigActivity : Activity() {

    private var appWidgetId: Int = AppWidgetManager.INVALID_APPWIDGET_ID

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        setResult(RESULT_CANCELED)
        setContentView(R.layout.widget_config)

        appWidgetId = intent?.extras?.getInt(
            AppWidgetManager.EXTRA_APPWIDGET_ID,
            AppWidgetManager.INVALID_APPWIDGET_ID,
        ) ?: AppWidgetManager.INVALID_APPWIDGET_ID
        if (appWidgetId == AppWidgetManager.INVALID_APPWIDGET_ID) {
            finish()
            return
        }

        val showRecentCheck = findViewById<CheckBox>(R.id.widget_cfg_show_recent)
        val countGroup = findViewById<RadioGroup>(R.id.widget_cfg_count_group)
        val saveBtn = findViewById<Button>(R.id.widget_cfg_save)

        showRecentCheck.isChecked = MiNotesQuickCaptureWidget.isShowRecentEnabled(this, appWidgetId)
        val curCount = MiNotesQuickCaptureWidget.getRecentCount(this, appWidgetId)
        val checkedId = when (curCount) {
            3 -> R.id.widget_cfg_count_3
            8 -> R.id.widget_cfg_count_8
            10 -> R.id.widget_cfg_count_10
            else -> R.id.widget_cfg_count_5
        }
        countGroup.check(checkedId)

        saveBtn.setOnClickListener {
            val count = when (countGroup.checkedRadioButtonId) {
                R.id.widget_cfg_count_3 -> 3
                R.id.widget_cfg_count_8 -> 8
                R.id.widget_cfg_count_10 -> 10
                else -> 5
            }
            MiNotesQuickCaptureWidget.saveWidgetPrefs(this, appWidgetId, showRecentCheck.isChecked, count)
            val mgr = AppWidgetManager.getInstance(this)
            MiNotesQuickCaptureWidget.updateWidget(this, mgr, appWidgetId)
            val result = Intent().putExtra(AppWidgetManager.EXTRA_APPWIDGET_ID, appWidgetId)
            setResult(RESULT_OK, result)
            finish()
        }
    }
}
