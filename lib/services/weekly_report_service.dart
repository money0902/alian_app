import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/character_data.dart';
import '../global.dart';
import 'notification_service.dart';
import 'preferences_service.dart';
import 'world_line_service.dart';

/// 一周关系周报
///
/// 不是数据面板，是「这周你们之间发生了什么」：
/// 和谁说得最多、谁还在等你、群里最热闹的那一晚、打了多久电话、
/// 最后一句话是 AI 替你说的。
///
/// 周报只在周日 20:00 之后自动生成一次并弹通知，
/// 其余时间用户自己打开页面才会即时生成。
class WeeklyReport {
  const WeeklyReport({
    required this.weekKey,
    required this.start,
    required this.end,
    required this.total,
    required this.perCharacter,
    required this.closestName,
    required this.closestCount,
    required this.waitingName,
    required this.busiestNight,
    required this.busiestNightCount,
    required this.busiestNightWho,
    required this.callSeconds,
    required this.callCount,
    required this.gifts,
    required this.transfers,
    required this.line,
    required this.habitDays,
    required this.habitStreak,
    required this.focusCount,
    required this.focusMinutes,
    required this.musicCount,
    required this.diaryCount,
    required this.annivCount,
  });

  final String weekKey;
  final DateTime start;
  final DateTime end;
  final int total;
  final Map<String, int> perCharacter;
  final String closestName;
  final int closestCount;
  final String waitingName;
  final DateTime? busiestNight;
  final int busiestNightCount;
  final String busiestNightWho;
  final int callSeconds;
  final int callCount;
  final int gifts;
  final int transfers;

  /// 下周一句：AI 替你们写的收尾
  final String line;

  final int habitDays;
  final int habitStreak;
  final int focusCount;
  final int focusMinutes;
  final int musicCount;
  final int diaryCount;
  final int annivCount;

  bool get isEmpty => total <= 0;

  String get rangeText {
    String f(DateTime d) => '${d.month}月${d.day}日';
    return '${f(start)} — ${f(end)}';
  }

  Map<String, dynamic> toJson() => {
    'weekKey': weekKey,
    'start': start.toIso8601String(),
    'end': end.toIso8601String(),
    'total': total,
    'perCharacter': perCharacter,
    'closestName': closestName,
    'closestCount': closestCount,
    'waitingName': waitingName,
    'busiestNight': busiestNight?.toIso8601String(),
    'busiestNightCount': busiestNightCount,
    'busiestNightWho': busiestNightWho,
    'callSeconds': callSeconds,
    'callCount': callCount,
    'gifts': gifts,
    'transfers': transfers,
    'line': line,
  };

  static WeeklyReport? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    try {
      final start = DateTime.parse(json['start'].toString());
      final end = DateTime.parse(json['end'].toString());
      final per = <String, int>{};
      final raw = json['perCharacter'];
      if (raw is Map) {
        for (final e in raw.entries) {
          per[e.key.toString()] = int.tryParse(e.value.toString()) ?? 0;
        }
      }
      return WeeklyReport(
        weekKey: (json['weekKey'] ?? '').toString(),
        start: start,
        end: end,
        total: int.tryParse('${json['total']}') ?? 0,
        perCharacter: per,
        closestName: (json['closestName'] ?? '').toString(),
        closestCount: int.tryParse('${json['closestCount']}') ?? 0,
        waitingName: (json['waitingName'] ?? '').toString(),
        busiestNight: DateTime.tryParse('${json['busiestNight']}'),
        busiestNightCount: int.tryParse('${json['busiestNightCount']}') ?? 0,
        busiestNightWho: (json['busiestNightWho'] ?? '').toString(),
        callSeconds: int.tryParse('${json['callSeconds']}') ?? 0,
        callCount: int.tryParse('${json['callCount']}') ?? 0,
        gifts: int.tryParse('${json['gifts']}') ?? 0,
        transfers: int.tryParse('${json['transfers']}') ?? 0,
        line: (json['line'] ?? '').toString(),
        habitDays: int.tryParse('${json['habitDays']}') ?? 0,
        habitStreak: int.tryParse('${json['habitStreak']}') ?? 0,
        focusCount: int.tryParse('${json['focusCount']}') ?? 0,
        focusMinutes: int.tryParse('${json['focusMinutes']}') ?? 0,
        musicCount: int.tryParse('${json['musicCount']}') ?? 0,
        diaryCount: int.tryParse('${json['diaryCount']}') ?? 0,
        annivCount: int.tryParse('${json['annivCount']}') ?? 0,
      );
    } catch (_) {
      return null;
    }
  }
}

class WeeklyReportService {
  WeeklyReportService._();
  static final WeeklyReportService instance = WeeklyReportService._();

  static const String _prefReportBase = 'weekly_report_v1';
  static const String _prefNotifiedBase = 'weekly_report_notified_week';

  // 周报缓存 / 已通知标记按账号隔离
  String get _prefReport => '${_prefReportBase}_$currentUserId';
  String get _prefNotified => '${_prefNotifiedBase}_$currentUserId';

  bool _running = false;

  /// 本周（周一起算）的 key，例如 2026-W44
  String weekKeyOf([DateTime? at]) {
    final d = at ?? DateTime.now();
    final day = DateTime(d.year, d.month, d.day);
    // DateTime.weekday: 周一 = 1
    final monday = day.subtract(Duration(days: day.weekday - 1));
    // ISO 周数：以「该周周四所在年份」为准
    final thursday = monday.add(const Duration(days: 3));
    final firstThursday = DateTime(thursday.year, 1, 4);
    final firstMonday = firstThursday.subtract(
      Duration(days: firstThursday.weekday - 1),
    );
    final week = 1 + (monday.difference(firstMonday).inDays ~/ 7);
    return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
  }

  DateTime weekStart([DateTime? at]) {
    final d = at ?? DateTime.now();
    final day = DateTime(d.year, d.month, d.day);
    return day.subtract(Duration(days: day.weekday - 1));
  }

  /// 生成一份周报（不读缓存）
  Future<WeeklyReport> build() async {
    final start = weekStart();
    final end = start.add(
      const Duration(days: 6, hours: 23, minutes: 59, seconds: 59),
    );
    final weekKey = weekKeyOf();
    final since = start.toIso8601String();

    final per = <String, int>{};
    var total = 0;
    var callSeconds = 0;
    var callCount = 0;
    var gifts = 0;
    var transfers = 0;
    String waiting = '';
    DateTime? waitingAt;
    final today = DateTime.now();
    var habitDays = 0;
    var habitStreak = 0;
    var focusCount = 0;
    var focusMinutes = 0;
    var musicCount = 0;
    var diaryCount = 0;
    var annivCount = 0;

    // 每个角色的私聊
    for (final cfg in characterConfigs.values) {
      try {
        final rows = await Supabase.instance.client
            .from(cfg.chatTable)
            .select('sender, message, create_time')
            .gt('create_time', since)
            .order('create_time', ascending: false)
            .limit(800);

        var count = 0;
        String lastSender = '';
        DateTime? lastSenderAt;
        for (final row in rows) {
          final sender = (row['sender'] ?? '').toString();
          final raw = (row['message'] ?? '').toString();
          if (sender != 'user' && sender != 'ai') continue;
          final text = plainChatText(raw);
          if (text.isNotEmpty) {
            count++;
            total++;
          }
          if (lastSender.isEmpty) {
            lastSender = sender;
            lastSenderAt = DateTime.tryParse(
              (row['create_time'] ?? '').toString(),
            );
          }

          final call = RegExp(r'^\[通话:(\d+)\|').firstMatch(raw.trim());
          if (call != null) {
            callSeconds += int.tryParse(call.group(1) ?? '') ?? 0;
            callCount++;
          }
          if (raw.trim().startsWith('[礼物:')) gifts++;
          if (raw.trim().startsWith('[转账:')) transfers++;
        }

        per[cfg.name] = count;
        // 最后一条还是 TA 说的 → 还在等你（几个人都在等时，取最近的那个）
        if (lastSender == 'ai' && count > 0) {
          if (waiting.isEmpty ||
              (lastSenderAt != null &&
                  (waitingAt == null || lastSenderAt.isAfter(waitingAt)))) {
            waiting = cfg.name;
            waitingAt = lastSenderAt;
          }
        }
      } catch (e) {
        debugPrint('周报读取失败(${cfg.name}): $e');
      }
    }

    // 群里最热闹的一晚
    DateTime? busiestNight;
    var busiestCount = 0;
    var busiestWho = '';
    try {
      final rows = await Supabase.instance.client
          .from(chatTable)
          .select('sender, message, create_time')
          .gt('create_time', since)
          .order('create_time', ascending: true)
          .limit(1000);

      final byDay = <String, int>{};
      final whoByDay = <String, Map<String, int>>{};
      for (final row in rows) {
        final sender = (row['sender'] ?? '').toString();
        if (sender == 'topic' || sender == 'system') continue;
        final text = plainChatText((row['message'] ?? '').toString());
        if (text.isEmpty) continue;
        final at = DateTime.tryParse(
          (row['create_time'] ?? '').toString(),
        )?.toLocal();
        if (at == null) continue;
        final key = todayLocalKey(at);
        byDay[key] = (byDay[key] ?? 0) + 1;
        whoByDay.putIfAbsent(key, () => {});
        if (sender != 'user') {
          whoByDay[key]![sender] = (whoByDay[key]![sender] ?? 0) + 1;
        }
      }
      for (final e in byDay.entries) {
        if (e.value > busiestCount) {
          busiestCount = e.value;
          busiestNight = DateTime.tryParse(e.key);
          final who = whoByDay[e.key] ?? {};
          if (who.isNotEmpty) {
            final sorted = who.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value));
            busiestWho = sorted.first.key;
          }
        }
      }
    } catch (e) {
      debugPrint('周报读取群聊失败: $e');
    }

    // 活动数据：习惯、专注、听歌、日记、纪念日
    // 每张表单独兜底，任何一张不可用都不影响其他统计
    final uid = currentUserId;
    if (uid.isNotEmpty) {
      try {
        final checkins = await Supabase.instance.client
            .from(habitCheckins)
            .select('checkin_date')
            .eq('user_id', uid)
            .gte('checkin_date', _dateKey(start));
        final days = checkins.map((r) => r['checkin_date'].toString()).toSet();
        habitDays = days.length;
        // 简单连续（从今天往回数，最多数到本周开始）
        var cursor = DateTime(today.year, today.month, today.day);
        var streak = 0;
        while (!cursor.isBefore(start)) {
          final k = _dateKey(cursor);
          if (!days.contains(k)) break;
          streak++;
          cursor = cursor.subtract(const Duration(days: 1));
        }
        habitStreak = streak;
      } catch (e) {
        debugPrint('周报·习惯失败: $e');
      }

      try {
        final focusRows = await Supabase.instance.client
            .from(tomatorecords)
            .select('duration')
            .eq('user_id', uid)
            .eq('completed', true)
            .gte('created_at', start.toUtc().toIso8601String());
        focusCount = focusRows.length;
        for (final r in focusRows) {
          focusMinutes += ((r['duration'] as num?)?.toInt() ?? 0);
        }
      } catch (e) {
        debugPrint('周报·专注失败: $e');
      }

      try {
        final musicRows = await Supabase.instance.client
            .from(musicPlayHistory)
            .select('id')
            .eq('user_id', uid)
            .gte('played_at', start.toUtc().toIso8601String());
        musicCount = musicRows.length;
      } catch (e) {
        debugPrint('周报·音乐失败: $e');
      }

      try {
        // star_diary.created_at 存的是 YYYY-MM-DD 文本，不能传完整 ISO 时间
        final diaryRows = await Supabase.instance.client
            .from(stardiary)
            .select('id')
            .eq('user_id', uid)
            .gte('created_at', _dateKey(start));
        diaryCount = diaryRows.length;
      } catch (e) {
        debugPrint('周报·日记失败: $e');
      }

      try {
        final annivRows = await Supabase.instance.client
            .from(anniversaries)
            .select('id')
            .eq('user_id', uid);
        annivCount = annivRows.length;
      } catch (e) {
        debugPrint('周报·纪念日失败: $e');
      }
    }

    // 说得最多的人
    var closestName = '';
    var closestCount = 0;
    for (final e in per.entries) {
      if (e.value > closestCount) {
        closestCount = e.value;
        closestName = e.key;
      }
    }

    final report = WeeklyReport(
      weekKey: weekKey,
      start: start,
      end: end,
      total: total,
      perCharacter: per,
      closestName: closestName,
      closestCount: closestCount,
      waitingName: waiting,
      busiestNight: busiestNight,
      busiestNightCount: busiestCount,
      busiestNightWho: busiestWho,
      callSeconds: callSeconds,
      callCount: callCount,
      gifts: gifts,
      transfers: transfers,
      line: '',
      habitDays: habitDays,
      habitStreak: habitStreak,
      focusCount: focusCount,
      focusMinutes: focusMinutes,
      musicCount: musicCount,
      diaryCount: diaryCount,
      annivCount: annivCount,
    );

    final line = await _writeLine(report);
    return WeeklyReport(
      weekKey: report.weekKey,
      start: report.start,
      end: report.end,
      total: report.total,
      perCharacter: report.perCharacter,
      closestName: report.closestName,
      closestCount: report.closestCount,
      waitingName: report.waitingName,
      busiestNight: report.busiestNight,
      busiestNightCount: report.busiestNightCount,
      busiestNightWho: report.busiestNightWho,
      callSeconds: report.callSeconds,
      callCount: report.callCount,
      gifts: report.gifts,
      transfers: report.transfers,
      line: line,
      habitDays: report.habitDays,
      habitStreak: report.habitStreak,
      focusCount: report.focusCount,
      focusMinutes: report.focusMinutes,
      musicCount: report.musicCount,
      diaryCount: report.diaryCount,
      annivCount: report.annivCount,
    );
  }

  /// 读缓存；本周没有或 [force] 时重新生成
  Future<WeeklyReport> loadOrBuild({bool force = false}) async {
    final prefs = await SharedPreferences.getInstance();
    final key = weekKeyOf();
    if (!force) {
      final cached = _readCache(prefs, key);
      if (cached != null) return cached;
    }
    final report = await build();
    await prefs.setString(_prefReport, jsonEncode(report.toJson()));
    return report;
  }

  /// 周日 20:00 之后自动生成一次，并弹通知
  Future<void> maybeAutoGenerate() async {
    if (_running || currentUserId.isEmpty) return;
    // 偏好设置：账号级「自动生成周报」开关
    if (!PreferencesService.instance.globalBool(PrefKeys.weeklyReport)) return;
    final now = DateTime.now();
    if (now.weekday != DateTime.sunday || now.hour < 20) return;

    _running = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = weekKeyOf();
      if (prefs.getString(_prefNotified) == key) return;

      final report = await loadOrBuild(force: true);
      if (report.isEmpty) return;

      await prefs.setString(_prefNotified, key);
      await NotificationService.instance.showWeeklyReport(_notifyBody(report));
    } catch (e) {
      debugPrint('周报自动生成失败: $e');
    } finally {
      _running = false;
    }
  }

  WeeklyReport? _readCache(SharedPreferences prefs, String weekKey) {
    final raw = prefs.getString(_prefReport);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final report = WeeklyReport.fromJson(Map<String, dynamic>.from(decoded));
      if (report == null || report.weekKey != weekKey) return null;
      return report;
    } catch (_) {
      return null;
    }
  }

  String _dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  String _notifyBody(WeeklyReport r) {
    if (r.closestName.isEmpty) return '这周的周报好了，进来看看。';
    if (r.waitingName.isNotEmpty) {
      return '这周和 ${r.closestName} 说得最多，${r.waitingName} 还在等你。';
    }
    if (r.habitDays >= 5) {
      return '这周坚持打卡 ${r.habitDays} 天，${r.closestName} 一定很开心。';
    }
    return '这周和 ${r.closestName} 说得最多，来看看。';
  }

  /// 下周一句：模型写一句像人说的话，失败就用模板
  Future<String> _writeLine(WeeklyReport r) async {
    if (r.total <= 0) return '';

    try {
      final detail = StringBuffer();
      detail.writeln('本周消息总数：${r.total}');
      if (r.closestName.isNotEmpty) {
        detail.writeln('说得最多的人：${r.closestName}（${r.closestCount} 条）');
      }
      if (r.waitingName.isNotEmpty) {
        detail.writeln('最后一条还是对方在等：${r.waitingName}');
      }
      if (r.busiestNightCount > 0) {
        detail.writeln(
          '群里最热闹的一晚：${r.busiestNight?.month}月${r.busiestNight?.day}日，'
          '${r.busiestNightCount} 条${r.busiestNightWho.isNotEmpty ? '，${r.busiestNightWho} 说得最多' : ''}',
        );
      }
      if (r.callCount > 0) {
        detail.writeln('通话 ${r.callCount} 次，共 ${r.callSeconds ~/ 60} 分钟');
      }
      if (r.gifts > 0) detail.writeln('礼物 ${r.gifts} 份');
      if (r.habitDays > 0) {
        detail.writeln('习惯打卡 ${r.habitDays} 天，连续 ${r.habitStreak} 天');
      }
      if (r.focusMinutes > 0) {
        detail.writeln('专注 ${r.focusCount} 个番茄（${r.focusMinutes} 分钟）');
      }
      if (r.diaryCount > 0) detail.writeln('写了 ${r.diaryCount} 篇日记');
      if (r.musicCount > 0) detail.writeln('听歌 ${r.musicCount} 次');

      final res = await callOpenRouter(
        messages: [
          {
            'role': 'system',
            'content':
                '你是一个温柔但不腻的旁白，帮用户写一句「这周的关系周报」的收尾。\n'
                '根据下面的数据，写一句给用户看的话：可以是一个发现、一句提醒、'
                '或者一句很轻的邀请。不要总结数据，不要列点，不要煽情，不要用感叹号。\n'
                '不超过 30 个字，只输出这句话。',
          },
          {'role': 'user', 'content': detail.toString()},
        ],
        maxRetries: 1,
      );
      if (res.statusCode == 200) {
        final text = extractReply(jsonDecode(res.body)).trim();
        if (text.isNotEmpty && text.length <= 40) return text;
      }
    } catch (e) {
      debugPrint('周报收尾生成失败: $e');
    }

    if (r.waitingName.isNotEmpty) {
      return '${r.waitingName} 还在等你，别让那句话停在周末。';
    }
    if (r.closestName.isNotEmpty) {
      return '下周也和 ${r.closestName} 多说几句吧。';
    }
    return '新的一周，从一句「在干嘛」开始。';
  }
}
