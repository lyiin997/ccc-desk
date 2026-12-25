package com.carriez.flutter_hbb

/**
 * CCC: the native half of the in-app update (flutter/lib/models/ccc_update.dart).
 * Dart finds and downloads the new apk. This file says what the phone is, checks
 * the download and hands it to the system installer.
 */

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest

/** Its own class, so that it cannot clash with the FileProvider of a plugin. */
class CccUpdateFileProvider : FileProvider()

object CccUpdate {
    private const val TAG = "CccUpdate"
    private const val APK = "application/vnd.android.package-archive"

    /** True when the call was one of ours. */
    fun handle(activity: Activity, call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "ccc_update_device" -> result.success(device(activity))
            "ccc_update_sha256" -> sha256(call.argument<String>("path"), result)
            "ccc_update_install" -> result.success(install(activity, call.argument<String>("path")))
            else -> return false
        }
        return true
    }

    private fun device(context: Context): Map<String, Any> {
        var metered = false
        try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            metered = cm?.isActiveNetworkMetered ?: false
        } catch (e: Exception) {
            Log.w(TAG, "is the network metered", e)
        }
        return mapOf(
            "abi" to (Build.SUPPORTED_ABIS.firstOrNull() ?: ""),
            "metered" to metered,
            "sdk" to Build.VERSION.SDK_INT
        )
    }

    /** The hex SHA-256 of a file, or "" when it cannot be read. */
    private fun sha256(path: String?, result: MethodChannel.Result) {
        Thread {
            var hex = ""
            try {
                if (path != null) {
                    val digest = MessageDigest.getInstance("SHA-256")
                    File(path).inputStream().use { input ->
                        val buf = ByteArray(1 shl 16)
                        while (true) {
                            val n = input.read(buf)
                            if (n < 0) break
                            digest.update(buf, 0, n)
                        }
                    }
                    hex = digest.digest().joinToString("") { "%02x".format(it) }
                }
            } catch (e: Exception) {
                Log.e(TAG, "sha256 of $path", e)
            }
            Handler(Looper.getMainLooper()).post { result.success(hex) }
        }.start()
    }

    /**
     * Opens the system installer on the apk. "" when it was opened, otherwise why not.
     * Android checks that the apk is signed like the installed app, and asks the
     * user, once, to let this app install apps.
     */
    private fun install(activity: Activity, path: String?): String {
        if (path == null) return "no file"
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N) return "needs Android 7"
        return try {
            val file = File(path)
            if (!file.isFile) return "no file"
            val uri = FileProvider.getUriForFile(
                activity, activity.packageName + ".ccc_update", file
            )
            val intent = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, APK)
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
            activity.startActivity(intent)
            ""
        } catch (e: Exception) {
            Log.e(TAG, "install $path", e)
            e.toString()
        }
    }
}
