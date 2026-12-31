package app.chitragupta.chitragupta

import android.app.Activity
import android.content.Intent
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import androidx.core.content.ContextCompat

/**
 * Has no screen of its own. Android lets an app start the microphone only while it is
 * in front, so the widget and the tile pass through here for a moment.
 */
class CaptureActivity : Activity() {
    private var started = false

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        started = savedInstanceState != null
    }

    override fun onResume() {
        super.onResume()
        if (started) return finish()
        started = true
        if (RecordingService.since == 0L && (Recordings.inApp || !RecordingService.ready(this))) {
            // Already recording in the app, or it must first be allowed to.
            startActivity(MainActivity.capture(this, if (Recordings.inApp) "" else "microphone"))
            return finish()
        }
        val action = if (RecordingService.since == 0L) RecordingService.START else RecordingService.STOP
        ContextCompat.startForegroundService(this, Intent(this, RecordingService::class.java).setAction(action))
        // Stay until the service has the microphone.
        Handler(Looper.getMainLooper()).postDelayed({ finish() }, 400)
    }

    override fun finish() {
        super.finish()
        @Suppress("DEPRECATION")
        overridePendingTransition(0, 0)
    }
}
