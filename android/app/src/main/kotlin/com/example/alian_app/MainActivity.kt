package com.example.alian_app

import android.Manifest
import android.app.NotificationManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.BitmapShader
import android.graphics.Shader
import android.graphics.drawable.Icon
import android.location.Location
import android.location.LocationManager
import android.os.BatteryManager
import android.os.Build
import android.os.Bundle
import android.provider.AlarmClock
import android.provider.CalendarContract
import android.provider.Settings
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

/**
 * 系统联动入口：
 *  - 图标长按快捷方式 / 桌面小组件点击 -> 带 alian_route 的 Intent
 *  - 其它 App 分享图片/文字 -> ACTION_SEND
 *  - 充电 / 耳机 / 亮屏 -> EventChannel 推给 Dart
 *
 * 冷启动时先把动作存起来等 Dart 来取；App 已经起来就直接推过去。
 */
class MainActivity : FlutterActivity() {
    companion object {
        private const val METHOD_CHANNEL = "alian/native"
        private const val EVENT_CHANNEL = "alian/native/events"
        private const val EXTRA_ROUTE = "alian_route"
        private const val PREFS = "alian_native"
        private const val REQ_LOCATION = 4101
        private const val TAG = "AlianSystem"

        /** 常见 ROM 的时钟 / 日历包名：系统页面打不开时直接拉起 App 首页 */
        private val CLOCK_PACKAGES = listOf(
            "com.huawei.deskclock",
            "com.huawei.hmos.deskclock",
            "com.android.deskclock",
            "com.google.android.deskclock",
            "com.miui.clock",
            "com.coloros.alarmclock",
            "com.oplus.alarmclock",
            "com.vivo.alarmclock",
            "com.sec.android.app.clockpackage",
            "com.sonyericsson.organizer",
            "com.asus.deskclock",
            "com.htc.android.worldclock",
            "com.motorola.blur.alarmclock"
        )
        private val CALENDAR_PACKAGES = listOf(
            "com.huawei.calendar",
            "com.android.calendar",
            "com.google.android.calendar",
            "com.miui.calendar",
            "com.coloros.calendar",
            "com.oplus.calendar",
            "com.vivo.calendar",
            "com.samsung.android.calendar",
            "com.sec.android.app.calendar"
        )

        /** 冷启动还没来得及推到 Dart 的动作 */
        private var pendingAction: Map<String, Any?>? = null

        /** Dart 端接好的回调 */
        private var eventSink: EventChannel.EventSink? = null
    }

    private var pendingLocationResult: MethodChannel.Result? = null
    private var receiverRegistered = false

    /** 充电 / 耳机 / 亮屏广播 */
    private val awarenessReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            when (intent?.action) {
                Intent.ACTION_BATTERY_CHANGED -> {
                    val status = intent.getIntExtra(BatteryManager.EXTRA_STATUS, -1)
                    val plugged = intent.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0)
                    val level = intent.getIntExtra(BatteryManager.EXTRA_LEVEL, -1)
                    val scale = intent.getIntExtra(BatteryManager.EXTRA_SCALE, -1)
                    sendEvent(
                        mapOf(
                            "type" to "battery",
                            "plugged" to (plugged != 0 ||
                                status == BatteryManager.BATTERY_STATUS_CHARGING ||
                                status == BatteryManager.BATTERY_STATUS_FULL),
                            "level" to if (level >= 0 && scale > 0) level * 100 / scale else -1
                        )
                    )
                }

                Intent.ACTION_HEADSET_PLUG -> sendEvent(
                    mapOf(
                        "type" to "headset",
                        "plugged" to (intent.getIntExtra("state", 0) == 1)
                    )
                )

                Intent.ACTION_SCREEN_ON -> sendEvent(mapOf("type" to "screen", "on" to true))
                Intent.ACTION_SCREEN_OFF -> sendEvent(mapOf("type" to "screen", "on" to false))
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 转屏重建时不要重复处理同一个 Intent
        if (savedInstanceState == null) handleIntent(intent)
        registerAwareness()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIntent(intent)
    }

    override fun onDestroy() {
        if (receiverRegistered) {
            try {
                unregisterReceiver(awarenessReceiver)
            } catch (_: Exception) {
            }
            receiverRegistered = false
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, METHOD_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getLaunchAction" -> {
                        val action = pendingAction
                        pendingAction = null
                        result.success(action)
                    }

                    "updateWidget" -> {
                        val args = call.arguments as? Map<*, *>
                        if (args == null) {
                            result.success(false)
                        } else {
                            AlianWidgetProvider.updateAll(applicationContext, args)
                            result.success(true)
                        }
                    }

                    "setLastChat" -> {
                        val name = call.arguments as? String ?: ""
                        prefs().edit().putString("last_chat", name).apply()
                        result.success(true)
                    }

                    "getLastChat" -> {
                        result.success(prefs().getString("last_chat", "") ?: "")
                    }

                    // ===== 闹钟 / 倒计时 / 日程（都走系统页面，零权限）=====
                    "setAlarm" -> {
                        val args = call.arguments as? Map<*, *>
                        val hour = (args?.get("hour") as? Number)?.toInt() ?: 7
                        val minute = (args?.get("minute") as? Number)?.toInt() ?: 0
                        val label = args?.get("label") as? String ?: "alian"
                        val intent = Intent(AlarmClock.ACTION_SET_ALARM).apply {
                            putExtra(AlarmClock.EXTRA_HOUR, hour)
                            putExtra(AlarmClock.EXTRA_MINUTES, minute)
                            putExtra(AlarmClock.EXTRA_MESSAGE, label)
                            putExtra(AlarmClock.EXTRA_SKIP_UI, false)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        // ok = 直接进了新建闹钟页，app = 只打开了时钟 App，none = 都没有
                        result.success(openAlarmPage(intent))
                    }

                    "setTimer" -> {
                        val args = call.arguments as? Map<*, *>
                        val seconds = (args?.get("seconds") as? Number)?.toInt() ?: 60
                        val label = args?.get("label") as? String ?: "alian"
                        val intent = Intent(AlarmClock.ACTION_SET_TIMER).apply {
                            putExtra(AlarmClock.EXTRA_LENGTH, seconds)
                            putExtra(AlarmClock.EXTRA_MESSAGE, label)
                            putExtra(AlarmClock.EXTRA_SKIP_UI, false)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        result.success(openTimerPage(intent))
                    }

                    "addCalendarEvent" -> {
                        val args = call.arguments as? Map<*, *>
                        val title = args?.get("title") as? String ?: "alian 的日程"
                        val begin = (args?.get("begin") as? Number)?.toLong() ?: System.currentTimeMillis()
                        val end = (args?.get("end") as? Number)?.toLong() ?: (begin + 3600_000L)
                        val intent = Intent(Intent.ACTION_INSERT).apply {
                            data = CalendarContract.Events.CONTENT_URI
                            putExtra(CalendarContract.Events.TITLE, title)
                            putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, begin)
                            putExtra(CalendarContract.EXTRA_EVENT_END_TIME, end)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        result.success(openCalendarPage(intent))
                    }

                    // ===== 勿扰 =====
                    "isDndGranted" -> {
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                        result.success(nm.isNotificationPolicyAccessGranted)
                    }

                    "openDndSettings" -> {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_NOTIFICATION_POLICY_ACCESS_SETTINGS).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                            )
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }

                    "setDnd" -> {
                        val on = (call.arguments as? Map<*, *>)?.get("on") as? Boolean ?: true
                        result.success(applyDnd(on))
                    }

                    // ===== 定位（只要一次最后已知坐标）=====
                    "requestLocation" -> {
                        if (hasLocationPermission()) {
                            result.success(lastKnownLocation())
                        } else if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
                            result.success(lastKnownLocation())
                        } else {
                            pendingLocationResult?.success(mapOf("granted" to false))
                            pendingLocationResult = result
                            requestPermissions(
                                arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION),
                                REQ_LOCATION
                            )
                        }
                    }

                    // ===== 动态快捷方式 =====
                    "updateShortcuts" -> {
                        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.N_MR1) {
                            result.success(false)
                        } else {
                            result.success(updateShortcuts(call.arguments as? Map<*, *>))
                        }
                    }

                    "clearShortcuts" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N_MR1) {
                            try {
                                getSystemService(android.content.pm.ShortcutManager::class.java)
                                    ?.removeAllDynamicShortcuts()
                            } catch (_: Exception) {
                            }
                        }
                        result.success(true)
                    }

                    // ===== 纪念日小组件 =====
                    "updateDaysWidget" -> {
                        val args = call.arguments as? Map<*, *>
                        if (args == null) {
                            result.success(false)
                        } else {
                            AlianDaysWidgetProvider.updateAll(applicationContext, args)
                            result.success(true)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        EventChannel(flutterEngine.dartExecutor.binaryMessenger, EVENT_CHANNEL)
            .setStreamHandler(
                object : EventChannel.StreamHandler {
                    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                        eventSink = events
                    }

                    override fun onCancel(arguments: Any?) {
                        eventSink = null
                    }
                }
            )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQ_LOCATION) return
        val pending = pendingLocationResult ?: return
        pendingLocationResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults.any { it == PackageManager.PERMISSION_GRANTED }
        pending.success(if (granted) lastKnownLocation() else mapOf("granted" to false))
    }

    // ==================== 工具 ====================

    private fun prefs() = getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun startSafely(intent: Intent): Boolean {
        return try {
            startActivity(intent)
            true
        } catch (e: Exception) {
            Log.w(
                TAG,
                "打开系统页面失败: ${intent.action} -> ${e.javaClass.simpleName}: ${e.message}"
            )
            false
        }
    }

    /**
     * 打开系统时钟的新建闹钟页。
     *
     * 返回：
     *  - "ok"  直接进了新建闹钟页
     *  - "app" 只打开了时钟 App（用户需要自己点 + 设时间）
     *  - "none" 没有可用的时钟页面
     *
     * 常见失败原因：App 没有声明 com.android.alarm.permission.SET_ALARM，
     * 或者 ROM 把 ACTION_SET_ALARM 的入口收起来了。
     */
    private fun openAlarmPage(primary: Intent): String {
        if (startSafely(primary)) return "ok"
        val show = Intent(AlarmClock.ACTION_SHOW_ALARMS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (startSafely(show)) return "app"
        return if (openAppHome(CLOCK_PACKAGES)) "app" else "none"
    }

    private fun openTimerPage(primary: Intent): String {
        if (startSafely(primary)) return "ok"
        val show = Intent(AlarmClock.ACTION_SHOW_TIMERS)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (startSafely(show)) return "app"
        return if (openAppHome(CLOCK_PACKAGES)) "app" else "none"
    }

    private fun openCalendarPage(primary: Intent): String {
        if (startSafely(primary)) return "ok"
        val home = Intent(Intent.ACTION_MAIN)
            .addCategory(Intent.CATEGORY_APP_CALENDAR)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        if (startSafely(home)) return "app"
        return if (openAppHome(CALENDAR_PACKAGES)) "app" else "none"
    }

    /** 按包名直接打开 App 首页（不依赖包可见性查询） */
    private fun openAppHome(packages: List<String>): Boolean {
        for (pkg in packages) {
            val intent = Intent(Intent.ACTION_MAIN)
                .addCategory(Intent.CATEGORY_LAUNCHER)
                .setPackage(pkg)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            if (startSafely(intent)) return true
        }
        return false
    }

    private fun sendEvent(event: Map<String, Any?>) {
        eventSink?.success(event)
    }

    // ==================== 启动 / 分享 ====================

    private fun handleIntent(intent: Intent?) {
        val action = buildAction(intent) ?: return
        val sink = eventSink
        if (sink != null) {
            sink.success(action)
        } else {
            pendingAction = action
        }
    }

    private fun buildAction(intent: Intent?): Map<String, Any?>? {
        if (intent == null) return null

        if (intent.action == Intent.ACTION_SEND) {
            val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.trim() ?: ""
            val uri = sharedStreamUri(intent)
            val imagePath = if (uri != null) copySharedFile(uri) else null
            if (text.isEmpty() && imagePath == null) return null
            return mapOf(
                "type" to "share",
                "text" to text,
                "imagePath" to imagePath
            )
        }

        val route = intent.getStringExtra(EXTRA_ROUTE) ?: return null
        return when {
            route.startsWith("chat") -> {
                // 动态快捷方式会带 "chat:角色名"；点小组件只有 "chat"
                val explicit = route.substringAfter(':', "")
                val last = explicit.ifEmpty {
                    prefs().getString("last_chat", "") ?: ""
                }
                mapOf(
                    "type" to "route",
                    "route" to "chat",
                    "char" to last.ifEmpty { "莉莉" }
                )
            }

            route == "moments" -> mapOf("type" to "route", "route" to "moments")
            route == "checkin" -> mapOf("type" to "route", "route" to "checkin")
            else -> null
        }
    }

    @Suppress("DEPRECATION")
    private fun sharedStreamUri(intent: Intent): android.net.Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, android.net.Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    /** 把分享进来的图片复制到私有目录，Dart 直接读路径就行 */
    private fun copySharedFile(uri: android.net.Uri): String? {
        return try {
            val mime = contentResolver.getType(uri) ?: ""
            val ext = when {
                mime.contains("png") -> "png"
                mime.contains("gif") -> "gif"
                mime.contains("webp") -> "webp"
                else -> "jpg"
            }
            val dir = File(cacheDir, "share_in")
            if (!dir.exists()) dir.mkdirs()
            val out = File(dir, "share_${System.currentTimeMillis()}.$ext")
            val input = contentResolver.openInputStream(uri) ?: return null
            input.use { source ->
                FileOutputStream(out).use { target -> source.copyTo(target) }
            }
            out.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    // ==================== 感知广播 ====================

    private fun registerAwareness() {
        if (receiverRegistered) return
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_BATTERY_CHANGED)
            addAction(Intent.ACTION_HEADSET_PLUG)
            addAction(Intent.ACTION_SCREEN_ON)
            addAction(Intent.ACTION_SCREEN_OFF)
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                registerReceiver(awarenessReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                registerReceiver(awarenessReceiver, filter)
            }
            receiverRegistered = true
        } catch (_: Exception) {
        }
    }

    // ==================== 定位 ====================

    private fun hasLocationPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) return true
        return checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }

    private fun lastKnownLocation(): Map<String, Any?> {
        var best: Location? = null
        try {
            val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
            for (provider in lm.getProviders(true)) {
                val loc = try {
                    lm.getLastKnownLocation(provider)
                } catch (_: SecurityException) {
                    null
                } ?: continue
                if (best == null || loc.time > best!!.time) best = loc
            }
        } catch (_: Exception) {
        }
        val loc = best
            ?: return mapOf("granted" to true, "lat" to null, "lon" to null)
        return mapOf(
            "granted" to true,
            "lat" to loc.latitude,
            "lon" to loc.longitude
        )
    }

    // ==================== 动态快捷方式 ====================

    private fun updateShortcuts(args: Map<*, *>?): Boolean {
        return try {
            val manager = getSystemService(android.content.pm.ShortcutManager::class.java)
                ?: return false
            val rawItems = args?.get("items") as? List<*> ?: emptyList<Any?>()
            val shortcuts = rawItems.mapNotNull { raw ->
                val item = raw as? Map<*, *> ?: return@mapNotNull null
                val id = item["id"] as? String ?: return@mapNotNull null
                val name = item["name"] as? String ?: return@mapNotNull null
                val avatar = item["avatar"] as? String ?: ""
                android.content.pm.ShortcutInfo.Builder(this, id)
                    .setShortLabel(name)
                    .setLongLabel("和${name}聊天")
                    .setIcon(shortcutIcon(avatar))
                    .setIntent(
                        Intent(this, MainActivity::class.java).apply {
                            action = Intent.ACTION_MAIN
                            putExtra(EXTRA_ROUTE, "chat:$name")
                        }
                    )
                    .build()
            }.take(3)
            manager.setDynamicShortcuts(shortcuts)
            true
        } catch (_: Exception) {
            false
        }
    }

    /** 快捷方式图标用角色头像；解不出来就退回 App 图标 */
    private fun shortcutIcon(assetPath: String): Icon {
        if (assetPath.isNotEmpty()) {
            try {
                val bitmap = assets.open("flutter_assets/$assetPath").use {
                    BitmapFactory.decodeStream(it)
                }
                if (bitmap != null) {
                    return Icon.createWithBitmap(circularBitmap(bitmap, 108))
                }
            } catch (_: Exception) {
            }
        }
        return Icon.createWithResource(this, R.mipmap.ic_launcher)
    }

    private fun circularBitmap(source: Bitmap, size: Int): Bitmap {
        val scaled = Bitmap.createScaledBitmap(source, size, size, true)
        val output = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(output)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG)
        paint.shader = BitmapShader(scaled, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP)
        val r = size / 2f
        canvas.drawCircle(r, r, r, paint)
        return output
    }

    // ==================== 勿扰 ====================

    private fun applyDnd(on: Boolean): Boolean {
        return try {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            if (!nm.isNotificationPolicyAccessGranted) {
                false
            } else {
                nm.setInterruptionFilter(
                    if (on) NotificationManager.INTERRUPTION_FILTER_PRIORITY
                    else NotificationManager.INTERRUPTION_FILTER_ALL
                )
                true
            }
        } catch (_: Exception) {
            false
        }
    }
}
