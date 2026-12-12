# MiNotes Android Keep Extras (Share Sheet, App Shortcuts & Resizable Quick-Capture + Optional Recent Notes Widget)

Drop-in Android overlay for `tauri android init` (`crates/minotes-app/src-tauri/gen/android/`):
1. Copy `MiNotesQuickCaptureWidget.kt`, `MiNotesWidgetConfigActivity.kt`, and `MiNotesRecentNotesService.kt` to `app/src/main/java/com/minotes/keepextras/`.
2. Copy `res/xml/*` and `res/layout/*` to `app/src/main/res/`.
3. Merge `AndroidManifest.keep-overlay.xml` into `app/src/main/AndroidManifest.xml`.
4. **Optional Recent Notes List:** When placing (or reconfiguring) the widget, users toggle **"Show recent notes list below capture bar"** (`show_recent_notes`, default on) and pick **3 / 5 / 8 / 10** notes (`recent_count`). Sync recent notes JSON into `SharedPreferences("minotes_widget_prefs")["recent_notes_json"]` (either from local SQLite or `GET /v1/omnisurface/minotes/widget-feed?limit=10&show_recent=1`).
5. Forward incoming `ACTION_SEND`, `minotes://capture?action=...`, and `minotes://note?id=...` intents to the WebView URL query string (`?action=...&note=...&share_title=...&share_text=...&share_url=...`), consumed automatically by `parseKeepLaunchIntent()`.
