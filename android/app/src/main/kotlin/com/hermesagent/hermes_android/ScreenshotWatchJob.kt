package com.hermesagent.hermes_android

import android.Manifest
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.ContentResolver
import android.content.ContentUris
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.util.Log
import java.util.concurrent.Executors
import java.util.UUID

class ScreenshotWatchJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        Thread {
            val delay = scanSafely(this)
            Handler(Looper.getMainLooper()).post {
                jobFinished(params, false)
                if (configured(this)) {
                    if (params.jobId == WATCH) schedule(this, WATCH)
                    if (delay != null || params.jobId == WATCH) schedule(this, SWEEP, delay ?: 0)
                }
            }
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters) = true

    companion object {
        private const val WATCH = 0x41525357
        private const val SWEEP = 0x41525358
        private val lock = Any()
        private val foreground = Executors.newSingleThreadExecutor()
        private val aggregateImages get() = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
        private val images get() = MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        private fun prefs(context: Context) = context.getSharedPreferences("screenshot_watch", Context.MODE_PRIVATE)

        fun permission() = if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES
            else Manifest.permission.READ_EXTERNAL_STORAGE

        fun hasPermission(context: Context) =
            context.checkSelfPermission(permission()) == PackageManager.PERMISSION_GRANTED

        private fun configured(context: Context) = Build.VERSION.SDK_INT >= 30 &&
            hasPermission(context) && prefs(context).contains("consent")

        fun status(context: Context): Map<String, String> {
            val state = prefs(context)
            val scheduler = context.getSystemService(JobScheduler::class.java)
            return buildMap {
                state.getString("account", null)?.let { put("account", it) }
                put("permission", if (hasPermission(context)) "Allowed" else "Full photo access required")
                put("watch", if (scheduler.getPendingJob(WATCH) != null) "Scheduled" else "Not scheduled")
                for (key in listOf("scan", "detected", "result")) {
                    state.getString(key, null)?.let { put(key, it) }
                    state.getString("${key}At", null)?.let { put("${key}At", it) }
                }
            }
        }

        fun record(context: Context, key: String, message: String, consent: String?) {
            val state = prefs(context)
            if (consent != null && consent == state.getString("consent", null)) {
                state.edit().putString(key, message)
                    .putString("${key}At", System.currentTimeMillis().toString()).apply()
            }
        }

        fun scanNow(context: Context, done: (() -> Unit)? = null) {
            val app = context.applicationContext
            if (!configured(app)) {
                done?.invoke()
                return
            }
            foreground.execute {
                val delay = scanSafely(app)
                Handler(Looper.getMainLooper()).post {
                    restore(app)
                    if (delay != null && configured(app)) schedule(app, SWEEP, delay)
                    done?.invoke()
                }
            }
        }

        private fun scanSafely(context: Context): Long? {
            val consent = prefs(context).getString("consent", null)
            return try {
                scan(context)
            } catch (error: Exception) {
                record(context, "scan", "Media scan failed (${error.javaClass.simpleName}).", consent)
                Log.w("AresScreenshotWatch", "Media scan failed: ${error.javaClass.simpleName}")
                null
            }
        }

        fun authorized(context: Context, consent: String?) =
            consent != null && configured(context) && consent == prefs(context).getString("consent", null)

        fun enable(context: Context, account: String): Boolean = synchronized(lock) {
            if (Build.VERSION.SDK_INT < 30 || !hasPermission(context)) return false
            if (!runCatching {
                val version = MediaStore.getVersion(context, MediaStore.VOLUME_EXTERNAL_PRIMARY)
                val generation = MediaStore.getGeneration(context, MediaStore.VOLUME_EXTERNAL_PRIMARY)
                prefs(context).edit().putString("account", account)
                    .putString("consent", UUID.randomUUID().toString())
                    .putString("version", version).putLong("generation", generation)
                    .putLong("id", Long.MAX_VALUE).commit()
            }.getOrDefault(false)) return false
            if (runCatching { schedule(context, WATCH) }.getOrDefault(false)) {
                restore(context, sweep = true)
                return true
            }
            disable(context)
            false
        }

        fun disable(context: Context) {
            prefs(context).edit().clear().commit()
            val scheduler = context.getSystemService(JobScheduler::class.java)
            scheduler.cancel(WATCH)
            scheduler.cancel(SWEEP)
        }

        fun restore(context: Context, sweep: Boolean = false) {
            if (!configured(context)) return
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(WATCH) == null) schedule(context, WATCH)
            if (sweep && scheduler.getPendingJob(SWEEP) == null) schedule(context, SWEEP, 0)
        }

        private fun schedule(context: Context, id: Int, delay: Long = 0): Boolean {
            val builder = JobInfo.Builder(id, ComponentName(context, ScreenshotWatchJob::class.java))
            if (id == WATCH) {
                builder.addTriggerContentUri(JobInfo.TriggerContentUri(
                    images, JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS
                )).addTriggerContentUri(JobInfo.TriggerContentUri(
                    aggregateImages, JobInfo.TriggerContentUri.FLAG_NOTIFY_FOR_DESCENDANTS
                )).setTriggerContentUpdateDelay(1_000).setTriggerContentMaxDelay(5_000)
            } else {
                builder.setMinimumLatency(delay)
            }
            return context.getSystemService(JobScheduler::class.java).schedule(builder.build()) ==
                JobScheduler.RESULT_SUCCESS
        }

        private data class Capture(val id: Long, val generation: Long, val savedAt: Long)

        private const val BATCH_WINDOW_MS = 5 * 60_000L
        private const val BATCH_LIMIT = 8
        private const val RETRY_MS = 30_000L

        private fun scan(context: Context): Long? = synchronized(lock) {
            if (Build.VERSION.SDK_INT < 30 || !configured(context)) return null
            val state = prefs(context)
            val consent = state.getString("consent", null) ?: return null
            val account = state.getString("account", null) ?: return null
            val version = MediaStore.getVersion(context, MediaStore.VOLUME_EXTERNAL_PRIMARY)
            if (version != state.getString("version", null)) {
                state.edit().putString("version", version)
                    .putLong("generation", MediaStore.getGeneration(context, MediaStore.VOLUME_EXTERNAL_PRIMARY))
                    .putLong("id", Long.MAX_VALUE).commit()
                record(context, "scan", "Media index changed. Watching for new screenshots.", consent)
                return null
            }
            val generation = state.getLong("generation", 0).toString()
            val id = MediaStore.Images.Media._ID
            val added = MediaStore.Images.Media.GENERATION_ADDED
            val path = MediaStore.Images.Media.RELATIVE_PATH
            val pending = MediaStore.Images.Media.IS_PENDING
            val query = Bundle().apply {
                putString(ContentResolver.QUERY_ARG_SQL_SELECTION,
                    "($added > ? OR ($added = ? AND $id > ?)) AND $path LIKE ?")
                putStringArray(ContentResolver.QUERY_ARG_SQL_SELECTION_ARGS,
                    arrayOf(generation, generation, state.getLong("id", 0).toString(), "%Screenshots/%"))
                putString(ContentResolver.QUERY_ARG_SQL_SORT_ORDER, "$added ASC, $id ASC")
                putInt(MediaStore.QUERY_ARG_MATCH_PENDING, MediaStore.MATCH_INCLUDE)
            }
            val date = MediaStore.Images.Media.DATE_ADDED
            val rows = context.contentResolver.query(images, arrayOf(id, added, path, pending, date), query, null)
                ?: throw IllegalStateException("MediaStore returned no cursor")
            record(context, "scan", "${rows.count} new screenshot-folder images found.", consent)
            val captures = mutableListOf<Capture>()
            var closed = false
            var cursor: Capture? = null
            rows.use {
                while (it.moveToNext() && authorized(context, consent)) {
                    val savedAt = it.getLong(4) * 1000
                    val capture = Capture(it.getLong(0), it.getLong(1), savedAt)
                    val folder = it.getString(2).orEmpty()
                    if (folder.trimEnd('/').substringAfterLast('/').equals("Screenshots", ignoreCase = true)) {
                        if (it.getInt(3) != 0 && System.currentTimeMillis() - savedAt < 120_000) {
                            return RETRY_MS
                        }
                        if (it.getInt(3) == 0) {
                            val previous = captures.lastOrNull()
                            if (previous != null && savedAt - previous.savedAt > BATCH_WINDOW_MS) {
                                closed = true
                                break
                            }
                            captures.add(capture)
                            record(context, "detected", folder, consent)
                            if (captures.size == BATCH_LIMIT) {
                                cursor = capture
                                closed = true
                                break
                            }
                        }
                    }
                    cursor = capture
                }
            }
            if (!authorized(context, consent)) return null
            val latest = captures.maxOfOrNull { it.savedAt }
            if (latest != null && !closed) {
                val remaining = latest + BATCH_WINDOW_MS - System.currentTimeMillis()
                if (remaining > 0) {
                    record(context, "result", "Collecting ${captures.size} screenshot(s) for one Personal chat.", consent)
                    return remaining
                }
            }
            if (captures.isNotEmpty()) {
                val result = ScreenshotQueue.enqueueBatch(
                    context, captures.map { ContentUris.withAppendedId(images, it.id) }, account, consent
                )
                if (result.getBoolean("busy")) return RETRY_MS
                record(context, "result", if (result.getBoolean("queued")) "Queued ${captures.size} screenshot(s) for Personal."
                    else result.getString("error", "Could not queue screenshots."), consent)
            }
            cursor?.let { state.edit().putLong("generation", it.generation).putLong("id", it.id).commit() }
            if (closed) RETRY_MS else null
        }
    }
}

class ScreenshotWatchBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == Intent.ACTION_BOOT_COMPLETED) ScreenshotWatchJob.restore(context, sweep = true)
    }
}
