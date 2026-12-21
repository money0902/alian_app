import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'dart:async';
import 'dart:math';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:alian_app_2_0/global.dart';

class MemoryPage extends StatefulWidget {
  const MemoryPage({super.key});

  @override
  State<MemoryPage> createState() => _MemoryPageState();
}

class _MemoryPageState extends State<MemoryPage> {
  final List<Map<String, dynamic>> _allMemories = [];
  final PageController _pageController = PageController();
  final ValueNotifier<int> _currentPageNotifier = ValueNotifier<int>(0);

  // AI 回复缓存：key = "character|event|days"，避免重复请求
  final Map<String, String> _aiResponseCache = {};

  final GlobalKey _shareCardKey = GlobalKey();

  final List<Map<String, dynamic>> _iconList = [
    {"name": "🥤", "code": "drink"},
    {"name": "📚", "code": "study"},
    {"name": "🍽️", "code": "eat"},
    {"name": "💤", "code": "sleep"},
    {"name": "🏃", "code": "run"},
    {"name": "🎮", "code": "game"},
    {"name": "🎵", "code": "music"},
    {"name": "✏️", "code": "write"},
    {"name": "🧋", "code": "milktea"},
    {"name": "🍔", "code": "food"},
    {"name": "🚗", "code": "car"},
    {"name": "🎨", "code": "art"},
    {"name": "📝", "code": "note"},
    {"name": "🎁", "code": "gift"},
    {"name": "🌸", "code": "flower"},
  ];

  final List<String> _characterList = [
    "莉莉",
    "言伶",
    "沈颜",
    "陈斯年",
    "谢意",
    "白昇",
    "司木楠",
  ];

  String? _currentCharacterSetting;
  DateTime _currentCalendarMonth = DateTime.now();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _loadMemories();
      await _loadCharacterSetting();
    });
  }

  Future<void> _loadCharacterSetting() async {
    if (_allMemories.isEmpty) {
      if (mounted) {
        setState(() => _currentCharacterSetting = null);
      }
      return;
    }
    final idx = _currentPageNotifier.value;
    // 快速翻页/删除后 index 可能越界，先判断再取
    if (idx < 0 || idx >= _allMemories.length) return;
    final characterName = _allMemories[idx]["target_character"];

    final res = await Supabase.instance.client
        .from(settingTable)
        .select('base_setting')
        .eq('character_name', characterName)
        .limit(1)
        .maybeSingle();

    if (!mounted) return;
    // 快速滑动时丢弃过期响应；停留页变化则不覆盖
    if (idx != _currentPageNotifier.value) return;
    if (idx >= _allMemories.length ||
        _allMemories[idx]["target_character"] != characterName) {
      return;
    }

    setState(() {
      // 查不到该角色人设时置空，避免残留上一角色的设定
      _currentCharacterSetting = res != null ? res["base_setting"] : null;
    });
  }

  @override
  void dispose() {
    _pageController.dispose();
    _currentPageNotifier.dispose();
    super.dispose();
  }

  Future<void> _loadMemories() async {
    final res = await Supabase.instance.client
        .from(memories)
        .select()
        .eq('user_id', currentUserId)
        .order('created_at', ascending: false);

    _aiResponseCache.clear();

    if (mounted) {
      setState(() {
        _allMemories.clear();
        _allMemories.addAll(List<Map<String, dynamic>>.from(res));
      });
    }
  }

  Future<void> _addMemory({
    required String title,
    required String icon,
    required String char,
    required String note,
  }) async {
    await Supabase.instance.client.from(memories).insert({
      "user_id": currentUserId,
      "title": title,
      "icon": icon,
      "target_character": char,
      "note": note,
    });
    await _loadMemories();
  }

  Future<void> _deleteMemory(int id) async {
    // 先清关联打卡/里程碑，避免留下孤儿数据
    try {
      await Supabase.instance.client
          .from(memorycheckins)
          .delete()
          .eq('memory_id', id)
          .eq('user_id', currentUserId);
    } catch (e) {
      debugPrint('删除记忆打卡失败: $e');
    }
    try {
      await Supabase.instance.client
          .from(memoryMilestones)
          .delete()
          .eq('memory_id', id)
          .eq('user_id', currentUserId);
    } catch (e) {
      debugPrint('删除记忆里程碑失败: $e');
    }
    await Supabase.instance.client
        .from(memories)
        .delete()
        .eq('id', id)
        .eq('user_id', currentUserId);
    await _loadMemories();
  }

  Future<bool> _isChecked(int memoryId, DateTime date) async {
    final d =
        "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
    final res = await Supabase.instance.client
        .from(memorycheckins)
        .select()
        .eq('memory_id', memoryId)
        .eq('user_id', currentUserId)
        .eq('check_date', d);
    return res.isNotEmpty;
  }

  Future<void> _toggleCheck(int memoryId, DateTime date) async {
    final d =
        "${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}";
    final hasCheck = await _isChecked(memoryId, date);

    if (hasCheck) {
      await Supabase.instance.client
          .from(memorycheckins)
          .delete()
          .eq('memory_id', memoryId)
          .eq('user_id', currentUserId)
          .eq('check_date', d);
    } else {
      await Supabase.instance.client.from(memorycheckins).insert({
        "memory_id": memoryId,
        "user_id": currentUserId,
        "check_date": d,
      });
      // 打卡成功后检测里程碑（7/14/21/30/50/100/200 天）
      final days = await _getContinuousCheckInCount(memoryId);
      await _checkMilestone(memoryId, days);
    }
    if (mounted) setState(() {});
  }

  void _showAddPanel() {
    String selIcon = "🧋";
    String selChar = "莉莉";
    final titleCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => StatefulBuilder(
        builder: (c, set) => Padding(
          padding: EdgeInsets.only(
            left: 20,
            right: 20,
            top: 20,
            bottom: MediaQuery.of(context).viewInsets.bottom + 20,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "添加新记忆",
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppColors.pinkDeep,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: titleCtrl,
                decoration: InputDecoration(
                  labelText: "事件名称",
                  hintText: "例如：喝奶茶、做作业",
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                "选择图标",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 60,
                child: GridView.count(
                  crossAxisCount: 8,
                  crossAxisSpacing: 6,
                  mainAxisSpacing: 6,
                  children: _iconList.map((e) {
                    final ic = e["name"];
                    return GestureDetector(
                      onTap: () => set(() => selIcon = ic),
                      child: Container(
                        decoration: BoxDecoration(
                          color: selIcon == ic
                              ? AppColors.pinkLine
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Center(
                          child: Text(ic, style: const TextStyle(fontSize: 24)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                value: selChar,
                decoration: InputDecoration(
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  labelText: "帮你记住的人",
                ),
                items: _characterList
                    .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                    .toList(),
                onChanged: (v) {
                  if (v != null) set(() => selChar = v);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: "备注信息",
                  hintText: "例如：少糖、去冰、晚上8点",
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                  onPressed: () {
                    if (titleCtrl.text.trim().isEmpty) return;
                    _addMemory(
                      title: titleCtrl.text.trim(),
                      icon: selIcon,
                      char: selChar,
                      note: noteCtrl.text.trim(),
                    );
                    Navigator.pop(context);
                  },
                  child: const Text(
                    "保存",
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAllMemoriesList() {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (c) => Container(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "全部记忆列表",
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.pinkDeep,
              ),
            ),
            const SizedBox(height: 16),
            Expanded(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: _allMemories.length,
                itemBuilder: (c, i) {
                  final mem = _allMemories[i];
                  return ListTile(
                    leading: Text(
                      mem["icon"] ?? "📌",
                      style: const TextStyle(fontSize: 24),
                    ),
                    title: Text(mem["title"] ?? ""),
                    subtitle: Text("角色：${mem["target_character"] ?? ""}"),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete, color: Colors.red),
                      onPressed: () async {
                        await _deleteMemory(mem["id"]);
                        Navigator.pop(context);
                      },
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _goPrevious() {
    if (_currentPageNotifier.value > 0) {
      _pageController.previousPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  void _goNext() {
    if (_currentPageNotifier.value < _allMemories.length - 1) {
      _pageController.nextPage(
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    }
  }

  Widget _buildAIMotivationBar() {
    return ValueListenableBuilder<int>(
      valueListenable: _currentPageNotifier,
      builder: (context, index, _) {
        if (_allMemories.isEmpty) return const SizedBox();

        final currentMem = _allMemories[index];
        final eventName = currentMem["title"] ?? "";
        final character = currentMem["target_character"] ?? "伙伴";

        return FutureBuilder<int>(
          future: _getContinuousCheckInCount(currentMem["id"]),
          builder: (context, daysSnapshot) {
            if (!daysSnapshot.hasData) {
              return _loadingWidget();
            }
            final days = daysSnapshot.data!;

            return FutureBuilder<String>(
              future: _getAIResponse(character, eventName, days),
              builder: (context, aiSnapshot) {
                String text = aiSnapshot.data ?? "$character：正在思考...";
                return _displayTextBox(text);
              },
            );
          },
        );
      },
    );
  }

  Widget _loadingWidget() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.cream,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine, width: 1.2),
      ),
      child: const Text(
        "AI 思考中...",
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 15, color: AppColors.pinkDeep),
      ),
    );
  }

  Widget _displayTextBox(String text) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.cream,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine, width: 1.2),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 15,
          color: AppColors.pinkDeep,
          height: 1.4,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Future<int> _getContinuousCheckInCount(int memoryId) async {
    final today = DateTime(
      DateTime.now().year,
      DateTime.now().month,
      DateTime.now().day,
    );
    try {
      // 一次查询取回该记忆所有打卡日期，避免循环逐天查库
      final res = await Supabase.instance.client
          .from(memorycheckins)
          .select('check_date')
          .eq('memory_id', memoryId)
          .eq('user_id', currentUserId);

      final checkedSet = <String>{};
      for (final item in res) {
        final s = item['check_date'].toString();
        if (s.length >= 10) checkedSet.add(s.substring(0, 10));
      }

      String toStr(DateTime d) =>
          "${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}";

      int count = 0;
      for (int i = 0; i < 100; i++) {
        final checkDate = today.subtract(Duration(days: i));
        if (checkedSet.contains(toStr(checkDate))) {
          count++;
        } else {
          break;
        }
      }
      return count;
    } catch (_) {
      return 0;
    }
  }

  static const List<int> _milestones = [7, 14, 21, 30, 50, 100, 200];

  // 里程碑祝福：一整段纪念文案 + 弹窗 + 角色在聊天里发消息
  Future<void> _checkMilestone(int memoryId, int days) async {
    if (!_milestones.contains(days)) return;

    Map<String, dynamic>? mem;
    for (final m in _allMemories) {
      if (m["id"] == memoryId) {
        mem = m;
        break;
      }
    }
    if (mem == null) return;

    try {
      final existed = await Supabase.instance.client
          .from(memoryMilestones)
          .select('id')
          .eq('memory_id', memoryId)
          .eq('user_id', currentUserId)
          .eq('milestone', days)
          .maybeSingle();
      if (existed != null) return;

      await Supabase.instance.client.from(memoryMilestones).insert({
        "memory_id": memoryId,
        "user_id": currentUserId,
        "milestone": days,
        "created_at": DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint("里程碑记录失败：$e");
      return;
    }

    final event = mem["title"] ?? "";
    final character = mem["target_character"] ?? "伙伴";
    final icon = mem["icon"] ?? "📌";
    final blessing = _buildMilestoneBlessing(character, event, days);

    // 角色在聊天里发送祝福消息
    try {
      final table = getChatTableByName(character);
      if (table.isNotEmpty) {
        await Supabase.instance.client.from(table).insert({
          'sender': 'ai',
          'message': '$event 连续打卡 $days 天啦！$blessing',
          'image_path': null,
          'create_time': DateTime.now().toIso8601String(),
          'user_id': currentUserId,
        });
        onCharacterReplied(character);
      }
    } catch (e) {
      debugPrint("里程碑聊天消息失败：$e");
    }

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Center(
          child: Text(
            "$icon $days 天里程碑达成！",
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.pinkDeep,
            ),
          ),
        ),
        content: Text(
          "$blessing\n\n——$character 为你铭记",
          textAlign: TextAlign.center,
          style: const TextStyle(height: 1.6, fontSize: 15),
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text(
                "收到 🎉",
                style: TextStyle(color: AppColors.pinkDeep),
              ),
            ),
          ),
        ],
      ),
    );
  }

  String _buildMilestoneBlessing(String character, String event, int days) {
    final map = {
      7: "'$event'坚持一周啦，我已经帮你记下这七天的小坚持，往后的每一天都不会忘。",
      14: "整整两周的'$event'，我把每一天都认真收好了，继续下去会有惊喜的。",
      21: "21天形成一个习惯，'$event'已经是生活的一部分了，而我一直在旁边替你记着。",
      30: "一个月啦，'$event'的每一天我都替你记着，这是属于我们的小小仪式感。",
      50: "50天，$days个日夜，'$event'早已不只是打卡，是我看着你一点点变好的印记。",
      100: "一百天了！这100天我一次都没忘，你每一次坚持，都被我好好地收藏着。",
      200: "整整$days天，这份坚持连星星都要为你让路，我永远是你最忠实的记录者。",
    };
    return map[days] ?? "'$event'坚持了$days天，我全都替你记得。";
  }

  // 分享卡片：把当前记忆生成一张卡片并保存为图片
  Future<void> _showShareCard() async {
    if (_allMemories.isEmpty) return;

    final mem = _allMemories[_currentPageNotifier.value];
    final memoryId = mem["id"];
    final event = mem["title"] ?? "";
    final icon = mem["icon"] ?? "📌";
    final character = mem["target_character"] ?? "伙伴";

    final days = await _getContinuousCheckInCount(memoryId);
    final blessing = _buildMilestoneBlessing(character, event, days);
    final today = DateTime.now();

    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.transparent,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RepaintBoundary(
              key: _shareCardKey,
              child: Container(
                width: 300,
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      Color(0xFFFFF4F8),
                      Color(0xFFFFE9F0),
                      AppColors.white,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: AppColors.pinkLine),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      "你都记得",
                      style: TextStyle(
                        fontSize: 13,
                        letterSpacing: 2,
                        color: AppColors.pinkDeep,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(icon, style: const TextStyle(fontSize: 44)),
                    const SizedBox(height: 8),
                    Text(
                      event,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.85),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        "已坚持 $days 天",
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: AppColors.pinkDeep,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      "“$blessing”",
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: AppColors.inkSoft,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      "—— $character 铭记",
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      "${today.year}.${today.month.toString().padLeft(2, '0')}.${today.day.toString().padLeft(2, '0')}",
                      style: const TextStyle(
                        fontSize: 11,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                TextButton.icon(
                  onPressed: () async {
                    try {
                      final boundary =
                          _shareCardKey.currentContext?.findRenderObject()
                              as RenderRepaintBoundary?;
                      if (boundary == null) return;
                      final image = await boundary.toImage(pixelRatio: 3);
                      final byteData = await image.toByteData(
                        format: ui.ImageByteFormat.png,
                      );
                      final bytes = byteData!.buffer.asUint8List();
                      final dir = await getApplicationDocumentsDirectory();
                      final file = File(
                        '${dir.path}/memory_share_${DateTime.now().millisecondsSinceEpoch}.png',
                      );
                      await file.writeAsBytes(bytes);
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text("已保存分享卡：${file.path}，可手动分享给朋友")),
                      );
                    } catch (e) {
                      debugPrint("保存分享卡失败：$e");
                    }
                  },
                  icon: const Icon(Icons.download, color: Colors.white),
                  label: const Text(
                    "保存卡片",
                    style: TextStyle(color: Colors.white),
                  ),
                  style: TextButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    "关闭",
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<String> _getAIResponse(
    String character,
    String event,
    int days,
  ) async {
    final characterBaseSetting =
        _currentCharacterSetting ?? "你是$character，请用$character的语气说话";

    // 缓存命中直接返回，避免每次刷新都调 API
    final cacheKey = "$character|$event|$days";
    if (_aiResponseCache.containsKey(cacheKey)) {
      return _aiResponseCache[cacheKey]!;
    }

    final systemPrompt =
        '''
$characterBaseSetting
用户正在坚持做：$event
已连续打卡：$days 天

要求：
1. 严格按照对应的人设说话，不要偏离角色设定
2. 句子简短（15-25字）
3. 学习/运动较为积极的类别鼓励，奶茶/游戏较为消极的类别温柔提醒不要放纵
4. 天数少鼓励，天数多关心
5. 只返回一句话，不加标点以外的符号
''';

    try {
      final res = await http.post(
        Uri.parse(url),
        headers: {
          "Authorization": "Bearer $apiKey",
          "Content-Type": "application/json",
        },
        body: json.encode({
          "model": model,
          "messages": [
            {"role": "system", "content": systemPrompt},
            {"role": "user", "content": "请根据我的人设生成回复"},
          ],
          "temperature": 0.7,
          "max_tokens": 60,
        }),
      );

      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        final reply = extractReply(data);
        if (reply.isNotEmpty) {
          final result = "$character：$reply";
          _aiResponseCache[cacheKey] = result;
          return result;
        }
      }
      return _generateAISentence(character, event, days);
    } catch (e) {
      return _generateAISentence(character, event, days);
    }
  }

  String _generateAISentence(String character, String event, int days) {
    final List<String> positiveEvents = [
      "学习",
      "写作",
      "看书",
      "作业",
      "运动",
      "跑步",
      "画画",
      "笔记",
      "读书",
      "练字",
      "复习",
      "备考",
      "健身",
      "工作",
    ];

    final List<String> lazyEvents = [
      "喝奶茶",
      "奶茶",
      "游戏",
      "熬夜",
      "零食",
      "汉堡",
      "炸鸡",
      "躺平",
      "睡觉",
      "休息",
      "刷手机",
      "追剧",
      "动漫",
    ];

    bool isPositive = positiveEvents.any((e) => event.contains(e));
    bool isLazy = lazyEvents.any((e) => event.contains(e));

    if (days == 0) {
      if (isPositive) {
        return "$character：今天还没开始$event呢，迈出第一步就超棒啦 ✨";
      } else if (isLazy) {
        return "$character：今天还没$event哦，偶尔放松一下也没关系哒 🥤";
      } else {
        return "$character：今天还没记录$event呢，记得打卡哦 📝";
      }
    }

    if (days == 1) {
      if (isPositive) {
        return "$character：第一天坚持$event，太棒啦！继续保持这份热情 💪";
      } else if (isLazy) {
        return "$character：偶尔$event放松一下，对自己好一点最棒啦 🥰";
      } else {
        return "$character：第一天打卡$event，很棒的开始，继续加油 ⭐";
      }
    }

    if (days == 2) {
      if (isPositive) {
        return "$character：连续两天$event啦！你真的在慢慢变优秀 ✨";
      } else if (isLazy) {
        return "$character：连续两天$event啦，稍微注意一点点哦，别太放纵啦 ⚠️";
      } else {
        return "$character：第二天打卡成功！习惯正在慢慢养成中 🌟";
      }
    }

    if (days == 3) {
      if (isPositive) {
        return "$character：三天了！坚持$event真的很酷，不要放弃呀 💖";
      } else if (isLazy) {
        return "$character：已经三天$event啦，适当放松很棒，也要照顾好自己哦 🫶";
      } else {
        return "$character：第3天打卡成功！越来越稳定啦，继续保持 🎯";
      }
    }

    if (days == 4) {
      return "$character：第4天啦！坚持$event的你真的越来越厉害，超赞 🔥";
    }

    if (days == 5) {
      return "$character：哇！整整5天$event，小习惯正在变成大力量 💫";
    }

    if (days == 7) {
      return "$character：一周啦！一周都在坚持$event，自律的你闪闪发光 ✨";
    }

    if (days == 10) {
      return "$character：十天了！$event已经成为你的一部分，太厉害了 🌟";
    }

    if (days >= 11 && days <= 14) {
      return "$character：已经坚持$days天$event啦！你比昨天的自己更棒 💖";
    }

    if (days == 15) {
      if (isPositive) {
        return "$character：半个月了！坚持$event真的很了不起，记得适当休息哦 🫂";
      } else if (isLazy) {
        return "$character：半个月都在$event，放松很快乐，但也要注意身体呀 🫶";
      } else {
        return "$character：15天打卡达成！$event已经是你的超棒习惯啦 ✅";
      }
    }

    if (days >= 16 && days <= 30) {
      if (isPositive) {
        return "$character：$days天的坚持太厉害啦！$event让你变得更优秀，别太累哦 🫂";
      } else if (isLazy) {
        return "$character：$days天的快乐时光～$event很开心，但也要均衡生活呀 ⭐";
      } else {
        return "$character：$days天稳稳打卡！你真的把$event坚持得超级好 🎉";
      }
    }

    if (days >= 31) {
      return "$character：我的天！$days天超长坚持$event，你简直是自律大神 🚀";
    }

    return "$character：继续加油！已经坚持$event $days天啦 ✨";
  }

  // 当月打卡统计（已修复日期格式）
  Future<void> showMonthTaskCount() async {
    if (_allMemories.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请先添加记忆事件")));
      return;
    }

    final current =
        _allMemories[_currentPageNotifier.value.clamp(
          0,
          _allMemories.length - 1,
        )];
    final memoryId = current["id"];
    final taskName = current["title"] ?? "未命名";

    final year = _currentCalendarMonth.year;
    final month = _currentCalendarMonth.month;
    final startDate = "$year-${month.toString().padLeft(2, '0')}-01";
    final lastDay = DateTime(year, month + 1, 0).day;
    final endDate =
        "$year-${month.toString().padLeft(2, '0')}-${lastDay.toString().padLeft(2, '0')}";

    try {
      final res = await Supabase.instance.client
          .from(memorycheckins)
          .select()
          .eq("memory_id", memoryId)
          .eq("user_id", currentUserId)
          .gte("check_date", startDate)
          .lte("check_date", endDate);

      final total = res.length;

      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("当月打卡统计"),
          content: Text(
            "事件：$taskName\n月份：${_currentCalendarMonth.year}年${_currentCalendarMonth.month}月\n\n打卡次数：$total 次",
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("关闭"),
            ),
          ],
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("查询失败：$e")));
    }
  }

  Future<void> showYearTaskCount() async {
    if (_allMemories.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请先添加记忆事件")));
      return;
    }

    final current =
        _allMemories[_currentPageNotifier.value.clamp(
          0,
          _allMemories.length - 1,
        )];
    final memoryId = current["id"];
    final taskName = current["title"] ?? "未命名";

    final year = _currentCalendarMonth.year;
    final startDate = "$year-01-01";
    final endDate = "$year-12-31";

    try {
      final res = await Supabase.instance.client
          .from(memorycheckins)
          .select()
          .eq("memory_id", memoryId)
          .eq("user_id", currentUserId)
          .gte("check_date", startDate)
          .lte("check_date", endDate);

      final total = res.length;

      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("全年打卡统计"),
          content: Text("事件：$taskName\n年份：${year}年\n\n打卡次数：$total 次"),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("关闭"),
            ),
          ],
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("查询失败：$e")));
    }
  }

  Future<void> showAllTaskCount() async {
    if (_allMemories.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请先添加记忆事件")));
      return;
    }

    final current =
        _allMemories[_currentPageNotifier.value.clamp(
          0,
          _allMemories.length - 1,
        )];
    final memoryId = current["id"];
    final taskName = current["title"] ?? "未命名";

    try {
      final res = await Supabase.instance.client
          .from(memorycheckins)
          .select()
          .eq("memory_id", memoryId)
          .eq("user_id", currentUserId);

      final total = res.length;

      if (!mounted) return;
      showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("全部打卡统计"),
          content: Text("事件：$taskName\n\n不限时间，共打卡 $total 次"),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text("关闭"),
            ),
          ],
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text("查询失败：$e")));
    }
  }

  // 补打卡（已修复，完全不报错）
  Future<void> openReCheckCalendar() async {
    if (_allMemories.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请先添加事件")));
      return;
    }

    final current =
        _allMemories[_currentPageNotifier.value.clamp(
          0,
          _allMemories.length - 1,
        )];
    final memoryId = current["id"];
    final taskName = current["title"] ?? "事件";

    final now = DateTime.now();
    final date = await showDatePicker(
      context: context,
      firstDate: DateTime(now.year - 1, 1, 1),
      lastDate: now,
      initialDate: now,
    );

    if (date == null) return;

    final checked = await _isChecked(memoryId, date);
    if (checked) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("当天已打卡")));
      return;
    }

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("补打卡"),
        content: Text(
          "确定为「$taskName」补打卡？\n日期：${date.year}-${date.month}-${date.day}",
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text("取消"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text("确认"),
          ),
        ],
      ),
    );

    if (ok != true) return;

    await _toggleCheck(memoryId, date);
    if (!mounted) return;
    _loadMemories();
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(const SnackBar(content: Text("补打卡成功 ✅")));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        title: const Text("你都记得", style: TextStyle(color: AppColors.ink)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.ios_share, color: AppColors.ink),
            onPressed: _showShareCard,
          ),
          IconButton(
            icon: const Icon(Icons.analytics_outlined, color: AppColors.ink),
            onPressed: showMonthTaskCount,
          ),
          IconButton(
            icon: const Icon(Icons.date_range, color: AppColors.ink),
            onPressed: showYearTaskCount,
          ),
          IconButton(
            icon: const Icon(Icons.all_inclusive, color: AppColors.ink),
            onPressed: showAllTaskCount,
          ),
          IconButton(
            icon: const Icon(Icons.edit_calendar, color: AppColors.ink),
            onPressed: openReCheckCalendar,
          ),
          IconButton(
            icon: const Icon(Icons.add_circle, color: AppColors.ink, size: 28),
            onPressed: _showAddPanel,
          ),
          IconButton(
            icon: const Icon(Icons.list, color: AppColors.ink, size: 28),
            onPressed: _showAllMemoriesList,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: _allMemories.isEmpty
          ? const Center(
              child: Text(
                "暂无记忆\n点击右上角 + 添加",
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.inkSoft, fontSize: 16),
              ),
            )
          : Column(
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      PageView.builder(
                        controller: _pageController,
                        itemCount: _allMemories.length,
                        onPageChanged: (i) {
                          _currentPageNotifier.value = i;
                          _loadCharacterSetting();
                        },
                        physics: const AlwaysScrollableScrollPhysics(),
                        itemBuilder: (c, i) => MemoryCalendarItem(
                          memory: _allMemories[i],
                          onCheck: _toggleCheck,
                          isChecked: _isChecked,
                          onMonthChanged: (date) {
                            setState(() {
                              _currentCalendarMonth = date;
                            });
                          },
                        ),
                      ),
                      Positioned(
                        left: 8,
                        top: MediaQuery.of(context).size.height * 0.4,
                        child: IconButton(
                          icon: const Icon(
                            Icons.arrow_back_ios,
                            color: AppColors.pinkDeep,
                            size: 30,
                          ),
                          onPressed: _goPrevious,
                        ),
                      ),
                      Positioned(
                        right: 8,
                        top: MediaQuery.of(context).size.height * 0.4,
                        child: IconButton(
                          icon: const Icon(
                            Icons.arrow_forward_ios,
                            color: AppColors.pinkDeep,
                            size: 30,
                          ),
                          onPressed: _goNext,
                        ),
                      ),
                    ],
                  ),
                ),
                if (_allMemories.length > 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: ValueListenableBuilder<int>(
                      valueListenable: _currentPageNotifier,
                      builder: (_, index, __) => Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: List.generate(
                          _allMemories.length,
                          (i) => Container(
                            margin: const EdgeInsets.symmetric(horizontal: 4),
                            width: i == index ? 12 : 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: i == index
                                  ? AppColors.pinkDeep
                                  : AppColors.pinkLine,
                              borderRadius: BorderRadius.circular(4),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                _buildAIMotivationBar(),
              ],
            ),
    );
  }
}

class MemoryCalendarItem extends StatefulWidget {
  final Map<String, dynamic> memory;
  final Function(int, DateTime) onCheck;
  final Future<bool> Function(int, DateTime) isChecked;
  final Function(DateTime) onMonthChanged;

  const MemoryCalendarItem({
    super.key,
    required this.memory,
    required this.onCheck,
    required this.isChecked,
    required this.onMonthChanged,
  });

  @override
  State<MemoryCalendarItem> createState() => _MemoryCalendarItemState();
}

class _MemoryCalendarItemState extends State<MemoryCalendarItem> {
  late DateTime _displayMonth;
  late Future<List<DateTime>> _checkedDaysFuture;

  final List<Color> _pastelColors = [
    const Color(0xFFFFB3BA),
    const Color(0xFFBAE1FF),
    const Color(0xFFB7F0B7),
    const Color(0xFFFFFFBA),
    const Color(0xFFD4B4E8),
    const Color(0xFFFFD9B3),
    const Color(0xFFE8C4E8),
  ];
  late Color _cardColor;

  @override
  void initState() {
    super.initState();
    _displayMonth = DateTime.now();
    _cardColor = _pastelColors[Random().nextInt(_pastelColors.length)];
    _checkedDaysFuture = _loadCheckedDays();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      widget.onMonthChanged(_displayMonth);
    });
  }

  @override
  void didUpdateWidget(covariant MemoryCalendarItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 补打卡/重新拉取数据后 memory 对象更换实例，重载当月打卡标记
    if (oldWidget.memory != widget.memory) {
      _refreshChecks();
    }
  }

  Future<List<DateTime>> _loadCheckedDays() async {
    final mid = widget.memory["id"];
    final y = _displayMonth.year;
    final m = _displayMonth.month;

    final startOfMonth = "$y-${m.toString().padLeft(2, '0')}-01";
    final lastDay = DateTime(y, m + 1, 0).day;
    final endOfMonth =
        "$y-${m.toString().padLeft(2, '0')}-${lastDay.toString().padLeft(2, '0')}";

    final res = await Supabase.instance.client
        .from(memorycheckins)
        .select()
        .eq('memory_id', mid)
        .eq('user_id', currentUserId)
        .gte('check_date', startOfMonth)
        .lte('check_date', endOfMonth);

    return res.map((e) {
      return DateTime.parse(e["check_date"].toString());
    }).toList();
  }

  void _refreshChecks() {
    setState(() {
      _checkedDaysFuture = _loadCheckedDays();
    });
  }

  void _previousMonth() {
    setState(() {
      _displayMonth = DateTime(_displayMonth.year, _displayMonth.month - 1);
    });
    widget.onMonthChanged(_displayMonth);
    _refreshChecks();
  }

  void _nextMonth() {
    setState(() {
      _displayMonth = DateTime(_displayMonth.year, _displayMonth.month + 1);
    });
    widget.onMonthChanged(_displayMonth);
    _refreshChecks();
  }

  Future<void> _todayCheck() async {
    await widget.onCheck(widget.memory["id"], DateTime.now());
    _refreshChecks();
  }

  @override
  Widget build(BuildContext context) {
    final title = widget.memory["title"] ?? "";
    final icon = widget.memory["icon"] ?? "📌";
    final char = widget.memory["target_character"] ?? "";
    final note = widget.memory["note"] ?? "";

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.md),
              boxShadow: [
                BoxShadow(
                  color: AppColors.pinkLine,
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
                    Text(icon, style: const TextStyle(fontSize: 32)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    FutureBuilder<bool>(
                      future: widget.isChecked(
                        widget.memory["id"],
                        DateTime.now(),
                      ),
                      builder: (context, snapshot) {
                        final isChecked = snapshot.data ?? false;
                        return CupertinoButton(
                          padding: EdgeInsets.zero,
                          onPressed: _todayCheck,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: isChecked
                                  ? AppColors.inkSoft
                                  : AppColors.pinkDeep,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              isChecked ? "已完成" : "今天完成",
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 14,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  "角色：$char",
                  style: const TextStyle(color: AppColors.inkSoft),
                ),
                if (note.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    "备注：$note",
                    style: const TextStyle(color: AppColors.inkSoft),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    IconButton(
                      onPressed: _previousMonth,
                      icon: const Icon(
                        Icons.arrow_left,
                        size: 30,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                    Text(
                      "${_displayMonth.year}年${_displayMonth.month}月",
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    IconButton(
                      onPressed: _nextMonth,
                      icon: const Icon(
                        Icons.arrow_right,
                        size: 30,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FutureBuilder<List<DateTime>>(
                  future: _checkedDaysFuture,
                  builder: (c, snap) {
                    if (snap.connectionState == ConnectionState.waiting) {
                      return const Center(child: CircularProgressIndicator());
                    }
                    if (snap.hasError) {
                      return Text("加载失败: ${snap.error}");
                    }
                    final days = snap.data ?? [];
                    return _buildCalendarGrid(days);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCalendarGrid(List<DateTime> checked) {
    final firstDay = DateTime(_displayMonth.year, _displayMonth.month, 1);
    final lastDay = DateTime(_displayMonth.year, _displayMonth.month + 1, 0);
    final firstWeekday = (firstDay.weekday - 1) % 7;

    List<Widget> cells = [];
    cells.addAll(List.generate(firstWeekday, (i) => const SizedBox()));

    for (int d = 1; d <= lastDay.day; d++) {
      final date = DateTime(_displayMonth.year, _displayMonth.month, d);
      final isCheck = checked.any(
        (e) =>
            e.year == date.year && e.month == date.month && e.day == date.day,
      );

      cells.add(
        Container(
          margin: const EdgeInsets.all(2),
          decoration: BoxDecoration(
            color: isCheck ? _cardColor : Colors.transparent,
            border: Border.all(color: Colors.grey.shade200),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Center(
            child: Text(
              "$d",
              style: TextStyle(
                color: isCheck
                    ? Colors.white
                    : (DateTime.now().day == d &&
                              DateTime.now().month == date.month
                          ? AppColors.pinkDeep
                          : AppColors.ink),
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ),
      );
    }

    return GridView.count(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      crossAxisCount: 7,
      childAspectRatio: 1.2,
      children: cells,
    );
  }
}
