import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/character_life_engine.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'dart:async';

// 纪念日图标候选
const List<String> anniversaryIcons = [
  '❤️',
  '💍',
  '🎂',
  '🎈',
  '💐',
  '🌹',
  '✈️',
  '🏠',
  '🌟',
  '☕',
  '👶',
  '🐶',
  '🎓',
  '💼',
  '🚗',
  '🏖️',
];

/// 纪念日摘要（供日历页横幅使用）
class AnniversarySummary {
  final int loveDays; // 相恋天数
  final List<Map<String, dynamic>> upcoming; // 即将到来的纪念日
  const AnniversarySummary({required this.loveDays, required this.upcoming});
}

String _fmtDate(DateTime d) =>
    "${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

/// 计算某个纪念日的展示信息
Map<String, dynamic> describeAnniversary(Map<String, dynamic> item) {
  final title = item['title'] ?? '纪念日';
  final icon = item['icon'] ?? '❤️';
  final dateStr = (item['date'] ?? '').toString();
  final repeatYearly = item['repeat_yearly'] == true;
  final date = DateTime.tryParse(dateStr);
  final today = DateTime.now();
  final todayOnly = DateTime(today.year, today.month, today.day);

  if (date == null) {
    return {'title': title, 'icon': icon, 'days': 0, 'kind': 'note'};
  }

  if (repeatYearly) {
    // 每年一次：计算下次到来的日期，显示倒计时
    var next = DateTime(todayOnly.year, date.month, date.day);
    if (next.isBefore(todayOnly)) {
      next = DateTime(todayOnly.year + 1, date.month, date.day);
    }
    final days = next.difference(todayOnly).inDays;
    // 当天生日 → 今天
    if (days == 0) {
      return {'title': title, 'icon': icon, 'days': 0, 'kind': 'today'};
    }
    return {'title': title, 'icon': icon, 'days': days, 'kind': 'countdown'};
  }

  if (!date.isAfter(todayOnly)) {
    // 已发生 → 相恋天数
    final days = todayOnly.difference(date).inDays + 1;
    return {'title': title, 'icon': icon, 'days': days, 'kind': 'since'};
  }
  // 未来日期 → 倒计时
  final days = date.difference(todayOnly).inDays;
  return {'title': title, 'icon': icon, 'days': days, 'kind': 'countdown'};
}

/// 加载纪念日摘要：相恋天数 = 最早一个纪念日至今的天数
Future<AnniversarySummary> loadAnniversarySummary() async {
  final uid = currentUserId;
  if (uid.isEmpty) return const AnniversarySummary(loveDays: 0, upcoming: []);
  try {
    final data = await Supabase.instance.client
        .from(anniversaries)
        .select()
        .eq('user_id', uid)
        .order('date', ascending: true);

    DateTime? earliest;
    final upcoming = <Map<String, dynamic>>[];
    for (final item in data) {
      final dateStr = (item['date'] ?? '').toString();
      final d = DateTime.tryParse(dateStr);
      if (d != null) {
        if (earliest == null || d.isBefore(earliest)) earliest = d;
      }
      final desc = describeAnniversary(item);
      if (desc['kind'] == 'countdown' || desc['kind'] == 'today') {
        upcoming.add(desc);
      }
    }
    upcoming.sort((a, b) => (a['days'] as int).compareTo(b['days'] as int));
    final todayOnly = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    var loveDays = 0;
    if (earliest != null && !earliest.isAfter(todayOnly)) {
      loveDays = todayOnly.difference(earliest).inDays + 1;
    }
    return AnniversarySummary(
      loveDays: loveDays,
      upcoming: upcoming.take(2).toList(),
    );
  } catch (e) {
    debugPrint("加载纪念日摘要失败: $e");
    return const AnniversarySummary(loveDays: 0, upcoming: []);
  }
}

class AnniversaryPage extends StatefulWidget {
  const AnniversaryPage({super.key});

  @override
  State<AnniversaryPage> createState() => _AnniversaryPageState();
}

class _AnniversaryPageState extends State<AnniversaryPage> {
  List<Map<String, dynamic>> _list = [];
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
    if (uid.isEmpty) {
      setState(() {
        _loading = false;
        _list = [];
      });
      return;
    }
    try {
      final data = await Supabase.instance.client
          .from(anniversaries)
          .select()
          .eq('user_id', uid)
          .order('date', ascending: true);
      if (mounted) {
        setState(() {
          _list = List<Map<String, dynamic>>.from(data);
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint("加载纪念日失败: $e");
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _addAnniversary() async {
    final titleController = TextEditingController();
    String selectedIcon = anniversaryIcons.first;
    DateTime? selectedDate;
    bool repeatYearly = false;

    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          backgroundColor: Colors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Text(
            "添加纪念日",
            textAlign: TextAlign.center,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.pinkDeep,
            ),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: titleController,
                  decoration: const InputDecoration(
                    hintText: "纪念日名称（如：在一起的 day）",
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  "选择图标",
                  style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: anniversaryIcons
                      .map(
                        (e) => GestureDetector(
                          onTap: () => setDialogState(() => selectedIcon = e),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: selectedIcon == e
                                  ? AppColors.pinkDeep.withOpacity(0.15)
                                  : Color(0x14B07A8C),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                color: selectedIcon == e
                                    ? AppColors.pinkDeep
                                    : Colors.transparent,
                              ),
                            ),
                            child: Text(
                              e,
                              style: const TextStyle(fontSize: 18),
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
                const SizedBox(height: 12),
                GestureDetector(
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: now,
                      firstDate: DateTime(now.year - 50),
                      lastDate: DateTime(now.year + 10),
                      builder: (context, child) => Theme(
                        data: Theme.of(context).copyWith(
                          colorScheme: const ColorScheme.light(
                            primary: AppColors.pinkDeep,
                          ),
                        ),
                        child: child!,
                      ),
                    );
                    if (picked != null) {
                      setDialogState(() => selectedDate = picked);
                    }
                  },
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 14,
                    ),
                    decoration: BoxDecoration(
                      border: Border.all(color: AppColors.pinkLine),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      selectedDate == null
                          ? "选择日期"
                          : "${selectedDate!.year}年${selectedDate!.month}月${selectedDate!.day}日",
                      style: TextStyle(
                        color: selectedDate == null
                            ? AppColors.inkSoft
                            : AppColors.ink,
                        fontSize: 15,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        "每年重复（生日/周年日）",
                        style: TextStyle(
                          fontSize: 14,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ),
                    Switch(
                      value: repeatYearly,
                      activeColor: AppColors.pinkDeep,
                      onChanged: (v) => setDialogState(() => repeatYearly = v),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text(
                "取消",
                style: TextStyle(color: AppColors.inkSoft),
              ),
            ),
            TextButton(
              onPressed: () {
                if (titleController.text.trim().isEmpty ||
                    selectedDate == null) {
                  ScaffoldMessenger.of(
                    ctx,
                  ).showSnackBar(const SnackBar(content: Text("请填写名称并选择日期！")));
                  return;
                }
                Navigator.pop(ctx, true);
              },
              child: const Text(
                "保存",
                style: TextStyle(color: AppColors.pinkDeep),
              ),
            ),
          ],
        ),
      ),
    );

    if (result != true) {
      titleController.dispose();
      return;
    }

    final title = titleController.text.trim();
    final dateText = _fmtDate(selectedDate!);
    try {
      await Supabase.instance.client.from(anniversaries).insert({
        "user_id": currentUserId,
        "title": title,
        "icon": selectedIcon,
        "date": dateText,
        "repeat_yearly": repeatYearly,
      });
      ActivitySnapshotService.instance.invalidate();
      unawaited(onAnniversaryCreated(title: title, date: dateText));
      await _load();
    } catch (e) {
      debugPrint("添加纪念日失败: $e");
    } finally {
      titleController.dispose();
    }
  }

  Future<void> _deleteAnniversary(dynamic id) async {
    try {
      await Supabase.instance.client
          .from(anniversaries)
          .delete()
          .eq('id', id)
          .eq('user_id', currentUserId);
      await _load();
    } catch (e) {
      debugPrint("删除纪念日失败: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: lightPink,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('纪念日', style: TextStyle(color: AppColors.ink)),
        centerTitle: true,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.add, color: AppColors.ink),
            onPressed: _addAnniversary,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _list.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('🕊️', style: TextStyle(fontSize: 56)),
                  const SizedBox(height: 12),
                  Text(
                    '还没有纪念日\n点击右上角 + 添加第一个吧',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.inkSoft, height: 1.5),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _list.length,
              itemBuilder: (context, index) {
                final item = _list[index];
                final desc = describeAnniversary(item);
                String statusText;
                switch (desc['kind']) {
                  case 'today':
                    statusText = '🎉 就是今天！';
                    break;
                  case 'countdown':
                    statusText = '还可倒计时 ${desc['days']} 天';
                    break;
                  default:
                    statusText = '已经相恋 ${desc['days']} 天';
                }
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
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
                      Text(
                        desc['icon'] ?? '❤️',
                        style: const TextStyle(fontSize: 30),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              (item['title'] ?? '纪念日').toString(),
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              item['date']?.toString() ?? '',
                              style: TextStyle(
                                fontSize: 13,
                                color: AppColors.inkSoft,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              statusText,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: AppColors.pinkDeep,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: AppColors.inkSoft,
                        ),
                        onPressed: () => _deleteAnniversary(item['id']),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
