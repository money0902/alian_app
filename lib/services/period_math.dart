import 'dart:math' as math;

/// 经期相关的纯计算：不依赖 Flutter / Supabase，方便单独验证。
/// 所有日期都按「本地日期的 00:00」处理，避免时区把日期算偏。

DateTime periodDateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

DateTime? periodParseDate(String? s) {
  if (s == null || s.isEmpty) return null;
  final parts = s.split('-');
  if (parts.length != 3) return null;
  final y = int.tryParse(parts[0]);
  final m = int.tryParse(parts[1]);
  final d = int.tryParse(parts[2]);
  if (y == null || m == null || d == null) return null;
  return DateTime(y, m, d);
}

String periodDateKey(DateTime d) =>
    '${d.year.toString().padLeft(4, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-'
    '${d.day.toString().padLeft(2, '0')}';

int periodDaysBetween(DateTime from, DateTime to) =>
    periodDateOnly(to).difference(periodDateOnly(from)).inDays;

String periodMonthDay(DateTime d) => '${d.month}月${d.day}日';

String periodWeekday(DateTime d) {
  const names = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  return names[d.weekday - 1];
}

/// 一次经期：start 必填，end 为空表示「还没标结束」
class PeriodCycleInfo {
  final int? id;
  final DateTime start;
  final DateTime? end;

  const PeriodCycleInfo({this.id, required this.start, this.end});

  PeriodCycleInfo copyWith({
    int? id,
    DateTime? start,
    DateTime? end,
    bool clearEnd = false,
  }) {
    return PeriodCycleInfo(
      id: id ?? this.id,
      start: start ?? this.start,
      end: clearEnd ? null : (end ?? this.end),
    );
  }

  int lengthDays(int fallback) {
    if (end == null) return fallback;
    final d = periodDaysBetween(start, end!) + 1;
    return d.clamp(1, 15).toInt();
  }
}

/// 由历史经期算出来的全部结论：预测、统计、当前阶段
class PeriodAnalysis {
  final DateTime today;
  final List<PeriodCycleInfo> cycles;

  final int defaultCycle;
  final int defaultPeriod;

  final int averageCycle;
  final int averagePeriod;
  final int? shortestCycle;
  final int? longestCycle;
  final List<int> cycleLengths;
  final String regularity;
  final bool irregular;

  final DateTime? lastStart;
  final DateTime? lastEnd;
  final bool openCycleStale;

  final DateTime? nextStart;
  final DateTime? ovulationDate;
  final DateTime? fertileStart;
  final DateTime? fertileEnd;
  final DateTime? pmsStart;
  final DateTime? pmsEnd;

  final bool inPeriod;
  final int periodDay;
  final DateTime? activeStart;
  final DateTime? activeEnd;
  final int lateDays;
  final int? daysUntilNext;
  final String phase;

  const PeriodAnalysis({
    required this.today,
    required this.cycles,
    required this.defaultCycle,
    required this.defaultPeriod,
    required this.averageCycle,
    required this.averagePeriod,
    required this.shortestCycle,
    required this.longestCycle,
    required this.cycleLengths,
    required this.regularity,
    required this.irregular,
    required this.lastStart,
    required this.lastEnd,
    required this.openCycleStale,
    required this.nextStart,
    required this.ovulationDate,
    required this.fertileStart,
    required this.fertileEnd,
    required this.pmsStart,
    required this.pmsEnd,
    required this.inPeriod,
    required this.periodDay,
    required this.activeStart,
    required this.activeEnd,
    required this.lateDays,
    required this.daysUntilNext,
    required this.phase,
  });

  bool get hasData => cycles.isNotEmpty;

  /// 今天是不是某次经期的最后一天（用户今天标的结束）
  bool get endedToday => cycles.any(
    (c) => c.end != null && periodDateKey(c.end!) == periodDateKey(today),
  );

  bool get isLate => lateDays > 0;

  /// 当前这次经期还没标结束，且已经超过 7 天
  bool get needsEndDate => openCycleStale;

  factory PeriodAnalysis.compute({
    required List<PeriodCycleInfo> cycles,
    int defaultCycle = 28,
    int defaultPeriod = 5,
    DateTime? today,
  }) {
    final t = periodDateOnly(today ?? DateTime.now());
    final sorted = [...cycles]..sort((a, b) => a.start.compareTo(b.start));
    final safeCycle = defaultCycle.clamp(21, 45).toInt();
    final safePeriod = defaultPeriod.clamp(3, 10).toInt();

    // ---------- 周期长度（相邻两次开始日） ----------
    final rawLengths = <int>[];
    for (var i = 1; i < sorted.length; i++) {
      final d = periodDaysBetween(sorted[i - 1].start, sorted[i].start);
      if (d >= 15 && d <= 90) rawLengths.add(d);
    }
    final recent = rawLengths.length > 6
        ? rawLengths.sublist(rawLengths.length - 6)
        : rawLengths;
    final averageCycle = recent.isEmpty
        ? safeCycle
        : (recent.reduce((a, b) => a + b) / recent.length)
              .round()
              .clamp(21, 60)
              .toInt();

    // ---------- 经期长度（有结束日的） ----------
    final rawPeriods = <int>[];
    for (final c in sorted) {
      if (c.end != null) {
        final d = periodDaysBetween(c.start, c.end!) + 1;
        if (d >= 1 && d <= 15) rawPeriods.add(d);
      }
    }
    final recentPeriods = rawPeriods.length > 6
        ? rawPeriods.sublist(rawPeriods.length - 6)
        : rawPeriods;
    final averagePeriod = recentPeriods.isEmpty
        ? safePeriod
        : (recentPeriods.reduce((a, b) => a + b) / recentPeriods.length)
              .round()
              .clamp(1, 15)
              .toInt();

    final shortest = recent.isEmpty ? null : recent.reduce(math.min);
    final longest = recent.isEmpty ? null : recent.reduce(math.max);

    // ---------- 规律性 ----------
    var regularity = '数据不足';
    var irregular = false;
    if (recent.length >= 3) {
      final range = longest! - shortest!;
      final normalAvg = averageCycle >= 21 && averageCycle <= 35;
      if (range <= 7 && normalAvg) {
        regularity = '规律';
      } else if (range <= 14 && normalAvg) {
        regularity = '有点波动';
        irregular = true;
      } else {
        regularity = '不规律';
        irregular = true;
      }
    }

    // ---------- 最近一次 ----------
    final last = sorted.isEmpty ? null : sorted.last;
    final lastStart = last?.start;
    DateTime? lastEnd;
    var openCycleStale = false;
    if (last != null) {
      if (last.end != null) {
        lastEnd = periodDateOnly(last.end!);
        if (lastEnd.isBefore(last.start)) lastEnd = last.start;
      } else {
        final days = periodDaysBetween(last.start, t);
        if (days > 7) {
          openCycleStale = true;
          lastEnd = last.start.add(Duration(days: averagePeriod - 1));
        } else {
          // 还在经期里，按「到今天为止」算
          lastEnd = t;
        }
      }
    }

    // ---------- 当前是否在经期 ----------
    var inPeriod = false;
    var periodDay = 0;
    DateTime? activeStart;
    DateTime? activeEnd;
    if (last != null) {
      final days = periodDaysBetween(last.start, t);
      if (days >= 0) {
        if (last.end != null) {
          final endDays = periodDaysBetween(last.start, last.end!);
          if (days <= endDays) {
            inPeriod = true;
            activeStart = last.start;
            activeEnd = periodDateOnly(last.end!);
            periodDay = days + 1;
          }
        } else if (days <= 7) {
          inPeriod = true;
          activeStart = last.start;
          activeEnd = t;
          periodDay = days + 1;
        }
      }
    }

    // ---------- 预测 ----------
    DateTime? nextStart;
    if (lastStart != null) {
      nextStart = lastStart.add(Duration(days: averageCycle));
    }

    var lateDays = 0;
    int? daysUntilNext;
    if (nextStart != null) {
      daysUntilNext = periodDaysBetween(t, nextStart);
      if (daysUntilNext < 0 && !inPeriod) lateDays = -daysUntilNext;
    }

    DateTime? ovulation;
    DateTime? fertileStart;
    DateTime? fertileEnd;
    DateTime? pmsStart;
    DateTime? pmsEnd;
    if (nextStart != null) {
      ovulation = nextStart.subtract(const Duration(days: 14));
      fertileStart = ovulation.subtract(const Duration(days: 5));
      fertileEnd = ovulation.add(const Duration(days: 1));
      pmsStart = nextStart.subtract(const Duration(days: 7));
      pmsEnd = nextStart.subtract(const Duration(days: 1));
    }

    var phase = 'normal';
    if (inPeriod) {
      phase = 'period';
    } else if (lateDays > 0) {
      phase = 'late';
    } else if (pmsStart != null &&
        !t.isBefore(pmsStart) &&
        !t.isAfter(pmsEnd!)) {
      phase = 'pms';
    } else if (ovulation != null &&
        periodDateKey(ovulation) == periodDateKey(t)) {
      phase = 'ovulation';
    } else if (fertileStart != null &&
        !t.isBefore(fertileStart) &&
        !t.isAfter(fertileEnd!)) {
      phase = 'fertile';
    }

    return PeriodAnalysis(
      today: t,
      cycles: sorted,
      defaultCycle: safeCycle,
      defaultPeriod: safePeriod,
      averageCycle: averageCycle,
      averagePeriod: averagePeriod,
      shortestCycle: shortest,
      longestCycle: longest,
      cycleLengths: recent,
      regularity: regularity,
      irregular: irregular,
      lastStart: lastStart,
      lastEnd: lastEnd,
      openCycleStale: openCycleStale,
      nextStart: nextStart,
      ovulationDate: ovulation,
      fertileStart: fertileStart,
      fertileEnd: fertileEnd,
      pmsStart: pmsStart,
      pmsEnd: pmsEnd,
      inPeriod: inPeriod,
      periodDay: periodDay,
      activeStart: activeStart,
      activeEnd: activeEnd,
      lateDays: lateDays,
      daysUntilNext: daysUntilNext,
      phase: phase,
    );
  }

  DateTime? _displayEnd(PeriodCycleInfo c) {
    if (c.end != null) return periodDateOnly(c.end!);
    final days = periodDaysBetween(c.start, today);
    if (days > 7) return c.start.add(Duration(days: averagePeriod - 1));
    return today;
  }

  bool isActualPeriodDay(DateTime d) {
    final day = periodDateOnly(d);
    for (final c in cycles) {
      final end = _displayEnd(c);
      if (end == null) continue;
      if (!day.isBefore(c.start) && !day.isAfter(end)) return true;
    }
    return false;
  }

  bool isPredictedPeriodDay(DateTime d) {
    if (nextStart == null) return false;
    final day = periodDateOnly(d);
    final end = nextStart!.add(Duration(days: averagePeriod - 1));
    if (day.isBefore(nextStart!) || day.isAfter(end)) return false;
    return !isActualPeriodDay(d);
  }

  bool isPmsDay(DateTime d) {
    if (pmsStart == null || pmsEnd == null) return false;
    final day = periodDateOnly(d);
    return !day.isBefore(pmsStart!) && !day.isAfter(pmsEnd!);
  }

  bool isFertileDay(DateTime d) {
    if (fertileStart == null || fertileEnd == null) return false;
    final day = periodDateOnly(d);
    return !day.isBefore(fertileStart!) && !day.isAfter(fertileEnd!);
  }

  bool isOvulationDay(DateTime d) {
    if (ovulationDate == null) return false;
    return periodDateKey(ovulationDate!) == periodDateKey(d);
  }
}
