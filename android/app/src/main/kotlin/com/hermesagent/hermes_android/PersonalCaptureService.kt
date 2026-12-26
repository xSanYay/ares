package com.hermesagent.hermes_android

import android.accessibilityservice.AccessibilityButtonController
import android.accessibilityservice.AccessibilityService
import android.annotation.TargetApi
import android.app.KeyguardManager
import android.content.ContentValues
import android.graphics.Bitmap
import android.net.Uri
import android.os.PowerManager
import android.provider.MediaStore
import android.view.Display
import android.view.accessibility.AccessibilityEvent
import android.widget.Toast
import java.util.concurrent.Executors

// Enabled by the manifest only on Android 11 and later.
@TargetApi(30)
class PersonalCaptureService : AccessibilityService() {
    private val writer = Executors.newSingleThreadExecutor()
    private var busy = false
    @Volatile private var connected = false

    private val shortcut = object : AccessibilityButtonController.AccessibilityButtonCallback() {
        override fun onClicked(controller: AccessibilityButtonController) {
            if (!canCapture() || busy || BuildConfig.PARKED_AUTOMOTIVE) return
            busy = true
            try {
                takeScreenshot(Display.DEFAULT_DISPLAY, mainExecutor, capture)
            } catch (_: RuntimeException) {
                finish("Screen capture unavailable. Check Ares accessibility access.")
            }
        }
    }

    private fun canCapture() = connected &&
        getSystemService(PowerManager::class.java).isInteractive &&
        !getSystemService(KeyguardManager::class.java).isKeyguardLocked

    private val capture = object : TakeScreenshotCallback {
        override fun onFailure(errorCode: Int) {
            finish("Unable to capture this screen. It may be protected.")
        }

        override fun onSuccess(result: ScreenshotResult) {
            val buffer = result.hardwareBuffer
            if (!canCapture()) {
                buffer.close()
                busy = false
                return
            }
            writer.execute {
                var message = "Couldn’t save the screenshot."
                try {
                    val bitmap = buffer.use {
                        Bitmap.wrapHardwareBuffer(it, result.colorSpace)?.let { hardware ->
                            try {
                                hardware.copy(Bitmap.Config.ARGB_8888, false)
                            } finally {
                                hardware.recycle()
                            }
                        }
                    } ?: return@execute
                    val uri = try {
                        if (!canCapture()) return@execute
                        save(bitmap)
                    } finally {
                        bitmap.recycle()
                    }
                    message = "Saved to Pictures/Ares. Couldn’t send to Personal."
                    if (!canCapture()) return@execute
                    val response = ScreenshotQueue.enqueue(applicationContext, uri)
                    message = if (response.getBoolean("queued")) {
                        "Saved to Pictures/Ares. Queued for Personal."
                    } else {
                        "Saved. " + response.getString("error", "Couldn’t queue analysis.")
                    }
                } catch (_: Exception) {
                    // Keep the last completed step visible without logging screen data.
                } finally {
                    mainExecutor.execute { finish(message) }
                }
            }
        }
    }

    private fun save(bitmap: Bitmap): Uri {
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "Ares-${System.currentTimeMillis()}.jpg")
            put(MediaStore.Images.Media.RELATIVE_PATH, "Pictures/Ares")
            put(MediaStore.Images.Media.MIME_TYPE, "image/jpeg")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = checkNotNull(contentResolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values))
        try {
            checkNotNull(contentResolver.openOutputStream(uri)).use {
                check(bitmap.compress(Bitmap.CompressFormat.JPEG, 94, it))
            }
            values.clear()
            values.put(MediaStore.Images.Media.IS_PENDING, 0)
            check(contentResolver.update(uri, values, null, null) == 1)
            return uri
        } catch (error: Exception) {
            contentResolver.delete(uri, null, null)
            throw error
        }
    }

    private fun finish(message: String) {
        busy = false
        if (canCapture()) Toast.makeText(this, message, Toast.LENGTH_LONG).show()
    }

    override fun onServiceConnected() {
        if (connected) return
        connected = true
        accessibilityButtonController.registerAccessibilityButtonCallback(shortcut)
    }

    override fun onUnbind(intent: android.content.Intent): Boolean {
        connected = false
        accessibilityButtonController.unregisterAccessibilityButtonCallback(shortcut)
        return super.onUnbind(intent)
    }

    override fun onDestroy() {
        connected = false
        writer.shutdown()
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit
    override fun onInterrupt() = Unit
}
