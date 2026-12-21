import 'package:alian_app_2_0/config/music_config.dart';
import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'music_service.dart';

/// 与你同行 - 听歌周/月报
class MusicReportPage extends StatefulWidget {
  const MusicReportPage({super.key});

  @override
  State<MusicReportPage> createState() => _MusicReportPageState();
}

class _MusicReportPageState extends State<MusicReportPage> {
  String _period = 'week';
  late Future<Map<String, dynamic>> _statsFuture;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  DateTime get _start {
    final now = DateTime.now();
    if (_period == 'month') {
      return DateTime(now.year, now.month, 1);
    }
    return DateTime(now.year, now.month, now.day).subtract(
      Duration(days: DateTime(now.year, now.month, now.day).weekday - 1),
    );
  }

  void _reload() {
    _statsFuture = loadMusicStats(start: _start);
    // FutureBuilder 直接消费 future，无需缓存结果
  }

  void _setPeriod(String p) {
    if (_period == p) return;
    setState(() => _period = p);
    _reload();
  }

  List<DateTime> _axisDays() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_period == 'month') {
      return [
        for (var d = 1; d <= now.day; d++) DateTime(now.year, now.month, d),
      ];
    }
    final start = _start;
    return [
      for (var i = 0; i <= today.difference(start).inDays; i++)
        start.add(Duration(days: i)),
    ];
  }

  String _dayKey(DateTime d) => '${d.month}/${d.day}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        title: const Text('听歌周报', style: TextStyle(color: AppColors.ink)),
        actions: [
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'week', label: Text('周')),
              ButtonSegment(value: 'month', label: Text('月')),
            ],
            selected: {_period},
            onSelectionChanged: (s) => _setPeriod(s.first),
            style: SegmentedButton.styleFrom(
              foregroundColor: AppColors.ink,
              selectedForegroundColor: AppColors.pinkDeep,
              selectedBackgroundColor: AppColors.ink,
              backgroundColor: Colors.white24,
              side: BorderSide.none,
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: FutureBuilder<Map<String, dynamic>>(
        future: _statsFuture,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(
              child: CircularProgressIndicator(color: AppColors.pinkDeep),
            );
          }
          final stats = snap.data ?? {};
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _summaryCard(stats),
              const SizedBox(height: 16),
              _topSongsCard(stats),
              const SizedBox(height: 16),
              _dailyBarsCard(stats),
              const SizedBox(height: 16),
              _hourSlotsCard(stats),
            ],
          );
        },
      ),
    );
  }

  Widget _summaryCard(Map<String, dynamic> stats) {
    final total = (stats['total_plays'] as int?) ?? 0;
    final distinct = (stats['distinct_songs'] as int?) ?? 0;
    final range = _period == 'week' ? '本周' : '本月';
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFF4F8), AppColors.white],
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            range,
            style: const TextStyle(color: AppColors.pinkDeep, fontSize: 13),
          ),
          const SizedBox(height: 6),
          Text(
            '你听了 $total 首歌',
            style: const TextStyle(
              color: AppColors.ink,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '共 $distinct 首不同歌曲 · 听歌的习惯，一直有人替你记着 ♪',
            style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
          ),
        ],
      ),
    );
  }

  Widget _topSongsCard(Map<String, dynamic> stats) {
    final perSong =
        ((stats['per_song'] as Map?) ?? {}).cast<int, int>().entries.toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final top = perSong.take(3).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '最爱听的歌',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          if (top.isEmpty)
            const Text(
              '这个周期还没有听歌记录',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            )
          else
            for (var i = 0; i < top.length; i++) ...[
              if (i > 0) const Divider(height: 16),
              Row(
                children: [
                  SizedBox(
                    width: 26,
                    child: Text(
                      const ['🥇', '🥈', '🥉'][i],
                      style: const TextStyle(fontSize: 16),
                    ),
                  ),
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: const Color(0x2200A9FF),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(
                      Icons.music_note,
                      color: Color(0xFF00A9FF),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _songFor(top[i].key) != null
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _songFor(top[i].key)!.title,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                _songFor(top[i].key)!.artist,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.inkSoft,
                                ),
                              ),
                            ],
                          )
                        : Text(
                            '歌曲#${top[i].key}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                  ),
                  Text(
                    '${top[i].value}次',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.pinkDeep,
                    ),
                  ),
                ],
              ),
            ],
        ],
      ),
    );
  }

  Song? _songFor(int id) {
    for (final s in allSongs) {
      if (s.id == id) return s;
    }
    return null;
  }

  Widget _dailyBarsCard(Map<String, dynamic> stats) {
    final perDay = ((stats['per_day'] as Map?) ?? {}).cast<String, int>();
    final days = _axisDays();
    final maxV = perDay.values.isEmpty
        ? 1
        : perDay.values.reduce((a, b) => a > b ? a : b);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _period == 'week' ? '每日听歌' : '本月每日听歌',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 130,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: days.map((d) {
                final key = _dayKey(d);
                final v = perDay[key] ?? 0;
                return Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (v > 0)
                          Text(
                            '$v',
                            style: const TextStyle(
                              fontSize: 11,
                              color: AppColors.pinkDeep,
                            ),
                          ),
                        Container(
                          height: maxV == 0 ? 2 : (v / maxV * 78),
                          decoration: BoxDecoration(
                            color: v > 0 ? AppColors.pinkDeep : AppColors.cream,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(4),
                            ),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          d.month == DateTime.now().month &&
                                  d.day == DateTime.now().day
                              ? '今'
                              : '${d.day}',
                          style: TextStyle(
                            fontSize: 10,
                            color:
                                d.month == DateTime.now().month &&
                                    d.day == DateTime.now().day
                                ? AppColors.pinkDeep
                                : AppColors.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _hourSlotsCard(Map<String, dynamic> stats) {
    final slots = ((stats['hour_slots'] as Map?) ?? {}).cast<String, int>();
    final maxV = slots.values.isEmpty
        ? 1
        : slots.values.reduce((a, b) => a > b ? a : b);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '你的听歌时段',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 12),
          for (final entry in slots.entries) ...[
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 110,
                    child: Text(
                      entry.key,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: maxV == 0 ? 0 : entry.value / maxV,
                        minHeight: 8,
                        backgroundColor: AppColors.cream,
                        valueColor: const AlwaysStoppedAnimation(
                          AppColors.pinkDeep,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '${entry.value}',
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
