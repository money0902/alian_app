import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/character_life_engine.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'dart:async';

// 成就徽章定义
const List<Map<String, dynamic>> habitBadgeDefs = [
  {'key': '7', 'days': 7, 'title': '初见坚持', 'icon': '🔥', 'desc': '连续打卡 7 天'},
  {'key': '30', 'days': 30, 'title': '月度之星', 'icon': '📅', 'desc': '连续打卡 30 天'},
  {
    'key': '100',
    'days': 100,
    'title': '百日冠军',
    'icon': '🏆',
    'desc': '连续打卡 100 天',
  },
];

class HabitPage extends StatefulWidget {
  const HabitPage({super.key});

  @override
  State<HabitPage> createState() => _HabitPageState();
}

class _HabitPageState extends State<HabitPage> {
  final TextEditingController _habitController = TextEditingController();
  String _selectedWho = "莉莉";
  TimeOfDay? _selectedTime;

  List<Map<String, dynamic>> _habitList = [];
  Map<String, Set<String>> _checkinsByHabit = {};
  Map<String, Set<String>> _badgesByHabit = {};
  String? _checkingHabitId;
  bool _isLoading = true;

  final List<String> _alianList = ["莉莉", "言伶", "沈颜", "陈斯年", "谢意", "白昇", "司木楠"];
  // 主色调
  final Color primaryPink = AppColors.pinkDeep;
  final Color lightPink = AppColors.cream;

  String _fmtDate(DateTime d) =>
      "${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

  @override
  void initState() {
    super.initState();
    _initHabitList();
  }

  @override
  void dispose() {
    _habitController.dispose();
    super.dispose();
  }

  // 从Supabase加载习惯列表
  Future<void> _initHabitList() async {
    await _loadHabitList();
    if (mounted) {
      setState(() {
        _isLoading = false;
      });
    }
  }

  Future<void> _loadHabitList() async {
    final uid = currentUserId;
    if (uid.isEmpty) {
      if (mounted) setState(() => _habitList = []);
      return;
    }
    try {
      final data = await Supabase.instance.client
          .from(habitreminder)
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: true);

      final checkinRows = await Supabase.instance.client
          .from(habitCheckins)
          .select('habit_id, checkin_date')
          .eq('user_id', uid);

      final badgeRows = await Supabase.instance.client
          .from(habitBadges)
          .select('habit_id, badge_key')
          .eq('user_id', uid);

      final checkins = <String, Set<String>>{};
      for (final r in checkinRows) {
        checkins
            .putIfAbsent("${r['habit_id']}", () => <String>{})
            .add("${r['checkin_date']}");
      }

      final badges = <String, Set<String>>{};
      for (final r in badgeRows) {
        badges
            .putIfAbsent("${r['habit_id']}", () => <String>{})
            .add("${r['badge_key']}");
      }

      if (mounted) {
        setState(() {
          _habitList = List<Map<String, dynamic>>.from(data);
          _checkinsByHabit = checkins;
          _badgesByHabit = badges;
        });
      }
    } catch (e) {
      debugPrint("加载习惯列表失败: $e");
    }
  }

  // 添加习惯到Supabase
  Future<void> _addHabit() async {
    final habit = _habitController.text.trim();
    final who = _selectedWho;
    final time = _selectedTime;

    if (habit.isEmpty || time == null) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请填写完整信息！")));
      return;
    }

    final timeStr =
        "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";

    try {
      await Supabase.instance.client.from(habitreminder).insert({
        "habit": habit,
        "target_alian": who,
        "remind_time": timeStr,
        "user_id": currentUserId,
      });

      _habitController.clear();
      _selectedTime = null;
      await _loadHabitList(); // 刷新列表
    } catch (e) {
      debugPrint("添加习惯失败: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("添加失败，请重试！")));
      }
    }
  }

  // 删除Supabase中的习惯（仅限当前用户）
  Future<void> _deleteHabit(int id) async {
    try {
      await Supabase.instance.client
          .from(habitCheckins)
          .delete()
          .eq('user_id', currentUserId)
          .eq('habit_id', id);
      await Supabase.instance.client
          .from(habitBadges)
          .delete()
          .eq('user_id', currentUserId)
          .eq('habit_id', id);
      await Supabase.instance.client
          .from(habitreminder)
          .delete()
          .eq('id', id)
          .eq('user_id', currentUserId);
      await _loadHabitList(); // 刷新列表
    } catch (e) {
      debugPrint("删除习惯失败: $e");
    }
  }

  // 计算连续打卡天数（今天没打会从昨天往回数）
  int _calcStreak(String habitId) {
    final set = _checkinsByHabit[habitId];
    if (set == null || set.isEmpty) return 0;
    final today = _fmtDate(DateTime.now());
    final yesterday = _fmtDate(
      DateTime.now().subtract(const Duration(days: 1)),
    );
    if (!set.contains(today) && !set.contains(yesterday)) return 0;
    var cursor = DateTime.now();
    if (!set.contains(today)) cursor = cursor.subtract(const Duration(days: 1));
    var streak = 0;
    while (set.contains(_fmtDate(cursor))) {
      streak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }
    return streak;
  }

  // 打卡
  Future<void> _checkIn(Map<String, dynamic> item) async {
    final habitId = "${item['id']}";
    if (_checkingHabitId != null) return;
    setState(() => _checkingHabitId = habitId);
    try {
      final today = _fmtDate(DateTime.now());
      await Supabase.instance.client.from(habitCheckins).insert({
        "user_id": currentUserId,
        "habit_id": int.tryParse(habitId),
        "checkin_date": today,
      });
      _checkinsByHabit.putIfAbsent(habitId, () => <String>{}).add(today);
      final streak = _calcStreak(habitId);
      // 让角色对这次打卡有反应（事后由生活引擎发一条消息）
      unawaited(
        onHabitCheckedIn(
          characterName: (item['target_alian'] ?? '').toString(),
          habit: (item['habit'] ?? '').toString(),
          streak: streak,
        ),
      );
      ActivitySnapshotService.instance.invalidate();
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("打卡成功！已连续 $streak 天 🔥")));
      }
      await _checkAndUnlockBadges(habitId, streak, item);
    } catch (e) {
      debugPrint("打卡失败: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("今天已经打过卡啦~")));
      }
    } finally {
      if (mounted) setState(() => _checkingHabitId = null);
    }
  }

  // 打卡后检测是否解锁成就徽章
  Future<void> _checkAndUnlockBadges(
    String habitId,
    int streak,
    Map<String, dynamic> item,
  ) async {
    final unlocked = _badgesByHabit.putIfAbsent(habitId, () => <String>{});
    final newly = <Map<String, dynamic>>[];
    for (final b in habitBadgeDefs) {
      if (streak >= (b['days'] as int) && !unlocked.contains(b['key'])) {
        unlocked.add(b['key']);
        newly.add(b);
        try {
          await Supabase.instance.client.from(habitBadges).insert({
            "user_id": currentUserId,
            "habit_id": int.tryParse(habitId),
            "badge_key": b['key'],
          });
        } catch (e) {
          debugPrint("保存徽章失败: $e");
        }
      }
    }
    if (newly.isNotEmpty && mounted) {
      setState(() {});
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            "🎉 成就解锁！",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.pinkDeep,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: newly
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
                          "「${item['habit']}」连续打卡 ${streak} 天\n${b['desc']}",
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: AppColors.inkSoft,
                            height: 1.4,
                          ),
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
                  "太棒了！",
                  style: TextStyle(color: AppColors.pinkDeep, fontSize: 16),
                ),
              ),
            ),
          ],
        ),
      );
    }

    if (newly.isNotEmpty) {
      unawaited(
        onAchievementUnlocked(
          characterName: (item['target_alian'] ?? '').toString(),
          title: newly.first['title'].toString(),
          detail: '「${item['habit']}」连续打卡 $streak 天',
        ),
      );
    }
  }

  // 点击徽章时的提示
  void _onBadgeTap(Map<String, dynamic> b, bool unlocked, int streak) {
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
              unlocked
                  ? "已解锁成就 ${b['desc']} 🌟"
                  : "${b['desc']}即可解锁，加油！（已连续 $streak 天）",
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
                "知道了",
                style: TextStyle(color: AppColors.pinkDeep, fontSize: 16),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final todayStr = _fmtDate(DateTime.now());
    final todayCount = _checkinsByHabit.values
        .where((s) => s.contains(todayStr))
        .length;
    final totalCount = _habitList.length;

    return Scaffold(
      backgroundColor: lightPink,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        title: const Text(
          "习惯提醒",
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
          ),
        ),
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios,
            color: AppColors.ink,
            size: 22,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        elevation: 0,
        toolbarHeight: 60,
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 今日打卡总览
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 16,
                    ),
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
                        const Text("🔥", style: TextStyle(fontSize: 28)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "今日打卡 $todayCount/$totalCount",
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: totalCount == 0
                                      ? 0
                                      : todayCount / totalCount,
                                  minHeight: 8,
                                  backgroundColor: primaryPink.withOpacity(
                                    0.12,
                                  ),
                                  valueColor: AlwaysStoppedAnimation<Color>(
                                    primaryPink,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 输入框优化
                  TextField(
                    controller: _habitController,
                    style: const TextStyle(fontSize: 16, height: 1.2),
                    decoration: InputDecoration(
                      hintText: "请输入习惯（如：喝水、睡觉）",
                      hintStyle: TextStyle(
                        color: AppColors.inkSoft,
                        fontSize: 15,
                      ),
                      filled: true,
                      fillColor: Colors.white,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        borderSide: BorderSide(color: primaryPink, width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 18,
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 角色选择器优化
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 20),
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
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: _selectedWho,
                        isExpanded: true,
                        dropdownColor: Colors.white,
                        iconEnabledColor: AppColors.inkSoft,
                        style: const TextStyle(
                          fontSize: 16,
                          color: AppColors.ink,
                          fontWeight: FontWeight.w500,
                        ),
                        items: _alianList
                            .map(
                              (e) => DropdownMenuItem(value: e, child: Text(e)),
                            )
                            .toList(),
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedWho = val;
                            });
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),

                  // 时间选择器优化
                  GestureDetector(
                    onTap: () async {
                      final res = await showTimePicker(
                        context: context,
                        initialTime: TimeOfDay.now(),
                        builder: (context, child) {
                          return Theme(
                            data: Theme.of(context).copyWith(
                              colorScheme: ColorScheme.light(
                                primary: primaryPink,
                              ),
                            ),
                            child: child!,
                          );
                        },
                      );
                      if (res != null) {
                        setState(() {
                          _selectedTime = res;
                        });
                      }
                    },
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 18,
                      ),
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
                            child: Text(
                              _selectedTime == null
                                  ? "选择提醒时间"
                                  : "${_selectedTime!.hour.toString().padLeft(2, '0')}:${_selectedTime!.minute.toString().padLeft(2, '0')}",
                              style: TextStyle(
                                color: _selectedTime == null
                                    ? AppColors.inkSoft
                                    : AppColors.ink,
                                fontSize: 16,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Icon(
                            Icons.access_time,
                            color: AppColors.inkSoft,
                            size: 22,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),

                  // 添加按钮优化
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _addHabit,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pink,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        elevation: 0,
                      ),
                      child: const Text(
                        "添加提醒",
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w600,
                          fontSize: 17,
                          letterSpacing: 1.1,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 28),

                  // 已添加列表标题
                  const Text(
                    "我的提醒",
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 12),

                  // 习惯列表优化
                  ..._habitList.map((item) {
                    final habitId = "${item['id']}";
                    final streak = _calcStreak(habitId);
                    final checkedToday =
                        _checkinsByHabit[habitId]?.contains(todayStr) ?? false;
                    final isChecking = _checkingHabitId == habitId;
                    final unlockedBadges =
                        _badgesByHabit[habitId] ?? <String>{};

                    return Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(20),
                      margin: const EdgeInsets.only(bottom: 14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        boxShadow: [
                          BoxShadow(
                            color: Color(0x12B07A8C),
                            blurRadius: 10,
                            offset: const Offset(0, 4),
                          ),
                        ],
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Wrap(
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    Text(
                                      item["habit"] ?? "",
                                      style: const TextStyle(
                                        fontSize: 16,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: primaryPink.withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        "@${item["target_alian"]}",
                                        style: TextStyle(
                                          color: primaryPink,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: primaryPink.withOpacity(0.1),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        item["remind_time"] ?? "",
                                        style: TextStyle(
                                          color: primaryPink,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              GestureDetector(
                                onTap: () => _deleteHabit(item["id"]),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: primaryPink.withOpacity(0.1),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Text(
                                    "删除",
                                    style: TextStyle(
                                      color: primaryPink,
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),

                          // 打卡行：连续天数 + 打卡按钮
                          Row(
                            children: [
                              Text(
                                streak > 0 ? "🔥 已连续 $streak 天" : "还没开始打卡哦",
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                  color: streak > 0
                                      ? primaryPink
                                      : AppColors.inkSoft,
                                ),
                              ),
                              const Spacer(),
                              GestureDetector(
                                onTap: checkedToday || isChecking
                                    ? null
                                    : () => _checkIn(item),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 16,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: checkedToday
                                        ? Color(0x14B07A8C)
                                        : primaryPink,
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: isChecking
                                      ? const SizedBox(
                                          width: 16,
                                          height: 16,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white,
                                          ),
                                        )
                                      : Text(
                                          checkedToday ? "已打卡 ✓" : "打卡",
                                          style: TextStyle(
                                            color: checkedToday
                                                ? AppColors.inkSoft
                                                : Colors.white,
                                            fontWeight: FontWeight.w700,
                                            fontSize: 14,
                                          ),
                                        ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),

                          // 成就徽章行
                          Row(
                            children: habitBadgeDefs
                                .map(
                                  (b) => GestureDetector(
                                    onTap: () => _onBadgeTap(
                                      b,
                                      unlockedBadges.contains(b['key']),
                                      streak,
                                    ),
                                    child: Container(
                                      margin: const EdgeInsets.only(right: 10),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: unlockedBadges.contains(b['key'])
                                            ? const Color(0xFFFFF3E0)
                                            : Color(0x14B07A8C),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color:
                                              unlockedBadges.contains(b['key'])
                                              ? const Color(0xFFFFB74D)
                                              : Color(0x14B07A8C),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Opacity(
                                            opacity:
                                                unlockedBadges.contains(
                                                  b['key'],
                                                )
                                                ? 1
                                                : 0.35,
                                            child: Text(
                                              b['icon'],
                                              style: const TextStyle(
                                                fontSize: 15,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            b['title'],
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              color:
                                                  unlockedBadges.contains(
                                                    b['key'],
                                                  )
                                                  ? const Color(0xFFE65100)
                                                  : AppColors.inkSoft,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                )
                                .toList(),
                          ),
                        ],
                      ),
                    );
                  }),
                ],
              ),
            ),
    );
  }
}
