package com.filebrowser_quantum_mobile

import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.content.UriPermission
import android.database.Cursor
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.DocumentsContract.Document
import android.util.Log
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.FileInputStream
import java.nio.ByteBuffer
import java.nio.channels.FileChannel

/**
 * Reads a device folder picked through the Storage Access Framework, for the
 * Dart `ChannelLocalTree`. Everything goes through the tree URI's grant, so
 * the app needs no storage permission. Every failure is returned as a channel
 * error, never as an empty result: a denied read must not look like an empty
 * folder.
 *
 * Calls run on a background task queue, so walking a large folder or encoding
 * a 10 MiB chunk does not block the UI thread.
 */
class LocalTreeChannel private constructor(context: Context) :
    MethodChannel.MethodCallHandler {

    companion object {
        /** Must match `ChannelLocalTree.channelName` on the Dart side. */
        const val CHANNEL = "filebrowser_mobile/local_tree"

        private const val TAG = "LocalTreeChannel"

        private val PROJECTION = arrayOf(
            Document.COLUMN_DOCUMENT_ID,
            Document.COLUMN_DISPLAY_NAME,
            Document.COLUMN_MIME_TYPE,
            Document.COLUMN_SIZE,
            Document.COLUMN_FLAGS,
        )

        fun register(messenger: BinaryMessenger, context: Context) {
            MethodChannel(
                messenger,
                CHANNEL,
                StandardMethodCodec.INSTANCE,
                messenger.makeBackgroundTaskQueue(),
            ).setMethodCallHandler(LocalTreeChannel(context.applicationContext))
        }
    }

    private val resolver: ContentResolver = context.contentResolver

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "name" -> result.success(displayName(uriArg(call, "treeUri")))
                "list" -> result.success(listTree(uriArg(call, "treeUri")))
                "modified" -> result.success(lastModified(uriArg(call, "uri")))
                "size" -> result.success(statSize(uriArg(call, "uri")))
                "read" -> result.success(
                    readRange(uriArg(call, "uri"), longArg(call, "offset"), longArg(call, "length").toInt())
                )
                "releaseGrants" -> {
                    releaseBefore(longArg(call, "beforeMillis"))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Throwable) {
            // Throwable, not Exception: an OutOfMemoryError (10 MiB buffer) or a
            // StackOverflowError (deep tree) on the background queue would
            // otherwise crash the app instead of failing this one call.
            result.error("local_tree", "Android could not read the selected file or folder.", null)
        }
    }

    private fun lastModified(uri: Uri): Long? {
        val column = Document.COLUMN_LAST_MODIFIED
        return try {
            resolver.query(uri, arrayOf(column), null, null, null)?.use {
                val index = it.getColumnIndex(column)
                if (index < 0 || !it.moveToFirst() || it.isNull(index)) null
                else it.getLong(index).takeIf { value -> value > 0 }
            }
        } catch (_: RuntimeException) {
            // Some share providers support only the display name and size.
            null
        }
    }

    /** Display name of the tree's root document, as Android shows it. */
    private fun displayName(treeUri: Uri): String {
        val root = DocumentsContract.buildDocumentUriUsingTree(
            treeUri, DocumentsContract.getTreeDocumentId(treeUri)
        )
        return resolver.query(root, arrayOf(Document.COLUMN_DISPLAY_NAME), null, null, null)?.use {
            if (!it.moveToFirst() || it.isNull(0)) error("the folder has no name")
            it.getString(0)
        } ?: error("cannot read the folder name")
    }

    /** Every file below [treeUri], as `{uri, relativePath, size}` maps. */
    private fun listTree(treeUri: Uri): List<Map<String, Any?>> {
        val out = ArrayList<Map<String, Any?>>()
        listInto(treeUri, DocumentsContract.getTreeDocumentId(treeUri), "", out)
        return out
    }

    /**
     * One cursor loop over the children of [parentDocId]; recurses into
     * directories. Each child URI is built under [treeUri], so the tree grant
     * covers it.
     */
    private fun listInto(
        treeUri: Uri,
        parentDocId: String,
        prefix: String,
        out: MutableList<Map<String, Any?>>,
    ) {
        val children = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        resolver.query(children, PROJECTION, null, null, null)?.use { c ->
            while (c.moveToNext()) {
                val name = c.getString(1)
                if (isSkipped(name, c.getInt(4))) continue
                val docId = c.getString(0)
                val path = if (prefix.isEmpty()) name else "$prefix/$name"
                if (c.getString(2) == Document.MIME_TYPE_DIR) {
                    listInto(treeUri, docId, path, out)
                    continue
                }
                out.add(
                    mapOf(
                        "uri" to DocumentsContract.buildDocumentUriUsingTree(treeUri, docId).toString(),
                        "relativePath" to path,
                        "size" to statedSize(c),
                    )
                )
            }
        } ?: error("Android could not list the selected folder.")
    }

    /** `COLUMN_SIZE`, or null when the provider states none or a negative one. */
    private fun statedSize(c: Cursor): Long? =
        if (c.isNull(3)) null else c.getLong(3).takeIf { it >= 0 }

    /**
     * Hidden entries (name starts with `.`: `.thumbnails/`, `.nomedia`,
     * `.trashed-*`, `.pending-*`) and virtual documents (no byte stream) are
     * not uploaded. A nameless entry, or one whose name contains `/`, cannot
     * be given a safe path, so it is skipped.
     */
    private fun isSkipped(name: String?, flags: Int): Boolean {
        if (name.isNullOrEmpty() || name.startsWith(".")) return true
        // A provider that sends a `/` in a name would add path segments.
        if (name.any { it == '/' || it == '\\' || it.isISOControl() }) return true
        return flags and Document.FLAG_VIRTUAL_DOCUMENT != 0
    }

    /**
     * The descriptor's byte length, or an error. No `COLUMN_SIZE` fallback:
     * this is called when `list` already returned a missing or zero
     * `COLUMN_SIZE`, so reading that column again would return the same value.
     */
    private fun statSize(uri: Uri): Long {
        val measured = resolver.openFileDescriptor(uri, "r")?.use { it.statSize } ?: -1L
        if (measured < 0) error("provider does not report a byte length")
        return measured
    }

    /**
     * Exactly [length] bytes at [offset], or an error. The descriptor is
     * closed by `use`; the stream on it does not own it and is not closed.
     */
    private fun readRange(uri: Uri, offset: Long, length: Int): ByteArray {
        val pfd = resolver.openFileDescriptor(uri, "r") ?: error("cannot open the file")
        return pfd.use {
            if (it.statSize < 0) error("provider does not support random access")
            readFully(FileInputStream(it.fileDescriptor).channel, offset, length)
        }
    }

    /** One positioned read may return fewer bytes; loop until the buffer is full. */
    private fun readFully(channel: FileChannel, offset: Long, length: Int): ByteArray {
        val buffer = ByteBuffer.allocate(length)
        var position = offset
        while (buffer.hasRemaining()) {
            val n = channel.read(buffer, position)
            if (n < 0) break
            position += n
        }
        if (buffer.hasRemaining()) error("short read: ${buffer.position()} of $length bytes")
        return buffer.array()
    }

    /**
     * Releases every persisted grant taken before [millis] (epoch ms).
     * A grant taken later belongs to a folder picked after the caller decided
     * that no upload needs a grant, so it is kept.
     */
    private fun releaseBefore(millis: Long) {
        for (permission in resolver.persistedUriPermissions) {
            if (permission.persistedTime < millis) release(permission)
        }
    }

    /**
     * Releases one grant with its own flags. A failure (the grant vanished or
     * its flags changed meanwhile) must not stop the release of the others.
     */
    private fun release(permission: UriPermission) {
        var flags = 0
        if (permission.isReadPermission) flags = flags or Intent.FLAG_GRANT_READ_URI_PERMISSION
        if (permission.isWritePermission) flags = flags or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
        try {
            resolver.releasePersistableUriPermission(permission.uri, flags)
        } catch (e: SecurityException) {
            Log.w(TAG, "Could not release a folder grant.")
        }
    }

    private fun uriArg(call: MethodCall, key: String): Uri =
        Uri.parse(call.argument<String>(key) ?: error("missing argument \"$key\""))

    // Dart ints arrive as Integer or Long depending on their size.
    private fun longArg(call: MethodCall, key: String): Long =
        call.argument<Number>(key)?.toLong() ?: error("missing argument \"$key\"")
}
