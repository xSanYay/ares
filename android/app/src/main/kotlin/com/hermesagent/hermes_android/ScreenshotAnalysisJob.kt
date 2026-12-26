package com.hermesagent.hermes_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobParameters
import android.app.job.JobService
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File

class ScreenshotAnalysisJob : JobService() {
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var running: JobParameters? = null
    private val timeout = Runnable { running?.let { finish(it, FAILED) } }
    private fun input(params: JobParameters) = File(cacheDir,
        if (params.extras.getStringArray("mimes") == null) INPUT else BATCH_INPUT)
    private val active get() = File(cacheDir, "ares-screenshot-active")

    override fun onStartJob(params: JobParameters): Boolean {
        // Consume the queued file before submitting a prompt. A restarted job
        // must not submit an image that may already have reached Hermes.
        active.deleteRecursively()
        val input = input(params)
        val age = System.currentTimeMillis() - input.lastModified()
        if (age !in 0L until MAX_AGE_MS || !input.renameTo(active)) {
            input.deleteRecursively()
            report(params, "The queued screenshot expired or was unavailable.")
            return false
        }
        running = params
        ScreenshotWatchJob.record(this, "result", "Connecting to Personal…", params.extras.getString("consent"))
        handler.postDelayed(timeout, 450_000)
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationCompleteAsync(applicationContext, null, handler) {
            if (running !== params) return@ensureInitializationCompleteAsync
            try {
                val worker = FlutterEngine(applicationContext)
                engine = worker
                MethodChannel(worker.dartExecutor.binaryMessenger, CHANNEL)
                    .setMethodCallHandler { call, result ->
                        when (call.method) {
                            "input" -> {
                                val mimes = params.extras.getStringArray("mimes")
                                val images = if (mimes == null) {
                                    listOf(mapOf("path" to active.path, "mime" to params.extras.getString("mime")))
                                } else mimes.mapIndexed { index, mime ->
                                    mapOf("path" to File(active, index.toString()).path, "mime" to mime)
                                }
                                result.success(mapOf(
                                    "images" to images,
                                    "account" to params.extras.getString("account")
                                ))
                            }
                            "authorized" -> result.success(
                                ScreenshotWatchJob.authorized(this, params.extras.getString("consent"))
                            )
                            "finish" -> {
                                result.success(null)
                                handler.post { finish(params, call.arguments as? String ?: FAILED) }
                            }
                            else -> result.notImplemented()
                        }
                    }
                worker.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "aresScreenshotAnalysisWorker")
                )
            } catch (_: Exception) {
                finish(params, FAILED)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (running === params) {
            clear()
            report(params, "Android stopped the screenshot analysis job.")
        } else {
            input(params).deleteRecursively()
        }
        return false
    }

    override fun onDestroy() {
        clear()
        super.onDestroy()
    }

    private fun clear() {
        running = null
        handler.removeCallbacks(timeout)
        engine?.destroy()
        engine = null
        active.deleteRecursively()
    }

    private fun finish(params: JobParameters, message: String) {
        if (running !== params) return
        clear()
        jobFinished(params, false)
        report(params, message)
    }

    private fun report(params: JobParameters, message: String) {
        val consent = params.extras.getString("consent")
        if (consent == null) notifyResult(message)
        else ScreenshotWatchJob.record(this, "result", message, consent)
    }

    private fun notifyResult(message: String) {
        val manager = getSystemService(NotificationManager::class.java)
        if (!manager.areNotificationsEnabled()) return
        val notification = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL, "Screenshot analysis", NotificationManager.IMPORTANCE_DEFAULT)
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val open = PendingIntent.getActivity(
            this, ID, Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        manager.notify(ID, notification
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setContentTitle("Ares")
            .setContentText(message)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build())
    }

    companion object {
        const val MAX_AGE_MS = 120_000L
        const val ID = 0x41525343
        const val BATCH_INPUT = "ares-screenshot-batch"
        const val INPUT = "ares-screenshot-queued"
        private const val CHANNEL = "com.hermesagent.hermes_android/screenshot_analysis"
        private const val FAILED = "Screenshot analysis could not finish."
    }
}
