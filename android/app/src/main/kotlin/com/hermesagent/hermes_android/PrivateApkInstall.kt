package com.hermesagent.hermes_android

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import java.io.File

internal class PrivateApkInstall(private val activity: Activity) {
    @Suppress("DEPRECATION")
    fun inspect(): (() -> String)? {
        if (!BuildConfig.PRIVATE_APK_UPDATES) return null
        val file = File(activity.cacheDir, "private-updates/update.apk")
        if (!file.isFile) return null
        val pm = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= 28) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val installed = pm.getPackageInfo(activity.packageName, flags)
        val candidate = pm.getPackageArchiveInfo(file.path, flags) ?: return null
        fun version(info: PackageInfo): Long = if (Build.VERSION.SDK_INT >= 28) {
            info.longVersionCode
        } else {
            info.versionCode.toLong()
        }
        fun signers(info: PackageInfo) = if (Build.VERSION.SDK_INT >= 28) {
            info.signingInfo?.apkContentsSigners?.toSet().orEmpty()
        } else {
            info.signatures?.toSet().orEmpty()
        }
        val expected = signers(installed)
        if (candidate.packageName != installed.packageName ||
            version(candidate) <= version(installed) ||
            expected.isEmpty() || signers(candidate) != expected
        ) return null

        return { open(file) }
    }

    private fun open(file: File): String {
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(
                Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${activity.packageName}"))
            )
            return "permission"
        }

        val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.private_updates", file)
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, "application/vnd.android.package-archive")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        )
        return "opened"
    }
}
