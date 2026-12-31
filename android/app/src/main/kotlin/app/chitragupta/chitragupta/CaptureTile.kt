package app.chitragupta.chitragupta

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.service.quicksettings.Tile
import android.service.quicksettings.TileService
import androidx.annotation.RequiresApi

/** The same recording, from Quick Settings: works over the lock screen and in any app. */
@RequiresApi(24)
class CaptureTile : TileService() {
    override fun onStartListening() {
        val on = RecordingService.since != 0L
        qsTile?.apply {
            state = if (on) Tile.STATE_ACTIVE else Tile.STATE_INACTIVE
            label = getString(if (on) R.string.tile_stop else R.string.tile)
            updateTile()
        }
    }

    override fun onClick() {
        if (RecordingService.since != 0L) {
            startService(Intent(this, RecordingService::class.java).setAction(RecordingService.STOP))
            return
        }
        if (Build.VERSION.SDK_INT >= 34) {
            startActivityAndCollapse(CaptureWidget.record(this))
        } else {
            @Suppress("DEPRECATION", "StartActivityAndCollapseDeprecated")
            startActivityAndCollapse(Intent(this, CaptureActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }

    companion object {
        fun refresh(context: Context) = try {
            requestListeningState(context, ComponentName(context, CaptureTile::class.java))
        } catch (_: Exception) {
            // The tile has not been added.
        }
    }
}
