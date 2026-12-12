package com.minotes.keepextras

import android.app.Activity
import android.content.IntentSender
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning

/**
 * Drop-in Android Google ML Kit Document Scanner hook (100% on-device).
 * Captures multi-page paperwork with auto edge detection, perspective deskew,
 * shadow cleanup, and outputs a clean local PDF directly into MiNotes.
 *
 * Gradle dependency (add to app/build.gradle.kts after `tauri android init`):
 *   implementation("com.google.android.gms:play-services-mlkit-document-scanner:16.0.0")
 */
object MiNotesDocScanner {
    fun buildDefaultOptions(pageLimit: Int = 12): GmsDocumentScannerOptions {
        return GmsDocumentScannerOptions.Builder()
            .setGalleryImportAllowed(true)
            .setPageLimit(pageLimit.coerceIn(1, 30))
            .setResultFormats(
                GmsDocumentScannerOptions.RESULT_FORMAT_PDF,
                GmsDocumentScannerOptions.RESULT_FORMAT_JPEG,
            )
            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
            .build()
    }

    fun startScan(
        activity: Activity,
        pageLimit: Int = 12,
        onIntentReady: (IntentSender) -> Unit,
        onError: (Exception) -> Unit,
    ) {
        val scanner = GmsDocumentScanning.getClient(buildDefaultOptions(pageLimit))
        scanner.getStartScanIntent(activity)
            .addOnSuccessListener { intentSender -> onIntentReady(intentSender) }
            .addOnFailureListener { exc -> onError(exc) }
    }
}
