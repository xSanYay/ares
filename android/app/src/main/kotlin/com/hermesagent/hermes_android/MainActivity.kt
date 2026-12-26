package com.hermesagent.hermes_android

import android.app.role.RoleManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.UUID

class MainActivity : FlutterActivity() {
    private val shareChannelName = "com.hermesagent.hermes_android/share"
    private val launchChannelName = "com.hermesagent.hermes_android/launch"
    private val keepAliveChannelName = "com.hermesagent.hermes_android/keepalive"
    private val recordingScreenOwners = mutableSetOf<String>()
    // Keep-awake (Settings → Keep screen on): owners on com.hermesagent.ares/power.
    private val keepAwakeOwners = mutableSetOf<String>()
    private val quickChatAction = "com.hermesagent.hermes_android.action.QUICK_CHAT"
    private val maxSharedItems = 10
    private val maxSharedBytes = 64L * 1024L * 1024L
    private var shareChannel: MethodChannel? = null
    private var launchChannel: MethodChannel? = null
    private var initialAssistant: Map<String, Any?>? = null
    private var shareReady = false
    private var initialShareIntent: Intent? = null
    private var initialWidgetTarget: Map<String, String>? = null
    private var widgetTargetReady = false
    private var initialLaunchAction: String? = null
    // hermes:// links (com.hermesagent.ares/deeplink): the cold-start link, or a
    // warm one that arrived before Dart asked for the initial link.
    private var deepLinkChannel: MethodChannel? = null
    private var pendingDeepLink: String? = null
    private var deepLinkReady = false
    private var attachmentPdfPreview: AttachmentPdfPreview? = null
    private var attachmentFileSaver: AttachmentFileSaver? = null
    private var handsFreeVoice: HandsFreeVoicePlugin? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null) initialAssistant = AssistantHandoff.take(intent)
        initialShareIntent = intent.takeIf(::isShareIntent)
        if (savedInstanceState == null) initialWidgetTarget = AresHomeWidget.target(this, intent)
        initialLaunchAction = launchActionFor(intent)
        // A recreated activity (rotation, process restore) re-reads the same
        // launch intent; only a fresh launch carries the link to Dart.
        if (savedInstanceState == null) pendingDeepLink = deepLinkFor(intent)
        super.onCreate(savedInstanceState)
        if (!BuildConfig.PARKED_AUTOMOTIVE) runCatching { CronNotificationJob.schedule(this) }
        runCatching { MobilePushBridge.captureTap(this, intent) }
        if (intent?.action == HermesAutoNotifications.OPEN) runCatching { HermesAutoNotifications.receive(this, intent) }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "ares/screenshot_watch")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "status" -> result.success(
                        if (android.os.Build.VERSION.SDK_INT < 30) null
                        else ScreenshotWatchJob.status(this)
                    )
                    "scan" -> ScreenshotWatchJob.scanNow(this) {
                        result.success(ScreenshotWatchJob.status(this))
                    }
                    "enable" -> {
                        val account = call.arguments as? String
                        if (android.os.Build.VERSION.SDK_INT < 30 || account.isNullOrEmpty()) {
                            result.success(false)
                        } else if (ScreenshotWatchJob.hasPermission(this)) {
                            result.success(ScreenshotWatchJob.enable(this, account))
                        } else if (screenshotPermissionResult == null) {
                            screenshotPermissionResult = result
                            screenshotPermissionAccount = account
                            val permissions = if (android.os.Build.VERSION.SDK_INT >= 34) {
                                arrayOf(ScreenshotWatchJob.permission(), android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
                            } else arrayOf(ScreenshotWatchJob.permission())
                            requestPermissions(permissions, 7492)
                        } else result.success(false)
                    }
                    "disable" -> {
                        ScreenshotWatchJob.disable(this)
                        result.success(false)
                    }
                    else -> result.notImplemented()
                }
            }
        VoiceDraftMedia.install(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.hermesagent.hermes_android/recording_screen").setMethodCallHandler { call, result ->
            if (call.method != "setEnabled") {
                result.notImplemented()
            } else {
                val owner = call.argument<String>("owner")
                val enabled = call.argument<Boolean>("enabled")
                if (owner.isNullOrBlank() || enabled == null) {
                    result.error("invalid_arguments", "Recording owner and enabled are required", null)
                } else {
                    if (enabled) recordingScreenOwners.add(owner) else recordingScreenOwners.remove(owner)
                    updateKeepScreenOn()
                    result.success(null)
                }
            }
        }
        // Same contract as the desktop runners: isSupported, setAwake {owner, enabled}.
        // Android keeps the screen on while this window is visible; the flag has no
        // effect once the activity is in the background, and Dart also releases it
        // when the app is paused.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.hermesagent.ares/power").setMethodCallHandler { call, result ->
            when (call.method) {
                "isSupported" -> result.success(true)
                "setAwake" -> {
                    val owner = call.argument<String>("owner")
                    val enabled = call.argument<Boolean>("enabled")
                    if (owner.isNullOrBlank() || owner.length > 128 || enabled == null) {
                        result.error("bad-args", "setAwake expects {owner, enabled}", null)
                    } else {
                        if (enabled) {
                            if (keepAwakeOwners.size < 32) keepAwakeOwners.add(owner)
                        } else {
                            keepAwakeOwners.remove(owner)
                        }
                        updateKeepScreenOn()
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        attachmentPdfPreview?.close()
        attachmentPdfPreview = AttachmentPdfPreview(this, flutterEngine.dartExecutor.binaryMessenger)
        // Versions up to 4.0.17 downloaded update APKs here; nothing reads them now.
        val staleUpdates = File(cacheDir, "apk_update")
        runCatching {
            if (staleUpdates.exists()) Thread { runCatching { staleUpdates.deleteRecursively() } }.start()
        }
        attachmentFileSaver?.close()
        attachmentFileSaver = AttachmentFileSaver(this, flutterEngine.dartExecutor.binaryMessenger)
        BackgroundWorkPlatform.install(this, flutterEngine.dartExecutor.binaryMessenger)
        MobilePushPlugin.install(flutterEngine)
        if (!BuildConfig.PARKED_AUTOMOTIVE) {
            AutoMessagingPlugin.install(flutterEngine)
            handsFreeVoice = HandsFreeVoicePlugin.install(flutterEngine)
        }
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialShare" -> {
                        shareReady = true
                        val assistant = initialAssistant
                        initialAssistant = null
                        val pending = initialShareIntent
                        initialShareIntent = null
                        if (assistant != null) result.success(assistant)
                        else processShareIntent(pending) { payload -> result.success(payload) }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        deepLinkReady = false
        deepLinkChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "com.hermesagent.ares/deeplink").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialLink" -> {
                        // Dart listens from here on: later links go straight to it.
                        deepLinkReady = true
                        val pending = pendingDeepLink
                        pendingDeepLink = null
                        result.success(pending)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, AresHomeWidget.CHANNEL)
            .setMethodCallHandler { call, result -> AresHomeWidget.handle(this, call, result) }
        launchChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, launchChannelName).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInitialWidgetTarget" -> {
                        widgetTargetReady = true
                        val target = initialWidgetTarget
                        initialWidgetTarget = null
                        result.success(target)
                    }
                    "getInitialLaunchAction" -> {
                        val pending = initialLaunchAction
                        initialLaunchAction = null
                        result.success(pending)
                    }
                    "openAssistantSettings" -> {
                        result.success(Build.VERSION.SDK_INT >= 31 && runCatching {
                            val roles = getSystemService(RoleManager::class.java)
                            if (roles != null && roles.isRoleAvailable(RoleManager.ROLE_ASSISTANT) &&
                                !roles.isRoleHeld(RoleManager.ROLE_ASSISTANT)) {
                                startActivityForResult(roles.createRequestRoleIntent(RoleManager.ROLE_ASSISTANT), 6312)
                            } else {
                                startActivity(Intent(Settings.ACTION_VOICE_INPUT_SETTINGS))
                            }
                        }.recoverCatching {
                            startActivity(Intent(Settings.ACTION_MANAGE_DEFAULT_APPS_SETTINGS))
                        }.isSuccess)
                    }
                    "openAccessibilitySettings" -> {
                        val opened = runCatching {
                            startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS))
                        }.isSuccess
                        result.success(opened)
                    }
                    "openPrivateApkInstaller" -> {
                        Thread {
                            val status = runCatching {
                                PrivateApkInstall(this@MainActivity).inspect()
                            }
                            runOnUiThread {
                                result.success(runCatching { status.getOrNull()?.invoke() }.getOrNull() ?: "invalid")
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, keepAliveChannelName).apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> result.success(startKeepAliveService())
                    "stop" -> {
                        stopService(Intent(this@MainActivity, ConnectionKeepAliveService::class.java))
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    private var screenshotPermissionResult: MethodChannel.Result? = null
    private var screenshotPermissionAccount: String? = null

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != 7492) return
        val account = screenshotPermissionAccount
        screenshotPermissionResult?.success(
            account != null && ScreenshotWatchJob.hasPermission(this) && ScreenshotWatchJob.enable(this, account)
        )
        screenshotPermissionResult = null
        screenshotPermissionAccount = null
    }

    override fun onResume() {
        super.onResume()
        ScreenshotWatchJob.scanNow(this)
        WindowViewport.refresh(window.decorView)
        handsFreeVoice?.setForeground(true)
    }

    override fun onPause() {
        handsFreeVoice?.setForeground(false)
        super.onPause()
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        deepLinkChannel?.setMethodCallHandler(null)
        deepLinkChannel = null
        deepLinkReady = false
        handsFreeVoice?.setForeground(false)
        handsFreeVoice = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun updateKeepScreenOn() {
        if (recordingScreenOwners.isEmpty() && keepAwakeOwners.isEmpty()) {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
    }

    override fun onDestroy() {
        recordingScreenOwners.clear()
        keepAwakeOwners.clear()
        window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        handsFreeVoice?.setForeground(false)
        attachmentPdfPreview?.close()
        attachmentPdfPreview = null
        attachmentFileSaver?.close()
        attachmentFileSaver = null
        // Finishing with Back removes the Activity without calling the
        // service's onTaskRemoved. Stop natively before the Flutter engine
        // tears down: Dart's async "stop" message can otherwise be lost,
        // leaving a foreground notification with no live turn to settle.
        // A configuration-change recreation is not a finish.
        if (isFinishing) {
            stopService(Intent(this, ConnectionKeepAliveService::class.java))
        }
        super.onDestroy()
    }

    /// Returns false when the OS refuses the foreground-service start (Android
    /// 12+ background-start limits on some OEMs). The transport's
    /// reconnect-on-resume loop remains the fallback in that case.
    private fun startKeepAliveService(): Boolean = try {
        val intent = Intent(this, ConnectionKeepAliveService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        true
    } catch (_: Exception) {
        false
    }

    // The attachment saver's document picker result; everything else goes on
    // to Flutter's plugins as before.
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (attachmentFileSaver?.onActivityResult(requestCode, resultCode, data) == true) return
        super.onActivityResult(requestCode, resultCode, data)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        WindowViewport.refresh(window.decorView)
        runCatching { MobilePushBridge.captureTap(this, intent) }
        if (intent?.action == HermesAutoNotifications.OPEN) runCatching { HermesAutoNotifications.receive(this, intent) }
        AssistantHandoff.take(intent)?.let { draft ->
            if (shareReady) shareChannel?.invokeMethod("sharePayload", draft)
            else initialAssistant = draft
            return
        }
        AresHomeWidget.target(this, intent)?.let { target ->
            if (widgetTargetReady) launchChannel?.invokeMethod("widgetTarget", target)
            else initialWidgetTarget = target
            return
        }
        deepLinkFor(intent)?.let { link ->
            val channel = deepLinkChannel
            if (channel != null && deepLinkReady) {
                channel.invokeMethod("onDeepLink", link)
            } else {
                pendingDeepLink = link
            }
            return
        }
        launchActionFor(intent)?.let { action ->
            val channel = launchChannel
            if (channel == null) initialLaunchAction = action
            else channel.invokeMethod("launchAction", action)
            return
        }
        if (!isShareIntent(intent)) return
        processShareIntent(intent) { payload ->
            if (payload != null) shareChannel?.invokeMethod("sharePayload", payload)
        }
    }


    /// The whole hermes: link from a VIEW intent, or null. The runner only bounds
    /// it (16 KiB, no control characters); Dart's router validates the route.
    private fun deepLinkFor(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        if (data.scheme?.lowercase() != "hermes") return null
        val link = data.toString()
        if (link.length > 16 * 1024 || link.any { it < ' ' || it == '\u007f' }) return null
        return link
    }

    private fun launchActionFor(intent: Intent?): String? = when {
        intent?.action == quickChatAction -> "quickChat"
        HermesVolumeShortcutService.consumeLaunch(intent) -> "volumeVoice"
        else -> null
    }

    private fun isShareIntent(intent: Intent?): Boolean =
        intent?.action == Intent.ACTION_SEND || intent?.action == Intent.ACTION_SEND_MULTIPLE

    private fun processShareIntent(intent: Intent?, callback: (Map<String, Any?>?) -> Unit) {
        if (!isShareIntent(intent)) {
            callback(null)
            return
        }
        Thread {
            val payload = try { extractSharePayload(intent!!) } catch (_: Exception) { null }
            runOnUiThread { callback(payload) }
        }.start()
    }

    private fun extractSharePayload(intent: Intent): Map<String, Any?>? {
        val text = extractSharedText(intent)
        val files = mutableListOf<Map<String, Any>>()
        var copiedBytes = 0L
        sharedUris(intent).take(maxSharedItems).forEachIndexed { index, uri ->
            val remaining = maxSharedBytes - copiedBytes
            if (remaining <= 0L) return@forEachIndexed
            copySharedUri(uri, index, intent.type, remaining)?.let { file ->
                files += file
                copiedBytes += file["byteLength"] as Long
            }
        }
        if (text == null && files.isEmpty()) return null
        return mapOf("text" to text, "files" to files)
    }

    private fun extractSharedText(intent: Intent): String? {
        val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim().orEmpty()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT)?.trim().orEmpty()
        return when {
            text.isEmpty() -> subject.ifEmpty { null }
            subject.isEmpty() || text.startsWith(subject) -> text
            else -> "$subject\n\n$text"
        }
    }

    @Suppress("DEPRECATION")
    private fun sharedUris(intent: Intent): List<Uri> {
        val streams = when (intent.action) {
            Intent.ACTION_SEND_MULTIPLE ->
                intent.getParcelableArrayListExtra<android.os.Parcelable>(Intent.EXTRA_STREAM).orEmpty().filterIsInstance<Uri>()
            Intent.ACTION_SEND ->
                listOfNotNull(intent.getParcelableExtra<android.os.Parcelable>(Intent.EXTRA_STREAM) as? Uri)
            else -> emptyList()
        }.toMutableList()
        val clip = intent.clipData
        if (clip != null) {
            for (index in 0 until clip.itemCount) {
                clip.getItemAt(index).uri?.let(streams::add)
            }
        }
        return streams.distinct()
    }

    private fun copySharedUri(
        uri: Uri,
        index: Int,
        fallbackType: String?,
        remainingBytes: Long,
    ): Map<String, Any>? {
        val mediaType = contentResolver.getType(uri)?.trim().orEmpty()
            .ifEmpty { fallbackType?.trim().orEmpty() }
            .ifEmpty { "application/octet-stream" }
        val displayName = queryDisplayName(uri)
            ?.let(::safeDisplayName)
            ?.takeIf(String::isNotEmpty)
            ?: "shared-${index + 1}"
        val directory = File(cacheDir, "shared_intake").apply { mkdirs() }
        val destination = File(directory, "${UUID.randomUUID()}-$displayName")
        return try {
            val input = contentResolver.openInputStream(uri) ?: return null
            var total = 0L
            input.use { source ->
                FileOutputStream(destination).use { output ->
                    val buffer = ByteArray(DEFAULT_BUFFER_SIZE)
                    while (true) {
                        val read = source.read(buffer)
                        if (read < 0) break
                        total += read
                        if (total > remainingBytes) {
                            throw IllegalArgumentException("Shared payload exceeds 64 MiB")
                        }
                        output.write(buffer, 0, read)
                    }
                    output.flush()
                }
            }
            if (total <= 0L) {
                destination.delete()
                null
            } else {
                mapOf(
                    "path" to destination.absolutePath,
                    "name" to displayName,
                    "mediaType" to mediaType,
                    "byteLength" to total,
                )
            }
        } catch (_: Exception) {
            destination.delete()
            null
        }
    }

    private fun queryDisplayName(uri: Uri): String? = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return@use null
            val column = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
            if (column < 0) null else cursor.getString(column)
        }
    } catch (_: Exception) {
        null
    }

    private fun safeDisplayName(value: String): String =
        value.substringAfterLast('/').substringAfterLast('\\')
            .replace(Regex("[^A-Za-z0-9._() -]"), "_")
            .take(160)
}
