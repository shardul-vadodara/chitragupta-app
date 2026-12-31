package app.chitragupta.chitragupta

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews

/** Speak, Write and Photo on the home screen. Speak records there and then. */
class CaptureWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) = ids.forEach { draw(context, manager, it) }

    override fun onAppWidgetOptionsChanged(context: Context, manager: AppWidgetManager, id: Int, options: Bundle) = draw(context, manager, id)

    companion object {
        private const val ONCE = PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT

        fun refresh(context: Context) {
            val manager = AppWidgetManager.getInstance(context) ?: return
            manager.getAppWidgetIds(ComponentName(context, CaptureWidget::class.java)).forEach { draw(context, manager, it) }
        }

        private fun draw(context: Context, manager: AppWidgetManager, id: Int) {
            val width = manager.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_WIDTH, 250)
            val since = RecordingService.since
            val views = RemoteViews(context.packageName, R.layout.capture_widget)
            fun show(view: Int, on: Boolean) = views.setViewVisibility(view, if (on) View.VISIBLE else View.GONE)
            show(R.id.speak, since == 0L)
            show(R.id.recording, since != 0L)
            show(R.id.write, since == 0L && width >= 130)
            show(R.id.photo, since == 0L && width >= 200)
            views.setChronometer(R.id.time, since, null, since != 0L)
            views.setOnClickPendingIntent(R.id.speak, record(context))
            views.setOnClickPendingIntent(R.id.recording, RecordingService.stop(context))
            views.setOnClickPendingIntent(R.id.write, open(context, "write", 2))
            views.setOnClickPendingIntent(R.id.photo, open(context, "photo", 3))
            manager.updateAppWidget(id, views)
        }

        fun record(context: Context): PendingIntent = PendingIntent.getActivity(
            context, 0, Intent(context, CaptureActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION), ONCE,
        )

        private fun open(context: Context, what: String, code: Int): PendingIntent =
            PendingIntent.getActivity(context, code, MainActivity.capture(context, what), ONCE)
    }
}
