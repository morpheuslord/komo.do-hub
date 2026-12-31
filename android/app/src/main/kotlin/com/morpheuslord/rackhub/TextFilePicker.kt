package com.morpheuslord.rackhub

import android.content.ActivityNotFoundException
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors

/**
 * Lets the person pick one file with Android's own document picker and hands
 * its name and bytes to the app.
 *
 * The picker grants read access to that one file only, so the app needs no
 * storage permission. Create it with the activity: a result can only be
 * registered for before the activity starts.
 */
class TextFilePicker(private val activity: ComponentActivity) {
    private val picker = activity.registerForActivityResult(ActivityResultContracts.OpenDocument(), ::onPicked)
    private val reader = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var pending: MethodChannel.Result? = null
    private var maxBytes = 0

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> pick(call.argument<Int>("maxBytes") ?: 0, result)
                else -> result.notImplemented()
            }
        }
    }

    private fun pick(limit: Int, result: MethodChannel.Result) {
        // A second pick replaces one that never came back.
        pending?.success(null)
        pending = result
        maxBytes = limit
        try {
            // Every type: phones don't agree on one for .yaml, and have none for .env.
            picker.launch(arrayOf("*/*"))
        } catch (_: ActivityNotFoundException) {
            pending = null
            result.error("no_picker", null, null)
        }
    }

    private fun onPicked(uri: Uri?) {
        val result = pending ?: return
        pending = null
        if (uri == null) {
            result.success(null)
            return
        }
        val limit = maxBytes
        // Off the main thread: the file can come from a slow or online provider.
        reader.execute {
            val answer = read(uri, limit)
            main.post {
                when (answer) {
                    is Answer.File -> result.success(mapOf("name" to answer.name, "bytes" to answer.bytes))
                    is Answer.Failed -> result.error(answer.code, null, null)
                }
            }
        }
    }

    private fun read(uri: Uri, limit: Int): Answer = try {
        val bytes = activity.contentResolver.openInputStream(uri)?.use { readUpTo(it, limit) }
        when {
            bytes == null -> Answer.Failed("unreadable")
            bytes.size > limit -> Answer.Failed("too_large")
            else -> Answer.File(nameOf(uri), bytes)
        }
    } catch (_: IOException) {
        Answer.Failed("unreadable")
    } catch (_: RuntimeException) {
        // The file comes from another app, which can fail in any way: no access, a bad cursor.
        Answer.Failed("unreadable")
    }

    /** Reads to the end, or until one buffer past [limit], which is enough to know it's too large. */
    private fun readUpTo(input: InputStream, limit: Int): ByteArray {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(BUFFER_BYTES)
        while (out.size() <= limit) {
            val read = input.read(buffer)
            if (read < 0) break
            out.write(buffer, 0, read)
        }
        return out.toByteArray()
    }

    private fun nameOf(uri: Uri): String {
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME)
        val name = activity.contentResolver.query(uri, columns, null, null, null)?.use {
            if (it.moveToFirst() && !it.isNull(0)) it.getString(0) else null
        }
        return name ?: uri.lastPathSegment.orEmpty()
    }

    private sealed interface Answer {
        class File(val name: String, val bytes: ByteArray) : Answer

        class Failed(val code: String) : Answer
    }

    private companion object {
        const val CHANNEL = "rack_hub/text_file"
        const val BUFFER_BYTES = 16 * 1024
    }
}
