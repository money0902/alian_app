import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../pages/weather_service.dart';
import 'preferences_service.dart';
import 'system_integration_service.dart';

/// 从一句话里识别出来的「系统小事」
enum TimeActionKind { alarm, timer, event }

class TimeAction {
  const TimeAction({
    required this.kind,
    this.at,
    this.minutes,
    this.label = '',
  });

  final TimeActionKind kind;
  final DateTime? at;
  final int? minutes;
  final String label;

  bool get isTimer => kind == TimeActionKind.timer;
}

/// 手机系统小事的统一入口：闹钟 / 倒计时 / 加日程 / 勿扰 / 定位天气。
///
/// 真正的原生调用都在 [SystemIntegrationService] 里，
/// 这里只负责「听懂」和「按开关决定要不要做」。
class SystemActionsService {
  SystemActionsService._();
  static final SystemActionsService instance = SystemActionsService._();

  bool get supported => !kIsWeb && Platform.isAndroid;

  bool get alarmEnabled =>
      PreferencesService.instance.globalBool(PrefKeys.sysAlarm);
  bool get autoWeatherEnabled => PreferencesService.instance.globalBool(
    PrefKeys.sysAutoWeather,
    fallback: false,
  );
  bool get dndEnabled =>
      PreferencesService.instance.globalBool(PrefKeys.sysDnd, fallback: false);

  // ==================== 一句话 → 系统动作 ====================

  /// 只做识别，不执行；识别不出来返回 null，界面上连卡片都不出现。
  TimeAction? parse(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;
    // 引用回复只取最后一段
    final quote = RegExp(r'【回复.+?的消息】.+?\n([\s\S]*)$').firstMatch(text);
    if (quote != null) text = (quote.group(1) ?? text).trim();
    if (text.length > 80) text = text.substring(0, 80);

    final timer = _matchTimer(text);
    if (timer != null) return timer;

    final at = _matchClock(text);
    if (at == null) return null;

    final wantsAlarm = RegExp(r'闹钟|叫醒|叫我|喊我|起床|睡过头|提醒我').hasMatch(text);
    final wantsEvent = RegExp(
      r'日程|日历|安排|记一下|别忘了|会议|开会|面试|约了|约会|去医院|复诊|取件',
    ).hasMatch(text);

    final label = _labelOf(text);
    if (wantsAlarm) {
      return TimeAction(kind: TimeActionKind.alarm, at: at, label: label);
    }
    if (wantsEvent) {
      return TimeAction(kind: TimeActionKind.event, at: at, label: label);
    }
    return null;
  }

  TimeAction? _matchTimer(String text) {
    // 「20 分钟后」「一个小时以后」「倒计时 25 分钟」
    final re = RegExp(
      r'(?:倒计时|计时)?\s*([0-9]{1,3}|[零一二两三四五六七八九十]{1,3})\s*(?:个)?\s*(分钟|分|小时)\s*(?:之后|以后|后)?',
    );
    final mentionsTimer =
        text.contains('倒计时') ||
        text.contains('计时') ||
        text.contains('分钟后') ||
        text.contains('分后') ||
        text.contains('小时后') ||
        text.contains('小时以后') ||
        text.contains('分钟以后');
    if (!mentionsTimer) return null;

    // 「半小时后」单独处理，中文数字表里没有「半」
    if (RegExp(r'半\s*(?:个)?\s*小时').hasMatch(text)) {
      return TimeAction(
        kind: TimeActionKind.timer,
        minutes: 30,
        label: _labelOf(text),
      );
    }

    final m = re.firstMatch(text);
    if (m == null) return null;

    final n = _number(m.group(1) ?? '');
    if (n == null || n <= 0) return null;
    final unit = m.group(2) ?? '分钟';
    final minutes = unit.contains('小时') ? n * 60 : n;
    if (minutes > 24 * 60) return null;
    return TimeAction(
      kind: TimeActionKind.timer,
      minutes: minutes,
      label: _labelOf(text),
    );
  }

  DateTime? _matchClock(String text) {
    final r = RegExp(
      r'((?:今天|今晚|明天|明早|明晚|后天|大后天|早上|上午|中午|下午|傍晚|晚上|凌晨){0,3})\s*'
      r'([0-9]{1,2}|[零一二两三四五六七八九十]{1,3})\s*[点:时]\s*'
      r'(半|[0-9]{1,2}|[零一二两三四五六七八九十]{1,3})?\s*分?',
    );
    final m = r.firstMatch(text);
    if (m == null) return null;

    final prefix = m.group(1) ?? '';
    var hour = _number(m.group(2) ?? '');
    if (hour == null || hour > 24) return null;

    final minText = m.group(3) ?? '';
    final minute = minText == '半' ? 30 : (_number(minText) ?? 0);
    if (minute > 59) return null;

    final lower = text.toLowerCase();
    final pm =
        prefix.contains('下午') ||
        prefix.contains('傍晚') ||
        prefix.contains('晚上') ||
        prefix.contains('今晚') ||
        prefix.contains('明晚') ||
        lower.contains('pm');
    final noon = prefix.contains('中午');
    final lateNight =
        prefix.contains('晚上') ||
        prefix.contains('今晚') ||
        prefix.contains('明晚') ||
        prefix.contains('凌晨') ||
        lower.contains('pm');

    // 先按下午/晚上 +12，再把「晚上十二点」折回 0 点
    if (pm && hour < 12) hour += 12;
    if (lateNight && hour == 12) hour = 0;
    if (noon && hour <= 1) hour += 12;
    if (hour == 24) hour = 0;
    if (hour > 23) return null;

    var dayOffset = 0;
    if (prefix.contains('后天')) {
      dayOffset = 2;
    } else if (prefix.contains('大后天')) {
      dayOffset = 3;
    } else if (prefix.contains('明天') ||
        prefix.contains('明早') ||
        prefix.contains('明晚')) {
      dayOffset = 1;
    }

    final now = DateTime.now();
    var at = DateTime(now.year, now.month, now.day + dayOffset, hour, minute);
    // 没说过「明天」又说了一个已经过去的时间 → 顺延到明天
    if (dayOffset == 0 && !at.isAfter(now)) {
      at = at.add(const Duration(days: 1));
    }
    return at;
  }

  int? _number(String raw) {
    final t = raw.trim();
    if (t.isEmpty) return null;
    final n = int.tryParse(t);
    if (n != null) return n;

    const digits = {
      '零': 0,
      '一': 1,
      '两': 2,
      '二': 2,
      '三': 3,
      '四': 4,
      '五': 5,
      '六': 6,
      '七': 7,
      '八': 8,
      '九': 9,
    };
    if (t == '十') return 10;
    if (t.startsWith('十')) {
      return 10 + (digits[t.substring(1)] ?? 0);
    }
    final tenAt = t.indexOf('十');
    if (tenAt > 0) {
      final tens = digits[t.substring(0, tenAt)] ?? 0;
      final ones = tenAt == t.length - 1
          ? 0
          : (digits[t.substring(tenAt + 1)] ?? 0);
      return tens * 10 + ones;
    }
    return digits[t];
  }

  String _labelOf(String text) {
    var t = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    t = t.replaceAll(RegExp(r'[。！？!?~～]+$'), '');
    return t.length <= 26 ? t : '${t.substring(0, 26)}…';
  }

  // ==================== 执行 ====================

  /// 定闹钟：跳到系统时钟的新建页，用户点一下保存（零权限，各家 ROM 都稳）
  /// 返回 "ok" / "app" / "none"，见 [SystemIntegrationService.setAlarm]
  Future<String> setAlarm(DateTime at, {String label = ''}) async {
    if (!supported) return 'none';
    return SystemIntegrationService.instance.setAlarm(
      hour: at.hour,
      minute: at.minute,
      label: label.isEmpty ? 'alian' : label,
    );
  }

  Future<String> setTimer(int minutes, {String label = ''}) async {
    if (!supported) return 'none';
    return SystemIntegrationService.instance.setTimer(
      seconds: minutes * 60,
      label: label.isEmpty ? 'alian' : label,
    );
  }

  Future<String> addCalendarEvent(DateTime at, {String title = ''}) async {
    if (!supported) return 'none';
    return SystemIntegrationService.instance.addCalendarEvent(
      title: title.isEmpty ? 'alian 的日程' : title,
      beginMillis: at.millisecondsSinceEpoch,
      endMillis: at.add(const Duration(hours: 1)).millisecondsSinceEpoch,
    );
  }

  /// 聊天里点「好」的时候统一走这里
  Future<String> run(TimeAction action) async {
    final label = action.label;
    switch (action.kind) {
      case TimeActionKind.alarm:
        if (action.at == null) return 'none';
        return setAlarm(action.at!, label: label);
      case TimeActionKind.timer:
        if (action.minutes == null) return 'none';
        return setTimer(action.minutes!, label: label);
      case TimeActionKind.event:
        if (action.at == null) return 'none';
        return addCalendarEvent(action.at!, title: label);
    }
  }

  // ==================== 定位天气 ====================

  /// 打开「自动定位天气」时调用：要权限 → 拿坐标 → 存下来。
  Future<bool> enableAutoWeather() async {
    if (!supported) return false;
    final loc = await SystemIntegrationService.instance.requestLocation();
    if (loc == null) return false;
    await WeatherService().saveAutoCoords(loc.lat, loc.lon);
    await WeatherService().refreshAuto();
    return true;
  }

  /// 启动 / 回前台时调：开关开着且已有坐标就按天刷新一次
  Future<void> refreshAutoWeatherIfEnabled() async {
    if (!supported || !autoWeatherEnabled) return;
    final weather = WeatherService();
    if (!await weather.hasAutoCoords()) return;
    if (await weather.hasFreshAutoCache()) return;
    try {
      await weather.refreshAuto();
    } catch (e) {
      debugPrint('自动定位天气刷新失败: $e');
    }
  }

  // ==================== 勿扰 ====================

  Future<bool> isDndGranted() async {
    if (!supported) return false;
    return SystemIntegrationService.instance.isDndGranted();
  }

  Future<void> openDndSettings() async {
    if (!supported) return;
    await SystemIntegrationService.instance.openDndSettings();
  }

  Future<bool> setDnd(bool on) async {
    if (!supported) return false;
    return SystemIntegrationService.instance.setDnd(on);
  }

  // ==================== 开关 ====================

  static const String _prefAwareKey = 'awareness_last_notify';

  Future<void> rememberAwareness(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      '${_prefAwareKey}_$key',
      DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<DateTime?> lastAwareness(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt('${_prefAwareKey}_$key');
    if (ms == null) return null;
    return DateTime.fromMillisecondsSinceEpoch(ms);
  }
}
