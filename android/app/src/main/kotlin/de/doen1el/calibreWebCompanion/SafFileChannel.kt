package de.doen1el.calibreWebCompanion

import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.StrictMode
import android.provider.DocumentsContract
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

// docman rewrites spaces/brackets to '_' and cuts names at the first dot, which
// breaks KOReader's filename-based sync (#223), so downloads are copied here.
class SafFileChannel(private val context: Context, messenger: BinaryMessenger) {
    private val executor = Executors.newFixedThreadPool(3)
    private val mainHandler = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "copyFileToDirectory" -> {
                    val source = call.argument<String>("source")
                    val directory = call.argument<String>("directory")
                    val name = call.argument<String>("name")
                    if (source == null || directory == null || name.isNullOrEmpty()) {
                        result.error("invalid_args", "source, directory and name are required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val uri = copyFileToDirectory(File(source), Uri.parse(directory), name)
                            mainHandler.post { result.success(uri.toString()) }
                        } catch (e: Exception) {
                            mainHandler.post { result.error("copy_failed", e.message, null) }
                        }
                    }
                }
                "listDirectory" -> {
                    val directory = call.argument<String>("directory")
                    if (directory == null) {
                        result.error("invalid_args", "directory is required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val children = listDirectory(Uri.parse(directory))
                            mainHandler.post { result.success(children) }
                        } catch (e: Exception) {
                            mainHandler.post { result.error("list_failed", e.message, null) }
                        }
                    }
                }
                "renameDocument" -> {
                    val uri = call.argument<String>("uri")
                    val name = call.argument<String>("name")
                    if (uri == null || name.isNullOrEmpty()) {
                        result.error("invalid_args", "uri and name are required", null)
                        return@setMethodCallHandler
                    }
                    executor.execute {
                        try {
                            val renamed = DocumentsContract.renameDocument(
                                context.contentResolver,
                                Uri.parse(uri),
                                name,
                            )
                            mainHandler.post { result.success(renamed?.toString()) }
                        } catch (e: Exception) {
                            mainHandler.post { result.error("rename_failed", e.message, null) }
                        }
                    }
                }
                "openDocument" -> {
                    val uri = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType")
                    if (uri == null) {
                        result.error("invalid_args", "uri is required", null)
                        return@setMethodCallHandler
                    }
                    result.success(openDocument(Uri.parse(uri), mimeType))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun documentUri(directory: Uri): Uri =
        if (DocumentsContract.isDocumentUri(context, directory)) {
            directory
        } else {
            DocumentsContract.buildDocumentUriUsingTree(
                directory,
                DocumentsContract.getTreeDocumentId(directory),
            )
        }

    private fun listDirectory(directory: Uri): List<Map<String, Any>> {
        val parent = documentUri(directory)
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(
            parent,
            DocumentsContract.getDocumentId(parent),
        )
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
        )
        val cursor = context.contentResolver.query(childrenUri, projection, null, null, null)
            ?: throw IllegalStateException("Could not list the folder")
        return cursor.use {
            buildList {
                while (it.moveToNext()) {
                    val name = it.getString(1) ?: continue
                    val uri = DocumentsContract.buildDocumentUriUsingTree(parent, it.getString(0))
                    add(
                        mapOf(
                            "name" to name,
                            "uri" to uri.toString(),
                            "isDirectory" to
                                (it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR),
                        ),
                    )
                }
            }
        }
    }

    private fun copyFileToDirectory(source: File, directory: Uri, name: String): Uri {
        val resolver = context.contentResolver
        val parent = documentUri(directory)

        val extension = name.substringAfterLast('.', "").lowercase()
        val mimeType = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
            ?: "application/octet-stream"

        val target = DocumentsContract.createDocument(resolver, parent, mimeType, name)
            ?: throw IllegalStateException("Could not create \"$name\"")

        try {
            val output = resolver.openOutputStream(target, "w")
                ?: throw IllegalStateException("Could not open \"$name\" for writing")
            output.use { out -> source.inputStream().use { it.copyTo(out) } }
        } catch (e: Exception) {
            runCatching { DocumentsContract.deleteDocument(resolver, target) }
            throw e
        }
        return target
    }

    // Hands the SAF document itself to the reader. A copy from the app cache
    // makes KOReader import it outside the sync folder (#225).
    private fun openDocument(uri: Uri, mimeType: String?): Boolean {
        val type = mimeType
            ?: context.contentResolver.getType(uri)
            ?: "application/octet-stream"
        val contentIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, type)
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_ACTIVITY_NEW_TASK,
            )
        }
        val intent = koreaderIntent(contentIntent, type, uri) ?: contentIntent
        return try {
            startActivityAllowingFileUri(intent)
            true
        } catch (e: ActivityNotFoundException) {
            false
        } catch (e: SecurityException) {
            false
        }
    }

    // KOReader up to 2026.07 resolves a SAF content URI to the descriptor's
    // /mnt/user/... path, which it cannot reopen, so it silently keeps the
    // previous book (#228). It opens file:// paths in place, so KOReader gets
    // the real storage path while other readers keep the content URI.
    private fun koreaderIntent(contentIntent: Intent, type: String, uri: Uri): Intent? {
        val path = externalStoragePath(uri) ?: return null
        val pm = context.packageManager
        val handlers = pm.queryIntentActivities(contentIntent, PackageManager.MATCH_DEFAULT_ONLY)
            .map { it.activityInfo }
        val koreader = handlers.filter { it.packageName.startsWith(KOREADER_PACKAGE) }
        if (koreader.isEmpty()) return null

        fun fileIntent(info: ActivityInfo) = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(Uri.fromFile(path), type)
            component = ComponentName(info.packageName, info.name)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        val default = pm.resolveActivity(contentIntent, PackageManager.MATCH_DEFAULT_ONLY)
            ?.activityInfo
        if (default != null && default.packageName.startsWith(KOREADER_PACKAGE)) {
            return fileIntent(default)
        }
        if (default != null && handlers.any { it.packageName == default.packageName }) {
            return null
        }
        if (handlers.size == koreader.size) return fileIntent(koreader.first())

        // No default reader: offer the other readers the content URI and
        // KOReader the file path in one chooser.
        return Intent.createChooser(Intent(contentIntent), null).apply {
            putExtra(Intent.EXTRA_INITIAL_INTENTS, koreader.map { fileIntent(it) }.toTypedArray())
            putExtra(
                Intent.EXTRA_EXCLUDE_COMPONENTS,
                koreader.map { ComponentName(it.packageName, it.name) }.toTypedArray(),
            )
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
    }

    private fun externalStoragePath(uri: Uri): File? {
        if (uri.authority != EXTERNAL_STORAGE_AUTHORITY) return null
        val docId = runCatching { DocumentsContract.getDocumentId(uri) }.getOrNull() ?: return null
        val volume = docId.substringBefore(':', "")
        val relative = docId.substringAfter(':', "")
        if (volume.isEmpty() || relative.isEmpty()) return null
        val root = when (volume) {
            "primary" -> Environment.getExternalStorageDirectory()
            "home" -> Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOCUMENTS)
            else -> File("/storage", volume)
        }
        return File(root, relative)
    }

    // Targeting API 24+ makes file:// intents throw FileUriExposedException.
    private fun startActivityAllowingFileUri(intent: Intent) {
        val policy = StrictMode.getVmPolicy()
        StrictMode.setVmPolicy(StrictMode.VmPolicy.Builder().build())
        try {
            context.startActivity(intent)
        } finally {
            StrictMode.setVmPolicy(policy)
        }
    }

    companion object {
        const val CHANNEL = "de.doen1el.calibreWebCompanion/saf"
        private const val KOREADER_PACKAGE = "org.koreader.launcher"
        private const val EXTERNAL_STORAGE_AUTHORITY = "com.android.externalstorage.documents"
    }
}
