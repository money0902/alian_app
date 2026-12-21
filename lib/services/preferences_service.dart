import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/character_data.dart';
import 'user_sync_service.dart';

/// 所有偏好开关的键名。
///
/// 约定：**全部默认开启**，这样老版本升级上来的用户行为不变。
class PrefKeys {
  // ===== 角色级 =====
  static const String autoMessage = 'auto_message';
  static const String autoMessageLevel = 'auto_message_level';

  /// 该角色的通知是否开启（界面上的「免打扰」是它的反相，默认开启通知）
  static const String notifyChar = 'notify_char';
  static const String randomTransfer = 'random_transfer';
  static const String incomingCall = 'incoming_call';
  static const String sendPhoto = 'send_photo';
  static const String sendVoice = 'send_voice';
  static const String lifeBroadcast = 'life_broadcast';
  static const String morningGreeting = 'morning_greeting';
  static const String momentsAutoPost = 'moments_auto_post';
  static const String momentsReact = 'moments_react';
  static const String momentsCrossComment = 'moments_cross_comment';
  static const String readReceipt = 'read_receipt';
  static const String typingIndicator = 'typing_indicator';

  // ===== 账号通用 =====
  static const String groupAmbient = 'group_ambient';
  static const String groupTopic = 'group_topic';
  static const String weeklyReport = 'weekly_report';
  static const String notifyPrivate = 'notify_private';
  static const String notifyGroup = 'notify_group';
  static const String notifyMorning = 'notify_morning';
  static const String notifyCheckin = 'notify_checkin';
  static const String notifyWeekly = 'notify_weekly';
  static const String notifyNight = 'notify_night';
  static const String notifyHabit = 'notify_habit';
  static const String notifyPeriod = 'notify_period';
  static const String notifyShowContent = 'notify_show_content';

  // ===== 手机联动（系统能力，默认关闭的项在读取时单独指定 fallback）=====
  /// 聊天里识别到时间/日程，允许她帮你定闹钟、倒计时、加日历
  static const String sysAlarm = 'sys_alarm';

  /// 通知栏直接回复（不打开 App 就能回一句）
  static const String sysQuickReply = 'sys_quick_reply';

  /// 充电 / 耳机 / 深夜亮屏时她主动说一句
  static const String sysAwareness = 'sys_awareness';

  /// 长按图标的动态快捷方式（最近聊的 3 个人）
  static const String sysShortcuts = 'sys_shortcuts';

  /// 桌面「纪念日」小组件
  static const String sysAnniversary = 'sys_anniversary';

  /// 用定位自动取天气（省掉手填城市）
  static const String sysAutoWeather = 'sys_auto_weather';

  /// 睡前勿扰：晚安通知里多一个「开勿扰」按钮
  static const String sysDnd = 'sys_dnd';

  /// 纪念日起始日期（yyyy-MM-dd），空表示从首次使用那天算
  static const String anniversaryDate = 'anniversary_date';

  /// 字体大小：'small' / 'normal' / 'large'
  static const String fontLevel = 'font_level';
}

/// 按「账号 + 角色」保存的功能开关。
///
/// 存储：
/// - 角色级：`char_prefs_<charId>`，一个 JSON；
/// - 账号级：`global_prefs`，一个 JSON；
/// - 本地写 SharedPreferences，云端由 [UserSyncService] 同步到 `user_settings`。
class PreferencesService {
  PreferencesService._();

  static final PreferencesService instance = PreferencesService._();

  static const String _charPrefix = 'char_prefs_';
  static const String _globalKey = 'global_prefs';
  static const String levelLow = 'low';
  static const String levelNormal = 'normal';
  static const String levelHigh = 'high';

  final Map<int, Map<String, dynamic>> _chars = {};
  Map<String, dynamic> _global = {};
  bool _warmed = false;

  // ==================== 加载 ====================

  /// 启动时把所有角色偏好读进内存，之后 getter 都是同步的。
  Future<void> warmUp() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _chars.clear();
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_charPrefix)) continue;
        final id = int.tryParse(key.substring(_charPrefix.length));
        if (id == null) continue;
        _chars[id] = _decode(prefs.getString(key));
      }
      _global = _decode(prefs.getString(_globalKey));
    } catch (e) {
      debugPrint('读取偏好设置失败: $e');
    }
    _warmed = true;
  }

  bool get isWarmedUp => _warmed;

  /// 进设置页前调用一次：本地没有时从云端拉一份。
  Future<void> refreshFromCloud(int charId) async {
    try {
      await UserSyncService.instance.pullSetting('$_charPrefix$charId');
      await UserSyncService.instance.pullSetting(_globalKey);
    } catch (_) {}
    await ensureLoaded(charId);
    await _loadGlobal();
  }

  Future<void> ensureLoaded(int charId) async {
    if (_chars.containsKey(charId)) return;
    await _loadChar(charId);
  }

  Future<void> _loadChar(int charId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _chars[charId] = _decode(prefs.getString('$_charPrefix$charId'));
    } catch (_) {
      _chars[charId] = {};
    }
  }

  Future<void> _loadGlobal() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _global = _decode(prefs.getString(_globalKey));
    } catch (_) {
      _global = {};
    }
  }

  /// 退出登录时清内存缓存（磁盘上的 key 由 UserSyncService 统一清理）。
  void clearCache() {
    _chars.clear();
    _global = {};
    _warmed = false;
  }

  // ==================== 角色级读取 ====================

  bool boolFor(int charId, String key) {
    final value = _chars[charId]?[key];
    if (value is bool) return value;
    return true; // 默认开启
  }

  /// 当前角色是否允许主动发消息（总开关 + 单角色静音不影响这里）。
  bool autoMessageEnabled(int charId) => boolFor(charId, PrefKeys.autoMessage);

  /// 该角色是否被静音（通知层面的免打扰，不影响聊天内容）。
  ///
  /// 存的是正向的 `notify_char`（默认开），所以这里取反。
  bool isMuted(int charId) => !boolFor(charId, PrefKeys.notifyChar);

  String levelFor(int charId) {
    final value = _chars[charId]?[PrefKeys.autoMessageLevel];
    final level = value is String ? value : levelNormal;
    return level == levelLow || level == levelHigh ? level : levelNormal;
  }

  /// 主动消息间隔倍率：高频更快、低频更慢。
  double intervalFactor(int charId) {
    switch (levelFor(charId)) {
      case levelHigh:
        return 0.4;
      case levelLow:
        return 3.0;
      default:
        return 1.0;
    }
  }

  /// 按角色名查配置里的数据库角色 id（dbCharId，1~7），找不到返回 null。
  ///
  /// 注意：这里用 dbCharId 而不是 charId —— 莉莉的 charId 是 0，
  /// 拿 0 当 key 会和「未找到」混淆。
  int? charIdOf(String charName) => characterConfigs[charName]?.dbCharId;

  /// 名字版快捷判断，找不到角色时按「开启」处理。
  bool boolForName(String charName, String key) {
    final id = charIdOf(charName);
    if (id == null) return true;
    return boolFor(id, key);
  }

  // ==================== 角色级写入 ====================

  Future<void> setBool(int charId, String key, bool value) async {
    final map = Map<String, dynamic>.from(_chars[charId] ?? {});
    map[key] = value;
    _chars[charId] = map;
    await _persistChar(charId, map);
  }

  Future<void> setLevel(int charId, String level) async {
    final map = Map<String, dynamic>.from(_chars[charId] ?? {});
    map[PrefKeys.autoMessageLevel] = level;
    _chars[charId] = map;
    await _persistChar(charId, map);
  }

  Future<void> _persistChar(int charId, Map<String, dynamic> map) async {
    try {
      await UserSyncService.instance.setString(
        '$_charPrefix$charId',
        jsonEncode(map),
      );
    } catch (e) {
      debugPrint('保存角色偏好失败($charId): $e');
    }
  }

  // ==================== 账号级 ====================

  bool globalBool(String key, {bool fallback = true}) {
    final value = _global[key];
    if (value is bool) return value;
    return fallback;
  }

  Future<void> setGlobalBool(String key, bool value) async {
    final map = Map<String, dynamic>.from(_global);
    map[key] = value;
    _global = map;
    try {
      await UserSyncService.instance.setString(_globalKey, jsonEncode(map));
    } catch (e) {
      debugPrint('保存全局偏好失败: $e');
    }
  }

  /// 账号级字符串（字体大小等非布尔设置）。
  String globalString(String key, String fallback) {
    final value = _global[key];
    return value is String && value.isNotEmpty ? value : fallback;
  }

  Future<void> setGlobalString(String key, String value) async {
    final map = Map<String, dynamic>.from(_global);
    map[key] = value;
    _global = map;
    try {
      await UserSyncService.instance.setString(_globalKey, jsonEncode(map));
    } catch (e) {
      debugPrint('保存全局偏好失败: $e');
    }
  }

  // ==================== 会话置顶 ====================

  /// 置顶的角色 dbCharId 列表，顺序即置顶顺序。
  List<int> get pinnedCharIds {
    final raw = _global['pins'];
    if (raw is List) {
      return raw
          .map((e) => int.tryParse(e.toString()))
          .whereType<int>()
          .toList(growable: false);
    }
    return const [];
  }

  bool isPinned(int charId) => pinnedCharIds.contains(charId);

  Future<void> setPinned(int charId, bool pinned) async {
    final ids = List<int>.from(pinnedCharIds);
    if (pinned) {
      if (!ids.contains(charId)) ids.add(charId);
    } else {
      ids.remove(charId);
    }
    final map = Map<String, dynamic>.from(_global);
    map['pins'] = ids;
    _global = map;
    try {
      await UserSyncService.instance.setString(_globalKey, jsonEncode(map));
    } catch (e) {
      debugPrint('保存置顶失败: $e');
    }
  }

  // ==================== 工具 ====================

  Map<String, dynamic> _decode(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = json.decode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return {};
  }
}
