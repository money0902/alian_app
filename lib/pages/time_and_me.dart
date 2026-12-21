import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';
import 'dart:convert';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/character_life_engine.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'focus_stats_page.dart';

class TimeAndMePage extends StatefulWidget {
  const TimeAndMePage({super.key});

  @override
  State<TimeAndMePage> createState() => _TimeAndMePageState();
}

class _TimeAndMePageState extends State<TimeAndMePage> {
  final taskController = TextEditingController();

  final List<String> roles = ["言伶", "沈颜", "陈斯年", "谢意", "白昇", "司木楠"];

  final List<int> times = [15, 25, 30, 45, 60];

  bool get isRunning => globalIsRunning;
  bool get isPaused => globalIsPaused;
  int get totalSeconds => globalTotalSeconds;
  int get plannedMinutes => globalPlannedMinutes;
  String get aiMsg => globalAiMessage;

  String get selectedRole => globalSelectedRole;
  set selectedRole(String value) => globalSelectedRole = value;

  int selectedTime = 15;

  @override
  void initState() {
    super.initState();
    taskController.text = globalTask;
  }

  @override
  void dispose() {
    taskController.dispose();
    super.dispose();
  }

  // -------------------------- 【新增：拦截返回键】--------------------------
  Future<bool> _onWillPop() async {
    if (isRunning || isPaused) {
      // 计时中 → 禁止返回
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请先结束或重置任务后再退出！")));
      return false;
    } else {
      return true;
    }
  }
  // -----------------------------------------------------------------------

  String formatTime(int s) {
    final m = (s ~/ 60).toString().padLeft(2, '0');
    final sec = (s % 60).toString().padLeft(2, '0');
    return "$m:$sec";
  }

  Future<void> randomTalk() async {
    if (!mounted) return;
    final task = taskController.text.trim();
    final role = selectedRole;

    try {
      final setting = await Supabase.instance.client
          .from(settingTable)
          .select()
          .eq('character_name', role)
          .maybeSingle();

      final prompt = setting?['base_setting'] ?? '';
      final dialogueSetting = setting?['dialogue_setting'] ?? '';
      final selfSetting = setting?['self_setting'] ?? '';

      final response = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content":
                "你是$role。\n【人物设定】：$prompt\n【对话风格】：$dialogueSetting\n【用户信息】：${selfSetting.isNotEmpty ? selfSetting : '无'}\n根据人设，用15字左右说一句鼓励用户「$task」的话，温柔简短。",
          },
          {"role": "user", "content": "鼓励我一下，我在「$task」"},
        ],
      );

      debugPrint("AI文案API状态码: ${response.statusCode}");
      debugPrint("AI文案API响应: ${response.body}");

      final data = json.decode(response.body);
      final reply = extractReply(data);
      debugPrint("AI文案解析结果: $reply");

      if (reply.isNotEmpty) {
        if (mounted) {
          setState(() {
            globalAiMessage = "$reply（任务：$task）";
          });
        }
      } else {
        final list = ["加油，你超棒的！", "再坚持一下就好啦～", "慢慢来，不着急"];
        if (mounted) {
          setState(() {
            globalAiMessage = "${list[DateTime.now().second % 3]}（任务：$task）";
          });
        }
      }
    } catch (e) {
      debugPrint("AI文案生成异常: $e");
      final list = ["加油，你超棒的！", "再坚持一下就好啦～", "慢慢来，不着急"];
      if (mounted) {
        setState(() {
          globalAiMessage = "${list[DateTime.now().second % 3]}（任务：$task）";
        });
      }
    }
  }

  void startTimer() {
    if (isRunning || isPaused) return;
    final task = taskController.text.trim();
    if (task.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text("请输入你要做什么")));
      return;
    }

    setState(() {
      globalTask = task;
      globalPlannedMinutes = selectedTime;
      globalTotalSeconds = selectedTime * 60;
      globalIsRunning = true;
      globalIsPaused = false;
    });

    randomTalk();

    globalTalkTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => randomTalk(),
    );
    globalCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (globalTotalSeconds > 0) {
        globalTotalSeconds--;
        if (mounted) setState(() {});
      } else {
        globalCountdownTimer?.cancel();
        globalTalkTimer?.cancel();
        globalIsRunning = false;
        globalIsPaused = false;
        if (mounted) setState(() {});
        saveRecord(1, globalPlannedMinutes);
        randomTalk();
      }
    });
  }

  void pauseTimer() {
    if (!isRunning) return;

    if (isPaused) {
      setState(() => globalIsPaused = false);
      globalCountdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (globalTotalSeconds > 0) {
          globalTotalSeconds--;
          if (mounted) setState(() {});
        } else {
          globalCountdownTimer?.cancel();
          globalTalkTimer?.cancel();
          globalIsRunning = false;
          globalIsPaused = false;
          if (mounted) setState(() {});
          saveRecord(1, globalPlannedMinutes);
        }
      });
      globalTalkTimer = Timer.periodic(
        const Duration(seconds: 30),
        (_) => randomTalk(),
      );
      randomTalk();
    } else {
      setState(() => globalIsPaused = true);
      globalCountdownTimer?.cancel();
      globalTalkTimer?.cancel();
    }
  }

  // -------------------------- 【修改：重置加确认框】--------------------------
  Future<void> resetTimer() async {
    if (!isRunning && !isPaused) return;

    // 显示确认框
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('确认重置？'),
        content: Text('你还未完成 $plannedMinutes 分钟的任务，确定要重置吗？重置后会保存为未完成记录。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('确定重置', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    // 用户确认后执行重置和保存
    final task = taskController.text.trim();
    final real = ((globalPlannedMinutes * 60) - globalTotalSeconds) ~/ 60;
    if (task.isNotEmpty && globalPlannedMinutes > 0) {
      saveRecord(0, real);
    }

    setState(() {
      globalCountdownTimer?.cancel();
      globalTalkTimer?.cancel();
      globalIsRunning = false;
      globalIsPaused = false;
      globalTotalSeconds = 0;
      globalPlannedMinutes = 0;
      globalTask = "";
      globalAiMessage = "等待开始计时～";
    });
  }
  // -----------------------------------------------------------------------

  Future<void> saveRecord(int complete, int actual) async {
    final taskName = taskController.text.trim();
    final duration = globalPlannedMinutes;
    final completed = complete == 1;

    try {
      final uid = currentUserId;
      if (uid.isEmpty) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('请先登录！')));
        }
        return;
      }

      await Supabase.instance.client.from(tomatorecords).insert({
        'user_id': uid, // 统一用当前账号 UUID，切号不会写错人
        'task_name': taskName,
        'duration': duration,
        'completed': completed,
        'created_at': DateTime.now().toIso8601String(),
      });

      // 专注完成 → 活动快照立刻失效，聊天/活动中心能看到今天的新番茄
      ActivitySnapshotService.instance.invalidate();

      // 专注结束 → 角色接一句（完成夸一句，放弃轻轻接一句）
      unawaited(
        onFocusFinished(
          characterName: selectedRole,
          task: taskName,
          minutes: completed ? duration : (actual > 0 ? actual : duration),
          completed: completed,
        ),
      );
      if (completed) {
        unawaited(_checkFocusAchievement(uid));
      }
    } catch (e) {
      print("保存记录失败: $e");
    }
  }

  /// 专注徽章：达到番茄数/分钟数时让角色祝贺一次（同一徽章只发一次）
  Future<void> _checkFocusAchievement(String uid) async {
    try {
      final rows = await Supabase.instance.client
          .from(tomatorecords)
          .select('duration')
          .eq('user_id', uid)
          .eq('completed', true);
      final count = rows.length;
      var minutes = 0;
      for (final row in rows) {
        minutes += ((row['duration'] as num?)?.toInt() ?? 0);
      }
      for (final b in focusBadgeDefs) {
        final target = b['target'] as int;
        final reached = b['type'] == 'count'
            ? count >= target
            : minutes >= target;
        if (!reached) continue;
        final key = b['key'].toString();
        final existed = await Supabase.instance.client
            .from(focusAchievements)
            .select('id')
            .eq('user_id', uid)
            .eq('badge_key', key)
            .maybeSingle();
        if (existed != null) continue;
        await Supabase.instance.client.from(focusAchievements).insert({
          'user_id': uid,
          'badge_key': key,
        });
        unawaited(
          onAchievementUnlocked(
            characterName: selectedRole,
            title: b['title'].toString(),
            detail: b['desc'].toString(),
          ),
        );
      }
    } catch (e) {
      debugPrint('专注成就联动失败: $e');
    }
  }

  // -------------------------- 【修改：记录区分颜色】--------------------------
  Future<void> openRecords() async {
    final userId = currentUserId;
    if (userId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先登录！')));
      }
      return;
    }

    // 只查询当前用户的记录
    final list = await Supabase.instance.client
        .from(tomatorecords)
        .select()
        .eq('user_id', userId) // 关键：过滤当前用户的记录
        .order('created_at', ascending: false);

    if (!mounted) return;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              "历史记录",
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            if (list.isEmpty)
              const Padding(padding: EdgeInsets.all(20), child: Text("暂无记录"))
            else
              Expanded(
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: list.length,
                  itemBuilder: (_, i) {
                    final item = list[i];
                    final ok = item['completed'] == true;
                    return ListTile(
                      title: Text(
                        "任务：${item['task_name']}",
                        style: TextStyle(
                          fontWeight: ok ? FontWeight.bold : FontWeight.normal,
                          color: ok ? AppColors.pinkDeep : AppColors.ink,
                        ),
                      ),
                      subtitle: Text(
                        "${item['created_at']?.substring(0, 16) ?? ''} | 计划${item['duration']}分钟",
                      ),
                      trailing: Text(
                        ok ? "已完成" : "未完成",
                        style: TextStyle(
                          color: ok ? AppColors.pinkDeep : AppColors.inkSoft,
                        ),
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

  @override
  Widget build(BuildContext context) {
    // -------------------------- 【包装：禁止返回】--------------------------
    return WillPopScope(
      onWillPop: _onWillPop,
      child: Scaffold(
        backgroundColor: AppColors.cream,
        appBar: AppBar(
          backgroundColor: const Color(0xFFFFF4F8),
          surfaceTintColor: Colors.transparent,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: AppColors.ink),
            // -------------------------- 【禁用返回按钮】--------------------------
            onPressed: (isRunning || isPaused)
                ? () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text("请先结束或重置任务后再退出！")),
                    );
                  }
                : () => Navigator.pop(context),
          ),
          title: const Text("有我陪伴", style: TextStyle(color: AppColors.ink)),
          centerTitle: true,
          actions: [
            IconButton(
              icon: const Icon(Icons.bar_chart, color: AppColors.ink),
              onPressed: () {
                Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const FocusStatsPage()),
                );
              },
            ),
            TextButton(
              onPressed: openRecords,
              child: const Text("查看记录", style: TextStyle(color: AppColors.ink)),
            ),
          ],
          elevation: 0,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            children: [
              TextField(
                controller: taskController,
                decoration: const InputDecoration(
                  hintText: "输入你要做什么",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<String>(
                value: selectedRole,
                items: roles
                    .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                    .toList(),
                onChanged: (v) => setState(() => selectedRole = v!),
                decoration: const InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<int>(
                value: selectedTime,
                items: times
                    .map(
                      (e) => DropdownMenuItem(value: e, child: Text("$e 分钟")),
                    )
                    .toList(),
                onChanged: (v) => setState(() => selectedTime = v!),
                decoration: const InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.all(Radius.circular(12)),
                  ),
                  contentPadding: EdgeInsets.symmetric(
                    horizontal: 15,
                    vertical: 12,
                  ),
                ),
              ),
              const SizedBox(height: 30),
              GestureDetector(
                onTap: startTimer,
                child: Container(
                  width: 180,
                  height: 180,
                  decoration: BoxDecoration(
                    color: AppColors.pink,
                    shape: BoxShape.circle,
                    boxShadow: const [
                      BoxShadow(color: Color(0x33F2588A), blurRadius: 20),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      isRunning || isPaused ? formatTime(totalSeconds) : "开始",
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ElevatedButton(
                    onPressed: isRunning || isPaused ? pauseTimer : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.pink,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      elevation: 0,
                    ),
                    child: Text(isPaused ? "继续" : "暂停"),
                  ),
                  const SizedBox(width: 15),
                  ElevatedButton(
                    onPressed: isRunning || isPaused ? resetTimer : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.pink,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                      elevation: 0,
                    ),
                    child: const Text("重置"),
                  ),
                ],
              ),
              const SizedBox(height: 30),
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  boxShadow: const [
                    BoxShadow(color: Colors.black12, blurRadius: 10),
                  ],
                ),
                child: Row(
                  children: [
                    CircleAvatar(
                      radius: 25,
                      backgroundImage: AssetImage(
                        AlianImage[selectedRole] ?? "assets/image/people.png",
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.cream,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                        child: Text(
                          aiMsg,
                          style: const TextStyle(fontSize: 14),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
