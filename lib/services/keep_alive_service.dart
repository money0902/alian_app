import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

/// 前台常驻服务：让 App 切后台后不被系统回收，定时器继续跑
class KeepAliveService {
  KeepAliveService._();
  static final KeepAliveService instance = KeepAliveService._();

  static const int _serviceId = 9527;
  bool _initialized = false;

  bool get supported => !kIsWeb && Platform.isAndroid;

  void init() {
    if (!supported || _initialized) return;
    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'alian_keep_alive',
        channelName: '后台运行',
        channelDescription: '保持角色在线，有新消息会立即提醒',
        channelImportance: NotificationChannelImportance.MIN,
        priority: NotificationPriority.LOW,
        onlyAlertOnce: true,
        showWhen: false,
        showBadge: false,
        enableVibration: false,
        playSound: false,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.nothing(),
        autoRunOnBoot: true,
        autoRunOnMyPackageReplaced: true,
        allowWakeLock: true,
        allowWifiLock: true,
        allowAutoRestart: true,
        stopWithTask: false,
      ),
    );
    _initialized = true;
  }

  Future<void> requestPermissions() async {
    if (!supported) return;
    try {
      final permission =
          await FlutterForegroundTask.checkNotificationPermission();
      if (permission != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
    } catch (e) {
      debugPrint('后台保活权限申请失败: $e');
    }
  }

  Future<void> start() async {
    if (!supported) return;
    init();
    try {
      if (await FlutterForegroundTask.isRunningService) return;
      final result = await FlutterForegroundTask.startService(
        serviceId: _serviceId,
        serviceTypes: const [ForegroundServiceTypes.remoteMessaging],
        notificationTitle: 'alian 正在后台陪伴你',
        notificationText: '切到别的应用也会继续收消息',
        callback: keepAliveCallback,
      );
      if (result is ServiceRequestFailure) {
        debugPrint('后台服务启动失败: ${result.error}');
      }
    } catch (e) {
      debugPrint('后台服务启动异常: $e');
    }
  }

  Future<void> stop() async {
    if (!supported) return;
    try {
      if (await FlutterForegroundTask.isRunningService) {
        await FlutterForegroundTask.stopService();
      }
    } catch (e) {
      debugPrint('后台服务停止失败: $e');
    }
  }
}

@pragma('vm:entry-point')
void keepAliveCallback() {
  FlutterForegroundTask.setTaskHandler(KeepAliveTaskHandler());
}

class KeepAliveTaskHandler extends TaskHandler {
  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {}
}
