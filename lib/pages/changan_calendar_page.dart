import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'changan_service.dart';

class ChanganCalendarPage extends StatefulWidget {
  const ChanganCalendarPage({super.key});

  @override
  State<ChanganCalendarPage> createState() => _ChanganCalendarPageState();
}

class _ChanganCalendarPageState extends State<ChanganCalendarPage> {
  List<ChanganTracker> _trackers = [];
  List<Map<String, dynamic>> _checkins = [];
  int _selIndex = 0;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final trackers = await loadChanganTrackers();
    if (!mounted) return;
    setState(() {
      _trackers = trackers;
      _loading = false;
    });
    if (trackers.isNotEmpty) await _loadCheckins(trackers[_selIndex].dbId!);
  }

  Future<void> _loadCheckins(int trackerId) async {
    final res = await loadChanganCheckins(trackerId: trackerId);
    if (!mounted) return;
    setState(() => _checkins = res);
  }

  void _changeMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
    });
  }

  void _selectTracker(int i) {
    setState(() => _selIndex = i);
    _loadCheckins(_trackers[i].dbId!);
  }

  String _fmt(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        title: const Text(
          '打卡日历',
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
                '还没有数值条，先去添加一条吧',
                style: TextStyle(color: AppColors.inkSoft, fontSize: 15),
              ),
            )
          : Column(
              children: [
                _buildTrackerChips(),
                const SizedBox(height: 8),
                _buildMonthHeader(),
                _buildWeekHeader(),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _buildGrid(),
                ),
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text(
                    '有颜色的格子 = 当天有签到记录（显示当天记录的数值）',
                    style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _buildTrackerChips() {
    return SizedBox(
      height: 48,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        itemCount: _trackers.length,
        itemBuilder: (c, i) {
          final t = _trackers[i];
          final sel = i == _selIndex;
          return GestureDetector(
            onTap: () => _selectTracker(i),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: sel ? t.color : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: t.color, width: 1.2),
              ),
              child: Row(
                children: [
                  Text(t.icon, style: const TextStyle(fontSize: 15)),
                  const SizedBox(width: 4),
                  Text(
                    t.name,
                    style: TextStyle(
                      fontSize: 14,
                      color: sel ? Colors.white : AppColors.ink,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildMonthHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_left, color: AppColors.pinkDeep),
            onPressed: () => _changeMonth(-1),
          ),
          Text(
            '${_month.year} 年 ${_month.month} 月',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          IconButton(
            icon: const Icon(Icons.chevron_right, color: AppColors.pinkDeep),
            onPressed: () => _changeMonth(1),
          ),
        ],
      ),
    );
  }

  Widget _buildWeekHeader() {
    const weeks = ['一', '二', '三', '四', '五', '六', '日'];
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: weeks
            .map(
              (w) => Expanded(
                child: Center(
                  child: Text(
                    w,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ),
              ),
            )
            .toList(),
      ),
    );
  }

  Widget _buildGrid() {
    final tracker = _trackers[_selIndex];
    final firstDay = DateTime(_month.year, _month.month, 1);
    final lastDay = DateTime(_month.year, _month.month + 1, 0);
    final firstWeekday = (firstDay.weekday - 1) % 7;

    final checkMap = <String, int>{};
    for (final c in _checkins) {
      checkMap[(c['check_date'] ?? '').toString()] =
          ((c['value'] as num?)?.toInt()) ?? 0;
    }

    final now = DateTime.now();
    final cells = <Widget>[
      ...List.generate(firstWeekday, (i) => const SizedBox()),
    ];
    for (int d = 1; d <= lastDay.day; d++) {
      final dateStr = _fmt(DateTime(_month.year, _month.month, d));
      final hasCheck = checkMap.containsKey(dateStr);
      final value = checkMap[dateStr];
      final isToday =
          _month.year == now.year && _month.month == now.month && d == now.day;
      cells.add(
        GestureDetector(
          onTap: () {
            if (hasCheck) {
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(
                    content: Text(
                      '${_month.month}/$d  ${tracker.name}: $value',
                    ),
                    duration: const Duration(seconds: 2),
                    behavior: SnackBarBehavior.floating,
                  ),
                );
            }
          },
          child: Container(
            margin: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              color: hasCheck
                  ? tracker.color.withOpacity(
                      0.75 * (value ?? 0) / tracker.maxValue + 0.25,
                    )
                  : Colors.white,
              border: Border.all(
                color: isToday ? AppColors.pinkDeep : Colors.grey.shade200,
              ),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '$d',
                  style: TextStyle(
                    color: hasCheck
                        ? Colors.white
                        : (isToday ? AppColors.pinkDeep : AppColors.ink),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                if (hasCheck)
                  Text(
                    '$value',
                    style: const TextStyle(color: Colors.white, fontSize: 9),
                  ),
              ],
            ),
          ),
        ),
      );
    }

    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 7,
      childAspectRatio: 1.1,
      children: cells,
    );
  }
}
