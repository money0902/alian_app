import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';

// 专注成就徽章定义
const List<Map<String, dynamic>> focusBadgeDefs = [
  {
    'key': 'tomato_1',
    'type': 'count',
    'target': 1,
    'title': '初体验',
    'icon': '🍅',
    'desc': '完成第一个番茄钟',
  },
  {
    'key': 'tomato_10',
    'type': 'count',
    'target': 10,
    'title': '番茄新星',
    'icon': '🎯',
    'desc': '累计完成 10 个番茄钟',
  },
  {
    'key': 'tomato_50',
    'type': 'count',
    'target': 50,
    'title': '专注达人',
    'icon': '⏱️',
    'desc': '累计完成 50 个番茄钟',
  },
  {
    'key': 'tomato_100',
    'type': 'count',
    'target': 100,
    'title': '专注王者',
    'icon': '👑',
    'desc': '累计完成 100 个番茄钟',
  },
  {
    'key': 'minute_300',
    'type': 'minute',
    'target': 300,
    'title': '时光积累',
    'icon': '⏰',
    'desc': '累计专注 300 分钟',
  },
  {
    'key': 'minute_1000',
    'type': 'minute',
    'target': 1000,
    'title': '专注大师',
    'icon': '💎',
    'desc': '累计专注 1000 分钟',
  },
];

/// 专注统计 / 成就页
class FocusStatsPage extends StatefulWidget {
  const FocusStatsPage({super.key});

  @override
  State<FocusStatsPage> createState() => _FocusStatsPageState();
}

class _FocusStatsPageState extends State<FocusStatsPage> {
  String _period = 'week'; // day / week / month
  List<Map<String, dynamic>> _records = [];
  Set<String> _unlockedBadges = {};
  List<String> _newlyUnlocked = [];
  bool _loading = true;

  final Color primaryPink = AppColors.pinkDeep;
  final Color lightPink = AppColors.cream;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = currentUserId;
    Set<String> unlocked = {};
    if (uid.isNotEmpty) {
      try {
        final data = await Supabase.instance.client
            .from(tomatorecords)
            .select()
            .eq('user_id', uid)
            .eq('completed', true);
        final records = List<Map<String, dynamic>>.from(data);
        _records = records;

        // 计算统计
        var count = 0;
        var minutes = 0;
        for (final r in records) {
          count++;
          minutes += (r['duration'] ?? 0) as int;
        }

        // 自动解锁达标徽章
        for (final b in focusBadgeDefs) {
          final target = b['target'] as int;
          final reached = b['type'] == 'count'
              ? count >= target
              : minutes >= target;
          if (reached) {
            unlocked.add(b['key']);
            final check = await Supabase.instance.client
                .from(focusAchievements)
                .select('id')
                .eq('user_id', uid)
                .eq('badge_key', b['key'])
                .maybeSingle();
            if (check == null) {
              try {
                await Supabase.instance.client.from(focusAchievements).insert({
                  "user_id": uid,
                  "badge_key": b['key'],
                });
                _newlyUnlocked.add(b['key']);
              } catch (_) {}
            }
          }
        }
      } catch (e) {
        debugPrint("加载专注统计失败: $e");
      }
    }
    if (mounted) {
      setState(() {
        _unlockedBadges = unlocked;
        _loading = false;
      });
      if (_newlyUnlocked.isNotEmpty) {
        final newBadges = focusBadgeDefs
            .where((b) => _newlyUnlocked.contains(b['key']))
            .toList();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              backgroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text(
                '🎉 成就解锁！',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: AppColors.pinkDeep,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: newBadges
                    .map(
                      (b) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Text(
                              "${b['icon']} ${b['title']}",
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              b['desc'],
                              textAlign: TextAlign.center,
                              style: TextStyle(color: AppColors.inkSoft),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
              ),
              actions: [
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text(
                      '太棒了！',
                      style: TextStyle(color: AppColors.pinkDeep, fontSize: 16),
                    ),
                  ),
                ),
              ],
            ),
          );
        });
      }
    }
  }

  DateTime _startOfPeriodDay() {
    // 近7天（含今天）
    final now = DateTime.now();
    return DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(const Duration(days: 6));
  }

  DateTime _startOfPeriodWeek() {
    final now = DateTime.now();
    final todayOnly = DateTime(now.year, now.month, now.day);
    // 近4周，从本周一往前3周
    final thisMonday = todayOnly.subtract(
      Duration(days: todayOnly.weekday - 1),
    );
    return thisMonday.subtract(const Duration(days: 21));
  }

  DateTime _startOfPeriodMonth() {
    final now = DateTime.now();
    return DateTime(now.year, now.month - 5, 1);
  }

  List<Map<String, dynamic>> _buildBars() {
    final List<Map<String, dynamic>> bars = [];
    final now = DateTime.now();

    int label(Map<String, dynamic> key) {
      // 聚合函数
      int minutesIn = 0;
      for (final r in _records) {
        final createdAt = DateTime.tryParse((r['created_at'] ?? '').toString());
        final local = createdAt?.toLocal();
        if (local == null) continue;
        final planned = (r['duration'] ?? 0) as int;
        if (_period == 'day') {
          final d = DateTime(local.year, local.month, local.day);
          final k = DateTime(key['y'], key['m'], key['d']);
          if (d == k) minutesIn += planned;
        } else if (_period == 'week') {
          final monday = DateTime(
            local.year,
            local.month,
            local.day,
          ).subtract(Duration(days: local.weekday - 1));
          if (monday.year == key['y'] &&
              monday.month == key['m'] &&
              monday.day == key['d']) {
            minutesIn += planned;
          }
        } else {
          if (local.year == key['y'] && local.month == key['m'])
            minutesIn += planned;
        }
      }
      return minutesIn;
    }

    if (_period == 'day') {
      for (int i = 0; i < 7; i++) {
        final d = _startOfPeriodDay().add(Duration(days: i));
        bars.add({
          'label': i == 6 ? '今天' : '${d.month}/${d.day}',
          'value': label({'y': d.year, 'm': d.month, 'd': d.day}),
        });
      }
    } else if (_period == 'week') {
      for (int i = 0; i < 4; i++) {
        final d = _startOfPeriodWeek().add(Duration(days: i * 7));
        bars.add({
          'label': i == 3 ? '本周' : '${d.month}/${d.day}周',
          'value': label({'y': d.year, 'm': d.month, 'd': d.day}),
        });
      }
    } else {
      for (int i = 0; i < 6; i++) {
        final d = DateTime(
          _startOfPeriodMonth().year,
          _startOfPeriodMonth().month + i,
          1,
        );
        bars.add({
          'label': i == 5 ? '本月' : '${d.month}月',
          'value': label({'y': d.year, 'm': d.month}),
        });
      }
    }
    return bars;
  }

  int get _totalCount => _records.length;
  int get _totalMinutes =>
      _records.fold<int>(0, (a, b) => a + ((b['duration'] ?? 0) as int));

  @override
  Widget build(BuildContext context) {
    final bars = _buildBars();
    final maxVal = bars.fold<int>(
      0,
      (a, b) => (b['value'] as int) > a ? b['value'] as int : a,
    );

    return Scaffold(
      backgroundColor: lightPink,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('专注统计', style: TextStyle(color: AppColors.ink)),
        centerTitle: true,
        elevation: 0,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 汇总卡
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x12B07A8C),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _summaryCell('🍅', '$_totalCount', '番茄数'),
                        ),
                        Expanded(
                          child: _summaryCell('⏱️', '$_totalMinutes', '专注分钟'),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 周期切换
                  Row(
                    children: [
                      _periodChip('day', '日'),
                      const SizedBox(width: 8),
                      _periodChip('week', '周'),
                      const SizedBox(width: 8),
                      _periodChip('month', '月'),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // 柱状图卡片
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      boxShadow: [
                        BoxShadow(
                          color: Color(0x12B07A8C),
                          blurRadius: 8,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _period == 'day'
                              ? '最近 7 天专注时长'
                              : _period == 'week'
                              ? '最近 4 周专注时长'
                              : '最近 6 个月专注时长',
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 16),
                        SizedBox(
                          height: 110,
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: bars.map((b) {
                              final v = b['value'] as int;
                              final h = maxVal == 0
                                  ? 0.0
                                  : (v / maxVal) * 100.0;
                              return Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    if (v > 0)
                                      Text(
                                        '$v',
                                        style: const TextStyle(
                                          fontSize: 10,
                                          color: AppColors.pinkDeep,
                                        ),
                                      ),
                                    const SizedBox(height: 4),
                                    Container(
                                      height: h,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: v > 0
                                            ? AppColors.pinkDeep
                                            : AppColors.pinkLine,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: bars
                              .map(
                                (b) => Expanded(
                                  child: Text(
                                    b['label'],
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 10,
                                      color: AppColors.inkSoft,
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 成就徽章
                  const Text(
                    '专注成就',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: focusBadgeDefs.map((b) {
                      final unlocked = _unlockedBadges.contains(b['key']);
                      return GestureDetector(
                        onTap: () => _onBadgeTap(b, unlocked),
                        child: Container(
                          width: (MediaQuery.of(context).size.width - 42) / 3,
                          padding: const EdgeInsets.symmetric(
                            vertical: 14,
                            horizontal: 8,
                          ),
                          decoration: BoxDecoration(
                            color: unlocked
                                ? const Color(0xFFFFF3E0)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(AppRadius.md),
                            border: Border.all(
                              color: unlocked
                                  ? const Color(0xFFFFB74D)
                                  : Color(0x14B07A8C),
                            ),
                          ),
                          child: Column(
                            children: [
                              Opacity(
                                opacity: unlocked ? 1 : 0.35,
                                child: Text(
                                  b['icon'],
                                  style: const TextStyle(fontSize: 26),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                b['title'],
                                style: TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: unlocked
                                      ? const Color(0xFFE65100)
                                      : AppColors.inkSoft,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _summaryCell(String emoji, String value, String label) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('$emoji ', style: const TextStyle(fontSize: 18)),
            Text(
              value,
              style: const TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w700,
                color: AppColors.pinkDeep,
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(label, style: TextStyle(fontSize: 13, color: AppColors.inkSoft)),
      ],
    );
  }

  Widget _periodChip(String value, String label) {
    final selected = _period == value;
    return GestureDetector(
      onTap: () => setState(() => _period = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? primaryPink : Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
          boxShadow: [
            BoxShadow(
              color: Color(0x12B07A8C),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? Colors.white : AppColors.inkSoft,
            fontWeight: FontWeight.w600,
            fontSize: 14,
          ),
        ),
      ),
    );
  }

  void _onBadgeTap(Map<String, dynamic> b, bool unlocked) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          b['icon'],
          textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 36),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              b['title'],
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              unlocked ? '已解锁成就：${b['desc']} 🌟' : '达成条件：${b['desc']}',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.inkSoft, height: 1.4),
            ),
          ],
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                '知道了',
                style: TextStyle(color: AppColors.pinkDeep, fontSize: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
