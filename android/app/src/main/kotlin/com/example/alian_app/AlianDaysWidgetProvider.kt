package com.example.alian_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Shader
import android.view.View
import android.widget.RemoteViews

/**
 * 纪念日小组件：第几天 + 起始日期。
 *
 * 数据由 Dart 通过 MethodChannel 写进 alian_days_widget，
 * 这里只读渲染，App 被杀掉也不会变空。
 */
class AlianDaysWidgetProvider : AppWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) {
            appWidgetManager.updateAppWidget(id, buildViews(context))
        }
    }

    companion object {
        private const val PREFS = "alian_days_widget"
        private const val CLICK_REQUEST_CODE = 1002

        fun updateAll(context: Context, args: Map<*, *>) {
            val edit = context
                .getSharedPreferences(PREFS, Context.MODE_PRIVATE)
                .edit()

            (args["enabled"] as? Boolean)?.let { edit.putBoolean("enabled", it) }
            (args["title"] as? String)?.let { edit.putString("title", it) }
            (args["subtitle"] as? String)?.let { edit.putString("subtitle", it) }
            (args["avatar"] as? String)?.let { edit.putString("avatar", it) }
            (args["days"] as? Number)?.let { edit.putInt("days", it.toInt()) }
            edit.apply()

            refresh(context)
        }

        fun refresh(context: Context) {
            try {
                val manager = AppWidgetManager.getInstance(context) ?: return
                val ids = manager.getAppWidgetIds(
                    ComponentName(context, AlianDaysWidgetProvider::class.java)
                )
                if (ids.isEmpty()) return
                val views = buildViews(context)
                for (id in ids) manager.updateAppWidget(id, views)
            } catch (_: Exception) {
            }
        }

        private fun buildViews(context: Context): RemoteViews {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val enabled = prefs.getBoolean("enabled", false)
            val title = prefs.getString("title", "")?.ifEmpty { "陪着你" } ?: "陪着你"
            val days = prefs.getInt("days", 0)
            val subtitle = prefs.getString("subtitle", "") ?: ""
            val avatar = prefs.getString("avatar", "") ?: ""

            val views = RemoteViews(context.packageName, R.layout.alian_days_widget)
            views.setTextViewText(R.id.days_title, title)
            if (enabled) {
                views.setTextViewText(R.id.days_number, if (days > 0) days.toString() else "1")
                views.setTextViewText(R.id.days_sub, subtitle.ifEmpty { "第 1 天" })
            } else {
                views.setTextViewText(R.id.days_number, "—")
                views.setTextViewText(R.id.days_sub, "未开启")
            }

            val density = context.resources.displayMetrics.density
            val size = (34 * density).toInt().coerceAtLeast(1)
            val bitmap = circularAvatar(context, avatar, size)
            if (bitmap != null) {
                views.setImageViewBitmap(R.id.days_avatar, bitmap)
            } else {
                views.setImageViewResource(R.id.days_avatar, R.mipmap.ic_launcher)
            }

            val launch = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                    Intent.FLAG_ACTIVITY_CLEAR_TOP or
                    Intent.FLAG_ACTIVITY_SINGLE_TOP
            }
            val pending = PendingIntent.getActivity(
                context,
                CLICK_REQUEST_CODE,
                launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.days_root, pending)
            return views
        }

        private fun circularAvatar(context: Context, assetPath: String, size: Int): Bitmap? {
            if (assetPath.isEmpty()) return null
            val source = try {
                context.assets.open("flutter_assets/$assetPath").use {
                    BitmapFactory.decodeStream(it)
                }
            } catch (_: Exception) {
                null
            } ?: return null

            return try {
                val scaled = Bitmap.createScaledBitmap(source, size, size, true)
                val output = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(output)
                val paint = Paint(Paint.ANTI_ALIAS_FLAG)
                paint.shader = BitmapShader(scaled, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
                val r = size / 2f
                canvas.drawCircle(r, r, r, paint)
                output
            } catch (_: Exception) {
                null
            }
        }
    }
}
