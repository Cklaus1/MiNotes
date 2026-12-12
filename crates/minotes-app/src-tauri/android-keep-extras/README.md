# MiNotes Android Keep Extras (Share Sheet, App Shortcuts & 1×4 Quick-Capture Widget)

Drop-in Android overlay for `tauri android init` (`crates/minotes-app/src-tauri/gen/android/`):
1. Copy `MiNotesQuickCaptureWidget.kt` to `app/src/main/java/com/minotes/keepextras/`.
2. Copy `res/xml/*` and `res/layout/*` to `app/src/main/res/`.
3. Merge `AndroidManifest.keep-overlay.xml` into `app/src/main/AndroidManifest.xml`.
4. Forward incoming `ACTION_SEND` / `minotes://capture?action=...` intents to the WebView URL query string (`?action=...&share_title=...&share_text=...&share_url=...`), which `KeepQuickCapture` consumes automatically via `parseKeepLaunchIntent()`.
