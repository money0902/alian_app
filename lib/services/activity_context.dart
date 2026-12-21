import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/constants.dart';
import '../config/music_config.dart';
import '../global.dart';
import '../pages/changan_service.dart';
import '../pages/story_service.dart';
import 'period_service.dart';

/// 活动中心 / 聊天共用的「用户今天做了什么」快照。
///
/// 只读现有表，不新增表、不新增列：
/// 习惯（habitreminder + habit_checkins）、专注（tomatorecords）、
/// 星历日记（star_diary）、音乐（music_play_history）、
/// 纪念日（anniversaries）、回忆（memories）、长安（changan_*）、
/// 合养小宠（tablepets）、经期（period_*）、剧情进度（本地 + story_sync）。
///
/// 页面用它显示副标题，聊天用它给角色补一句上下文；两边共用 60 秒缓存，
/// 避免每次发消息都打十几张表。
class ActivitySnapshot {
  const ActivitySnapshot({
    required this.habitTotal,
    required this.habitDone,
    required this.habitTotalByCharacter,
    required this.habitDoneByCharacter,
    required this.pendingHabitsByCharacter,
    required this.focusCount,
    required this.focusMinutes,
    required this.diaryToday,
    required this.latestSong,
    required this.anniversaryToday,
    required this.anniversaryTomorrow,
    required this.loveDays,
    required this.memoryCount,
    required this.storyProgress,
    required this.storyDone,
    required this.changanTotal,
    required this.changanLow,
    required this.petPartner,
    required this.petType,
    required this.petLowCount,
    required this.periodText,
  });

  final int habitTotal;
  final int habitDone;
  final Map<String, int> habitTotalByCharacter;
  final Map<String, int> habitDoneByCharacter;
  final Map<String, List<String>> pendingHabitsByCharacter;
  final int focusCount;
  final int focusMinutes;
  final bool diaryToday;
  final String? latestSong;
  final String? anniversaryToday;
  final String? anniversaryTomorrow;
  final int loveDays;
  final int memoryCount;
  final int storyProgress;
  final int storyDone;
  final int changanTotal;
  final int changanLow;
  final String? petPartner;
  final String? petType;
  final int petLowCount;
  final String periodText;

  bool get hasAnything =>
      habitTotal > 0 ||
      focusCount > 0 ||
      diaryToday ||
      latestSong != null ||
      anniversaryToday != null ||
      memoryCount > 0 ||
      changanTotal > 0 ||
      petPartner != null;

  factory ActivitySnapshot.empty() => const ActivitySnapshot(
    habitTotal: 0,
    habitDone: 0,
    habitTotalByCharacter: {},
    habitDoneByCharacter: {},
    pendingHabitsByCharacter: {},
    focusCount: 0,
    focusMinutes: 0,
    diaryToday: false,
    latestSong: null,
    anniversaryToday: null,
    anniversaryTomorrow: null,
    loveDays: 0,
    memoryCount: 0,
    storyProgress: 1,
    storyDone: 0,
    changanTotal: 0,
    changanLow: 0,
    petPartner: null,
    petType: null,
    petLowCount: 0,
    periodText: '还没记录',
  );

  /// 给聊天 / 群聊提示词用的上下文；没有内容时返回空串。
  String promptFor(String name, {bool group = false}) {
    final parts = <String>[];

    if (group) {
      if (habitTotal > 0) {
        parts.add('习惯打卡 $habitDone/$habitTotal');
      }
    } else {
      final total = habitTotalByCharacter[name] ?? 0;
      if (total > 0) {
        final done = habitDoneByCharacter[name] ?? 0;
        final pending = pendingHabitsByCharacter[name] ?? const <String>[];
        final tail = pending.isEmpty ? '' : '，还没做「${pending.first}」';
        parts.add('习惯打卡 $done/$total$tail');
      }
    }

    if (focusCount > 0) {
      parts.add('专注 $focusCount 个番茄（$focusMinutes 分钟）');
    }
    if (diaryToday) parts.add('今天写了日记');
    if (latestSong != null) parts.add('在听《$latestSong》');
    if (anniversaryToday != null) {
      parts.add('今天是纪念日「$anniversaryToday」');
    } else if (anniversaryTomorrow != null) {
      parts.add('明天是纪念日「$anniversaryTomorrow」');
    }
    if (group) {
      if (changanLow > 0) parts.add('长安常忆有 $changanLow 项偏低');
    } else {
      if (changanLow > 0) parts.add('长安常忆有 $changanLow 项低于警戒线');
      if (petLowCount > 0) parts.add('合养的小宠有点需要照顾');
    }

    if (parts.isEmpty) return '';
    final picked = parts.take(group ? 2 : 4).join('；');
    return '\n【用户今天的日常】：$picked。可以自然接一句，但不要一次全说，也不要变成查岗。';
  }
}

class ActivitySnapshotService {
  ActivitySnapshotService._();
  static final ActivitySnapshotService instance = ActivitySnapshotService._();

  ActivitySnapshot? _cache;
  DateTime? _cachedAt;
  String _cachedUid = '';

  void invalidate() {
    _cache = null;
    _cachedAt = null;
  }

  Future<ActivitySnapshot> snapshot({bool force = false}) async {
    final uid = currentUserId;
    if (uid.isEmpty) return ActivitySnapshot.empty();
    if (!force &&
        _cache != null &&
        _cachedUid == uid &&
        _cachedAt != null &&
        DateTime.now().difference(_cachedAt!) < const Duration(seconds: 60)) {
      return _cache!;
    }
    ActivitySnapshot snap;
    try {
      snap = await _load(uid).timeout(const Duration(seconds: 12));
    } on TimeoutException {
      // 整轮超时：先给页面一个空快照，不写缓存，下次进来重试
      debugPrint('活动快照整体超时');
      return ActivitySnapshot.empty();
    }
    _cache = snap;
    _cachedUid = uid;
    _cachedAt = DateTime.now();
    return snap;
  }

  /// 聊天用：最多等 3 秒，取不到就不注入，绝不拖住回复
  Future<String> promptFor(String name, {bool group = false}) async {
    try {
      final snap = await snapshot().timeout(const Duration(seconds: 3));
      return snap.promptFor(name, group: group);
    } catch (_) {
      return '';
    }
  }

  Future<ActivitySnapshot> _load(String uid) async {
    final client = Supabase.instance.client;
    final now = DateTime.now();
    final todayKey = _dateKey(now);
    final todayOnly = DateTime(now.year, now.month, now.day);

    var habitTotal = 0;
    var habitDone = 0;
    final habitTotalByChar = <String, int>{};
    final habitDoneByChar = <String, int>{};
    final pendingByChar = <String, List<String>>{};

    var focusCount = 0;
    var focusMinutes = 0;
    var diaryToday = false;
    String? latestSong;
    String? anniversaryToday;
    String? anniversaryTomorrow;
    var loveDays = 0;
    var memoryCount = 0;
    var storyProgress = 1;
    var storyDone = 0;
    var changanTotal = 0;
    var changanLow = 0;
    String? petPartner;
    String? petType;
    var petLowCount = 0;
    var periodText = '还没记录';

    Future<void> loadHabits() async {
      try {
        final habits = await client
            .from(habitreminder)
            .select('id, habit, target_alian')
            .eq('user_id', uid);
        final doneRows = await client
            .from(habitCheckins)
            .select('habit_id')
            .eq('user_id', uid)
            .eq('checkin_date', todayKey);
        final doneIds = doneRows
            .map((r) => (r['habit_id'] ?? '').toString())
            .toSet();

        for (final row in habits) {
          final id = (row['id'] ?? '').toString();
          final who = (row['target_alian'] ?? '').toString();
          final habit = (row['habit'] ?? '').toString();
          habitTotal++;
          habitTotalByChar[who] = (habitTotalByChar[who] ?? 0) + 1;
          if (doneIds.contains(id)) {
            habitDone++;
            habitDoneByChar[who] = (habitDoneByChar[who] ?? 0) + 1;
          } else {
            pendingByChar.putIfAbsent(who, () => <String>[]).add(habit);
          }
        }
      } catch (e) {
        debugPrint('活动快照·习惯失败: $e');
      }
    }

    Future<void> loadFocus() async {
      try {
        final rows = await client
            .from(tomatorecords)
            .select('duration')
            .eq('user_id', uid)
            .eq('completed', true)
            .gte('created_at', todayOnly.toUtc().toIso8601String());
        focusCount = rows.length;
        for (final row in rows) {
          focusMinutes += ((row['duration'] as num?)?.toInt() ?? 0);
        }
      } catch (e) {
        debugPrint('活动快照·专注失败: $e');
      }
    }

    Future<void> loadDiary() async {
      try {
        final rows = await client
            .from(stardiary)
            .select('id')
            .eq('user_id', uid)
            .eq('created_at', todayKey)
            .limit(1);
        diaryToday = rows.isNotEmpty;
      } catch (e) {
        debugPrint('活动快照·日记失败: $e');
      }
    }

    Future<void> loadMusic() async {
      try {
        final rows = await client
            .from(musicPlayHistory)
            .select('song_id')
            .eq('user_id', uid)
            .gte('played_at', todayOnly.toUtc().toIso8601String())
            .order('played_at', ascending: false)
            .limit(1);
        if (rows.isEmpty) return;
        final sid = (rows.first['song_id'] as num?)?.toInt() ?? 0;
        for (final song in allSongs) {
          if (song.id == sid) {
            latestSong = song.title;
            break;
          }
        }
      } catch (e) {
        debugPrint('活动快照·音乐失败: $e');
      }
    }

    Future<void> loadAnniversaries() async {
      try {
        final rows = await client
            .from(anniversaries)
            .select('title, date, repeat_yearly')
            .eq('user_id', uid);
        DateTime? earliest;
        for (final row in rows) {
          final date = DateTime.tryParse((row['date'] ?? '').toString());
          if (date == null) continue;
          if (earliest == null || date.isBefore(earliest)) earliest = date;
          final repeat = row['repeat_yearly'] == true;
          final next = _nextOccurrence(date, repeat, todayOnly);
          if (next == null) continue;
          final diff = next.difference(todayOnly).inDays;
          final title = (row['title'] ?? '纪念日').toString();
          if (diff == 0) {
            anniversaryToday ??= title;
          } else if (diff == 1) {
            anniversaryTomorrow ??= title;
          }
        }
        if (earliest != null && !earliest.isAfter(todayOnly)) {
          loveDays = todayOnly.difference(earliest).inDays + 1;
        }
      } catch (e) {
        debugPrint('活动快照·纪念日失败: $e');
      }
    }

    Future<void> loadMemories() async {
      try {
        final rows = await client
            .from(memories)
            .select('id')
            .eq('user_id', uid);
        memoryCount = rows.length;
      } catch (e) {
        debugPrint('活动快照·回忆失败: $e');
      }
    }

    Future<void> loadStory() async {
      try {
        storyProgress = await loadStoryProgress();
        final done = await loadCompletedChapters();
        storyDone = done.length;
      } catch (e) {
        debugPrint('活动快照·剧情失败: $e');
      }
    }

    Future<void> loadChangan() async {
      try {
        final trackers = await loadChanganTrackers();
        changanTotal = trackers.length;
        changanLow = trackers.where((t) => t.currentValue <= t.lowLine).length;
      } catch (e) {
        debugPrint('活动快照·长安失败: $e');
      }
    }

    Future<void> loadPet() async {
      try {
        final row = await client
            .from(tablepets)
            .select('partner, pet_type, hunger, clean, mood')
            .eq('user_id', uid)
            .maybeSingle();
        if (row == null) return;
        petPartner = (row['partner'] ?? '').toString();
        petType = (row['pet_type'] ?? '').toString();
        final hunger = (row['hunger'] as num?)?.toInt() ?? 100;
        final clean = (row['clean'] as num?)?.toInt() ?? 100;
        final mood = (row['mood'] as num?)?.toInt() ?? 100;
        petLowCount = [hunger, clean, mood].where((v) => v <= 20).length;
      } catch (e) {
        debugPrint('活动快照·小宠失败: $e');
      }
    }

    Future<void> loadPeriod() async {
      try {
        await PeriodService.instance.ensureFresh();
        final snap = PeriodService.instance.snapshot;
        final a = snap.analysis;
        if (snap.needsSetup || !snap.hasData) {
          periodText = '还没记录';
        } else if (a.inPeriod) {
          periodText = '经期第 ${a.periodDay} 天';
        } else if (a.daysUntilNext != null) {
          periodText = a.phase == 'pms' ? '经前这几天' : '距下次 ${a.daysUntilNext} 天';
        } else {
          periodText = '周期平稳';
        }
      } catch (e) {
        debugPrint('活动快照·经期失败: $e');
      }
    }

    // 单表超时兜底：任何一张表卡住都不拖住整页/整条聊天
    Future<void> guard(Future<void> f) async {
      try {
        await f.timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('活动快照·超时或异常: $e');
      }
    }

    await Future.wait([
      guard(loadHabits()),
      guard(loadFocus()),
      guard(loadDiary()),
      guard(loadMusic()),
      guard(loadAnniversaries()),
      guard(loadMemories()),
      guard(loadStory()),
      guard(loadChangan()),
      guard(loadPet()),
      guard(loadPeriod()),
    ]);

    return ActivitySnapshot(
      habitTotal: habitTotal,
      habitDone: habitDone,
      habitTotalByCharacter: habitTotalByChar,
      habitDoneByCharacter: habitDoneByChar,
      pendingHabitsByCharacter: pendingByChar,
      focusCount: focusCount,
      focusMinutes: focusMinutes,
      diaryToday: diaryToday,
      latestSong: latestSong,
      anniversaryToday: anniversaryToday,
      anniversaryTomorrow: anniversaryTomorrow,
      loveDays: loveDays,
      memoryCount: memoryCount,
      storyProgress: storyProgress,
      storyDone: storyDone,
      changanTotal: changanTotal,
      changanLow: changanLow,
      petPartner: petPartner,
      petType: petType,
      petLowCount: petLowCount,
      periodText: periodText,
    );
  }

  static String _dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  static DateTime? _nextOccurrence(
    DateTime date,
    bool repeatYearly,
    DateTime today,
  ) {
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
}
