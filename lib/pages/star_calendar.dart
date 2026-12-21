// star_calendar.dart
import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'star_diary.dart';
import 'anniversary_page.dart';
import 'package:alian_app_2_0/global.dart';

// 心情图标映射
const Map<String, String> moodIcons = {
  'happy': '😊',
  'sad': '😢',
  'calm': '😐',
  'excited': '🥳',
  'angry': '😠',
};

String _fmtDate(DateTime d) =>
    "${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

class StarCalendarPage extends StatefulWidget {
  const StarCalendarPage({super.key});

  @override
  State<StarCalendarPage> createState() => _StarCalendarPageState();
}

class _StarCalendarPageState extends State<StarCalendarPage> {
  late int currentYear;
  late int currentMonth;
  final DateTime today = DateTime.now();

  Map<String, String> diaryMap = {};
  int streak = 0;
  AnniversarySummary? anniversarySummary;

  // 数据变更总线：日记保存后立刻刷新图标/连续天数
  late final DataRefreshWatcher _dataWatcher;

  @override
  void initState() {
    super.initState();
    currentYear = today.year;
    currentMonth = today.month - 1;
    _loadData();
    _dataWatcher = DataRefreshWatcher(
      categories: const {'diary'},
      onRefresh: _loadData,
    )..attach();
  }

  @override
  void dispose() {
    _dataWatcher.detach();
    super.dispose();
  }

  Future<void> _loadData() async {
    await _loadDiaries();
    await _loadAnniversary();
    _calcStreak();
    if (mounted) setState(() {});
  }

  Future<void> _loadAnniversary() async {
    anniversarySummary = await loadAnniversarySummary();
  }

  // 计算连续写日记天数
  void _calcStreak() {
    streak = 0;
    if (diaryMap.isEmpty) return;
    final tod = _fmtDate(today);
    final yest = _fmtDate(today.subtract(const Duration(days: 1)));
    if (!diaryMap.containsKey(tod) && !diaryMap.containsKey(yest)) return;
    var cursor = DateTime.now();
    if (!diaryMap.containsKey(tod))
      cursor = cursor.subtract(const Duration(days: 1));
    while (diaryMap.containsKey(_fmtDate(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
  }

  Future<void> _loadDiaries() async {
    try {
      final data = await Supabase.instance.client
          .from(stardiary)
          .select('created_at, mood')
          .eq('user_id', currentUserId);

      diaryMap.clear();
      for (var item in data) {
        String date = item['created_at'].toString().split(
          'T',
        )[0]; // 把时间部分切掉，只留日期
        String mood = item['mood'] ?? 'happy';
        diaryMap[date] = mood;
      }
    } catch (e) {
      debugPrint('加载日记失败: $e');
    }
  }

  void _previousMonth() {
    setState(() {
      currentMonth--;
      if (currentMonth < 0) {
        currentMonth = 11;
        currentYear--;
      }
    });
    _loadData();
  }

  void _nextMonth() {
    setState(() {
      currentMonth++;
      if (currentMonth > 11) {
        currentMonth = 0;
        currentYear++;
      }
    });
    _loadData();
  }

  // 本月心情报告
  void _showMonthlyReport() {
    final monthMood = <String, int>{};
    final daysInMonth = DateTime(currentYear, currentMonth + 2, 0).day;
    for (int d = 1; d <= daysInMonth; d++) {
      final dateStr =
          '$currentYear-${(currentMonth + 1).toString().padLeft(2, '0')}-${d.toString().padLeft(2, '0')}';
      final mood = diaryMap[dateStr];
      if (mood != null) {
        monthMood[mood] = (monthMood[mood] ?? 0) + 1;
      }
    }
    final total = monthMood.values.fold<int>(0, (a, b) => a + b);

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          '$currentYear年${currentMonth + 1}月 心情报告',
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            color: AppColors.pinkDeep,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '本月写了 $total 篇日记',
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            if (monthMood.isEmpty)
              Text('这个月还没有心情记录哦~', style: TextStyle(color: AppColors.inkSoft))
            else
              ...moodIcons.entries.map((e) {
                final count = monthMood[e.key] ?? 0;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Text(e.value, style: const TextStyle(fontSize: 18)),
                      const SizedBox(width: 8),
                      Text(
                        e.key == 'happy'
                            ? '开心'
                            : e.key == 'sad'
                            ? '难过'
                            : e.key == 'calm'
                            ? '平静'
                            : e.key == 'excited'
                            ? '兴奋'
                            : '生气',
                        style: const TextStyle(fontSize: 14),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: total == 0 ? 0 : count / total,
                            minHeight: 10,
                            backgroundColor: AppColors.pinkLine,
                            valueColor: const AlwaysStoppedAnimation<Color>(
                              AppColors.pinkDeep,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      SizedBox(
                        width: 28,
                        child: Text(
                          '$count 天',
                          textAlign: TextAlign.right,
                          style: TextStyle(
                            fontSize: 13,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            if (total > 0) ...[
              const SizedBox(height: 12),
              Text(
                streak > 0 ? '📝 当前已连续写日记 $streak 天，继续保持！' : '坚持每天记录，累积专属回忆~',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: AppColors.pinkDeep),
              ),
            ],
          ],
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                '好的',
                style: TextStyle(color: AppColors.pinkDeep, fontSize: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDayCell(int day) {
    final dateStr =
        '$currentYear-${(currentMonth + 1).toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
    final festivalKey =
        '${(currentMonth + 1).toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
    final festivalName = festivals[festivalKey];

    bool isToday =
        currentYear == today.year &&
        currentMonth == today.month - 1 &&
        day == today.day;

    String? mood = diaryMap[dateStr];
    Widget? moodWidget;

    if (mood != null) {
      String icon = moodIcons[mood] ?? '❓';
      moodWidget = Positioned(
        bottom: 2,
        right: 2,
        child: Text(icon, style: const TextStyle(fontSize: 14)),
      );
    }

    return GestureDetector(
      onTap: () {
        // 👇 新增：禁止点击未来日期
        final selectedDate = DateTime.parse(dateStr);
        final todayDate = DateTime.now();
        final todayOnly = DateTime(
          todayDate.year,
          todayDate.month,
          todayDate.day,
        );

        if (selectedDate.isAfter(todayOnly)) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('❌ 不能写还没到的日期哦！')));
          return;
        }

        // 正常打开日记
        Navigator.push(
          context,
          MaterialPageRoute(builder: (_) => StarDiaryPage(date: dateStr)),
        ).then((_) => _loadData());
      },
      child: Container(
        decoration: BoxDecoration(
          color: isToday ? AppColors.pinkDeep : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: festivalName != null
              ? Border.all(color: AppColors.pinkDeep)
              : null,
          boxShadow: [
            BoxShadow(
              color: Color(0x12B07A8C),
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Stack(
          alignment: Alignment.center,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (festivalName != null)
                  Text(
                    festivalName,
                    style: TextStyle(
                      fontSize: 9,
                      color: isToday ? Colors.white : AppColors.pinkDeep,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                Text(
                  day.toString(),
                  style: TextStyle(
                    fontSize: 14,
                    color: isToday ? Colors.white : AppColors.ink,
                  ),
                ),
              ],
            ),
            if (moodWidget != null) moodWidget,
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final firstDay = DateTime(currentYear, currentMonth + 1, 1);
    final lastDay = DateTime(currentYear, currentMonth + 2, 0);
    final daysInMonth = lastDay.day;
    final startWeek = firstDay.weekday % 7;
    final sum = anniversarySummary;

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('星辰与我', style: TextStyle(color: AppColors.ink)),
        centerTitle: true,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.favorite_border, color: AppColors.ink),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const AnniversaryPage()),
              ).then((_) => _loadData());
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // 连续天数 + 相恋天数 横幅
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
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
              child: GestureDetector(
                onTap: () {
                  Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AnniversaryPage()),
                  ).then((_) => _loadData());
                },
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            streak > 0 ? '📝 连续写日记 $streak 天' : '📝 今天开始写第一篇吧',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.pinkDeep,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            streak > 0 ? '每天记录，攒下属于我们的回忆~' : '在日历上点亮每一天',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (sum != null && sum.loveDays > 0) ...[
                      const VerticalDivider(width: 20),
                      Text('❤️', style: const TextStyle(fontSize: 20)),
                      const SizedBox(width: 6),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '相恋 ${sum.loveDays} 天',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppColors.pinkDeep,
                            ),
                          ),
                          if (sum.upcoming.isNotEmpty)
                            Text(
                              '${sum.upcoming.first['icon']} ${sum.upcoming.first['days']}天后',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSoft,
                              ),
                            ),
                        ],
                      ),
                    ] else ...[
                      const SizedBox(width: 10),
                      Text(
                        '+ 添加纪念日',
                        style: TextStyle(
                          fontSize: 13,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                ElevatedButton(
                  onPressed: _previousMonth,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    '上月',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
                Text(
                  '$currentYear年${currentMonth + 1}月',
                  style: const TextStyle(
                    fontSize: 18,
                    color: AppColors.ink,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                ElevatedButton(
                  onPressed: _nextMonth,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                    elevation: 0,
                  ),
                  child: const Text(
                    '下月',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 15),
              child: GestureDetector(
                onTap: _showMonthlyReport,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 5,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.pinkDeep.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Text(
                    '📊 本月报告',
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.pinkDeep,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 15),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceAround,
              children: [
                Text('日', style: TextStyle(color: AppColors.inkSoft)),
                Text('一', style: TextStyle(color: AppColors.inkSoft)),
                Text('二', style: TextStyle(color: AppColors.inkSoft)),
                Text('三', style: TextStyle(color: AppColors.inkSoft)),
                Text('四', style: TextStyle(color: AppColors.inkSoft)),
                Text('五', style: TextStyle(color: AppColors.inkSoft)),
                Text('六', style: TextStyle(color: AppColors.inkSoft)),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 8),
              child: GridView.count(
                crossAxisCount: 7,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                // 核心修改：调整格子宽高比，让它变高，适配窗口
                childAspectRatio: 0.7,
                children: [
                  for (int i = 0; i < startWeek; i++) const SizedBox(),
                  for (int i = 1; i <= daysInMonth; i++) _buildDayCell(i),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
