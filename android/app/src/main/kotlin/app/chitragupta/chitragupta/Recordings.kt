package app.chitragupta.chitragupta

import android.content.Context
import android.media.MediaMetadataRetriever
import android.os.Handler
import android.os.Looper
import java.io.File

/**
 * Recordings made from the widget or the Quick Settings tile, waiting to be filed.
 *
 * Kotlin only records. The note itself is always written by Dart, so there is one
 * place that knows the vault's format. A file stays here until Dart says it is
 * safely in the vault; whatever is left over is taken when the app next opens.
 * Used from the main thread only.
 */
object Recordings {
    /** Set while the app itself is recording: two recordings at once would spoil both. */
    var inApp = false

    /** The file being recorded into right now. */
    @Volatile
    var current: File? = null

    /** True while a background engine is filing. */
    var filing = false
        set(value) {
            field = value
            if (!value) waiting.also { waiting = mutableListOf() }.forEach { it() }
        }
    private var waiting = mutableListOf<() -> Unit>()

    /** In milliseconds; less is a slip of the finger. */
    const val SHORTEST = 700L

    fun dir(context: Context) = File(context.filesDir, "recordings").apply { mkdirs() }

    private fun ready(context: Context) = dir(context).listFiles { f -> f.extension == "m4a" }.orEmpty().sortedBy { it.name }

    fun any(context: Context) = ready(context).isNotEmpty()

    /** For the app: held back while the background engine has them, so none is filed twice. */
    fun whenIdle(then: () -> Unit) {
        if (filing) waiting.add(then) else then()
    }

    fun list(context: Context, done: (List<Map<String, Any?>>) -> Unit) {
        val main = Handler(Looper.getMainLooper())
        Thread {
            rescue(context)
            val out = ready(context).map { mapOf("path" to it.path, "at" to it.nameWithoutExtension.toLongOrNull(), "ms" to length(it)) }
            main.post { done(out) }
        }.start()
    }

    /**
     * A recording cut short because the app was ended. Android still closes the file
     * properly, so what was said is kept like any other recording.
     */
    private fun rescue(context: Context) {
        dir(context).listFiles { f -> f.extension == "part" && f != current }?.forEach {
            if ((length(it) ?: 0) >= SHORTEST) {
                it.renameTo(File(it.parentFile, "${it.nameWithoutExtension}.m4a"))
            } else if (System.currentTimeMillis() - it.lastModified() > 24 * 3_600_000L) {
                it.delete() // not merely unfinished: nothing in it can be played
            }
        }
    }

    fun filed(context: Context, path: String) {
        val f = File(path)
        if (f.parentFile == dir(context)) f.delete()
    }

    private fun length(f: File): Long? {
        val r = MediaMetadataRetriever()
        return try {
            r.setDataSource(f.path)
            r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
        } catch (e: Exception) {
            null
        } finally {
            r.release()
        }
    }
}
