package com.daffydabz.grimmic

import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Reading a book aloud is long-running audio, so the narration lives in a
 * foreground media service rather than in this activity. The activity has
 * to be the one audio_service knows how to bring back when the listener
 * taps the notification.
 *
 * This is also where a book ARRIVING from another app is picked up. The
 * manifest has always advertised that Grimmic opens epubs and accepts
 * shares; until now nothing read the intent, so the file was silently
 * dropped and the app just opened on the shelf.
 */
class MainActivity : AudioServiceActivity() {

    /** The book handed to us, waiting for Dart to come and collect it. */
    private var pending: Uri? = null

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        MethodChannel(engine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // Take it, once. Dart asks at startup and every time the
                    // app comes back to the front.
                    "take" -> result.success(takeIncoming())
                    // The one folder on shared storage this app may read
                    // without asking: its own, under Android/media. Books
                    // copied there from a computer are picked up by
                    // themselves. Asking for it also creates it.
                    "inbox" -> result.success(
                        try {
                            @Suppress("DEPRECATION")
                            externalMediaDirs.firstOrNull()?.absolutePath
                        } catch (e: Exception) {
                            null
                        }
                    )
                    else -> result.notImplemented()
                }
            }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        remember(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // singleTop, so a second share while we are already running comes
        // through here rather than as a fresh onCreate
        setIntent(intent)
        remember(intent)
    }

    private fun remember(intent: Intent?) {
        if (intent == null) return
        val uri = when (intent.action) {
            Intent.ACTION_VIEW -> intent.data
            Intent.ACTION_SEND -> {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)
            }
            else -> null
        }
        if (uri != null) pending = uri
    }

    /**
     * The waiting book as {name, bytes}, or null. Reading the whole file
     * into memory is fine: these are epubs, a megabyte or two, and the
     * content:// permission granted with the intent may not outlive this
     * activity — copying now is the only reliable moment.
     */
    private fun takeIncoming(): Map<String, Any>? {
        val uri = pending ?: return null
        pending = null
        return try {
            val bytes = readAll(uri)
                ?: return mapOf("name" to displayName(uri), "error" to "empty")
            mapOf("name" to displayName(uri), "bytes" to bytes)
        } catch (e: Exception) {
            // Reported rather than swallowed. A book that vanishes without a
            // word is the exact failure this whole path exists to fix.
            mapOf(
                "name" to displayName(uri),
                "error" to (e.message ?: e.javaClass.simpleName),
            )
        }
    }

    /**
     * A share arrives as content:// with a grant. Something launched by hand,
     * or an older app, can still send file://, which the resolver refuses
     * without storage permission — so that case falls back to opening the
     * path directly, which works whenever the file is one we may read.
     */
    private fun readAll(uri: Uri): ByteArray? {
        if (uri.scheme == "file") {
            val path = uri.path ?: return null
            val f = java.io.File(path)
            return if (f.canRead()) f.readBytes() else
                throw SecurityException("no permission to read $path")
        }
        return contentResolver.openInputStream(uri)?.use { it.readBytes() }
    }

    /** Whatever the sending app calls it, falling back to the last path segment. */
    private fun displayName(uri: Uri): String {
        try {
            contentResolver.query(uri, null, null, null, null)?.use { c ->
                val i = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (i >= 0 && c.moveToFirst()) {
                    val name = c.getString(i)
                    if (!name.isNullOrBlank()) return name
                }
            }
        } catch (_: Exception) {
        }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "book.epub"
    }

    companion object {
        private const val CHANNEL = "grimmic/intake"
    }
}
