package net.pccontroller.pc_controller

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

internal fun MainActivity.configureDistributionUpdates(messenger: BinaryMessenger) {
    MethodChannel(messenger, "pc_controller/updates").setMethodCallHandler { call, result ->
        try {
            when (call.method) {
                "versionCode" -> result.success(installedVersionCode())
                "prepare" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                        result.success(null)
                    } else {
                        val directory = File(cacheDir, "updates")
                        check(directory.isDirectory || directory.mkdirs())
                        result.success(File(directory, "pc-controller.apk").absolutePath)
                    }
                }
                "install" -> {
                    val apk = File(cacheDir, "updates/pc-controller.apk")
                    val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
                    startActivity(Intent(Intent.ACTION_VIEW).apply {
                        setDataAndType(uri, "application/vnd.android.package-archive")
                        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    })
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("update", error.message, null)
        }
    }
}

@Suppress("DEPRECATION")
private fun MainActivity.installedVersionCode(): Long {
    val info = packageManager.getPackageInfo(packageName, 0)
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
}
