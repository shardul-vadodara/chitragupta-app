package app.chitragupta.chitragupta

import android.appwidget.AppWidgetManager
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.provider.Settings
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import androidx.core.content.IntentCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.webviewflutter.WebViewFlutterAndroidExternalApi
import java.io.File
import java.util.concurrent.Executors

/** The few things Flutter plugins do not cover: shares coming in, opening a file, and video stills. */
class MainActivity : FlutterActivity() {
    companion object {
        /** The channel of the running app, for the recording service. */
        var live: MethodChannel? = null
            private set
        private const val CAPTURE = "app.chitragupta.CAPTURE"

        /** Opens the app ready to write, take a photo or allow the microphone. */
        fun capture(context: Context, what: String): Intent = Intent(context, MainActivity::class.java)
            .setAction(CAPTURE).putExtra("what", what).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
    }

    private var channel: MethodChannel? = null
    private val shares = mutableListOf<Map<String, Any>>() // waiting for Dart to take them
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "chitragupta/native").apply {
            setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeShares" -> {
                        result.success(ArrayList(shares))
                        shares.clear()
                    }
                    "takeRecordings" -> Recordings.whenIdle { Recordings.list(applicationContext) { result.success(it) } }
                    "filed" -> {
                        Recordings.filed(this@MainActivity, call.arguments as String)
                        result.success(null)
                    }
                    "claimMicrophone" -> {
                        val free = RecordingService.since == 0L
                        if (free) Recordings.inApp = true
                        result.success(free)
                    }
                    "releaseMicrophone" -> {
                        Recordings.inApp = false
                        result.success(null)
                    }
                    // Answered only if the page dies.
                    "pageDied" -> {
                        val view = WebViewFlutterAndroidExternalApi.getWebView(flutterEngine, (call.arguments as Number).toLong())
                        if (view != null && Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) SafeWebClient.guard(view) { result.success(null) }
                    }
                    // Looks only at what kind of thing was copied, which Android does not announce.
                    "hasPasted" -> result.success(copiedKind() != null)
                    "pasted" -> {
                        val uris = copiedUris()
                        val mime = copiedKind()
                        copyIn(uris, mime, ours = true) { files -> result.success(files) }
                    }
                    "copyPhoto" -> result.success(copyPhoto(call.arguments as String))
                    "addWidget" -> result.success(addWidget())
                    "version" -> result.success(packageManager.getPackageInfo(packageName, 0).versionName)
                    "install" -> result.success(install(call.arguments as String))
                    "open" -> result.success(open(call.arguments as String))
                    "mediaInfo" -> {
                        val path = call.argument<String>("path")!!
                        val still = call.argument<String>("still")
                        worker.execute {
                            val info = mediaInfo(path, still)
                            runOnUiThread { result.success(info) }
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
        live = channel
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        if (live === channel) {
            live = null
            Recordings.inApp = false
        }
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun addWidget(): Boolean {
        if (Build.VERSION.SDK_INT < 26) return false
        val manager = AppWidgetManager.getInstance(this)
        return manager.isRequestPinAppWidgetSupported && manager.requestPinAppWidget(ComponentName(this, CaptureWidget::class.java), null, null)
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Not after a rotation or a restart from recents: that share was already taken.
        val replayed = intent.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0
        if (savedInstanceState == null && !replayed) receive(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receive(intent)
    }

    override fun onDestroy() {
        worker.shutdown()
        super.onDestroy()
    }

    private fun receive(intent: Intent) {
        if (intent.action == CAPTURE) {
            val what = intent.getStringExtra("what").orEmpty()
            if (what.isNotEmpty()) {
                shares.add(mapOf("action" to what))
                channel?.invokeMethod("shared", null)
            }
            return
        }
        val uris = when (intent.action) {
            Intent.ACTION_SEND -> listOfNotNull(IntentCompat.getParcelableExtra(intent, Intent.EXTRA_STREAM, Uri::class.java))
            Intent.ACTION_SEND_MULTIPLE ->
                IntentCompat.getParcelableArrayListExtra(intent, Intent.EXTRA_STREAM, Uri::class.java).orEmpty()
            else -> return
        }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        val subject = intent.getStringExtra(Intent.EXTRA_SUBJECT).orEmpty()
        val mime = intent.type
        // The permission to read a shared file ends with this activity, so copy it now.
        copyIn(uris, mime) { files ->
            if (files.isNotEmpty() || text.isNotBlank()) {
                shares.add(mapOf("text" to text, "subject" to subject, "paths" to files, "failed" to uris.size - files.size))
                channel?.invokeMethod("shared", null)
            }
        }
    }

    private fun copyIn(uris: List<Uri>, mime: String?, ours: Boolean = false, done: (List<String>) -> Unit) = worker.execute {
        val dir = File(cacheDir, "shared/${System.currentTimeMillis()}").apply { mkdirs() }
        val files = uris.mapIndexedNotNull { i, uri -> copy(uri, mime, File(dir, "$i"), ours) }
        runOnUiThread { done(files) }
    }

    private val clipboard get() = getSystemService(ClipboardManager::class.java)

    /** The type of a copied picture or file; null for text, or nothing. */
    private fun copiedKind(): String? = clipboard.primaryClipDescription?.let { d ->
        (0 until d.mimeTypeCount).map(d::getMimeType).firstOrNull { !it.startsWith("text/") || it == ClipDescription.MIMETYPE_TEXT_URILIST }
    }

    private fun copiedUris(): List<Uri> = clipboard.primaryClip?.let { c -> (0 until c.itemCount).mapNotNull { c.getItemAt(it).uri } }.orEmpty()

    private fun copyPhoto(path: String): Boolean = try {
        clipboard.setPrimaryClip(ClipData.newUri(contentResolver, "Photo", FileProvider.getUriForFile(this, "$packageName.files", File(path))))
        true
    } catch (e: Exception) {
        false
    }

    private fun copy(uri: Uri, mime: String?, dir: File, ours: Boolean): String? = try {
        // Another app must not be able to hand over this app's own files. Pasting
        // a photo copied here is asked for by the person, so that is allowed.
        require(uri.scheme == "content" && (ours || uri.authority?.startsWith(packageName) != true))
        val name = contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { if (it.moveToFirst()) it.getString(0) else null }.orEmpty().substringAfterLast('/')
        var ext = name.substringAfterLast('.', "").lowercase()
        if (ext.isEmpty() || ext.length > 5) {
            ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(contentResolver.getType(uri) ?: mime) ?: "bin"
        }
        val stem = name.substringBeforeLast('.').replace(Regex("""[\\/:*?"<>|\[\]#^\u0000-\u001f]"""), " ").trim().take(80).ifEmpty { "Shared file" }
        dir.mkdirs()
        val out = File(dir, "$stem.$ext")
        contentResolver.openInputStream(uri)!!.use { from -> out.outputStream().use { from.copyTo(it) } }
        out.path
    } catch (e: Exception) {
        null
    }

    private fun mediaInfo(path: String, still: String?): Map<String, Any?> {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(path)
            val ms = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
            var made: String? = null
            if (still != null) {
                r.getFrameAtTime(0)?.let { frame ->
                    val scale = minOf(1f, 720f / maxOf(frame.width, frame.height))
                    val small = Bitmap.createScaledBitmap(frame, (frame.width * scale).toInt().coerceAtLeast(1), (frame.height * scale).toInt().coerceAtLeast(1), true)
                    File(still).apply { parentFile?.mkdirs() }.outputStream().use { small.compress(Bitmap.CompressFormat.JPEG, 80, it) }
                    made = still
                }
            }
            mapOf("ms" to ms, "still" to made)
        } catch (e: Exception) {
            emptyMap()
        } finally {
            r.release()
        }
    }

    /** Shows Android's own question. It takes an update only if it is signed with the same key as this app. */
    private fun install(path: String): String = try {
        if (Build.VERSION.SDK_INT >= 26 && !packageManager.canRequestPackageInstalls()) {
            startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            "allow"
        } else {
            val uri = FileProvider.getUriForFile(this, "$packageName.files", File(path))
            startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive").addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
            "ok"
        }
    } catch (e: Exception) {
        "failed"
    }

    private fun open(path: String): Boolean = try {
        val file = File(path)
        val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
        val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(file.extension.lowercase()) ?: "*/*"
        startActivity(Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        true
    } catch (e: Exception) {
        false
    }
}
