package app.chitragupta.chitragupta

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.media.MediaRecorder
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.widget.Toast
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.io.File

/** Records without the app being open, then has the recording filed in the Inbox. */
class RecordingService : Service() {
    companion object {
        private const val TAG = "Recording"
        private const val ID = 2
        const val START = "start"
        const val STOP = "stop"

        /** When the current recording began, on the clock a Chronometer uses. Zero when idle. */
        var since = 0L
            private set

        /** Whether a recording can start straight away. Otherwise the app has to be opened first. */
        fun ready(context: Context): Boolean =
            ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED &&
                // Where shared_preferences keeps what Settings.vault wrote.
                context.getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE).getString("flutter.vault", null) != null

        fun stop(context: Context): PendingIntent = PendingIntent.getService(
            context, 1, Intent(context, RecordingService::class.java).setAction(STOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
    }

    private var recorder: MediaRecorder? = null
    private var file: File? = null
    private var engine: FlutterEngine? = null
    private val main = Handler(Looper.getMainLooper())
    private val giveUp = Runnable { filed() }

    override fun onBind(intent: Intent?) = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Android calls again with no intent if it had to end the app while recording.
        // It cannot go on, but the widget must stop saying it records. What was said is
        // filed with the next recording, or when the app opens.
        if (intent?.action == START) start() else stop()
        return if (recorder != null) START_STICKY else START_NOT_STICKY
    }

    private fun start() {
        // Always, and first: Android ends an app that promises this and does not do it.
        try {
            foreground(getString(R.string.recording), recording = true)
        } catch (e: Exception) {
            Log.w(TAG, "Not allowed to start", e)
            say(R.string.recording_failed)
            return finishIfIdle()
        }
        if (recorder != null) return
        val dir = Recordings.dir(this)
        val out = File(dir, "${System.currentTimeMillis()}.part")
        Recordings.current = out
        val r = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(this) else @Suppress("DEPRECATION") MediaRecorder()
        try {
            r.setAudioSource(MediaRecorder.AudioSource.MIC)
            r.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            r.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            r.setAudioChannels(1)
            r.setAudioSamplingRate(44100)
            r.setAudioEncodingBitRate(64000)
            r.setOutputFile(out.path)
            r.setOnErrorListener { _, _, _ -> stop() }
            r.prepare()
            r.start()
        } catch (e: Exception) {
            Log.w(TAG, "Could not record", e)
            r.release()
            out.delete()
            Recordings.current = null
            say(R.string.recording_failed)
            return finishIfIdle()
        }
        recorder = r
        file = out
        since = SystemClock.elapsedRealtime()
        foreground(getString(R.string.recording), recording = true)
        refresh()
    }

    private fun stop() {
        val r = recorder ?: run {
            refresh()
            return finishIfIdle()
        }
        val out = file!!
        val kept = try {
            r.stop()
            SystemClock.elapsedRealtime() - since >= Recordings.SHORTEST
        } catch (e: RuntimeException) {
            false // nothing was recorded
        }
        r.release()
        recorder = null
        file = null
        since = 0
        refresh()
        if (kept) out.renameTo(File(out.parentFile, "${out.nameWithoutExtension}.m4a")) else out.delete()
        Recordings.current = null
        if (kept) hand() else finishIfIdle()
    }

    /** To the app when it is running, otherwise to Dart code run without a screen. */
    private fun hand() {
        val app = MainActivity.live
        if (app != null) {
            app.invokeMethod("shared", null)
            return finishIfIdle()
        }
        foreground(getString(R.string.recording_saving), recording = false)
        if (engine != null) return // it asks again before it ends
        try {
            Recordings.filing = true
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val e = FlutterEngine(applicationContext)
            engine = e
            MethodChannel(e.dartExecutor.binaryMessenger, "chitragupta/native").setMethodCallHandler { call, result ->
                when (call.method) {
                    "takeRecordings" -> Recordings.list(this) { result.success(it) }
                    "filed" -> {
                        Recordings.filed(this, call.arguments as String)
                        say(R.string.recording_saved)
                        result.success(null)
                    }
                    "done" -> {
                        if (Recordings.any(this)) say(R.string.recording_later)
                        result.success(null)
                        main.post { filed() }
                    }
                    else -> result.notImplemented()
                }
            }
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "fileRecordings"))
            main.postDelayed(giveUp, 20 * 60_000L)
        } catch (e: Exception) {
            Log.w(TAG, "Could not file; the app will when it opens", e)
            filed()
        }
    }

    private fun filed() {
        main.removeCallbacks(giveUp)
        engine?.destroy()
        engine = null
        Recordings.filing = false
        finishIfIdle()
    }

    private fun finishIfIdle() {
        if (recorder != null || engine != null) return
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onDestroy() {
        recorder?.run {
            try {
                stop()
                file?.let { it.renameTo(File(it.parentFile, "${it.nameWithoutExtension}.m4a")) }
            } catch (_: RuntimeException) {
                file?.delete()
            }
            release()
        }
        recorder = null
        Recordings.current = null
        since = 0
        main.removeCallbacks(giveUp)
        engine?.destroy()
        engine = null
        Recordings.filing = false
        refresh()
        super.onDestroy()
    }

    private fun refresh() {
        CaptureWidget.refresh(this)
        CaptureTile.refresh(this)
    }

    private fun say(text: Int) = Toast.makeText(applicationContext, text, Toast.LENGTH_SHORT).show()

    private fun foreground(title: String, recording: Boolean) {
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) {
            manager.createNotificationChannel(NotificationChannel("recording", getString(R.string.recording_channel), NotificationManager.IMPORTANCE_LOW))
        }
        val n: Notification = NotificationCompat.Builder(this, "recording")
            .setSmallIcon(R.drawable.ic_stat_note)
            .setContentTitle(title)
            .setOngoing(true)
            .setSilent(true)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .apply {
                if (recording) {
                    setUsesChronometer(true)
                    setWhen(System.currentTimeMillis() - if (since > 0) SystemClock.elapsedRealtime() - since else 0)
                    addAction(0, getString(R.string.recording_stop), stop(this@RecordingService))
                }
            }
            .build()
        val type = if (Build.VERSION.SDK_INT >= 30) ServiceInfo.FOREGROUND_SERVICE_TYPE_MICROPHONE else 0
        ServiceCompat.startForeground(this, ID, n, type)
    }
}
