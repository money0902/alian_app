import 'package:alian_app_2_0/global.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 长安常忆相关表名（需先在 Supabase 执行建表 SQL）
const String changanTrackersTable = 'changan_trackers';
const String changanLogsTable = 'changan_logs';
const String changanCheckinsTable = 'changan_checkins';

/// 陪伴角色本地存储 key
const String changanCompanionKey = 'changan_companion';

/// 数值条数据模型（字段可变，便于编辑后直接落库）
class ChanganTracker {
  int? dbId;
  int sortOrder;
  String name;
  String icon;
  int colorValue;
  int minValue;
  int maxValue;
  int startValue;
  int currentValue;
  int recoveryTarget;
  int lowLine;

  ChanganTracker({
    this.dbId,
    this.sortOrder = 0,
    required this.name,
    required this.icon,
    required this.colorValue,
    required this.minValue,
    required this.maxValue,
    required this.startValue,
    required this.currentValue,
    required this.recoveryTarget,
    required this.lowLine,
  });

  Color get color => Color(colorValue & 0xFFFFFFFF);

  Map<String, dynamic> toMap() => {
    'user_id': currentUserId,
    'name': name,
    'icon': icon,
    'color_value': colorValue,
    'min_value': minValue,
    'max_value': maxValue,
    'start_value': startValue,
    'current_value': currentValue,
    'recovery_target': recoveryTarget,
    'low_line': lowLine,
    'sort_order': sortOrder,
  };

  factory ChanganTracker.fromMap(Map<String, dynamic> e) => ChanganTracker(
    dbId: e['id'] as int?,
    sortOrder: (e['sort_order'] as num?)?.toInt() ?? 0,
    name: (e['name'] ?? '').toString(),
    icon: (e['icon'] ?? '📌').toString(),
    colorValue: ((e['color_value'] as num?)?.toInt()) ?? 0xFFFF5B81,
    minValue: ((e['min_value'] as num?)?.toInt()) ?? 0,
    maxValue: ((e['max_value'] as num?)?.toInt()) ?? 10,
    startValue: ((e['start_value'] as num?)?.toInt()) ?? 5,
    currentValue: ((e['current_value'] as num?)?.toInt()) ?? 5,
    recoveryTarget: ((e['recovery_target'] as num?)?.toInt()) ?? 8,
    lowLine: ((e['low_line'] as num?)?.toInt()) ?? 0,
  );
}

/// 加载当前用户所有数值条
Future<List<ChanganTracker>> loadChanganTrackers() async {
  try {
    final res = await Supabase.instance.client
        .from(changanTrackersTable)
        .select()
        .eq('user_id', currentUserId)
        .order('sort_order', ascending: true)
        .order('id', ascending: true);
    return res.map((e) => ChanganTracker.fromMap(e)).toList();
  } catch (e) {
    print('加载长安常忆失败: $e');
    return [];
  }
}

/// 新建数值条
Future<bool> createChanganTracker(ChanganTracker t) async {
  try {
    await Supabase.instance.client.from(changanTrackersTable).insert(t.toMap());
    return true;
  } catch (e) {
    print('创建数值条失败: $e');
    return false;
  }
}

/// 更新数值条
Future<bool> updateChanganTracker(ChanganTracker t) async {
  if (t.dbId == null) return false;
  try {
    await Supabase.instance.client
        .from(changanTrackersTable)
        .update(t.toMap()..remove('user_id'))
        .eq('id', t.dbId!)
        .eq('user_id', currentUserId);
    return true;
  } catch (e) {
    print('更新数值条失败: $e');
    return false;
  }
}

/// 删除数值条（连同流水账、打卡记录）
Future<bool> deleteChanganTracker(int dbId) async {
  try {
    final client = Supabase.instance.client;
    await client
        .from(changanLogsTable)
        .delete()
        .eq('tracker_id', dbId)
        .eq('user_id', currentUserId);
    await client
        .from(changanCheckinsTable)
        .delete()
        .eq('tracker_id', dbId)
        .eq('user_id', currentUserId);
    await client
        .from(changanTrackersTable)
        .delete()
        .eq('id', dbId)
        .eq('user_id', currentUserId);
    return true;
  } catch (e) {
    print('删除数值条失败: $e');
    return false;
  }
}

/// 交换两条数值条的排序
Future<bool> swapChanganOrder(int idA, int orderA, int idB, int orderB) async {
  try {
    final client = Supabase.instance.client;
    await client
        .from(changanTrackersTable)
        .update({'sort_order': orderB})
        .eq('id', idA)
        .eq('user_id', currentUserId);
    await client
        .from(changanTrackersTable)
        .update({'sort_order': orderA})
        .eq('id', idB)
        .eq('user_id', currentUserId);
    return true;
  } catch (e) {
    print('交换排序失败: $e');
    return false;
  }
}

/// 加载流水账（trackerId 为空则加载全部）
Future<List<Map<String, dynamic>>> loadChanganLogs({int? trackerId}) async {
  try {
    var query = Supabase.instance.client
        .from(changanLogsTable)
        .select()
        .eq('user_id', currentUserId);
    if (trackerId != null) query = query.eq('tracker_id', trackerId);
    final res = await query.order('created_at', ascending: false).limit(500);
    return res.map((e) => Map<String, dynamic>.from(e)).toList();
  } catch (e) {
    print('加载流水账失败: $e');
    return [];
  }
}

/// 写入一条流水账
Future<bool> addChanganLog({
  required int trackerId,
  required String logType,
  required int valueAfter,
  int delta = 0,
  String note = '',
}) async {
  try {
    await Supabase.instance.client.from(changanLogsTable).insert({
      'user_id': currentUserId,
      'tracker_id': trackerId,
      'log_type': logType,
      'delta': delta,
      'value_after': valueAfter,
      'note': note,
      'created_at': DateTime.now().toIso8601String(),
    });
    return true;
  } catch (e) {
    print('写入流水账失败: $e');
    return false;
  }
}

/// 加载打卡记录（trackerId 为空则加载全部）
Future<List<Map<String, dynamic>>> loadChanganCheckins({int? trackerId}) async {
  try {
    var query = Supabase.instance.client
        .from(changanCheckinsTable)
        .select()
        .eq('user_id', currentUserId);
    if (trackerId != null) query = query.eq('tracker_id', trackerId);
    final res = await query.order('check_date', ascending: false);
    return res.map((e) => Map<String, dynamic>.from(e)).toList();
  } catch (e) {
    print('加载打卡记录失败: $e');
    return [];
  }
}

/// 打卡/补打卡（按 用户+条+日期 去重，重复打卡则更新当天数值）
Future<bool> addChanganCheckin({
  required int trackerId,
  required String date,
  required int value,
}) async {
  try {
    await Supabase.instance.client.from(changanCheckinsTable).upsert({
      'user_id': currentUserId,
      'tracker_id': trackerId,
      'check_date': date,
      'value': value,
      'created_at': DateTime.now().toIso8601String(),
    }, onConflict: 'user_id,tracker_id,check_date');
    return true;
  } catch (e) {
    print('打卡失败: $e');
    return false;
  }
}

/// 本周起点（周一 00:00）
DateTime changanStartOfWeek() {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  return today.subtract(Duration(days: today.weekday - 1));
}

/// 本月起点
DateTime changanStartOfMonth() {
  final now = DateTime.now();
  return DateTime(now.year, now.month, 1);
}

/// 统计一段时间内上涨/下跌天数（按天净变化分组）
(int upDays, int downDays) changanPeriodDays(
  List<Map<String, dynamic>> logs,
  DateTime start,
) {
  final netByDay = <String, int>{};
  for (final log in logs) {
    final type = (log['log_type'] ?? '').toString();
    if (type == 'sleep_log' || type == 'checkin') continue;
    final created = DateTime.tryParse((log['created_at'] ?? '').toString());
    if (created == null || created.isBefore(start)) continue;
    final delta = ((log['delta'] as num?)?.toInt()) ?? 0;
    if (delta == 0) continue;
    final date =
        '${created.year}-${created.month.toString().padLeft(2, '0')}-'
        '${created.day.toString().padLeft(2, '0')}';
    netByDay[date] = (netByDay[date] ?? 0) + delta;
  }
  int up = 0;
  int down = 0;
  netByDay.forEach((k, v) {
    if (v > 0) {
      up++;
    } else if (v < 0) {
      down++;
    }
  });
  return (up, down);
}
