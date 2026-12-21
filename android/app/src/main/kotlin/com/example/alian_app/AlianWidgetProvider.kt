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
 * 桌面小组件：头像 + 名字 + 她刚才说的那句 + 未读数。
 *
 * 数据由 Dart 通过 MethodChannel 写进 SharedPreferences（alian_widget），
 * 这里只负责读出来渲染，所以 App 被杀掉后小组件也不会变回空白。
 */
class AlianWidgetProvider : AppWidgetProvider() {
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
        private const val WIDGET_PREFS = "alian_widget"
        private const val CLICK_REQUEST_CODE = 1001

        /** Dart 侧推过来的内容，写盘后立刻刷新所有小组件 */
        fun updateAll(context: Context, args: Map<*, *>) {
            val edit = context
                .getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
                .edit()

            (args["title"] as? String)?.let { edit.putString("title", it) }
            (args["status"] as? String)?.let { edit.putString("status", it) }
            (args["avatar"] as? String)?.let { edit.putString("avatar", it) }
            (args["unread"] as? Number)?.let { edit.putInt("unread", it.toInt()) }
            edit.apply()

            refresh(context)
        }

        fun refresh(context: Context) {
            try {
                val manager = AppWidgetManager.getInstance(context) ?: return
                val ids = manager.getAppWidgetIds(
                    ComponentName(context, AlianWidgetProvider::class.java)
                )
                if (ids.isEmpty()) return
                val views = buildViews(context)
                for (id in ids) manager.updateAppWidget(id, views)
            } catch (_: Exception) {
                // 桌面被系统清掉 / 没有权限时静默失败，不影响 App
            }
        }

        private fun buildViews(context: Context): RemoteViews {
            val prefs = context.getSharedPreferences(WIDGET_PREFS, Context.MODE_PRIVATE)
            val title = prefs.getString("title", "")?.ifEmpty { "阿凉" } ?: "阿凉"
            val unread = prefs.getInt("unread", 0)
            val status = prefs.getString("status", "")?.ifEmpty {
                if (unread > 0) "$unread 条新消息等你回" else "在想你"
            } ?: "在想你"
            val avatar = prefs.getString("avatar", "") ?: ""

            val views = RemoteViews(context.packageName, R.layout.alian_widget)
            views.setTextViewText(R.id.widget_title, title)
            views.setTextViewText(R.id.widget_status, status)

            if (unread > 0) {
                views.setTextViewText(R.id.widget_badge, if (unread > 99) "99+" else unread.toString())
                views.setViewVisibility(R.id.widget_badge, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.widget_badge, View.GONE)
            }

            val density = context.resources.displayMetrics.density
            val size = (46 * density).toInt().coerceAtLeast(1)
            val bitmap = circularAvatar(context, avatar, size)
            if (bitmap != null) {
                views.setImageViewBitmap(R.id.widget_avatar, bitmap)
            } else {
                views.setImageViewResource(R.id.widget_avatar, R.mipmap.ic_launcher)
            }

            val launch = Intent(context, MainActivity::class.java).apply {
                action = Intent.ACTION_MAIN
                putExtra("alian_route", "chat")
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
            views.setOnClickPendingIntent(R.id.widget_root, pending)
            return views
        }

        /** 头像取自 Flutter asset：assets/image/lili.png -> flutter_assets/assets/image/lili.png */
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
