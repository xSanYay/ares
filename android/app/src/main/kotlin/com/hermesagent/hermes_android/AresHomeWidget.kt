package com.hermesagent.hermes_android

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.res.Configuration
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.Rect
import android.os.Build
import android.util.Base64
import android.view.View
import android.widget.RemoteViews
import io.flutter.plugin.common.MethodChannel
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

class AresHomeWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context)
        CronNotificationJob.schedule(context)
    }

    override fun onEnabled(context: Context) {
        CronNotificationJob.schedule(context)
        CronNotificationJob.refreshWidget(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, options: android.os.Bundle
    ) = render(context)

    override fun onDisabled(context: Context) {
        store(context).edit().remove(UPDATES).remove(ACTIONS).apply()
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == REFRESH) {
            if (active(context)) {
                render(context, refreshing = true)
                if (!CronNotificationJob.refreshWidget(context)) render(context)
            }
        } else {
            super.onReceive(context, intent)
        }
    }

    companion object {
        const val CHANNEL = "com.hermesagent.ares/home_widget"
        private const val REFRESH = "com.hermesagent.ares.WIDGET_REFRESH"
        private const val OPEN = "com.hermesagent.ares.WIDGET_OPEN"
        private const val QUICK_CHAT = "com.hermesagent.hermes_android.action.QUICK_CHAT"
        private const val UPDATES = "updates"
        private const val ACTIONS = "actions"
        private const val DAY_MS = 86_400_000L
        private const val ACTION_TTL = 3_600_000L
        private const val MAX_ROWS = 6
        private val accents = mapOf("ember" to 0xff9f4e34.toInt(), "blue" to 0xff285c96.toInt(),
            "green" to 0xff28694f.toInt(), "violet" to 0xff7054a2.toInt())
        private val sessionId = Regex("[A-Za-z0-9._-]{1,128}")
        private val profileId = Regex("[A-Za-z0-9._-]{1,80}")
        private fun store(context: Context) = context.getSharedPreferences("ares_home_widget", Context.MODE_PRIVATE)
        private fun component(context: Context) = ComponentName(context, AresHomeWidget::class.java)
        fun active(context: Context): Boolean = BuildConfig.PRIVATE_APK_UPDATES && Build.VERSION.SDK_INT >= 31 &&
            AppWidgetManager.getInstance(context).getAppWidgetIds(component(context)).isNotEmpty()

        fun handle(context: Context, call: io.flutter.plugin.common.MethodCall, result: MethodChannel.Result) {
            when (call.method) {
                "active" -> result.success(active(context))
                "saveTheme" -> {
                    val mode = call.argument<String>("mode")
                    val accent = call.argument<String>("accent")
                    if (mode !in listOf("system", "light", "dark") || !accents.containsKey(accent)) {
                        result.success(false)
                        return
                    }
                    store(context).edit().putString("mode", mode).putString("accent", accent).apply()
                    render(context)
                    result.success(true)
                }
                "saveUpdates", "saveActions" -> result.success(runCatching {
                    if (!active(context)) return@runCatching false
                    val connection = call.argument<String>("connection") ?: return@runCatching false
                    val metadata = JSONObject(call.argument<String>("metadata") ?: return@runCatching false)
                    if (!MobilePushBridge.autoAccountCurrent(context, connection, metadata)) return@runCatching false
                    val rows = JSONArray(call.argument<String>("rows") ?: return@runCatching false)
                    val seen = JSONArray()
                    for (index in 0 until rows.length().coerceAtMost(MAX_ROWS)) {
                        val row = rows.getJSONObject(index)
                        val session = row.optString("session")
                        if (!sessionId.matches(session)) continue
                        val profile = row.optString("profile")
                        if (profile.isNotEmpty() && !profileId.matches(profile)) continue
                        val summary = row.optString("text").trim().take(180)
                        if (summary.isEmpty()) continue
                        seen.put(JSONObject().put("token", UUID.randomUUID().toString())
                            .put("session", session).put("profile", profile)
                            .put("text", summary).put("at", row.optLong("at"))
                            .put("avatar", row.optString("avatar").take(30_000)))
                    }
                    val record = JSONObject().put("connection", connection).put("metadata", metadata)
                        .put("at", System.currentTimeMillis()).put("rows", seen)
                    val action = call.method == "saveActions"
                    val editor = store(context).edit()
                    if (action) {
                        val records = read(context, ACTIONS) ?: JSONObject()
                        val profile = call.argument<String>("profile").orEmpty()
                        if (profile.isNotEmpty() && !profileId.matches(profile)) return@runCatching false
                        val key = "$connection\u0000$profile"
                        val expired = records.keys().asSequence().filter {
                            records.optJSONObject(it)?.let { value -> !isCurrent(context, value, ACTION_TTL) } ?: true
                        }.toList()
                        expired.forEach { records.remove(it) }
                        if (seen.length() == 0) records.remove(key) else records.put(key, record)
                        editor.putString(ACTIONS, records.toString())
                    } else {
                        editor.putString(UPDATES, record.toString())
                    }
                    editor.apply()
                    render(context)
                    true
                }.getOrDefault(false))
                "clear" -> {
                    store(context).edit().remove(UPDATES).remove(ACTIONS).apply()
                    render(context)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        private fun read(context: Context, key: String): JSONObject? = runCatching {
            store(context).getString(key, null)?.let(::JSONObject)
        }.getOrNull()

        private fun isCurrent(context: Context, record: JSONObject, ttl: Long): Boolean =
            System.currentTimeMillis() - record.optLong("at") in 0..ttl &&
                MobilePushBridge.autoAccountCurrent(context, record.optString("connection"), record.optJSONObject("metadata"))

        private data class Row(val account: String, val data: JSONObject)
        private fun records(context: Context): Pair<JSONObject?, List<Row>> {
            val updates = read(context, UPDATES)?.takeIf { isCurrent(context, it, DAY_MS) }
            val actions = read(context, ACTIONS)
            val lines = ArrayList<Row>()
            fun append(record: JSONObject, ttl: Long) {
                val entries = record.optJSONArray("rows") ?: return
                for (i in 0 until entries.length()) {
                    val row = entries.optJSONObject(i) ?: continue
                    if (System.currentTimeMillis() - row.optLong("at") in 0..ttl) {
                        lines.add(Row(record.optString("connection"), row))
                    }
                }
            }
            if (actions != null) {
                actions.keys().forEach { key ->
                    val record = actions.optJSONObject(key)
                    if (record != null && isCurrent(context, record, ACTION_TTL)) append(record, ACTION_TTL)
                }
                lines.sortByDescending { it.data.optLong("at") }
            }
            if (updates != null) append(updates, DAY_MS)
            return updates to lines.distinctBy { listOf(it.account, it.data.optString("profile"), it.data.optString("session")) }
        }

        /** The exported activity accepts an opaque ID from a still-current widget row. */
        fun target(context: Context, intent: Intent?): Map<String, String>? {
            if (intent?.action != OPEN || !active(context)) return null
            val token = intent.getStringExtra("widgetToken") ?: return null
            val row = records(context).second.firstOrNull { it.data.optString("token") == token } ?: return null
            return mapOf("connection" to row.account, "profile" to row.data.optString("profile"),
                "session" to row.data.optString("session"))
        }

        private fun open(context: Context, row: Row? = null): PendingIntent {
            val intent = Intent(context, MainActivity::class.java)
                .setAction(if (row == null) QUICK_CHAT else OPEN)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            val token = row?.data?.optString("token")
            if (token != null) {
                intent.data = android.net.Uri.fromParts("ares-widget", token, null)
                intent.putExtra("widgetToken", token)
            }
            return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_IMMUTABLE)
        }

        fun render(context: Context, refreshing: Boolean = false) {
            if (!active(context)) return
            val manager = AppWidgetManager.getInstance(context)
            val (updates, rows) = records(context)
            val prefs = store(context)
            val dark = when (prefs.getString("mode", "system")) {
                "dark" -> true
                "light" -> false
                else -> context.resources.configuration.uiMode and Configuration.UI_MODE_NIGHT_MASK ==
                    Configuration.UI_MODE_NIGHT_YES
            }
            val surface = if (dark) 0xff252120.toInt() else 0xfffff5e9.toInt()
            val foreground = if (dark) 0xffffeee6.toInt() else 0xff281d19.toInt()
            val accent = accents[prefs.getString("accent", "ember")] ?: accents.getValue("ember")
            val refresh = PendingIntent.getBroadcast(context, 0,
                Intent(context, AresHomeWidget::class.java).setAction(REFRESH), PendingIntent.FLAG_IMMUTABLE)
            for (id in manager.getAppWidgetIds(component(context))) {
                val bounds = manager.getAppWidgetOptions(id)
                val height = bounds.getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 200)
                val maxRows = ((height - 104) / 40).coerceIn(1, MAX_ROWS)
                val views = RemoteViews(context.packageName, R.layout.ares_home_widget)
                // RemoteViews supports drawable tint through ColorStateList.
                views.setColorStateList(R.id.widget_background, "setBackgroundTintList", android.content.res.ColorStateList.valueOf(surface))
                views.setColorStateList(R.id.widget_new_chat, "setBackgroundTintList", android.content.res.ColorStateList.valueOf(accent))
                views.setInt(R.id.widget_refresh, "setColorFilter", foreground)
                views.setTextColor(R.id.widget_title, foreground)
                views.setTextColor(R.id.widget_status, foreground)
                views.setTextColor(R.id.widget_new_chat, Color.WHITE)
                views.setOnClickPendingIntent(R.id.widget_refresh, refresh)
                views.setOnClickPendingIntent(R.id.widget_new_chat, open(context))
                val status = when {
                    refreshing -> R.string.ares_widget_refreshing
                    rows.isNotEmpty() -> null
                    updates == null -> R.string.ares_widget_waiting
                    else -> R.string.ares_widget_empty
                }
                views.setViewVisibility(R.id.widget_status, if (status == null) View.GONE else View.VISIBLE)
                if (status != null) views.setTextViewText(R.id.widget_status, context.getString(status))
                views.removeAllViews(R.id.widget_updates)
                for (row in rows.take(maxRows)) {
                    val child = RemoteViews(context.packageName, R.layout.ares_home_widget_row)
                    child.setTextViewText(R.id.widget_message, row.data.optString("text"))
                    child.setTextColor(R.id.widget_message, foreground)
                    child.setImageViewBitmap(R.id.widget_avatar, avatar(row.data, accent))
                    child.setOnClickPendingIntent(R.id.widget_row, open(context, row))
                    views.addView(R.id.widget_updates, child)
                }
                manager.updateAppWidget(id, views)
            }
        }

        private fun avatar(row: JSONObject, accent: Int): Bitmap {
            val size = 64
            val bitmap = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bitmap)
            val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
            paint.color = accent
            canvas.drawCircle(32f, 32f, 32f, paint)
            val image = runCatching {
                val bytes = Base64.decode(row.optString("avatar"), Base64.DEFAULT)
                if (bytes.isEmpty()) null else BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
            }.getOrNull()
            if (image != null) {
                paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
                val crop = minOf(image.width, image.height)
                val left = (image.width - crop) / 2
                val top = (image.height - crop) / 2
                canvas.drawBitmap(image, Rect(left, top, left + crop, top + crop), Rect(0, 0, size, size), paint)
                image.recycle()
            } else {
                paint.color = Color.WHITE
                paint.textAlign = Paint.Align.CENTER
                paint.textSize = 28f
                val label = row.optString("profile").firstOrNull()?.uppercase() ?: "A"
                canvas.drawText(label, 32f, 32f - (paint.ascent() + paint.descent()) / 2f, paint)
            }
            return bitmap
        }
    }
}
