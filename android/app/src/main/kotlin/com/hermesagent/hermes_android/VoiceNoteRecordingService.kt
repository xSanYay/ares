package com.hermesagent.hermes_android

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.MediaRecorder
import android.os.Build
import android.os.IBinder
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Owns an explicitly started voice note independently of the activity. */
class VoiceNoteRecordingService : Service() {
    private var recorder: MediaRecorder? = null
    private var path: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) {
            stopCapture()
            return START_NOT_STICKY
        }
        val request = pending
        if (request == null || intent?.getStringExtra(PATH) != request.first.path) {
            if (recorder == null) stopSelf()
            return START_NOT_STICKY
        }
        pending = null
        try {
            val notification = recordingNotification()
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                startForeground(NOTIFICATION_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE)
            } else {
                startForeground(NOTIFICATION_ID, notification)
            }
            path = request.first.path
            check(!request.first.exists())
            @Suppress("DEPRECATION")
            val media = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) MediaRecorder(this) else MediaRecorder()
            recorder = media
            media.setAudioSource(MediaRecorder.AudioSource.MIC)
            media.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            media.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            media.setAudioSamplingRate(16000)
            media.setAudioChannels(1)
            media.setAudioEncodingBitRate(64000)
            media.setMaxDuration(10 * 60 * 1000)
            media.setOutputFile(request.first.path)
            media.setOnInfoListener { source, what, _ ->
                if (recorder === source && what == MediaRecorder.MEDIA_RECORDER_INFO_MAX_DURATION_REACHED) stopCapture()
            }
            media.setOnErrorListener { source, _, _ ->
                if (recorder === source) stopCapture()
            }
            media.prepare()
            media.start()
            active = this
            request.second.success(true)
        } catch (_: Exception) {
            stopCapture()
            request.second.error("voice_capture", "Could not start the microphone.", null)
        }
        return START_NOT_STICKY
    }

    private fun releaseCapture() {
        val media = recorder
        recorder = null
        path = null
        if (active === this) active = null
        if (media != null) {
            try {
                media.stop()
            } catch (_: RuntimeException) {
                // A very short or interrupted recording may have no audio frames.
            } finally {
                media.release()
            }
        }
    }

    private fun stopCapture() {
        releaseCapture()
        stopSelf()
    }

    override fun onDestroy() {
        releaseCapture()
        super.onDestroy()
    }

    private fun recordingNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "Voice recording", NotificationManager.IMPORTANCE_LOW)
            )
            Notification.Builder(this, CHANNEL)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val stop = PendingIntent.getService(
            this, 0, Intent(this, javaClass).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        return builder.setSmallIcon(R.drawable.ic_stat_mobile_push)
            .setContentTitle("Ares is recording")
            .setContentText("Stop to save the voice note in Ares.")
            .setOngoing(true)
            .addAction(Notification.Action.Builder(null, "Stop recording", stop).build())
            .build()
    }

    companion object {
        private const val CHANNEL = "ares_voice_note_recording"
        private const val NOTIFICATION_ID = 7419
        private const val STOP = "stop_recording"
        private const val PATH = "voice_note_path"
        private var pending: Pair<File, MethodChannel.Result>? = null
        private var active: VoiceNoteRecordingService? = null

        fun start(context: Context, file: File, result: MethodChannel.Result) {
            if (active != null || pending != null || file.exists()) {
                result.error("voice_capture", "A recording or voice draft already exists.", null)
                return
            }
            pending = file to result
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, VoiceNoteRecordingService::class.java).putExtra(PATH, file.path),
                )
            } catch (_: Exception) {
                pending = null
                result.error("voice_capture", "Open Ares to start recording.", null)
            }
        }

        fun isRecording(file: File) = active?.path == file.path

        fun amplitude(file: File): Int? =
            active?.takeIf { it.path == file.path }?.recorder?.maxAmplitude

        fun stop(file: File) {
            active?.takeIf { it.path == file.path }?.stopCapture()
        }
    }
}
