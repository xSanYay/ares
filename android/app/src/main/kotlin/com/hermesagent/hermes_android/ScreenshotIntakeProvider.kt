package com.hermesagent.hermes_android

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Binder
import android.os.Bundle
import android.os.PersistableBundle
import java.io.File
import java.io.IOException

class ScreenshotIntakeProvider : ContentProvider() {
    override fun onCreate() = true

    override fun call(method: String, arg: String?, extras: Bundle?): Bundle {
        val app = requireNotNull(context)
        // ContentProvider.call does not enforce the manifest's read/write permission.
        app.enforceCallingPermission(
            "${app.packageName}.permission.SCREENSHOT_INTAKE",
            "Screenshot intake requires an app signed with the Ares key"
        )
        require(method == "enqueue")
        val uri = Uri.parse(arg ?: "")
        val sender = requireNotNull(callingPackage)
        require(sender == "com.github.cvzi.screenshottile.ares" ||
            sender == "com.github.cvzi.screenshottile.ares.debug")
        require(uri.scheme == "content" && uri.authority == "$sender.fileprovider")
        require(uri.pathSegments.size == 2 && uri.pathSegments.first() == "ares_intake")
        val identity = Binder.clearCallingIdentity()
        return try {
            ScreenshotQueue.enqueue(app, uri)
        } finally {
            Binder.restoreCallingIdentity(identity)
        }
    }

    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?,
                        selectionArgs: Array<out String>?) = 0
}

internal object ScreenshotQueue {
    fun enqueue(app: android.content.Context, uri: Uri): Bundle =
        enqueueBatch(app, listOf(uri))

    @Synchronized
    fun enqueueBatch(
        app: android.content.Context, uris: List<Uri>, account: String? = null, consent: String? = null
    ): Bundle {
        val scheduler = app.getSystemService(JobScheduler::class.java)
        if (scheduler.getPendingJob(ScreenshotAnalysisJob.ID) != null) {
            return Bundle().apply { putBoolean("busy", true); putString("error", "Ares already has screenshots queued.") }
        }
        val directory = File(app.cacheDir, ScreenshotAnalysisJob.BATCH_INPUT)
        directory.deleteRecursively()
        try {
            check(directory.mkdir())
            val mimes = mutableListOf<String>()
            for (uri in uris) {
                val file = File(directory, mimes.size.toString())
                try {
                    app.contentResolver.openInputStream(uri)?.use { input ->
                        file.outputStream().use { output -> check(input.copyToLimit(output) > 0) }
                    } ?: throw IOException("Screenshot unavailable")
                    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                    BitmapFactory.decodeFile(file.path, bounds)
                    val mime = bounds.outMimeType
                    check(mime == "image/png" || mime == "image/jpeg")
                    check(bounds.outWidth > 0 && bounds.outHeight > 0)
                    mimes.add(mime)
                } catch (_: Exception) {
                    file.delete()
                }
            }
            check(mimes.isNotEmpty())
            val job = JobInfo.Builder(
                ScreenshotAnalysisJob.ID, ComponentName(app, ScreenshotAnalysisJob::class.java)
            ).setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                .setOverrideDeadline(ScreenshotAnalysisJob.MAX_AGE_MS)
                .setExtras(PersistableBundle().apply {
                    putStringArray("mimes", mimes.toTypedArray())
                    putString("account", account)
                    putString("consent", consent)
                }).build()
            check(scheduler.schedule(job) == JobScheduler.RESULT_SUCCESS)
            return Bundle().apply { putBoolean("queued", true); putInt("count", mimes.size) }
        } catch (_: Exception) {
            directory.deleteRecursively()
            return Bundle().apply { putString("error", "Ares couldn’t queue the screenshots.") }
        }
    }

    private fun java.io.InputStream.copyToLimit(output: java.io.OutputStream): Int {
        val buffer = ByteArray(32 * 1024)
        var total = 0
        while (true) {
            val count = read(buffer)
            if (count < 0) return total
            total += count
            check(total <= 8 * 1024 * 1024)
            output.write(buffer, 0, count)
        }
    }
}
