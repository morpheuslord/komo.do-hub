package com.morpheuslord.rackhub

import android.content.ActivityNotFoundException
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.result.contract.ActivityResultContracts
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.Closeable
import java.io.IOException
import java.io.InputStream
import java.io.OutputStream
import java.util.concurrent.Executors

/**
 * Reads and writes files of any size in pieces, for uploading an ISO image or
 * saving a file out of a backup.
 *
 * The person picks each file or place with Android's own document picker, so
 * the app needs no storage permission. Create it with the activity: a result
 * can only be registered for before the activity starts.
 */
class FileStreams(private val activity: ComponentActivity) {
    private val opener = activity.registerForActivityResult(ActivityResultContracts.OpenDocument(), ::onOpened)
    private val creator =
        activity.registerForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream"), ::onCreated)
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    private var pending: MethodChannel.Result? = null
    private val open = mutableMapOf<Int, Closeable>()
    private var next = 1

    fun attach(messenger: BinaryMessenger) {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "pick" -> launch(result) { opener.launch(arrayOf("*/*")) }
                "create" -> launch(result) { creator.launch(call.argument<String>("name") ?: "file") }
                "read" -> work(result) { read(call) }
                "write" -> work(result) { write(call) }
                "close" -> work(result) { close(call) }
                else -> result.notImplemented()
            }
        }
    }

    private fun launch(result: MethodChannel.Result, start: () -> Unit) {
        // A second pick replaces one that never came back.
        pending?.success(null)
        pending = result
        try {
            start()
        } catch (_: ActivityNotFoundException) {
            pending = null
            result.error("no_picker", null, null)
        }
    }

    private fun onOpened(uri: Uri?) = answer(uri) {
        val stream = activity.contentResolver.openInputStream(it) ?: throw IOException()
        val (name, size) = describe(it)
        mapOf("handle" to keep(stream), "name" to name, "size" to size)
    }

    private fun onCreated(uri: Uri?) = answer(uri) {
        val stream = activity.contentResolver.openOutputStream(it, "wt") ?: throw IOException()
        mapOf("handle" to keep(stream), "name" to describe(it).first)
    }

    private fun answer(uri: Uri?, found: (Uri) -> Map<String, Any?>) {
        val result = pending ?: return
        pending = null
        if (uri == null) result.success(null) else work(result) { found(uri) }
    }

    /** Off the main thread: the file can be on a slow or online provider. */
    private fun work(result: MethodChannel.Result, job: () -> Any?) = worker.execute {
        val outcome = runCatching(job)
        main.post {
            outcome.fold(result::success) {
                // Another app serves the file, and its mistakes come up here as any
                // kind of exception. Only errors of the system itself go on.
                if (it is Exception) result.error("failed", null, null) else throw it
            }
        }
    }

    private fun keep(stream: Closeable): Int = next++.also { open[it] = stream }

    private fun read(call: MethodCall): ByteArray? {
        val stream = open[call.argument<Int>("handle")] as? InputStream ?: throw IOException("closed")
        val buffer = ByteArray(call.argument<Int>("bytes") ?: DEFAULT_BYTES)
        var filled = 0
        while (filled < buffer.size) {
            val got = stream.read(buffer, filled, buffer.size - filled)
            if (got < 0) break
            filled += got
        }
        return if (filled == 0) null else buffer.copyOf(filled)
    }

    private fun write(call: MethodCall): Any? {
        val stream = open[call.argument<Int>("handle")] as? OutputStream ?: throw IOException("closed")
        stream.write(call.argument<ByteArray>("bytes") ?: ByteArray(0))
        return null
    }

    private fun close(call: MethodCall): Any? {
        open.remove(call.argument<Int>("handle"))?.close()
        return null
    }

    private fun describe(uri: Uri): Pair<String, Long?> {
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return activity.contentResolver.query(uri, columns, null, null, null)?.use {
            if (!it.moveToFirst()) return@use null
            val name = if (it.isNull(0)) uri.lastPathSegment.orEmpty() else it.getString(0)
            name to if (it.isNull(1)) null else it.getLong(1)
        } ?: (uri.lastPathSegment.orEmpty() to null)
    }

    private companion object {
        const val CHANNEL = "app/file_streams"
        const val DEFAULT_BYTES = 256 * 1024
    }
}
