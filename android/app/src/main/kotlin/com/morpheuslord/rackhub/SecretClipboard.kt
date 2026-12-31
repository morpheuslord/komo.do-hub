package com.morpheuslord.rackhub

import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PersistableBundle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * Copies secrets marked as sensitive, and takes them off the clipboard again after a while.
 *
 * Each copy gets a label of its own, so clearing can tell whether it is still the one on the
 * clipboard without keeping or reading the secret.
 */
class SecretClipboard(private val activity: Activity) {
    private val clipboard = activity.getSystemService(ClipboardManager::class.java)
    private val main = Handler(Looper.getMainLooper())

    /** The copy to clear, and whether its time has come. */
    private var label: String? = null
    private var due = false

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "copySecret" -> {
                    copy(call.argument<String>("text").orEmpty(), call.argument<Number>("clearAfterMs")?.toLong())
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun copy(text: String, clearAfterMs: Long?) {
        val name = "Rack Hub ${UUID.randomUUID()}"
        val clip = ClipData.newPlainText(name, text)
        clip.description.extras = PersistableBundle().apply { putBoolean(SENSITIVE, true) }
        clipboard.setPrimaryClip(clip)
        main.removeCallbacksAndMessages(null)
        due = false
        label = if (clearAfterMs == null) null else name
        if (clearAfterMs != null) {
            main.postDelayed({
                due = true
                clearIfDue()
            }, clearAfterMs)
        }
    }

    /** Clears the copy once its time has come. Android shows the clipboard only to the app in front. */
    fun clearIfDue() {
        if (!due || !activity.hasWindowFocus()) return
        if (clipboard.primaryClipDescription?.label == label) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                clipboard.clearPrimaryClip()
            } else {
                clipboard.setPrimaryClip(ClipData.newPlainText("", ""))
            }
        }
        due = false
        label = null
    }

    private companion object {
        const val CHANNEL = "rack_hub/clipboard"

        /** ClipDescription.EXTRA_IS_SENSITIVE, which older versions don't have a name for. */
        val SENSITIVE: String = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            ClipDescription.EXTRA_IS_SENSITIVE
        } else {
            "android.content.extra.IS_SENSITIVE"
        }
    }
}
