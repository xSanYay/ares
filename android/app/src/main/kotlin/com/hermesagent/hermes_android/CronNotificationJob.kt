package com.hermesagent.hermes_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject

class CronNotificationJob : JobService() {
    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var running: JobParameters? = null
    private val timeout = Runnable { running?.let { finish(it, true) } }

    override fun onStartJob(params: JobParameters): Boolean {
        val widgetOnly = params.jobId == WIDGET_REFRESH_JOB_ID
        if (!AresHomeWidget.active(this) && (widgetOnly || !canNotify())) return false
        running = params
        handler.postDelayed(timeout, 90_000)
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(applicationContext)
        loader.ensureInitializationCompleteAsync(applicationContext, null, handler) {
            if (running !== params) return@ensureInitializationCompleteAsync
            try {
                val worker = FlutterEngine(applicationContext)
                engine = worker
                MobilePushPlugin.install(worker)
                MethodChannel(worker.dartExecutor.binaryMessenger, AresHomeWidget.CHANNEL)
                    .setMethodCallHandler { call, result ->
                        if (running === params) AresHomeWidget.handle(this, call, result)
                        else result.success(null)
                    }
                MethodChannel(worker.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
                    when (call.method) {
                        "canNotify" -> result.success(!widgetOnly && running === params && canNotify())
                        "notify" -> result.success(runCatching {
                            if (running !== params) return@runCatching false
                            val account = call.argument<String>("account") ?: return@runCatching false
                            val metadata = call.argument<String>("metadata") ?: return@runCatching false
                            val count = call.argument<Int>("count") ?: return@runCatching false
                            MobilePushBridge.autoAccountCurrent(this, account, JSONObject(metadata)) &&
                                postNotification(count)
                        }.getOrDefault(false))
                        "finish" -> {
                            result.success(null)
                            handler.post { finish(params, call.arguments == true) }
                        }
                        else -> result.notImplemented()
                    }
                }
                worker.dartExecutor.executeDartEntrypoint(
                    DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "aresCronNotificationWorker")
                )
            } catch (_: Exception) {
                finish(params, true)
            }
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        if (running === params) clear()
        return true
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
    }

    private fun finish(params: JobParameters, retry: Boolean) {
        if (running !== params) return
        clear()
        AresHomeWidget.render(this)
        jobFinished(params, retry && params.jobId != WIDGET_REFRESH_JOB_ID)
    }

    private fun canNotify(): Boolean {
        val manager = getSystemService(NotificationManager::class.java)
        return manager.areNotificationsEnabled() &&
            (Build.VERSION.SDK_INT < 26 ||
                manager.getNotificationChannel(NOTIFICATION_CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE)
    }

    private fun postNotification(count: Int): Boolean {
        if (count < 1 || !canNotify()) return false
        val manager = getSystemService(NotificationManager::class.java)
        val builder = if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(
                NotificationChannel(NOTIFICATION_CHANNEL, "Scheduled results", NotificationManager.IMPORTANCE_DEFAULT)
            )
            if (!canNotify()) return false
            Notification.Builder(this, NOTIFICATION_CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val intent = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        val open = PendingIntent.getActivity(this, JOB_ID, intent, PendingIntent.FLAG_IMMUTABLE)
        val message = if (count == 1) "1 scheduled result is ready." else "$count scheduled results are ready."
        manager.notify(JOB_ID, builder.setSmallIcon(R.drawable.ic_stat_mobile_push)
            .setContentTitle("Scheduled results")
            .setContentText(message)
            .setContentIntent(open)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(true)
            .setAutoCancel(true)
            .build())
        return true
    }

    companion object {
        private const val CHANNEL = "com.hermesagent.hermes_android/cron_notifications"
        private const val NOTIFICATION_CHANNEL = "ares_scheduled_results"
        private const val JOB_ID = 0x415243

        private const val WIDGET_REFRESH_JOB_ID = JOB_ID + 1

        fun refreshWidget(context: Context): Boolean {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(WIDGET_REFRESH_JOB_ID) != null) return true
            return scheduler.schedule(
                JobInfo.Builder(WIDGET_REFRESH_JOB_ID, ComponentName(context, CronNotificationJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setOverrideDeadline(15_000)
                    .build()
            ) == JobScheduler.RESULT_SUCCESS
        }

        fun schedule(context: Context) {
            val scheduler = context.getSystemService(JobScheduler::class.java)
            if (scheduler.getPendingJob(JOB_ID) != null) return
            scheduler.schedule(
                JobInfo.Builder(JOB_ID, ComponentName(context, CronNotificationJob::class.java))
                    .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)
                    .setPeriodic(15 * 60_000L)
                    .setPersisted(true)
                    .build()
            )
        }
    }
}
