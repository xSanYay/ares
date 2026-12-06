package com.hermesagent.hermes_android

import android.accessibilityservice.AccessibilityService
import android.app.KeyguardManager
import android.content.Intent
import android.os.PowerManager
import android.os.SystemClock
import android.view.KeyEvent
import android.view.accessibility.AccessibilityEvent
import java.util.UUID

class HermesVolumeShortcutService : AccessibilityService() {
    private var presses = 0
    private var firstPressAt = 0L

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit

    override fun onInterrupt() {
        presses = 0
    }

    override fun onKeyEvent(event: KeyEvent): Boolean {
        if (BuildConfig.PARKED_AUTOMOTIVE) return false
        if (event.action != KeyEvent.ACTION_DOWN || event.repeatCount != 0) return false
        val unlocked = getSystemService(KeyguardManager::class.java)?.isKeyguardLocked == false
        val interactive = getSystemService(PowerManager::class.java)?.isInteractive == true
        if (event.keyCode != KeyEvent.KEYCODE_VOLUME_DOWN || !unlocked || !interactive) {
            presses = 0
            return false
        }

        val now = SystemClock.elapsedRealtime()
        if (presses == 0 || now - firstPressAt > 850L) {
            firstPressAt = now
            presses = 0
        }
        if (++presses == 3) {
            presses = 0
            val intent = Intent(this, MainActivity::class.java)
                .setAction(ACTION)
                .putExtra(EXTRA_TOKEN, issueToken())
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            runCatching { startActivity(intent) }
        }
        // All presses still reach Android's normal volume controls.
        return false
    }

    companion object {
        private const val ACTION = "com.hermesagent.hermes_android.action.VOLUME_VOICE"
        private const val EXTRA_TOKEN = "volumeVoiceToken"
        private var pendingToken: String? = null
        private var issuedAt = 0L

        @Synchronized
        private fun issueToken(): String = UUID.randomUUID().toString().also {
            pendingToken = it
            issuedAt = SystemClock.elapsedRealtime()
        }

        // MainActivity is exported. External intents cannot activate the
        // microphone by guessing an action name or replaying a used intent.
        @Synchronized
        fun consumeLaunch(intent: Intent?): Boolean {
            if (intent?.action != ACTION) return false
            val token = intent.getStringExtra(EXTRA_TOKEN) ?: return false
            if (pendingToken != token) return false
            pendingToken = null
            return SystemClock.elapsedRealtime() - issuedAt <= 5_000L
        }
    }
}
