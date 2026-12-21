import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/constants.dart';
import '../global.dart';
import '../pages/transfer_service.dart';
import 'activity_context.dart';
import 'appearance_service.dart';
import 'intimacy_service.dart';
import 'memory_service.dart';
import 'notification_service.dart';
import 'period_service.dart';
import 'preferences_service.dart';
import 'system_integration_service.dart';
import 'user_sync_service.dart';
import 'world_line_service.dart';

/// 退出登录 / 切换账号时的统一清理入口。
///
/// 之前退出只删了 currentUser，后台的主动聊天、延迟回复、生活引擎、
/// 转账回复、通知 Realtime 仍然按旧账号继续跑，切号后会把 A 的数据写到 B。
class AccountResetService {
  AccountResetService._();
  static final AccountResetService instance = AccountResetService._();

  Future<void> resetForLogout() async {
    // 1) 停掉所有后台任务，先止血再清数据
    await NotificationService.instance.stopRealtime();
    resetGlobalRuntimeState();
    TransferService.instance.stopRandomTransferTimer();

    // 2) 清内存缓存（这些缓存以前只按角色/日期，不带账号）
    MemoryService.instance.clearCache();
    PeriodService.instance.reset();
    WorldLineService.instance.clearCache();
    ActivitySnapshotService.instance.invalidate();
    PreferencesService.instance.clearCache();
    AppearanceService.instance.reset();
    await IntimacyService.instance.clearLocalCache();

    // 3) 清账号级本地设置（聊天背景 / 音色 / 已读 / 宠物问答 / 长安同伴等）
    try {
      await UserSyncService.instance.clearLocalAccountSettings();
    } catch (e) {
      debugPrint('清理账号本地设置失败: $e');
    }

    // 4) 清会话与遗留的「未按账号分 key」的队列，避免下个账号捡到
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('currentUser');
    await prefs.remove('localUserId');
    final legacyKeys = <String>{
      pendingReplyPrefKey,
      pendingTransferReplyKey,
      reconcileScanPrefKey,
      'gift_pending_checked',
      'voice_call_incoming_date',
      'story_progress',
      'story_completed',
      'story_sync_mark',
      'game_pending_results',
      'weekly_report_v1',
      'weekly_report_notified_week',
      'morning_pending_at',
      'morning_pending_name',
      'morning_pending_text',
      'morning_pending_date',
      'morning_delivered_date',
      'night_pending_at',
      'night_pending_name',
      'night_pending_text',
      'night_pending_date',
      'night_delivered_date',
      'direct_reply_pending',
    };
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith('last_read_') ||
          key.startsWith(reconcileReplyPrefPrefix) ||
          legacyKeys.contains(key)) {
        await prefs.remove(key);
      }
    }

    // 桌面小组件也要跟着清空，不然换个账号还显示上一个人的消息
    try {
      await SystemIntegrationService.instance.reset();
    } catch (e) {
      debugPrint('重置桌面小组件失败: $e');
    }

    // 5) 最后再清内存里的账号 ID
    globalUserId = '';
  }
}
