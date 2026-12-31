package com.morpheuslord.rackhub

import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * FlutterFragmentActivity, because the biometric prompt of local_auth needs a
 * FragmentActivity.
 *
 * Screen privacy (FLAG_SECURE) starts on, so the first frames never show in
 * the recent apps view or in screenshots, and the app turns it off only when
 * the person chooses to in Settings.
 */
class MainActivity : FlutterFragmentActivity() {
    private val textFilePicker = TextFilePicker(this)
    private val fileStreams = FileStreams(this)
    private lateinit var secretClipboard: SecretClipboard

    override fun onCreate(savedInstanceState: Bundle?) {
        window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
        super.onCreate(savedInstanceState)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        textFilePicker.attach(flutterEngine.dartExecutor.binaryMessenger)
        fileStreams.attach(flutterEngine.dartExecutor.binaryMessenger)
        secretClipboard = SecretClipboard(this).also { it.attach(flutterEngine.dartExecutor.binaryMessenger) }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "setSecure" -> {
                    val secure = call.argument<Boolean>("secure") ?: true
                    runOnUiThread {
                        if (secure) {
                            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        } else {
                            window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                        }
                        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.TIRAMISU) {
                            setRecentsScreenshotEnabled(!secure)
                        }
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, LINKS_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> result.success(openInBrowser(call.argument<String>("url").orEmpty()))
                else -> result.notImplemented()
            }
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && ::secretClipboard.isInitialized) secretClipboard.clearIfDue()
    }

    /** Hands an https address to the browser. False when nothing can open it. */
    private fun openInBrowser(url: String): Boolean {
        val uri = Uri.parse(url)
        if (uri.scheme != "https") return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, uri))
            true
        } catch (_: ActivityNotFoundException) {
            false
        }
    }

    private companion object {
        const val CHANNEL = "rack_hub/privacy"
        const val LINKS_CHANNEL = "rack_hub/links"
    }
}
