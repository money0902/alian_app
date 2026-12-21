import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alian_app_2_0/global.dart';
import 'changan_service.dart';
import '../services/user_sync_service.dart';

class ChanganStatsPage extends StatefulWidget {
  const ChanganStatsPage({super.key});

  @override
  State<ChanganStatsPage> createState() => _ChanganStatsPageState();
}

class _ChanganStatsPageState extends State<ChanganStatsPage> {
  List<ChanganTracker> _trackers = [];
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;
  String _period = '本周';
  String _companion = '言伶';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    await UserSyncService.instance.pullSetting(changanCompanionKey);
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(changanCompanionKey);
    if (saved != null && saved.isNotEmpty) _companion = saved;
    final trackers = await loadChanganTrackers();
    final logs = await loadChanganLogs();
    if (!mounted) return;
    setState(() {
      _trackers = trackers;
      _logs = logs;
      _loading = false;
    });
  }

  List<Map<String, dynamic>> _logsFor(ChanganTracker t) => _logs
      .where((l) => l['tracker_id'].toString() == t.dbId.toString())
      .toList();

  (DateTime, DateTime) _range() {
    final end = DateTime.now();
    final start = _period == '本周'
        ? changanStartOfWeek()
        : changanStartOfMonth();
    return (start, end);
  }

  List<_ChartSeries> _buildSeries() {
    final (start, end) = _range();
    return [for (final t in _trackers) _buildSeriesFor(t, start, end)];
  }

  _ChartSeries _buildSeriesFor(ChanganTracker t, DateTime start, DateTime end) {
    final pts = <(DateTime, int)>[];
    for (final log in _logsFor(t)) {
      final created = DateTime.tryParse((log['created_at'] ?? '').toString());
      if (created == null || created.isBefore(start) || created.isAfter(end)) {
        continue;
      }
      final v = ((log['value_after'] as num?)?.toInt());
      if (v != null) pts.add((created, v));
    }
    pts.add((end, t.currentValue));
    return _ChartSeries(t.name, t.color, pts, t.minValue, t.maxValue);
  }

  @override
  Widget build(BuildContext context) {
    final (start, end) = _range();
    final series = _buildSeries();
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        title: const Text(
          '统计总览',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _trackers.isEmpty
          ? const Center(
              child: Text(
                '还没有数值条',
                style: TextStyle(color: AppColors.inkSoft, fontSize: 15),
              ),
            )
          : ListView(
              padding: const EdgeInsets.all(12),
              children: [
                _buildCompanionComment(),
                const SizedBox(height: 12),
                _buildPeriodToggle(),
                const SizedBox(height: 12),
                _buildChartCard(series, start, end),
                const SizedBox(height: 12),
                ..._trackers.map((t) {
                  final logs = _logsFor(t);
                  final days = changanPeriodDays(
                    logs,
                    _period == '本周'
                        ? changanStartOfWeek()
                        : changanStartOfMonth(),
                  );
                  return _buildTrackerStat(t, days.$1, days.$2);
                }),
              ],
            ),
    );
  }

  // ============ 角色点评 ============

  Widget _buildCompanionComment() {
    final lines = _buildCommentLines();
    final avatarPath = AlianImage[_companion];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        border: Border.all(color: AppColors.pinkLine),
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ClipOval(
                child: avatarPath != null
                    ? Image.asset(
                        avatarPath,
                        width: 40,
                        height: 40,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => _avatarFallback(),
                      )
                    : _avatarFallback(),
              ),
              const SizedBox(width: 10),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '$_companion 的点评',
                    style: const TextStyle(
                      color: AppColors.ink,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    '$_period · 一言一句都在为你记着',
                    style: const TextStyle(
                      color: AppColors.inkSoft,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final l in lines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '• $l',
                style: const TextStyle(
                  color: AppColors.ink,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _avatarFallback() {
    return Container(
      width: 40,
      height: 40,
      color: AppColors.pinkSoft,
      child: const Icon(Icons.person, color: AppColors.pinkDeep),
    );
  }

  List<String> _buildCommentLines() {
    if (_trackers.isEmpty) {
      return ['还没有数值条，先去添加一条，让我能好好看着你呀。'];
    }

    final lows = _trackers.where((t) => t.currentValue <= t.lowLine).toList();
    final lines = <String>[];

    ChanganTracker? best;
    ChanganTracker? worst;
    for (final t in _trackers) {
      final change = t.currentValue - t.startValue;
      if (best == null || change > (best.currentValue - best.startValue))
        best = t;
      if (worst == null || change < (worst.currentValue - worst.startValue))
        worst = t;
    }

    if (lows.isNotEmpty) {
      lines.add(
        '有 ${lows.length} 项跌破了低值线'
        '（${lows.map((t) => '${t.icon}${t.name}').take(3).join('、')}），先照顾好自己，比什么都重要。',
      );
    } else if (best != null && (best.currentValue - best.startValue) > 0) {
      lines.add(
        '$_period 里最亮眼的是「${best.icon}${best.name}」，涨了 '
        '${best.currentValue - best.startValue}，状态不错。',
      );
      if (worst != null &&
          worst != best &&
          (worst.currentValue - worst.startValue) < 0) {
        lines.add(
          '「${worst.icon}${worst.name}」有些回落'
          '（${worst.currentValue - worst.startValue}），别着急，慢慢来就好。',
        );
      }
    } else {
      lines.add('$_period 整体稳稳的，没有起落也是平常日子，我替你感到安心。');
    }

    final full = _trackers.where((t) => t.currentValue >= t.maxValue).toList();
    if (full.isNotEmpty) {
      lines.add(
        '${full.map((t) => '${t.icon}${t.name}').join('、')} 已经冲到上限，记得也别太拼命啦。',
      );
    }
    lines.add('$_period已过，明天又是一个新的开始，我陪着你。');
    return lines.take(4).toList();
  }

  Widget _buildPeriodToggle() {
    return Row(
      children: ['本周', '本月'].map((p) {
        final sel = _period == p;
        return Expanded(
          child: GestureDetector(
            onTap: () => setState(() => _period = p),
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              padding: const EdgeInsets.symmetric(vertical: 10),
              decoration: BoxDecoration(
                color: sel ? AppColors.pinkDeep : Colors.white,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(
                  color: AppColors.pinkDeep,
                  width: sel ? 0 : 1,
                ),
              ),
              child: Center(
                child: Text(
                  p,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: sel ? Colors.white : AppColors.ink,
                  ),
                ),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildChartCard(
    List<_ChartSeries> series,
    DateTime start,
    DateTime end,
  ) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          BoxShadow(
            color: Color(0x12B07A8C),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.show_chart, color: AppColors.pinkDeep, size: 18),
              const SizedBox(width: 6),
              Text(
                '$_period数值走势',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text(
                '${start.month}/${start.day} ~ ${end.month}/${end.day}',
                style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            height: 220,
            width: double.infinity,
            child: CustomPaint(
              painter: _LineChartPainter(
                series: series,
                start: start,
                end: end,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            children: series
                .map(
                  (s) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: s.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        s.name,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.ink,
                        ),
                      ),
                    ],
                  ),
                )
                .toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildTrackerStat(ChanganTracker t, int up, int down) {
    final change = t.currentValue - t.startValue;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: t.color.withOpacity(0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Center(
              child: Text(t.icon, style: const TextStyle(fontSize: 20)),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  t.name,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '$_period 上涨 $up 天 · 下跌 $down 天 · 起始 ${t.startValue} → 现在 ${t.currentValue}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
          Text(
            '${change >= 0 ? '+' : ''}$change',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: change >= 0 ? Colors.green : const Color(0xFFE53935),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChartSeries {
  final String name;
  final Color color;
  final List<(DateTime, int)> points;
  final int min;
  final int max;

  _ChartSeries(this.name, this.color, this.points, this.min, this.max);
}

class _LineChartPainter extends CustomPainter {
  final List<_ChartSeries> series;
  final DateTime start;
  final DateTime end;

  _LineChartPainter({
    required this.series,
    required this.start,
    required this.end,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const padL = 26.0;
    const padR = 10.0;
    const padT = 10.0;
    const padB = 6.0;
    final plotW = size.width - padL - padR;
    final plotH = size.height - padT - padB;
    final spanMs = end.difference(start).inMilliseconds;

    Offset map(DateTime t, int v, int min, int max) {
      final fx = spanMs <= 0
          ? 1.0
          : (t.difference(start).inMilliseconds / spanMs).clamp(0.0, 1.0);
      final fy = max == min ? 0.0 : ((v - min) / (max - min)).clamp(0.0, 1.0);
      return Offset(padL + fx * plotW, padT + (1 - fy) * plotH);
    }

    final gridPaint = Paint()
      ..color = Colors.grey.shade200
      ..strokeWidth = 1;
    for (int i = 0; i <= 4; i++) {
      final y = padT + plotH * i / 4;
      canvas.drawLine(Offset(padL, y), Offset(padL + plotW, y), gridPaint);
    }

    for (final s in series) {
      if (s.points.isEmpty) continue;
      final linePts = s.points
          .map((p) => map(p.$1, p.$2, s.min, s.max))
          .toList();
      final paint = Paint()
        ..color = s.color
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..isAntiAlias = true;
      if (linePts.length == 1) {
        canvas.drawCircle(linePts.first, 3, Paint()..color = s.color);
      } else {
        final path = Path()..moveTo(linePts.first.dx, linePts.first.dy);
        for (final p in linePts.skip(1)) {
          path.lineTo(p.dx, p.dy);
        }
        canvas.drawPath(path, paint);
        for (final p in linePts) {
          canvas.drawCircle(
            p,
            2.5,
            Paint()
              ..color = s.color
              ..style = PaintingStyle.fill,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _LineChartPainter oldDelegate) => true;
}
