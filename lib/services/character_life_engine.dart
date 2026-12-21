import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/pages/character_media_service.dart';
import 'package:alian_app_2_0/pages/weather_service.dart';
import 'package:alian_app_2_0/services/care_style.dart';
import 'package:alian_app_2_0/services/notification_service.dart';
import 'package:alian_app_2_0/services/period_service.dart';
import 'package:alian_app_2_0/services/morning_service.dart';
import 'package:alian_app_2_0/services/memory_service.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';

// ==================== 角色生活引擎 ====================
// 作用：让角色像有自己的生活，而不是「永远等你说话的程序」
//
// 现在负责：
// 1) 偶发小意外：开会 / 加班 / 通勤 / 手机没电…… 期间进入忙碌态，
//    回复变慢，事后可能主动提一句「刚开完会」。
// 2) 行为触发：你打卡习惯、你开始听歌、你凌晨还没睡 → 角色会有反应。
// 3) 朋友圈补漏：你发完朋友圈就退出页面时，后台补上评论/点赞；
//    角色之间也会互相点赞、互相评论。
// 4) 情绪梯度：你 3 小时不回 → 追问一句；半天不回 → 有点赌气；
//    第二天 → 主动给台阶（每人每档每天一次，全应用每天最多 3 条）。
// 5) 天气联动：下雨下雪时提醒你带伞加衣（每天最多一条）。
// 6) 偶发语音条 / 随手拍：生活事件的消息偶尔变成语音或补一张照片。
//
// 频率控制放在最前面：宁可少一点，也不要变成骚扰。

class _LifeEvent {
  final String label;
  final int minMinutes;
  final int maxMinutes;
  const _LifeEvent(this.label, this.minMinutes, this.maxMinutes);
}

/// 每个角色专属的生活事件池（不合人设的不要放进来）
const Map<String, List<_LifeEvent>> _eventPool = {
  '莉莉': [
    _LifeEvent('逛街', 25, 70),
    _LifeEvent('和闺蜜喝奶茶', 30, 60),
    _LifeEvent('做美甲', 40, 80),
    _LifeEvent('在家追剧', 30, 90),
  ],
  '言伶': [
    _LifeEvent('排练', 40, 90),
    _LifeEvent('在录音棚', 40, 100),
    _LifeEvent('写歌', 30, 80),
    _LifeEvent('夜跑', 25, 50),
  ],
  '沈颜': [
    _LifeEvent('开会', 25, 60),
    _LifeEvent('改方案', 30, 80),
    _LifeEvent('见客户', 30, 70),
    _LifeEvent('加班', 40, 120),
  ],
  '陈斯年': [
    _LifeEvent('开会', 30, 70),
    _LifeEvent('出差路上', 40, 110),
    _LifeEvent('应酬', 40, 90),
    _LifeEvent('健身', 30, 60),
  ],
  '谢意': [
    _LifeEvent('上课', 30, 60),
    _LifeEvent('在图书馆', 40, 100),
    _LifeEvent('社团活动', 30, 70),
    _LifeEvent('食堂排队', 15, 35),
  ],
  '白昇': [
    _LifeEvent('上班', 40, 110),
    _LifeEvent('加班', 40, 120),
    _LifeEvent('做饭', 25, 55),
    _LifeEvent('跑步', 25, 50),
  ],
  '司木楠': [
    _LifeEvent('值班', 40, 110),
    _LifeEvent('夜班', 50, 130),
    _LifeEvent('开车', 25, 60),
    _LifeEvent('吃宵夜', 25, 50),
  ],
};

/// 正在发生的生活事件
final Map<String, String> _activeEventLabel = {};
final Map<String, DateTime> _activeEventEnd = {};

/// 刚结束的生活事件（20 分钟内可以顺口提一句）
final Map<String, String> _recentEventLabel = {};
final Map<String, DateTime> _recentEventEnd = {};

/// 生活事件变化通知（聊天列表 / 聊天页可监听）
final ValueNotifier<int> globalLifeTick = ValueNotifier<int>(0);

Timer? _lifeTicker;
Timer? _momentCatchUpTimer;
bool _lifeRunning = false;
final Set<String> _sending = {};
final Random _rnd = Random();

// ==================== 对外：查询状态 ====================

/// 角色此刻正在做什么（没有则返回 null）
String? lifeEventOf(String name) {
  final end = _activeEventEnd[name];
  if (end == null) return null;
  if (DateTime.now().isBefore(end)) return _activeEventLabel[name];
  return null;
}

/// 角色刚结束什么（20 分钟内有效）
String? recentLifeEventOf(String name) {
  final end = _recentEventEnd[name];
  if (end == null) return null;
  if (DateTime.now().difference(end).inMinutes <= 20) {
    return _recentEventLabel[name];
  }
  return null;
}

/// 注入到聊天提示词里的「生活上下文」（生活事件 + 经期状态 + 关心方式），没有内容时返回空串
String getLifeContext(String name) {
  final period = PeriodService.instance.getPeriodContext(name);
  // 同一个「她不舒服」，每个角色的关心方式不一样
  final care = careStyleHint(name, physical: period.isNotEmpty);
  final active = lifeEventOf(name);
  if (active != null && active.isNotEmpty) {
    return '\n【你现在的生活状态】：你正在$active，只能抽空看一眼手机。'
        '回复要短，可以有点分心，但不用每句都解释自己在干嘛。$period$care';
  }
  final recent = recentLifeEventOf(name);
  if (recent != null && recent.isNotEmpty) {
    return '\n【你刚结束的事】：你刚$recent结束，有点累。可以自然提一句，但不要刻意。$period$care';
  }
  return '$period$care';
}

// ==================== 对外：生命周期 ====================

Future<void> initCharacterLifeEngine() async {
  _lifeTicker?.cancel();
  _momentCatchUpTimer?.cancel();

  // 每 90 秒观察一次
  _lifeTicker = Timer.periodic(const Duration(seconds: 90), (_) => _tick());
  // 朋友圈补漏：每 10 分钟看一眼有没有漏回的用户动态
  _momentCatchUpTimer = Timer.periodic(const Duration(minutes: 10), (_) {
    _catchUpMomentReactions();
    _catchUpCharacterMoments();
  });

  // 启动 40 秒后先跑一次，避免和首屏加载抢资源
  Timer(const Duration(seconds: 40), _tick);
}

// ==================== 对外：行为触发 ====================

/// 习惯打卡完成 → 指定的角色（或随机活跃角色）稍后回应
Future<void> onHabitCheckedIn({
  String? characterName,
  required String habit,
  required int streak,
}) async {
  if (currentUserId.isEmpty) return;
  if (await _counter('habit_msg') >= 3) return;

  final target =
      (characterName != null && characterConfigs.containsKey(characterName))
      ? characterName
      : _pickActiveCharacter();
  if (target == null) return;

  await _bumpCounter('habit_msg');
  Timer(Duration(seconds: 40 + _rnd.nextInt(140)), () {
    _sendLifeMessage(
      target,
      hint:
          '对方刚刚完成了习惯「$habit」，已经连续 $streak 天。'
          '你回应一句：可以夸、可以打趣，符合你的人设，不超过 20 字。',
    );
  });
}

/// 用户开始听一首歌 → 某个角色可能「碰巧也在听」
Future<void> onMusicPlayed({
  required String title,
  required String artist,
  int? songId,
}) async {
  if (currentUserId.isEmpty) return;

  final prefs = await SharedPreferences.getInstance();
  final lastTitle = prefs.getString('life_last_song_$currentUserId') ?? '';
  if (lastTitle == title) return; // 同一首不重复打扰
  if (_rnd.nextDouble() > 0.6) return; // 40% 概率接话，别每首都跟
  if (_isRestWindow()) return;

  final hour = DateTime.now().hour;
  final when = switch (hour) {
    >= 23 || < 5 => '这个点',
    >= 6 && < 9 => '一大早',
    >= 12 && < 14 => '午休',
    >= 17 && < 20 => '下班路上',
    _ => '这会儿',
  };

  var repeatLine = '';
  if (songId != null) {
    try {
      final since = DateTime.now()
          .subtract(const Duration(days: 7))
          .toIso8601String();
      final rows = await Supabase.instance.client
          .from(musicPlayHistory)
          .select('id')
          .eq('user_id', currentUserId)
          .eq('song_id', songId)
          .gte('played_at', since);
      if (rows.length >= 2) {
        repeatLine = '这周已经循环了 ${rows.length} 次，';
      }
    } catch (_) {}
  }

  await prefs.setString('life_last_song_$currentUserId', title);
  await _activityEcho(
    kind: 'music',
    perKindLimit: 2,
    minSeconds: 50,
    maxSeconds: 190,
    hint:
        '$when用户在听《$title》（$artist）。$repeatLine'
        '你顺着这个说一句，可以共鸣、也可以问一句，不超过 20 字，不要像音乐软件推荐。',
  );
}

/// 番茄钟结束（完成或中途放弃）→ 角色接一句
Future<void> onFocusFinished({
  String? characterName,
  required String task,
  required int minutes,
  required bool completed,
}) async {
  if (currentUserId.isEmpty) return;
  if (!completed && _rnd.nextDouble() > 0.5) return; // 放弃时一半概率不打扰

  final hint = completed
      ? '对方刚完成一次 $minutes 分钟的专注「$task」。你回应一句，'
            '夸得具体一点，符合你的人设，不超过 20 字。'
      : '对方专注「$task」到一半停下了，可能是累了。别说教，'
            '轻轻接一句就好，不超过 20 字。';
  await _activityEcho(
    characterName: characterName,
    kind: 'focus',
    perKindLimit: 2,
    minSeconds: 40,
    maxSeconds: 160,
    hint: hint,
  );
}

/// 解锁成就 → 角色祝贺，并把这件事写进记忆
Future<void> onAchievementUnlocked({
  String? characterName,
  required String title,
  required String detail,
}) async {
  if (currentUserId.isEmpty) return;

  final target =
      (characterName != null && characterConfigs.containsKey(characterName))
      ? characterName
      : _pickActiveCharacter();
  if (target == null) return;

  final cfg = characterConfigs[target];
  if (cfg != null) {
    await MemoryService.instance.remember(
      cfg.dbCharId,
      '事实·成就',
      '$title：$detail',
    );
  }

  await _activityEcho(
    characterName: target,
    kind: 'achievement',
    perKindLimit: 1,
    minSeconds: 20,
    maxSeconds: 90,
    hint:
        '对方刚解锁成就「$title」（$detail）。'
        '你以熟悉的人的口吻说一句，别像客服，不超过 20 字。',
  );
}

/// 日记写到 7 / 30 / 100 篇 → 角色提一次
Future<void> onDiaryMilestone({
  required String characterName,
  required int count,
}) async {
  if (currentUserId.isEmpty) return;
  if (!const [7, 30, 100].contains(count)) return;

  final prefs = await SharedPreferences.getInstance();
  final key = 'diary_milestone_$count';
  if (prefs.getBool(key) == true) return;
  await prefs.setBool(key, true);

  await _activityEcho(
    characterName: characterName,
    kind: 'diary',
    perKindLimit: 1,
    minSeconds: 30,
    maxSeconds: 120,
    hint:
        '对方已经写了 $count 篇日记。你回应一句，'
        '别夸张，也不要总结，不超过 20 字。',
  );
}

/// 新建纪念日 → 角色接一句
Future<void> onAnniversaryCreated({
  required String title,
  required String date,
}) async {
  final ok = await _activityEcho(
    kind: 'anniv_new',
    perKindLimit: 1,
    minSeconds: 25,
    maxSeconds: 100,
    hint:
        '对方刚在纪念日里加了「$title」（$date）。'
        '你回应一句，符合你的人设，不超过 20 字。',
  );
  if (ok) {
    // 今天已经为纪念日说过话了，避免 _maybeAnniversaryCare 再重复一次
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('anniv_care_last_$currentUserId', _todayKey());
  }
}

// ==================== 内部：定时观察 ====================

Future<void> _tick() async {
  if (_lifeRunning) return;
  if (currentUserId.isEmpty) return;
  _lifeRunning = true;
  try {
    _cleanupExpiredEvents();
    await PeriodService.instance.ensureFresh();
    await MorningService.instance.tick();
    await _maybeLateNightCare();
    if (!_isRestWindow()) {
      await _maybePeriodCare();
      // 经期 / 经前 / 推迟这几天：不闹情绪、不搞小意外
      if (!PeriodService.instance.isGentleMode) {
        await _maybeFollowUp();
        await _maybeStartIncident();
      }
      await _maybeWeatherCare();
      await _maybeAnniversaryCare();
    }
  } catch (e) {
    debugPrint('生活引擎 tick 失败: $e');
  } finally {
    _lifeRunning = false;
  }
}

/// 清理过期事件，并把它们挪到「刚结束」里
void _cleanupExpiredEvents() {
  final now = DateTime.now();
  for (final entry in _activeEventEnd.entries.toList()) {
    if (now.isAfter(entry.value)) {
      final label = _activeEventLabel.remove(entry.key) ?? '';
      _activeEventEnd.remove(entry.key);
      globalLifeEventLabel.remove(entry.key);
      if (label.isNotEmpty) {
        _recentEventLabel[entry.key] = label;
        _recentEventEnd[entry.key] = entry.value;
      }
      globalStatusTick.value++;
      globalLifeTick.value++;
    }
  }
}

/// 你没回时的情绪梯度：追问 → 有点赌气 → 第二天给台阶
Future<void> _maybeFollowUp() async {
  final now = DateTime.now();
  if (now.hour >= 23 || now.hour < 8) return; // 太晚不闹情绪
  if (await _counter('follow_total') >= 3) return; // 全应用每天最多 3 条

  for (final name in characterConfigs.keys) {
    if (!characterRepliedLast(name)) continue; // 你最后说话的不算「没回」
    if (lifeEventOf(name) != null) continue; // 人家正在忙，别催
    final aiAt = globalLastAiMsg[name];
    if (aiAt == null) continue;
    final gapMin = now.difference(aiAt).inMinutes;

    final int stage;
    final double chance;
    if (gapMin >= 24 * 60) {
      stage = 3;
      chance = 0.6;
    } else if (gapMin >= 8 * 60) {
      stage = 2;
      chance = 0.5;
    } else if (gapMin >= 3 * 60) {
      stage = 1;
      chance = 0.45;
    } else {
      continue;
    }

    if (await _counter('follow_${stage}_$name') >= 1) continue; // 每人每档每天一次
    if (_rnd.nextDouble() > chance) continue;

    final hint = stage == 1
        ? '对方几个小时没回你了。发一句很短的追问，可以带点小情绪，但不要质问，不超过 15 字。'
        : stage == 2
        ? '对方半天没回你。你有点在意，发一句略带赌气的话（不是吵架），不超过 15 字。'
        : '你们一整天没怎么说话了。你有点想对方，主动给个台阶，语气软一点，不超过 20 字。';

    final sent = await _sendLifeMessage(name, hint: hint);
    if (sent) {
      await _bumpCounter('follow_total');
      await _bumpCounter('follow_${stage}_$name');
    }
    break; // 一轮只提醒一个人
  }
}

/// 天气联动：下雨下雪 → 提醒带伞加衣（每天最多一条）
Future<void> _maybeWeatherCare() async {
  if (await _counter('weather') >= 1) return;

  final prefs = await SharedPreferences.getInstance();
  final lastCheck = prefs.getInt('life_weather_check_at_$currentUserId') ?? 0;
  final nowMs = DateTime.now().millisecondsSinceEpoch;
  if (nowMs - lastCheck < const Duration(hours: 3).inMilliseconds) return;
  await prefs.setInt('life_weather_check_at_$currentUserId', nowMs);

  String weather = '';
  try {
    weather = await WeatherService().getWeather();
  } catch (_) {
    return;
  }
  if (weather.isEmpty) return;

  const bad = ['雨', '雪', '雷', '雾', '降温', '大风'];
  if (!bad.any(weather.contains)) return;
  if (_rnd.nextDouble() > 0.6) return;

  final target = _pickActiveCharacter();
  if (target == null) return;

  final sent = await _sendLifeMessage(
    target,
    hint:
        '你刚看了下天气：$weather。你有点担心对方出门，'
        '发一句自然的提醒（带伞、加衣、少出门之类），不超过 18 字，不要像天气播报。',
  );
  if (sent) await _bumpCounter('weather');
}

/// 经期关心：由专属角色在合适的时候发一条（每天最多一条）
Future<void> _maybePeriodCare() async {
  // 偏好设置：账号级「经期提醒」开关
  if (!PreferencesService.instance.globalBool(PrefKeys.notifyPeriod)) return;
  final now = DateTime.now();
  final minutes = now.hour * 60 + now.minute;
  if (minutes < 9 * 60 || minutes > 22 * 60 + 30) return; // 22:30 之后安静
  if (await _counter('period_msg') >= 1) return; // 每天最多一条

  final service = PeriodService.instance;
  if (!service.snapshot.hasData || service.needsSetup) return;

  // 30 分钟最多尝试一次，避免模型失败时反复消耗
  final prefs = await SharedPreferences.getInstance();
  final lastAttempt =
      prefs.getInt('life_period_attempt_at_$currentUserId') ?? 0;
  if (now.millisecondsSinceEpoch - lastAttempt <
      const Duration(minutes: 30).inMilliseconds) {
    return;
  }

  final trigger = await service.periodTriggerForToday();
  if (trigger == null) return;

  final name = service.companionName();
  if (name == null) return;
  if (!characterConfigs.containsKey(name)) return;
  if (NotificationService.instance.activeChat == name) return; // 正在聊，先不打断

  await prefs.setInt(
    'life_period_attempt_at_$currentUserId',
    now.millisecondsSinceEpoch,
  );

  final sent = await _sendLifeMessage(name, hint: trigger.hint);
  if (!sent) return;
  await service.markTriggerSent(trigger);
  await _bumpCounter('period_msg');
  debugPrint('经期关心：$name -> ${trigger.kind}');
}

/// 偶发小意外：让角色有一件正在做的事
Future<void> _maybeStartIncident() async {
  final now = DateTime.now();
  // 白天才搞事，深夜不打扰
  if (now.hour < 8 || now.hour >= 23) return;
  if (await _counter('inc_total') >= 2) return; // 全应用每天最多两次

  final chatting = NotificationService.instance.activeChat;

  for (final entry in characterConfigs.entries) {
    final name = entry.key;
    if (name == chatting) continue; // 正在跟这个人聊天，别突然消失
    if (lifeEventOf(name) != null) continue;
    if (await _counter('inc_$name') >= 1) continue; // 每人每天最多一次
    if (_rnd.nextDouble() > 0.03) continue;

    final pool = _eventPool[name] ?? _eventPool['莉莉']!;
    final ev = pool[_rnd.nextInt(pool.length)];
    final minutes =
        ev.minMinutes + _rnd.nextInt(ev.maxMinutes - ev.minMinutes + 1);

    _activeEventLabel[name] = ev.label;
    _activeEventEnd[name] = now.add(Duration(minutes: minutes));
    globalLifeEventLabel[name] = ev.label;
    // 借用「忙碌」状态：这段时间回复会变慢，列表里也会显示忙碌
    enterBusyPeriod(name, minutes: minutes);

    await _bumpCounter('inc_total');
    await _bumpCounter('inc_$name');
    globalLifeTick.value++;
    globalStatusTick.value++;
    debugPrint('生活事件：$name 正在${ev.label}（$minutes 分钟）');

    // 有概率提前说一声
    if (_rnd.nextDouble() < 0.4) {
      _sendLifeMessage(
        name,
        hint:
            '你正要开始${ev.label}，只能偷偷看一眼手机。'
            '发一句很短的话告诉对方你现在有事，不超过 15 字，不要解释太多。',
      );
    }

    // 有概率让事件结束后主动回来提一句
    if (_rnd.nextDouble() < 0.5) {
      Timer(Duration(minutes: minutes + 2 + _rnd.nextInt(4)), () {
        _sendAftermath(name, ev.label);
      });
    }
    break; // 一次观察只触发一个事件
  }
}

Future<void> _sendAftermath(String name, String label) async {
  if (!_userActiveIn(Duration(hours: 4))) return;
  await _sendLifeMessage(
    name,
    hint:
        '你刚$label结束，有点累，想主动跟对方说一句。'
        '不超过 20 字，可以带一点抱怨或者撒娇，符合你的人设。',
  );
}

/// 凌晨还醒着 → 偶尔关心一句
Future<void> _maybeLateNightCare() async {
  final now = DateTime.now();
  final minutes = now.hour * 60 + now.minute;
  if (minutes < 40 || minutes > 210) return; // 00:40 - 03:30
  if (!NotificationService.instance.appInForeground) return;
  if (await _counter('night') >= 1) return;
  if (_rnd.nextDouble() > 0.35) return;

  final candidates = [
    '言伶',
    '司木楠',
    '莉莉',
    '谢意',
  ].where(characterConfigs.containsKey).toList();
  if (candidates.isEmpty) return;

  final target = candidates[_rnd.nextInt(candidates.length)];
  final sent = await _sendLifeMessage(
    target,
    hint:
        '现在是凌晨，你还醒着，想到对方可能也没睡。'
        '发一句关心的话，不超过 15 字，不要问「在吗」。'
        '${careStyleHint(target, night: true)}',
  );
  if (sent) await _bumpCounter('night');
}

// ==================== 内部：活动联动 ====================

/// 活动类消息统一出口：全局每天 ≤6 条、同角色 90 分钟冷却、
/// 同类消息每天限额、深夜静默。返回是否成功排期。
Future<bool> _activityEcho({
  String? characterName,
  required String kind,
  required String hint,
  int perKindLimit = 2,
  int minSeconds = 40,
  int maxSeconds = 160,
}) async {
  if (currentUserId.isEmpty) return false;
  if (_isRestWindow()) return false;

  final name =
      (characterName != null && characterConfigs.containsKey(characterName))
      ? characterName
      : _pickActiveCharacter();
  if (name == null) return false;

  final prefs = await SharedPreferences.getInstance();
  final nowMs = DateTime.now().millisecondsSinceEpoch;

  // 全局每天最多 6 条活动类消息
  if (await _counter('activity_echo') >= 6) return false;
  // 同一个角色 90 分钟内只接一次活动
  final last = prefs.getInt('activity_echo_at_${currentUserId}_$name') ?? 0;
  if (nowMs - last < 90 * 60 * 1000) return false;
  // 同一类消息按角色每天限额
  if (await _counter('activity_${kind}_$name') >= perKindLimit) return false;

  await _bumpCounter('activity_echo');
  await _bumpCounter('activity_${kind}_$name');
  await prefs.setInt('activity_echo_at_${currentUserId}_$name', nowMs);

  final span = maxSeconds - minSeconds;
  final delay = Duration(
    seconds: minSeconds + (span > 0 ? _rnd.nextInt(span) : 0),
  );
  Timer(delay, () => _fireActivityEcho(name, hint));
  return true;
}

Future<void> _fireActivityEcho(String name, String hint) async {
  if (currentUserId.isEmpty) return;
  if (_isRestWindow()) return;
  if (NotificationService.instance.activeChat == name) return;
  await _sendLifeMessage(name, hint: hint);
}

/// 纪念日当天 / 前一天：每天最多提一次
Future<void> _maybeAnniversaryCare() async {
  if (currentUserId.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now();
  final todayOnly = DateTime(now.year, now.month, now.day);
  final todayKey = _todayKey();
  // 今天已经因「新建纪念日」说过一次，就不再补一条
  if (prefs.getString('anniv_care_last_$currentUserId') == todayKey) return;

  try {
    final rows = await Supabase.instance.client
        .from(anniversaries)
        .select('id, title, date, repeat_yearly')
        .eq('user_id', currentUserId);
    for (final row in rows) {
      final date = DateTime.tryParse((row['date'] ?? '').toString());
      if (date == null) continue;
      final next = _nextAnniversary(
        date,
        row['repeat_yearly'] == true,
        todayOnly,
      );
      if (next == null) continue;
      final diff = next.difference(todayOnly).inDays;
      if (diff != 0 && diff != 1) continue;

      final id = (row['id'] ?? '').toString();
      final dedupKey = 'anniv_echo_${id}_$todayKey';
      if (prefs.getBool(dedupKey) == true) continue;

      final title = (row['title'] ?? '纪念日').toString();
      final hint = diff == 0
          ? '今天是用户和你的纪念日「$title」。你主动提一句，'
                '语气自然，不要煽情，不超过 20 字。'
          : '明天是用户和你的纪念日「$title」。你顺口提一句，'
                '别太正式，不超过 20 字。';

      final ok = await _activityEcho(
        kind: 'anniversary',
        perKindLimit: 1,
        minSeconds: 30,
        maxSeconds: 120,
        hint: hint,
      );
      if (ok) {
        await prefs.setBool(dedupKey, true);
        await prefs.setString('anniv_care_last_$currentUserId', todayKey);
        return; // 一天最多一条纪念日消息
      }
    }
  } catch (e) {
    debugPrint('纪念日提醒失败: $e');
  }
}

DateTime? _nextAnniversary(DateTime date, bool repeatYearly, DateTime today) {
  if (repeatYearly) {
    var next = DateTime(today.year, date.month, date.day);
    if (next.isBefore(today)) {
      next = DateTime(today.year + 1, date.month, date.day);
    }
    return next;
  }
  if (date.isBefore(today)) return null;
  return DateTime(date.year, date.month, date.day);
}

// ==================== 内部：发消息 ====================

Future<bool> _sendLifeMessage(String name, {required String hint}) async {
  final cfg = characterConfigs[name];
  if (cfg == null) return false;
  if (currentUserId.isEmpty) return false;
  // 偏好设置：关掉「生活播报」的角色不再发这类关心
  if (!PreferencesService.instance.boolFor(
    cfg.dbCharId,
    PrefKeys.lifeBroadcast,
  )) {
    return false;
  }
  // 用户正在这个人的聊天页，不打断
  if (NotificationService.instance.activeChat == name) return false;
  // 同一个角色同一时刻只发一条，避免多个定时器撞车
  if (_sending.contains(name)) return false;
  _sending.add(name);

  try {
    final setting = await Supabase.instance.client
        .from(settingTable)
        .select()
        .eq('character_id', cfg.dbCharId)
        .maybeSingle();
    if (setting == null) return false;

    final expCtx = await loadExperienceContext(name);
    final prompt =
        """你是${cfg.name}，${cfg.gender}。
【人物设定】：${setting['base_setting'] ?? ''}
【对话设定】：${setting['dialogue_setting'] ?? ''}
【共同经历】：${setting['event_setting'] ?? ''}
【用户设定】：${setting['self_setting'] ?? ''}$expCtx
${getLifeContext(name)}
【这次的情境】：$hint
要求：中文，自然口语，符合你的人设，不用表情符号，不要乱码，不要旁白或括号说明，只输出要发送的那句话。""";

    final res = await callOpenRouter(
      messages: [
        {"role": "system", "content": prompt},
        {"role": "user", "content": "就按这个情境说一句。"},
      ],
      maxRetries: 2,
    );
    if (res.statusCode != 200) return false;

    final reply = extractReply(jsonDecodeSafe(res.body));
    if (reply.isEmpty) return false;

    // 7. 偶发语音条：偶尔这条不用文字，直接发语音（失败则降级成文字）
    if (_rnd.nextDouble() < 0.12) {
      final voice = await CharacterMediaService.instance.sendVoiceMessage(
        charName: name,
        chatTable: cfg.chatTable,
        text: reply,
        category: 'system',
      );
      if (voice != null) {
        onCharacterReplied(name);
        notifyDataChanged('system');
        debugPrint('生活引擎语音：$name -> $reply');
        return true;
      }
    }

    await Supabase.instance.client.from(cfg.chatTable).insert({
      "sender": "ai",
      "message": reply,
      "create_time": DateTime.now().toIso8601String(),
      "user_id": currentUserId,
    });

    onCharacterReplied(name);
    NotificationService.instance.onCharacterMessage(
      charName: name,
      chatTable: cfg.chatTable,
      raw: reply,
    );
    notifyDataChanged('system');
    debugPrint('生活引擎消息：$name -> $reply');

    // 8. 偶尔补一张「刚拍的」照片（有每日配额，配额用完会自动跳过）
    if (_rnd.nextDouble() < 0.08) {
      await CharacterMediaService.instance.sendPhotoMessage(
        charName: name,
        chatTable: cfg.chatTable,
        category: 'system',
      );
    }
    return true;
  } catch (e) {
    debugPrint('生活引擎发消息失败($name): $e');
    return false;
  } finally {
    _sending.remove(name);
  }
}

// ==================== 内部：朋友圈补漏 ====================

/// 你发完朋友圈就退出页面时，页面里的定时器会失效，这里补上评论/点赞
Future<void> _catchUpMomentReactions() async {
  if (currentUserId.isEmpty) return;
  try {
    final since = DateTime.now()
        .subtract(const Duration(hours: 36))
        .toIso8601String();
    final moments = await Supabase.instance.client
        .from(tableMoments)
        .select()
        .eq('user_id', currentIntUserId)
        .gte('created_at', since)
        .order('created_at', ascending: false)
        .limit(8);
    if (moments.isEmpty) return;

    for (final moment in moments) {
      final id = moment['id'].toString();
      final createdAt = DateTime.tryParse(
        (moment['created_at'] ?? '').toString(),
      );
      if (createdAt == null) continue;
      if (DateTime.now().difference(createdAt).inMinutes < 5)
        continue; // 刚发的交给页面自己处理
      if (_rnd.nextDouble() > 0.35) continue;

      final comments = await Supabase.instance.client
          .from(momentcomments)
          .select('user_name')
          .eq('moment_id', id);
      final reacted = comments
          .map((c) => (c['user_name'] ?? '').toString())
          .where((n) => n.isNotEmpty)
          .toSet();

      final candidates = characterConfigs.keys
          .where((n) => !reacted.contains(n))
          // 偏好设置：关掉「朋友圈互动」的角色不点赞/评论
          .where((n) {
            final id = characterConfigs[n]?.dbCharId;
            return id == null ||
                PreferencesService.instance.boolFor(id, PrefKeys.momentsReact);
          })
          .toList();
      if (candidates.isEmpty) continue;

      final name = candidates[_rnd.nextInt(candidates.length)];
      final cfg = characterConfigs[name]!;
      final row = await Supabase.instance.client
          .from(settingTable)
          .select('id, base_setting')
          .eq('character_id', cfg.dbCharId)
          .maybeSingle();
      if (row == null) continue;
      final charRowId = row['id'];

      // 一半点赞，一半评论
      if (_rnd.nextBool()) {
        final existed = await Supabase.instance.client
            .from(momentlikes)
            .select('id')
            .eq('moment_id', id)
            .eq('user_id', charRowId)
            .maybeSingle();
        if (existed == null) {
          await Supabase.instance.client.from(momentlikes).insert({
            'moment_id': id,
            'user_id': charRowId,
            'user_name': name,
            'created_at': DateTime.now().toIso8601String(),
          });
          notifyDataChanged('moment');
        }
      } else {
        final content = await _generateMomentComment(
          name: name,
          baseSetting: (row['base_setting'] ?? '').toString(),
          momentContent: (moment['content'] ?? '').toString(),
        );
        if (content.isNotEmpty) {
          await Supabase.instance.client.from(momentcomments).insert({
            'moment_id': id,
            'user_id': charRowId,
            'user_name': name,
            'content': content,
            'created_at': DateTime.now().toIso8601String(),
          });
          notifyDataChanged('moment');
        }
      }
      break; // 一轮只做一个动作，避免刷屏
    }
  } catch (e) {
    debugPrint('朋友圈补漏失败: $e');
  }
}

/// 角色之间也会互相看朋友圈：给其他角色的动态点赞/评论
Future<void> _catchUpCharacterMoments() async {
  if (currentUserId.isEmpty) return;
  try {
    final since = DateTime.now()
        .subtract(const Duration(hours: 12))
        .toIso8601String();
    final moments = await Supabase.instance.client
        .from(tableMoments)
        .select()
        .neq('user_id', 0)
        .neq('user_id', currentIntUserId)
        .gte('created_at', since)
        .order('created_at', ascending: false)
        .limit(6);
    if (moments.isEmpty) return;

    for (final moment in moments) {
      final owner = (moment['user_name'] ?? '').toString();
      if (!characterConfigs.containsKey(owner)) continue; // 只看内置角色的动态
      final createdAt = DateTime.tryParse(
        (moment['created_at'] ?? '').toString(),
      );
      if (createdAt == null) continue;
      if (DateTime.now().difference(createdAt).inMinutes < 10) continue;
      if (_rnd.nextDouble() > 0.35) continue;

      final id = moment['id'].toString();
      final comments = await Supabase.instance.client
          .from(momentcomments)
          .select('user_name')
          .eq('moment_id', id);
      final reacted = comments
          .map((c) => (c['user_name'] ?? '').toString())
          .toSet();

      final candidates = characterConfigs.keys
          .where((n) => n != owner && !reacted.contains(n))
          // 偏好设置：关掉「角色之间互动」的角色不参与
          .where((n) {
            final id = characterConfigs[n]?.dbCharId;
            return id == null ||
                PreferencesService.instance.boolFor(
                  id,
                  PrefKeys.momentsCrossComment,
                );
          })
          .toList();
      if (candidates.isEmpty) continue;

      final name = candidates[_rnd.nextInt(candidates.length)];
      final cfg = characterConfigs[name]!;
      final row = await Supabase.instance.client
          .from(settingTable)
          .select('id, base_setting')
          .eq('character_id', cfg.dbCharId)
          .maybeSingle();
      if (row == null) continue;
      final charRowId = row['id'];

      if (_rnd.nextBool()) {
        final existed = await Supabase.instance.client
            .from(momentlikes)
            .select('id')
            .eq('moment_id', id)
            .eq('user_id', charRowId)
            .maybeSingle();
        if (existed == null) {
          await Supabase.instance.client.from(momentlikes).insert({
            'moment_id': id,
            'user_id': charRowId,
            'user_name': name,
            'created_at': DateTime.now().toIso8601String(),
          });
          notifyDataChanged('moment');
        }
      } else {
        final content = await _generateMomentComment(
          name: name,
          baseSetting: (row['base_setting'] ?? '').toString(),
          momentContent: (moment['content'] ?? '').toString(),
          owner: owner,
        );
        if (content.isNotEmpty) {
          await Supabase.instance.client.from(momentcomments).insert({
            'moment_id': id,
            'user_id': charRowId,
            'user_name': name,
            'content': content,
            'created_at': DateTime.now().toIso8601String(),
          });
          notifyDataChanged('moment');
        }
      }
      break; // 一轮只做一个动作
    }
  } catch (e) {
    debugPrint('角色朋友圈互动失败: $e');
  }
}

Future<String> _generateMomentComment({
  required String name,
  required String baseSetting,
  required String momentContent,
  String? owner,
}) async {
  if (momentContent.trim().isEmpty) return '';
  try {
    final res = await callOpenRouter(
      messages: [
        {
          "role": "system",
          "content":
              """你是$name，$baseSetting。
你刷到了${owner ?? '对方'}发的朋友圈：「$momentContent」
写一句不超过 20 字的中文评论，自然、符合你的人设，不要表情符号，不要乱码，直接输出评论内容。""",
        },
        {"role": "user", "content": "写一句评论。"},
      ],
      maxRetries: 2,
    );
    if (res.statusCode != 200) return '';
    return extractReply(jsonDecodeSafe(res.body));
  } catch (_) {
    return '';
  }
}

// ==================== 工具 ====================

/// 当前处于活跃时段的角色里随机挑一个
String? _pickActiveCharacter() {
  final now = DateTime.now();
  final names = characterConfigs.keys.toList();
  if (names.isEmpty) return null;
  final active = names.where((n) => _isActiveHour(n, now.hour)).toList();
  final pool = active.isNotEmpty ? active : names;
  return pool[_rnd.nextInt(pool.length)];
}

bool _isActiveHour(String name, int hour) {
  switch (name) {
    case '言伶':
      return hour >= 16 || hour <= 2;
    case '司木楠':
      return hour >= 12 || hour <= 1;
    case '白昇':
      return hour >= 8 && hour <= 20;
    case '陈斯年':
      return hour >= 10 && hour <= 21;
    case '沈颜':
      return hour >= 9 && hour <= 20;
    case '谢意':
      return hour >= 9 && hour <= 22;
    case '莉莉':
      return hour >= 9 && hour <= 23;
    default:
      return hour >= 9 && hour <= 22;
  }
}

/// 用户最近有没有活动（发消息）
bool _userActiveIn(Duration window) {
  final now = DateTime.now();
  return globalLastUserMsg.values.any((t) => now.difference(t) <= window);
}

/// 深夜（3:00 - 8:00）完全安静
bool _isRestWindow() {
  final h = DateTime.now().hour;
  return h >= 3 && h < 8;
}

String _todayKey() {
  final n = DateTime.now();
  return '${n.year}-${n.month}-${n.day}';
}

Future<int> _counter(String key) async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getInt('life_${currentUserId}_${_todayKey()}_$key') ?? 0;
}

Future<void> _bumpCounter(String key) async {
  final prefs = await SharedPreferences.getInstance();
  final k = 'life_${currentUserId}_${_todayKey()}_$key';
  await prefs.setInt(k, (prefs.getInt(k) ?? 0) + 1);
}

/// 安全解析模型返回体
dynamic jsonDecodeSafe(String body) {
  try {
    return jsonDecode(body);
  } catch (_) {
    return <String, dynamic>{};
  }
}
