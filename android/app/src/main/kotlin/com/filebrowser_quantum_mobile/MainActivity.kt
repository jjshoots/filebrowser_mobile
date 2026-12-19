package com.filebrowser_quantum_mobile

import android.app.Application
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Process
import android.provider.OpenableColumns
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.net.HttpURLConnection
import java.util.concurrent.atomic.AtomicReference

class FilesApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        // Background workers can start without an activity.
        HttpURLConnection.setFollowRedirects(false)
    }
}

// FlutterFragmentActivity is required by local_auth for the biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    private val pending = AtomicReference<List<Uri>>(emptyList())
    private var incoming: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null) pending.set(sharedUris(intent))
        // Plugins receive no caller-supplied file paths, routes, or notification extras.
        intent = Intent(Intent.ACTION_MAIN)
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(Intent(Intent.ACTION_MAIN))
        val uris = sharedUris(intent)
        if (uris.isNotEmpty()) {
            pending.set(uris)
            incoming?.invokeMethod("incoming", null)
        }
    }

    private fun sharedUris(input: Intent): List<Uri> {
        if (input.flags and Intent.FLAG_GRANT_READ_URI_PERMISSION == 0) return emptyList()
        return try {
            val streams = when (input.action) {
                Intent.ACTION_SEND -> listOfNotNull(
                    IntentCompat.getParcelableExtra(input, Intent.EXTRA_STREAM, Uri::class.java)
                )
                Intent.ACTION_SEND_MULTIPLE -> IntentCompat.getParcelableArrayListExtra(
                    input, Intent.EXTRA_STREAM, Uri::class.java
                ).orEmpty()
                else -> return emptyList()
            }
            streams.distinct().filter { uri ->
                val authority = uri.authority?.substringAfterLast('@')
                uri.scheme == "content" && !authority.isNullOrEmpty() &&
                    !authority.startsWith("$packageName.") &&
                    checkUriPermission(uri, Process.myPid(), Process.myUid(),
                        Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED
            }
        } catch (_: RuntimeException) {
            emptyList()
        }
    }

    private fun sharedFile(uri: Uri): Map<String, Any?> {
        val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
        return requireNotNull(contentResolver.query(uri, columns, null, null, null)).use { cursor ->
            require(cursor.moveToFirst())
            val name = cursor.getString(cursor.getColumnIndexOrThrow(OpenableColumns.DISPLAY_NAME))
            val index = cursor.getColumnIndex(OpenableColumns.SIZE)
            val size = if (index < 0 || cursor.isNull(index)) null else cursor.getLong(index)
            mapOf("uri" to uri.toString(), "name" to name, "size" to size)
        }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus) return

        // Keep the current resolution and let Android apply power and display limits.
        val display = window.decorView.display ?: return
        val current = display.mode
        val rate = display.supportedModes
            .filter { it.physicalWidth == current.physicalWidth && it.physicalHeight == current.physicalHeight }
            .maxOfOrNull { it.refreshRate } ?: return
        val params = window.attributes
        if (params.preferredRefreshRate != rate) {
            params.preferredRefreshRate = rate
            window.attributes = params
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        TransferNotificationService.unregister(this)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        // super registers the generated plugins; skipping it loses them all.
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        TransferNotificationService.register(this, messenger)
        LocalTreeChannel.register(messenger, this)
        incoming = MethodChannel(messenger, "filebrowser_mobile/incoming",
            StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue()).apply {
            setMethodCallHandler { call, result ->
                if (call.method != "take") {
                    result.notImplemented()
                } else {
                    try {
                        result.success(pending.getAndSet(emptyList()).map(::sharedFile))
                    } catch (_: Exception) {
                        result.error("share", "Android could not read the shared files.", null)
                    }
                }
            }
        }
    }
}
