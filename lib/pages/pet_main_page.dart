import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:convert';
import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'pet_first_page.dart';
import 'pet_growth_album_page.dart';
import 'package:alian_app_2_0/global.dart';
import '../services/user_sync_service.dart';

class PetMainPage extends StatefulWidget {
  final String selectedChar;
  final String selectedPet;
  final String userId;

  const PetMainPage({
    super.key,
    required this.selectedChar,
    required this.selectedPet,
    required this.userId,
  });

  @override
  State<PetMainPage> createState() => _PetMainPageState();
}

class _PetMainPageState extends State<PetMainPage> {
  double hunger = 100;
  double clean = 100;
  double mood = 100;
  int growthExp = 0;

  Timer? decayTimer;
  Timer? aiTalkTimer;

  bool isShopOpen = false;
  bool isBagOpen = false;
  bool isHistoryOpen = false;
  bool isSettingOpen = false;
  String currentShopTab = 'food';
  String aiTalk = '等待和小宠互动～';

  List<Map<String, dynamic>> bagItems = [];
  int userLove = 100;
  List<Map<String, dynamic>> dailyTasks = [];
  String todayDate = '';
  String qaQuestion = '';
  String qaAnswer = '';
  bool qaCompleted = false;
  bool qaLoading = false;
  bool challengeCompleted = false;
  bool challengeLoading = false;
  int challengeRound = 0;
  int challengeScore = 0;
  List<Map<String, dynamic>> challengeQuestions = [];

  /// 方法级防重：UI 的 loading 标记只挡界面，挡不住同一帧的连点 / 并发调用
  bool _qaSubmitting = false;
  bool _challengeFinishing = false;
  final Set<String> _taskProgressInFlight = <String>{};
  List<Map<String, dynamic>> roomFurniture = [];
  String roomWallpaper = '0xFFFCE7F3';
  Map<String, dynamic> equippedCostumes = {};
  Set<int> completedChallenges = {};
  String challengeFilter = '全部';

  late String currentChar;
  late String currentPet;
  late String currentUserId;

  String _lastStage = ''; // 上次已知的成长阶段（用于检测升级）

  final Map<String, String> _charAvatars = {
    '言伶': 'assets/image/1.jpg',
    '沈颜': 'assets/image/2.jpg',
    '陈斯年': 'assets/image/3.jpg',
    '谢意': 'assets/image/4.jpg',
    '白昇': 'assets/image/5.jpg',
    '司木楠': 'assets/image/6.jpg',
  };

  @override
  void initState() {
    super.initState();
    currentUserId = widget.userId;
    currentChar = widget.selectedChar;
    currentPet = widget.selectedPet;
    _initAllData();
    _startDecayTimer();
    _startAiTalkTimer();
    _getAiTalk();
    // 监听全局 Love 变化
    globalLoveNotifier.addListener(_onLoveChanged);
  }

  @override
  void dispose() {
    decayTimer?.cancel();
    aiTalkTimer?.cancel();
    globalLoveNotifier.removeListener(_onLoveChanged);
    super.dispose();
  }

  void _onLoveChanged() {
    if (mounted) {
      setState(() => userLove = globalLoveNotifier.value);
    }
  }

  Future<void> _initAllData() async {
    await _loadPetStatus();
    await _loadUserLove();
    await _loadBagItems();
    await _loadDailyTasks();
    await _loadDailyQA();
    await _loadChallengeStatus();
    await _loadRoomData();
    await _loadCostumes();
    await _loadLoveChallenges();
    unawaited(_checkLowStatusAndNotify());
  }

  Future<void> _loadPetStatus() async {
    final supabase = Supabase.instance.client;

    try {
      final response = await supabase
          .from(tablepets)
          .select()
          .eq('user_id', currentUserId)
          .maybeSingle();

      if (response != null) {
        setState(() {
          hunger = (response['hunger'] as int).toDouble();
          clean = (response['clean'] as int).toDouble();
          mood = (response['mood'] as int).toDouble();
          growthExp = response['growth_exp'] ?? 0;
          currentChar = response['partner'];
          currentPet = response['pet_type'];
          currentUserId = response['user_id'];
          _lastStage = PetConfig.getGrowthStage(growthExp);
        });
      } else {
        print("⚠️ 数据库中没有宠物数据，使用默认值");
      }
    } catch (e) {
      print('❌ 加载宠物状态失败：$e');
    }
  }

  Future<void> _loadUserLove() async {
    final supabase = Supabase.instance.client;

    try {
      final response = await supabase
          .from(tableusers)
          .select('love')
          .eq('id', currentUserId)
          .limit(1)
          .maybeSingle();
      if (!mounted || response == null) return;

      setState(() {
        userLove = (response['love'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      print('加载Love值失败：$e');
    }
  }

  Future<void> _loadBagItems() async {
    final supabase = Supabase.instance.client;

    try {
      final response = await supabase
          .from(bags)
          .select()
          .eq('user_id', currentUserId);

      setState(() {
        bagItems = List<Map<String, dynamic>>.from(response);
      });
    } catch (e) {
      print('加载背包失败：$e');
    }
  }

  // 每天最多生成/保留的任务数
  static const int _dailyTaskCount = 5;
  // 跨页面实例共享的生成锁，防止进入页面瞬间重复生成任务导致翻倍
  static bool _dailyTaskGenerating = false;

  Future<void> _loadDailyTasks() async {
    final supabase = Supabase.instance.client;
    todayDate = DateTime.now().toString().split(' ')[0];

    List<Map<String, dynamic>> existing = [];
    try {
      final response = await supabase
          .from('pet_daily_tasks')
          .select()
          .eq('user_id', currentUserId)
          .eq('task_date', todayDate);
      existing = List<Map<String, dynamic>>.from(response);
    } catch (e) {
      print('加载每日任务失败：$e');
    }

    // 历史翻倍残留的多余任务：清理到只剩5个（已完成优先，其余按id保留最早）
    if (existing.length > _dailyTaskCount) {
      existing.sort((a, b) {
        final ca = (a['completed'] ?? false) ? 0 : 1;
        final cb = (b['completed'] ?? false) ? 0 : 1;
        if (ca != cb) return ca.compareTo(cb);
        return ((a['id'] ?? 0) as num).compareTo((b['id'] ?? 0) as num);
      });
      final keep = existing.take(_dailyTaskCount).toList();
      try {
        for (final extra in existing.skip(_dailyTaskCount)) {
          await supabase.from('pet_daily_tasks').delete().eq('id', extra['id']);
        }
      } catch (e) {
        print('清理多余每日任务失败：$e');
      }
      existing = keep;
    }

    // 已有5个 → 原样展示（含当日完成状态，退出重进不重置）
    if (existing.length >= _dailyTaskCount) {
      if (mounted) setState(() => dailyTasks = existing);
      return;
    }

    // 不足5个 → 需补齐/生成；用共享锁串行化，避免翻倍
    if (_dailyTaskGenerating) {
      await Future.delayed(const Duration(milliseconds: 500));
      if (!mounted) return;
      return _loadDailyTasks();
    }
    _dailyTaskGenerating = true;
    try {
      final haveNames = existing
          .map<String>((t) => (t['task_name'] ?? '').toString())
          .toSet();
      final allTasks = List<Map<String, dynamic>>.from(PetConfig.taskPool);
      allTasks.shuffle();
      var toInsert = _dailyTaskCount - existing.length;
      for (final task in allTasks) {
        if (toInsert <= 0) break;
        final name = (task['name'] ?? '').toString();
        if (haveNames.contains(name)) continue;
        haveNames.add(name);
        await supabase.from('pet_daily_tasks').insert({
          'user_id': currentUserId,
          'task_name': name,
          'task_type': task['type'],
          'target_count': task['target'],
          'current_count': 0,
          'reward': task['reward'],
          'completed': false,
          'task_date': todayDate,
          'icon': task['icon'],
        });
        toInsert--;
      }
    } catch (e) {
      print('生成每日任务失败：$e');
    } finally {
      _dailyTaskGenerating = false;
    }

    try {
      final reloaded = await supabase
          .from('pet_daily_tasks')
          .select()
          .eq('user_id', currentUserId)
          .eq('task_date', todayDate);
      if (mounted) {
        setState(() {
          dailyTasks = List<Map<String, dynamic>>.from(reloaded);
        });
      }
    } catch (e) {
      print('刷新每日任务失败：$e');
    }
  }

  /// 重新拉当天任务，用于并发冲突后对齐数据库真实进度
  Future<void> _reloadDailyTasksFromDb() async {
    try {
      final reloaded = await Supabase.instance.client
          .from('pet_daily_tasks')
          .select()
          .eq('user_id', currentUserId)
          .eq('task_date', todayDate);
      if (mounted) {
        setState(() {
          dailyTasks = List<Map<String, dynamic>>.from(reloaded);
        });
      }
    } catch (e) {
      debugPrint('刷新每日任务失败：$e');
    }
  }

  /// 推进每日任务进度。
  ///
  /// 防重复发奖：
  /// 1. 同一类任务在本机串行执行，连点 / 同时触发只会有一个请求在跑；
  /// 2. 数据库用 `completed = false` + 旧进度做条件更新，
  ///    只有真正抢到这一行的那一次才发奖励；
  /// 3. 抢不到（别的设备已经改过）就重新拉一次任务，不在本地凭空加钱。
  Future<void> _updateTaskProgress(String taskType, {int increment = 1}) async {
    if (_taskProgressInFlight.contains(taskType)) return;
    _taskProgressInFlight.add(taskType);
    try {
      final supabase = Supabase.instance.client;
      for (final task in List<Map<String, dynamic>>.from(dailyTasks)) {
        if (task['task_type'] != taskType) continue;
        if (task['completed'] == true) continue;

        final taskId = task['id'];
        final oldCount = ((task['current_count'] ?? 0) as num).toInt();
        final target = ((task['target_count'] ?? 1) as num).toInt();
        final newCount = oldCount + increment;
        final completed = newCount >= target;

        try {
          final base = supabase
              .from('pet_daily_tasks')
              .update({'current_count': newCount, 'completed': completed})
              .eq('id', taskId)
              .eq('completed', false);
          final updated =
              await (oldCount == 0
                      ? base.or('current_count.eq.0,current_count.is.null')
                      : base.eq('current_count', oldCount))
                  .select('id');

          // 没抢到 = 别的操作 / 别的设备已经推进过这条任务，不能再发奖
          if (updated.isEmpty) {
            await _reloadDailyTasksFromDb();
            continue;
          }

          setState(() {
            task['current_count'] = newCount;
            task['completed'] = completed;
          });

          if (!completed) continue;

          final rewardInt = ((task['reward'] ?? 5) as num).toInt();
          final newBalance = await creditLove(rewardInt);
          if (newBalance == null) {
            // 发奖失败：把完成标记退回，允许下次重试，不能吞掉奖励
            try {
              await supabase
                  .from('pet_daily_tasks')
                  .update({'completed': false})
                  .eq('id', taskId);
            } catch (_) {}
            if (mounted) setState(() => task['completed'] = false);
            continue;
          }

          try {
            await supabase.from(lovetransactions).insert({
              'user_id': currentUserId,
              'transaction_type': 'income',
              'amount': rewardInt,
              'description': '完成日常任务「${task['task_name']}」',
              'created_at': DateTime.now().toIso8601String(),
            });
          } catch (e) {
            debugPrint('任务奖励流水写入失败(不阻塞): $e');
          }

          if (mounted) {
            setState(() => userLove = newBalance);
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text('🎉 任务完成「${task['task_name']}」！Love+$rewardInt'),
              ),
            );
          }
        } catch (e) {
          print('更新任务进度失败：$e');
        }
      }
    } finally {
      _taskProgressInFlight.remove(taskType);
    }
  }

  Future<void> _loadDailyQA() async {
    final supabase = Supabase.instance.client;
    try {
      final response = await supabase
          .from('pet_daily_qa')
          .select()
          .eq('user_id', currentUserId)
          .eq('task_date', todayDate)
          .limit(1)
          .maybeSingle();

      if (response != null) {
        setState(() {
          qaQuestion = response['question'] ?? '';
          qaAnswer = response['answer'] ?? '';
          qaCompleted = response['completed'] ?? false;
        });
      }
    } catch (e) {
      print('加载每日问答失败：$e');
    }

    // 本地备份兜底：DB查询失败/无记录时从本地恢复当天状态
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('pet_qa_$currentUserId');
      if (saved != null) {
        final data = json.decode(saved) as Map<String, dynamic>;
        if (data['date'] == todayDate) {
          setState(() {
            if ((data['qa_completed'] ?? false) == true) {
              qaCompleted = true;
              qaQuestion = data['question'] ?? qaQuestion;
              qaAnswer = data['answer'] ?? qaAnswer;
            }
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _generateQA() async {
    setState(() => qaLoading = true);
    try {
      final response = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content": "你是$currentChar，正在和用户一起养一只$currentPet。",
          },
          {
            "role": "user",
            "content":
                "请用轻松有趣的语气，问用户一个关于爱情、生活、性格、宠物、趣味知识的简短问题（20字以内），只要问题本身，不要回答。",
          },
        ],
      );

      final data = json.decode(response.body);
      final reply = extractReply(data);

      if (reply.isNotEmpty) {
        setState(() {
          qaQuestion = reply;
          qaCompleted = false;
          qaAnswer = '';
          qaLoading = false;
        });

        final supabase = Supabase.instance.client;
        await supabase.from('pet_daily_qa').upsert({
          'user_id': currentUserId,
          'question': reply,
          'answer': '',
          'completed': false,
          'task_date': todayDate,
        }, onConflict: 'user_id, task_date');
      } else {
        _useFallbackQuestion();
      }
    } catch (e) {
      print('生成问答失败：$e');
      _useFallbackQuestion();
    }
  }

  void _useFallbackQuestion() {
    final fallbackQuestions = [
      '今天你最开心的事是什么？',
      '如果你能拥有一种超能力，你想要什么？',
      '你最喜欢宠物做的什么动作？',
      '你最近学到的一个新技能是什么？',
      '如果明天放假，你最想做什么？',
      '你小时候最喜欢的玩具是什么？',
      '你最近看过最有趣的电影是什么？',
      '你最喜欢的一道菜是什么？',
      '你最想去旅行的地方是哪里？',
      '你今天有没有帮助到别人？',
      '如果你能变成任何动物，你想变成什么？',
      '你最喜欢的一首歌是什么？',
      '你今天有没有对谁说过谢谢？',
      '你最近看过最有趣的书是什么？',
      '你最喜欢的一种天气是什么？',
    ];
    final q = fallbackQuestions[DateTime.now().day % fallbackQuestions.length];
    setState(() {
      qaQuestion = q;
      qaCompleted = false;
      qaAnswer = '';
      qaLoading = false;
    });
    Supabase.instance.client.from('pet_daily_qa').upsert({
      'user_id': currentUserId,
      'question': q,
      'answer': '',
      'completed': false,
      'task_date': todayDate,
    }, onConflict: 'user_id, task_date');
  }

  Future<void> _submitQA(String answer) async {
    if (answer.trim().isEmpty || qaQuestion.isEmpty) return;
    // 方法级防重：弹窗上的 loading 挡不住同一帧的重复提交
    if (_qaSubmitting || qaCompleted) return;
    _qaSubmitting = true;

    setState(() => qaLoading = true);

    try {
      final response = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content": "你是$currentChar。用户回答了你的问题，请用简短温暖的话回应（20字以内），夸奖或鼓励用户。",
          },
          {"role": "user", "content": "问题：$qaQuestion\n我的回答：$answer"},
        ],
      );

      final data = json.decode(response.body);
      final reply = extractReply(data);

      final supabase = Supabase.instance.client;
      // 只有把今天的记录从「未完成」改成「已完成」的那一次才发奖励；
      // 命中 0 行说明今天已经完成过（或记录不存在），不能再加 Love。
      final updated = await supabase
          .from('pet_daily_qa')
          .update({'answer': answer, 'completed': true})
          .eq('user_id', currentUserId)
          .eq('task_date', todayDate)
          .eq('completed', false)
          .select('id');

      if (updated.isEmpty) {
        if (mounted) {
          setState(() => qaLoading = false);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('今日问答已经完成过啦')));
        }
        await _loadDailyQA();
        return;
      }

      final rewardAmount = 10;
      final newBalance = await creditLove(rewardAmount);
      if (newBalance == null) {
        // 发奖失败：把完成标记退回，允许下次重试，不能白答
        try {
          await supabase
              .from('pet_daily_qa')
              .update({'completed': false})
              .eq('user_id', currentUserId)
              .eq('task_date', todayDate);
        } catch (_) {}
        if (mounted) {
          setState(() => qaLoading = false);
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('奖励发放失败，请稍后再试')));
        }
        return;
      }

      setState(() {
        qaAnswer = answer;
        qaCompleted = true;
        qaLoading = false;
        userLove = newBalance;
      });

      // 本地备份当天QA完成状态
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString('pet_qa_$currentUserId');
        final Map<String, dynamic> data = saved != null
            ? json.decode(saved) as Map<String, dynamic>
            : {};
        data['date'] = todayDate;
        data['qa_completed'] = true;
        data['question'] = qaQuestion;
        data['answer'] = answer;
        if (data['challenge_completed'] != true) {
          data['challenge_completed'] = false;
        }
        await UserSyncService.instance.setString(
          'pet_qa_$currentUserId',
          json.encode(data),
        );
      } catch (_) {}

      try {
        await supabase.from(lovetransactions).insert({
          'user_id': currentUserId,
          'transaction_type': 'income',
          'amount': rewardAmount,
          'description': '完成每日问答',
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('问答奖励流水写入失败(不阻塞): $e');
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('💕 $reply  Love+$rewardAmount')),
        );
      }
    } catch (e) {
      print('提交问答失败：$e');
      if (mounted) setState(() => qaLoading = false);
    } finally {
      _qaSubmitting = false;
    }
  }

  Future<void> _loadChallengeStatus() async {
    // 先读本地存档，确保退出重进不重置
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString('pet_qa_$currentUserId');
      if (saved != null) {
        final data = json.decode(saved);
        if (data['date'] == todayDate && data['challenge_completed'] == true) {
          setState(() {
            challengeCompleted = true;
          });
        }
      }
    } catch (_) {}

    final supabase = Supabase.instance.client;
    try {
      final response = await supabase
          .from('pet_daily_qa')
          .select()
          .eq('user_id', currentUserId)
          .eq('task_date', todayDate)
          .limit(1)
          .maybeSingle();

      if (response != null) {
        final chDone = (response['challenge_completed'] ?? false) == true;
        // 只把状态往上置，不用数据库里的 false 覆盖已完成（本地台账可能更准）
        if (chDone && mounted) {
          setState(() => challengeCompleted = true);
        }
      }
    } catch (e) {
      print('加载默契挑战状态失败：$e');
    }
  }

  Future<void> _loadRoomData() async {
    final supabase = Supabase.instance.client;
    try {
      final response = await supabase
          .from('pet_room')
          .select()
          .eq('user_id', currentUserId)
          .limit(1)
          .maybeSingle();

      if (response != null) {
        setState(() {
          roomWallpaper = response['wallpaper'] ?? '0xFFFCE7F3';
          roomFurniture = List<Map<String, dynamic>>.from(
            response['furniture'] ?? [],
          );
        });
      }
    } catch (e) {
      print('加载小屋数据失败：$e');
    }
  }

  /// 保存小屋数据；返回 false 表示没写进数据库（调用方要退款）
  Future<bool> _saveRoomData() async {
    final supabase = Supabase.instance.client;
    try {
      final existing = await supabase
          .from('pet_room')
          .select('id')
          .eq('user_id', currentUserId)
          .limit(1)
          .maybeSingle();

      if (existing != null) {
        await supabase
            .from('pet_room')
            .update({
              'wallpaper': roomWallpaper,
              'furniture': roomFurniture,
              'updated_at': DateTime.now().toIso8601String(),
            })
            .eq('id', existing['id']);
      } else {
        await supabase.from('pet_room').insert({
          'user_id': currentUserId,
          'wallpaper': roomWallpaper,
          'furniture': roomFurniture,
        });
      }
      return true;
    } catch (e) {
      print('保存小屋数据失败：$e');
      return false;
    }
  }

  Future<void> _buyFurniture(String itemName) async {
    await _loadUserLove();
    final item = PetConfig.furnitureItems[itemName];
    if (item == null) return;

    final price = item['price'] as int;

    if (userLove < price) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final supabase = Supabase.instance.client;

    // 先扣款；后面发货写库失败必须退款，不能扣了 Love 却没东西
    final newLove = await spendLove(price);
    if (newLove == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final furnitureItem = {
      'name': itemName,
      'emoji': item['emoji'],
      'slot': item['slot'],
    };
    setState(() {
      userLove = newLove;
      roomFurniture.add(furnitureItem);
    });

    final saved = await _saveRoomData();
    if (!saved) {
      // 发货失败：撤回本地家具并把 Love 退回
      if (mounted) {
        setState(() => roomFurniture.remove(furnitureItem));
      }
      await creditLove(price);
      await _loadUserLove();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('购买失败，Love 已退回')));
      }
      return;
    }

    try {
      await supabase.from(lovetransactions).insert({
        'user_id': currentUserId,
        'transaction_type': 'expense',
        'amount': -price,
        'description': '购买$itemName（小屋装扮）',
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('购买家具流水写入失败(不阻塞): $e');
    }

    await _loadUserLove();

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('购买$itemName成功！Love-$price')));
    }
  }

  Future<void> _changeWallpaper(String color, int price) async {
    await _loadUserLove();
    if (userLove < price) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final supabase = Supabase.instance.client;

    final newLove = await spendLove(price);
    if (newLove == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final prevWallpaper = roomWallpaper;
    setState(() {
      userLove = newLove;
      roomWallpaper = color;
    });

    final saved = await _saveRoomData();
    if (!saved) {
      if (mounted) {
        setState(() => roomWallpaper = prevWallpaper);
      }
      await creditLove(price);
      await _loadUserLove();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('更换失败，Love 已退回')));
      }
      return;
    }

    try {
      await supabase.from(lovetransactions).insert({
        'user_id': currentUserId,
        'transaction_type': 'expense',
        'amount': -price,
        'description': '更换小屋墙纸',
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('更换壁纸流水写入失败(不阻塞): $e');
    }

    await _loadUserLove();
  }

  void _removeFurniture(int index) {
    setState(() {
      roomFurniture.removeAt(index);
    });
    _saveRoomData();
  }

  Future<void> _loadCostumes() async {
    final supabase = Supabase.instance.client;
    try {
      final response = await supabase
          .from('pet_costumes')
          .select()
          .eq('user_id', currentUserId)
          .limit(1)
          .maybeSingle();

      if (response != null) {
        setState(() {
          equippedCostumes = Map<String, dynamic>.from(
            response['equipped'] ?? {},
          );
        });
      }
    } catch (e) {
      print('加载装扮失败：$e');
    }
  }

  Future<void> _buyCostume(String itemName) async {
    await _loadUserLove();
    final item = PetConfig.costumeItems[itemName];
    if (item == null) return;

    final price = item['price'] as int;

    if (userLove < price) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final supabase = Supabase.instance.client;

    final newLove = await spendLove(price);
    if (newLove == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final slot = item['slot'] as String;
    final prevCostume = equippedCostumes[slot];
    setState(() {
      userLove = newLove;
      equippedCostumes[slot] = {'name': itemName, 'emoji': item['emoji']};
    });

    final saved = await _saveCostumes();
    if (!saved) {
      if (mounted) {
        setState(() {
          if (prevCostume == null) {
            equippedCostumes.remove(slot);
          } else {
            equippedCostumes[slot] = prevCostume;
          }
        });
      }
      await creditLove(price);
      await _loadUserLove();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('购买失败，Love 已退回')));
      }
      return;
    }

    try {
      await supabase.from(lovetransactions).insert({
        'user_id': currentUserId,
        'transaction_type': 'expense',
        'amount': -price,
        'description': '购买$itemName（宠物装扮）',
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('购买装扮流水写入失败(不阻塞): $e');
    }

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('给宠物戴上了$itemName！')));
    }
  }

  Future<void> _unequipCostume(String slot) async {
    setState(() {
      equippedCostumes.remove(slot);
    });
    await _saveCostumes();
  }

  /// 保存装扮；返回 false 表示没写进数据库（调用方要退款）
  Future<bool> _saveCostumes() async {
    final supabase = Supabase.instance.client;
    try {
      final existing = await supabase
          .from('pet_costumes')
          .select('id')
          .eq('user_id', currentUserId)
          .limit(1)
          .maybeSingle();

      if (existing != null) {
        await supabase
            .from('pet_costumes')
            .update({
              'equipped': equippedCostumes,
              'updated_at': DateTime.now().toIso8601String(),
            })
            .eq('id', existing['id']);
      } else {
        await supabase.from('pet_costumes').insert({
          'user_id': currentUserId,
          'equipped': equippedCostumes,
        });
      }
      return true;
    } catch (e) {
      print('保存装扮失败：$e');
      return false;
    }
  }

  Future<void> _loadLoveChallenges() async {
    final supabase = Supabase.instance.client;
    try {
      final response = await supabase
          .from('pet_love_challenges')
          .select()
          .eq('user_id', currentUserId)
          .maybeSingle();

      if (response != null) {
        final List<dynamic> completedList = response['completed_items'] ?? [];
        setState(() {
          completedChallenges = Set<int>.from(completedList);
        });
      }
    } catch (e) {
      print('加载爱情清单失败：$e');
    }
  }

  Future<void> _toggleChallenge(int index) async {
    final supabase = Supabase.instance.client;
    setState(() {
      if (completedChallenges.contains(index)) {
        completedChallenges.remove(index);
      } else {
        completedChallenges.add(index);
      }
    });

    try {
      final existing = await supabase
          .from('pet_love_challenges')
          .select('id')
          .eq('user_id', currentUserId)
          .maybeSingle();

      if (existing != null) {
        await supabase
            .from('pet_love_challenges')
            .update({
              'completed_items': completedChallenges.toList(),
              'completed_count': completedChallenges.length,
              'updated_at': DateTime.now().toIso8601String(),
            })
            .eq('id', existing['id']);
      } else {
        await supabase.from('pet_love_challenges').insert({
          'user_id': currentUserId,
          'completed_items': completedChallenges.toList(),
          'completed_count': completedChallenges.length,
        });
      }
    } catch (e) {
      print('保存爱情清单失败：$e');
    }
  }

  Future<void> _startChallenge() async {
    setState(() {
      challengeLoading = true;
      challengeRound = 0;
      challengeScore = 0;
      challengeQuestions = [];
    });

    try {
      for (int i = 0; i < 3; i++) {
        final response = await callOpenRouter(
          messages: [
            {
              "role": "system",
              "content":
                  "你是$currentChar。请出一道关于你自己的趣味选择题，让用户猜你的喜好或性格。格式严格如下（不要任何其他内容）：\n问题：xxx\nA. xxx\nB. xxx\nC. xxx\n正确答案：X",
            },
            {"role": "user", "content": "请出一道关于你自己的选择题。"},
          ],
        );

        final data = json.decode(response.body);
        final reply = extractReply(data);

        if (reply.isNotEmpty) {
          final lines = reply
              .split('\n')
              .where((l) => l.trim().isNotEmpty)
              .toList();
          String question = '';
          List<String> options = [];
          String correct = '';

          for (final line in lines) {
            final trimmed = line.trim();
            if (trimmed.startsWith('问题：') || trimmed.startsWith('问题:')) {
              question = trimmed.replaceFirst(RegExp(r'问题[：:]'), '').trim();
            } else if (trimmed.startsWith(RegExp(r'^[A-C][.、．]'))) {
              options.add(
                trimmed.replaceFirst(RegExp(r'^[A-C][.、．]'), '').trim(),
              );
            } else if (trimmed.startsWith('正确答案') || trimmed.startsWith('答案')) {
              correct = trimmed
                  .replaceFirst(RegExp(r'正确答案[：:]|答案[：:]'), '')
                  .trim()
                  .toUpperCase();
              if (correct.isNotEmpty) correct = correct[0];
            }
          }

          if (question.isNotEmpty &&
              options.length == 3 &&
              correct.isNotEmpty) {
            challengeQuestions.add({
              'question': question,
              'options': options,
              'correct': correct,
            });
          }
        }
      }

      if (challengeQuestions.length < 3) {
        // AI生成不足时，从预设池随机抽取补足
        final pool = [
          {
            'question': '我最喜欢的食物类型是？',
            'options': ['甜食', '辣的食物', '清淡的食物'],
            'correct': 'A',
          },
          {
            'question': '我生气的时候会怎么做？',
            'options': ['大吵大闹', '安静不说话', '转身就走'],
            'correct': 'B',
          },
          {
            'question': '我最珍惜的回忆是？',
            'options': ['第一次见面', '一起旅行', '一起吃饭'],
            'correct': 'A',
          },
          {
            'question': '我最喜欢的季节是？',
            'options': ['春天', '夏天', '冬天'],
            'correct': 'C',
          },
          {
            'question': '我最想去的地方是？',
            'options': ['海边', '山里', '城市'],
            'correct': 'A',
          },
          {
            'question': '我最喜欢的动物是？',
            'options': ['猫', '狗', '兔子'],
            'correct': 'B',
          },
          {
            'question': '我周末最喜欢做什么？',
            'options': ['宅在家', '出去玩', '学习'],
            'correct': 'A',
          },
          {
            'question': '我最害怕什么？',
            'options': ['黑', '虫子', '孤独'],
            'correct': 'B',
          },
          {
            'question': '我最喜欢的水果是？',
            'options': ['苹果', '草莓', '西瓜'],
            'correct': 'C',
          },
          {
            'question': '我最喜欢的颜色是？',
            'options': ['粉色', '蓝色', '白色'],
            'correct': 'A',
          },
        ];
        pool.shuffle();
        // 补足到3题
        while (challengeQuestions.length < 3 && pool.isNotEmpty) {
          challengeQuestions.add(pool.removeLast());
        }
      }

      setState(() {
        challengeRound = 0;
        challengeScore = 0;
        challengeLoading = false;
      });
    } catch (e) {
      print('生成默契挑战失败：$e');
      challengeQuestions = [
        {
          'question': '我最喜欢的食物类型是？',
          'options': ['甜食', '辣的食物', '清淡的食物'],
          'correct': 'A',
        },
        {
          'question': '我生气的时候会怎么做？',
          'options': ['大吵大闹', '安静不说话', '转身就走'],
          'correct': 'B',
        },
        {
          'question': '我最珍惜的回忆是？',
          'options': ['第一次见面', '一起旅行', '一起吃饭'],
          'correct': 'A',
        },
      ];
      setState(() => challengeLoading = false);
    }
  }

  Future<void> _answerChallenge(String answer) async {
    if (challengeRound >= 3) return;

    final q = challengeQuestions[challengeRound];
    final isCorrect = answer.toUpperCase() == q['correct'];

    setState(() {
      if (isCorrect) challengeScore++;
      challengeRound++;
    });

    if (challengeRound >= 3) {
      await _finishChallenge();
    }
  }

  /// 每天的默契挑战奖励只发一次。
  ///
  /// 顺序改成「先占完成标记 → 再发奖」：
  /// 1. 本机台账 `challenge_claimed_<uid>` 记录今天已结算（数据库缺列时兜底）；
  /// 2. 数据库用 `challenge_completed = false` 做条件更新，
  ///    只有真正把 false 改成 true 的那一次才加 Love；
  /// 3. 发奖失败就把标记改回 false，允许重试，不会吞掉奖励。
  String get _challengeClaimKey => 'challenge_claimed_$currentUserId';

  Future<void> _finishChallenge() async {
    if (_challengeFinishing) return;
    _challengeFinishing = true;
    try {
      int reward = 0;
      String msg = '';
      if (challengeScore == 3) {
        reward = 20;
        msg = '🎉 全部答对！完美默契！Love+$reward';
      } else if (challengeScore == 2) {
        reward = 12;
        msg = '👍 答对2题，默契不错！Love+$reward';
      } else if (challengeScore == 1) {
        reward = 5;
        msg = '😅 答对1题，还需加油！Love+$reward';
      } else {
        reward = 2;
        msg = '💔 一题都没对…但安慰奖还是有的！Love+$reward';
      }

      final supabase = Supabase.instance.client;
      final prefs = await SharedPreferences.getInstance();
      final claimKey = _challengeClaimKey;
      if (prefs.getString(claimKey) == todayDate) {
        if (mounted) setState(() => challengeCompleted = true);
        return;
      }

      Map<String, dynamic>? qaRow;
      try {
        qaRow = await supabase
            .from('pet_daily_qa')
            .select()
            .eq('user_id', currentUserId)
            .eq('task_date', todayDate)
            .limit(1)
            .maybeSingle();
      } catch (_) {
        qaRow = null;
      }

      // 先抢占今天的「挑战完成」标记；null = 数据库缺列/不可用，退回本机台账
      bool? dbClaimed;
      if (qaRow != null) {
        try {
          final updated = await supabase
              .from('pet_daily_qa')
              .update({
                'challenge_completed': true,
                'challenge_score': challengeScore,
              })
              .eq('id', qaRow['id'])
              .eq('challenge_completed', false)
              .select('id');
          dbClaimed = updated.isNotEmpty;
        } catch (e) {
          debugPrint('默契挑战完成标记写入失败（按本机台账兜底）: $e');
          dbClaimed = null;
        }
      } else {
        try {
          await supabase.from('pet_daily_qa').insert({
            'user_id': currentUserId,
            'question': '',
            'answer': '',
            'completed': false,
            'task_date': todayDate,
            'challenge_completed': true,
            'challenge_score': challengeScore,
          });
          dbClaimed = true;
        } catch (e) {
          print('默契挑战入库失败（按本机台账兜底）: $e');
          dbClaimed = null;
        }
      }

      if (dbClaimed == false) {
        // 数据库里已经是完成状态：今天结算过了，不再发奖
        await prefs.setString(claimKey, todayDate);
        if (mounted) setState(() => challengeCompleted = true);
        return;
      }

      final newBalance = await creditLove(reward);
      if (newBalance == null) {
        // 发奖失败：回滚完成标记，允许下次重试
        if (dbClaimed == true) {
          try {
            await supabase
                .from('pet_daily_qa')
                .update({'challenge_completed': false})
                .eq('user_id', currentUserId)
                .eq('task_date', todayDate);
          } catch (_) {}
        }
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('奖励发放失败，请稍后再试')));
        }
        return;
      }

      await prefs.setString(claimKey, todayDate);

      // 本地备份：退出重进不重置（即使DB列缺失也能恢复）
      try {
        final saved = prefs.getString('pet_qa_$currentUserId');
        final Map<String, dynamic> data = saved != null
            ? json.decode(saved) as Map<String, dynamic>
            : {};
        data['date'] = todayDate;
        data['challenge_completed'] = true;
        data['challenge_score'] = challengeScore;
        if (qaRow != null) {
          data['question'] = qaRow['question'] ?? '';
          data['answer'] = qaRow['answer'] ?? '';
          data['qa_completed'] = qaRow['completed'] ?? false;
        }
        await UserSyncService.instance.setString(
          'pet_qa_$currentUserId',
          json.encode(data),
        );
      } catch (_) {}

      try {
        await supabase.from(lovetransactions).insert({
          'user_id': currentUserId,
          'transaction_type': 'income',
          'amount': reward,
          'description': '默契挑战得分$challengeScore/3',
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('默契挑战流水写入失败(不阻塞): $e');
      }

      if (mounted) {
        setState(() {
          userLove = newBalance;
          challengeCompleted = true;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (e) {
      print('保存默契挑战结果失败：$e');
    } finally {
      _challengeFinishing = false;
    }
  }

  void _startDecayTimer() {
    decayTimer = Timer.periodic(PetConfig.decayInterval, (timer) async {
      setState(() {
        hunger = (hunger - PetConfig.decayRate).clamp(0, 100);
        clean = (clean - PetConfig.decayRate).clamp(0, 100);
        mood = (mood - PetConfig.decayRate).clamp(0, 100);
      });

      await _syncPetStatusToDB();

      if (hunger <= 0 || clean <= 0 || mood <= 0) {
        _handlePetDeath();
      }
    });
  }

  Future<void> _syncPetStatusToDB() async {
    final supabase = Supabase.instance.client;

    try {
      await supabase
          .from(tablepets)
          .update({
            'hunger': hunger.toInt(),
            'clean': clean.toInt(),
            'mood': mood.toInt(),
            'growth_exp': growthExp,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('user_id', currentUserId);
    } catch (e) {
      print('❌ 同步宠物状态失败：$e');
    }
  }

  // 检测成长阶段升级，跨级时写入成长相册
  Future<bool> _recordStageIfChanged() async {
    final newStage = PetConfig.getGrowthStage(growthExp);
    if (newStage == _lastStage) return false;
    final oldStage = _lastStage;
    setState(() => _lastStage = newStage);
    try {
      await Supabase.instance.client.from(petGrowthAlbum).insert({
        'user_id': currentUserId,
        'pet_type': currentPet,
        'partner': currentChar,
        'stage': newStage,
        'exp': growthExp,
        'note': '$oldStage → $newStage',
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('成长相册记录失败: $e');
    }
    return true;
  }

  // 长时间没照顾（离线见底）提醒：低状态时弹窗 + 角色发消息
  Future<void> _checkLowStatusAndNotify() async {
    if (hunger > 20 && clean > 20 && mood > 20) return;
    if (todayDate.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'pet_low_notified_${currentUserId}_$todayDate';
      if (prefs.getBool(key) ?? false) return;
      await prefs.setBool(key, true);

      final lowList = <String>[
        if (hunger <= 20) '饥饿 ${hunger.toInt()}%',
        if (clean <= 20) '干净 ${clean.toInt()}%',
        if (mood <= 20) '心情 ${mood.toInt()}%',
      ];

      // 让角色发一条关心消息到聊天
      try {
        final table = getChatTableByName(currentChar);
        if (table.isNotEmpty) {
          await Supabase.instance.client.from(table).insert({
            'sender': 'ai',
            'message': '好久没来看小$currentPet了，它有点没精神…我们一起去照顾它好不好？',
            'image_path': null,
            'create_time': DateTime.now().toIso8601String(),
            'user_id': currentUserId,
          });
          onCharacterReplied(currentChar);
        }
      } catch (e) {
        debugPrint('离线见底提醒消息发送失败: $e');
      }

      if (mounted) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(20),
              ),
              title: const Text(
                '⚠️ 小宠状态见底了！',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Color(0xFFE53935),
                ),
              ),
              content: Text(
                '你好久没来看它了，现在：\n${lowList.join('，')}\n\n$currentChar 很担心它~',
                textAlign: TextAlign.center,
                style: const TextStyle(height: 1.5),
              ),
              actions: [
                Center(
                  child: TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text(
                      '我这就去照顾它！',
                      style: TextStyle(color: AppColors.pinkDeep, fontSize: 16),
                    ),
                  ),
                ),
              ],
            ),
          );
        });
      }
    } catch (e) {
      debugPrint('离线见底提醒失败: $e');
    }
  }

  Future<void> _handlePetDeath() async {
    decayTimer?.cancel();
    final supabase = Supabase.instance.client;

    String reason;
    if (hunger <= 0) {
      reason = '饥饿致死';
    } else if (clean <= 0) {
      reason = '因长期不清洁而生病死亡';
    } else {
      reason = '因长期不陪伴而抑郁而终';
    }

    await supabase.from(petdead).insert({
      'user_id': currentUserId,
      'pet_type': currentPet,
      'partner': currentChar,
      'reason': reason,
      'created_at': DateTime.now().toIso8601String(),
    });

    await supabase.from(tablepets).delete().eq('user_id', currentUserId);

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('你的$currentPet因$reason离开了...')));
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (context) => PetFirstPage(userId: currentUserId),
        ),
      );
    }
  }

  void _startAiTalkTimer() {
    aiTalkTimer = Timer.periodic(const Duration(minutes: 1), (timer) async {
      final talk = await _getAiTalk();
      if (!mounted) return;
      setState(() {
        aiTalk = talk;
      });
    });
  }

  Future<String> _getAiTalk() async {
    try {
      final supabase = Supabase.instance.client;
      final charResponse = await supabase
          .from(settingTable)
          .select()
          .eq('character_name', currentChar)
          .limit(1)
          .maybeSingle();
      if (charResponse == null) return '今天也要一起照顾好$currentPet呀。';

      final basicSetting = charResponse['base_setting'] ?? '';
      final dialogSetting = charResponse['dialogue_setting'] ?? '';
      final events = charResponse['events'] ?? '';

      final prompt =
          '''
你是$currentChar。
【基础设定】$basicSetting
【对话风格】$dialogSetting
【经历】$events
你现在正在和用户一起养一只$currentPet。当前状态：饥饿${hunger.toInt()}%、干净${clean.toInt()}%、心情${mood.toInt()}%。
''';

      final response = await callOpenRouter(
        messages: [
          {'role': 'system', 'content': prompt},
          {'role': 'user', 'content': '请用符合人设的15字左右短句，提醒我照顾宠物。'},
        ],
      );

      if (response.statusCode == 200) {
        final data = json.decode(response.body);
        final content = extractReply(data);
        if (content.isNotEmpty) return content;
      }
      throw Exception('AI请求失败');
    } catch (e) {
      print("❌ AI 对话错误：$e");
      final talks =
          PetConfig.backupTalks[currentChar] ?? PetConfig.backupTalks['言伶']!;
      return talks[DateTime.now().microsecond % talks.length];
    }
  }

  Future<void> _feedPet(String foodName) async {
    final item = PetConfig.shopItems[foodName]!;
    final price = item['price'] as int;

    final consumed = await _consumeBagItem(foodName);
    if (!consumed) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('背包里没有$foodName了，去商城买一个吧')));
      }
      return;
    }

    setState(() {
      hunger = (hunger + price).clamp(0, 100);
      growthExp += (price * 0.5).toInt();
    });
    await _syncPetStatusToDB();
    await _recordStageIfChanged();
    _loadBagItems();
    await _updateTaskProgress('feed');

    if (mounted) {
      final stage = PetConfig.getGrowthStage(growthExp);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '喂了$foodName，饥饿值+${price}%！经验+${(price * 0.5).toInt()}（$stage）',
          ),
        ),
      );
    }
  }

  Future<void> _cleanPet(String cleanItemName) async {
    final item = PetConfig.shopItems[cleanItemName]!;
    final price = item['price'] as int;

    final consumed = await _consumeBagItem(cleanItemName);
    if (!consumed) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('背包里没有$cleanItemName了，去商城买一个吧')));
      }
      return;
    }

    setState(() {
      clean = (clean + price).clamp(0, 100);
      growthExp += (price * 0.5).toInt();
    });
    await _syncPetStatusToDB();
    await _recordStageIfChanged();
    _loadBagItems();
    await _updateTaskProgress('clean');

    if (mounted) {
      final stage = PetConfig.getGrowthStage(growthExp);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '用了$cleanItemName，干净值+${price}%！经验+${(price * 0.5).toInt()}（$stage）',
          ),
        ),
      );
    }
  }

  Future<void> _playWithPet(String toyName) async {
    final item = PetConfig.shopItems[toyName]!;
    final price = item['price'] as int;

    final consumed = await _consumeBagItem(toyName);
    if (!consumed) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('背包里没有$toyName了，去商城买一个吧')));
      }
      return;
    }

    setState(() {
      mood = (mood + price).clamp(0, 100);
      growthExp += (price * 0.5).toInt();
    });
    await _syncPetStatusToDB();
    await _recordStageIfChanged();
    _loadBagItems();
    await _updateTaskProgress('play');

    if (mounted) {
      final stage = PetConfig.getGrowthStage(growthExp);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '玩了$toyName，心情值+${price}%！经验+${(price * 0.5).toInt()}（$stage）',
          ),
        ),
      );
    }
  }

  /// 消耗一个背包物品。
  ///
  /// 返回 false = 背包里没有这个物品 / 数量刚被别的操作扣掉，
  /// 调用方必须中止本次互动，避免「没有食物也能喂」或连点只扣一个却喂两次。
  Future<bool> _consumeBagItem(String itemName) async {
    final supabase = Supabase.instance.client;

    try {
      final response = await supabase
          .from(bags)
          .select()
          .eq('user_id', currentUserId)
          .eq('item_name', itemName)
          .limit(1)
          .maybeSingle();
      if (response == null) return false;

      final id = response['id'];
      final quantity = ((response['quantity'] ?? 0) as num).toInt();
      if (quantity <= 0) {
        try {
          await supabase.from(bags).delete().eq('id', id);
        } catch (_) {}
        return false;
      }

      // 条件更新：只有数量还是读到的那个值才算扣成功（连点不会少扣）
      if (quantity == 1) {
        final deleted = await supabase
            .from(bags)
            .delete()
            .eq('id', id)
            .eq('quantity', 1)
            .select('id');
        return deleted.isNotEmpty;
      }
      final updated = await supabase
          .from(bags)
          .update({'quantity': quantity - 1})
          .eq('id', id)
          .eq('quantity', quantity)
          .select('id');
      return updated.isNotEmpty;
    } catch (e) {
      print('消耗物品失败：$e');
      return false;
    }
  }

  Future<void> _buyItem(String itemName) async {
    await _loadUserLove();

    final item = PetConfig.shopItems[itemName];
    if (item == null) return;

    final price = item['price'] as int;
    final type = item['type'] as String;
    final icon = item['icon'] as String;

    if (userLove < price) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    final supabase = Supabase.instance.client;

    final newLove = await spendLove(price);
    if (newLove == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Love值不足！')));
      }
      return;
    }

    // 发货：写背包数量。失败必须退款，不能扣了 Love 却没有物品。
    try {
      final existing = await supabase
          .from(bags)
          .select('id, quantity')
          .eq('user_id', currentUserId)
          .eq('item_name', itemName)
          .limit(1)
          .maybeSingle();

      if (existing != null) {
        await supabase
            .from(bags)
            .update({
              'quantity': ((existing['quantity'] ?? 0) as num).toInt() + 1,
            })
            .eq('id', existing['id']);
      } else {
        await supabase.from(bags).insert({
          'user_id': currentUserId,
          'item_name': itemName,
          'item_type': type,
          'quantity': 1,
          'icon': icon,
        });
      }
    } catch (e) {
      await creditLove(price);
      await _loadUserLove();
      debugPrint('购买发货失败，已退回 Love：$e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('购买失败，Love 已退回')));
      }
      return;
    }

    // 记流水：失败不影响已经到手的物品
    try {
      await supabase.from(lovetransactions).insert({
        'user_id': currentUserId,
        'transaction_type': 'expense',
        'amount': -price,
        'description': '购买$itemName（商城消费）',
        'created_at': DateTime.now().toIso8601String(),
      });
    } catch (e) {
      debugPrint('商城流水写入失败(不阻塞): $e');
    }

    await _loadUserLove();
    await _loadBagItems();

    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('购买$itemName成功！Love-$price')));
    }
  }

  void _openSettingDialog() {
    final List<String> chars = ['言伶', '沈颜', '陈斯年', '谢意', '白昇', '司木楠'];
    final List<String> pets = ['小狗', '小猫', '小鸡'];

    String? selectedChar = currentChar;
    String? selectedPet = currentPet;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Center(
            child: Text('修改设置', style: TextStyle(fontSize: 22)),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '更换养宠伙伴',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 15,
                  children: chars.map((char) {
                    return GestureDetector(
                      onTap: () => setState(() => selectedChar = char),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: selectedChar == char
                              ? AppColors.pinkSoft
                              : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selectedChar == char
                                ? AppColors.pinkDeep
                                : AppColors.inkSoft,
                          ),
                        ),
                        child: Text(char, style: const TextStyle(fontSize: 16)),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 20),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '更换小宠',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 15,
                  children: pets.map((pet) {
                    return GestureDetector(
                      onTap: () => setState(() => selectedPet = pet),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 15,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: selectedPet == pet
                              ? AppColors.pinkSoft
                              : Colors.white,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: selectedPet == pet
                                ? AppColors.pinkDeep
                                : AppColors.inkSoft,
                          ),
                        ),
                        child: Text(
                          pet == '小狗'
                              ? '🐶 小狗'
                              : pet == '小猫'
                              ? '🐱 小猫'
                              : '🐤 小鸡',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
          actions: [
            SizedBox(
              width: double.infinity,
              child: Column(
                children: [
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.pink,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    ),
                    onPressed: () async {
                      this.setState(() {
                        currentChar = selectedChar!;
                        currentPet = selectedPet!;
                      });
                      await Supabase.instance.client
                          .from(tablepets)
                          .update({
                            'partner': selectedChar,
                            'pet_type': selectedPet,
                            'updated_at': DateTime.now().toIso8601String(),
                          })
                          .eq('user_id', currentUserId);
                      if (mounted) Navigator.pop(context);
                    },
                    child: const Text(
                      '保存',
                      style: TextStyle(color: Colors.white, fontSize: 18),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('取消', style: TextStyle(fontSize: 18)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openHistoryDialog() async {
    final supabase = Supabase.instance.client;
    List<Map<String, dynamic>> history = [];

    final response = await supabase
        .from(petdead)
        .select()
        .eq('user_id', currentUserId);

    history = List<Map<String, dynamic>>.from(response);

    if (mounted) {
      showDialog(
        context: context,
        builder: (context) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Center(
            child: Text('死亡小宠记录', style: TextStyle(fontSize: 22)),
          ),
          content: history.isEmpty
              ? const Text('暂无死亡记录')
              : SizedBox(
                  width: double.maxFinite,
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: history.length,
                    itemBuilder: (context, index) {
                      final record = history[index];
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '宠物：${record['pet_type']}',
                            style: const TextStyle(fontSize: 16),
                          ),
                          Text(
                            '伙伴：${record['partner']}',
                            style: const TextStyle(fontSize: 16),
                          ),
                          Text(
                            '死因：${record['reason']}',
                            style: const TextStyle(fontSize: 16),
                          ),
                          Text(
                            record['created_at'] != null
                                ? DateTime.parse(
                                    record['created_at'],
                                  ).toString().split('.')[0]
                                : '未知时间',
                            style: const TextStyle(
                              fontSize: 14,
                              color: AppColors.inkSoft,
                            ),
                          ),
                          const Divider(),
                        ],
                      );
                    },
                  ),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭', style: TextStyle(fontSize: 18)),
            ),
          ],
        ),
      );
    }
  }

  void _openShopDialog() {
    String selectedTab = 'food';
    final tabs = ['food', 'clean', 'toy'];
    final tabNames = ['食物', '清洁', '玩具'];

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: Container(
            width: 340,
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '商城',
                  style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                  children: List.generate(tabs.length, (index) {
                    return GestureDetector(
                      onTap: () => setState(() => selectedTab = tabs[index]),
                      child: Text(
                        tabNames[index],
                        style: TextStyle(
                          fontSize: 18,
                          color: selectedTab == tabs[index]
                              ? AppColors.pinkDeep
                              : AppColors.ink,
                          fontWeight: selectedTab == tabs[index]
                              ? FontWeight.bold
                              : FontWeight.normal,
                        ),
                      ),
                    );
                  }),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 220,
                  width: double.maxFinite,
                  child: GridView.builder(
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          childAspectRatio: 0.85,
                          mainAxisSpacing: 4,
                          crossAxisSpacing: 4,
                        ),
                    itemCount: PetConfig.shopItems.entries
                        .where((entry) => entry.value['type'] == selectedTab)
                        .length,
                    itemBuilder: (context, index) {
                      final items = PetConfig.shopItems.entries
                          .where((entry) => entry.value['type'] == selectedTab)
                          .toList();
                      final item = items[index];
                      return GestureDetector(
                        onTap: () =>
                            _buyItem(item.key).then((_) => setState(() {})),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: AppColors.white,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Center(
                                child: Text(
                                  item.value['icon'],
                                  style: const TextStyle(fontSize: 22),
                                ),
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              item.key,
                              style: const TextStyle(fontSize: 11),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              '${item.value['price']} ❤️',
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.red,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭', style: TextStyle(fontSize: 18)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openBagDialog() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Center(child: Text('背包', style: TextStyle(fontSize: 22))),
        content: bagItems.isEmpty
            ? const Center(child: Text('背包是空的', style: TextStyle(fontSize: 18)))
            : SizedBox(
                width: double.maxFinite,
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: bagItems.length,
                  itemBuilder: (context, index) {
                    final item = bagItems[index];
                    return ListTile(
                      leading: Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(
                          color: AppColors.white,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Center(
                          child: Text(
                            item['icon'] ?? '📦',
                            style: const TextStyle(fontSize: 22),
                          ),
                        ),
                      ),
                      title: Text(item['item_name']),
                      subtitle: Text('×${item['quantity']}'),
                    );
                  },
                ),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('关闭', style: TextStyle(fontSize: 18)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          '合养小宠',
          style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold),
        ),
        actions: [
          IconButton(
            icon: const Icon(
              Icons.photo_library_outlined,
              color: AppColors.ink,
            ),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => PetGrowthAlbumPage(userId: currentUserId),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.settings, color: AppColors.ink),
            onPressed: _openSettingDialog,
          ),
          IconButton(
            icon: const Icon(Icons.history, color: AppColors.ink),
            onPressed: _openHistoryDialog,
          ),
          IconButton(
            icon: const Icon(Icons.shopping_cart, color: AppColors.ink),
            onPressed: _openShopDialog,
          ),
          IconButton(
            icon: const Icon(Icons.backpack, color: AppColors.ink),
            onPressed: _openBagDialog,
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Center(
              child: Column(
                children: [
                  GestureDetector(
                    onTap: () => _openCostumeDialog(),
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: [
                        Container(
                          width: 180,
                          height: 180,
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(30),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x33FF85A2),
                                blurRadius: 15,
                                offset: Offset(0, 5),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(30),
                            child: Image.asset(
                              PetConfig.petIcons[currentPet] ??
                                  'assets/image/icon3.png',
                              fit: BoxFit.cover,
                              errorBuilder: (context, error, stackTrace) {
                                return const Icon(
                                  Icons.pets,
                                  size: 80,
                                  color: AppColors.pinkDeep,
                                );
                              },
                            ),
                          ),
                        ),
                        if (equippedCostumes['head'] != null)
                          Positioned(
                            top: -8,
                            left: 50,
                            child: Text(
                              equippedCostumes['head']['emoji'],
                              style: const TextStyle(fontSize: 32),
                            ),
                          ),
                        if (equippedCostumes['back'] != null)
                          Positioned(
                            top: 20,
                            right: -5,
                            child: Text(
                              equippedCostumes['back']['emoji'],
                              style: const TextStyle(fontSize: 28),
                            ),
                          ),
                        if (equippedCostumes['neck'] != null)
                          Positioned(
                            bottom: 25,
                            left: 55,
                            child: Text(
                              equippedCostumes['neck']['emoji'],
                              style: const TextStyle(fontSize: 26),
                            ),
                          ),
                        if (equippedCostumes['body'] != null)
                          Positioned(
                            bottom: 10,
                            right: -5,
                            child: Text(
                              equippedCostumes['body']['emoji'],
                              style: const TextStyle(fontSize: 28),
                            ),
                          ),
                        if (equippedCostumes['face'] != null)
                          Positioned(
                            top: 55,
                            left: 55,
                            child: Text(
                              equippedCostumes['face']['emoji'],
                              style: const TextStyle(fontSize: 24),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 15),
                  Text(
                    currentPet,
                    style: const TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          PetConfig.getGrowthEmoji(growthExp),
                          style: const TextStyle(fontSize: 18),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          '${PetConfig.getGrowthStage(growthExp)}  Lv.${(growthExp / 50).floor()}',
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            color: AppColors.pinkDeep,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    PetConfig.getGrowthDesc(growthExp),
                    style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 4),
                  SizedBox(
                    width: 160,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: PetConfig.getGrowthProgress(growthExp) / 100,
                        backgroundColor: AppColors.inkSoft,
                        color: AppColors.pinkDeep,
                        minHeight: 8,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.pinkSoft,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    PetConfig.getMoodEmoji(hunger, clean, mood),
                    style: const TextStyle(fontSize: 28),
                  ),
                  const SizedBox(width: 10),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        PetConfig.getMoodText(hunger, clean, mood),
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      Text(
                        PetConfig.getMoodAction(hunger, clean, mood),
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
            _buildStatusBar('🍖 饥饿值', hunger),
            const SizedBox(height: 15),
            _buildStatusBar('🧼 干净值', clean),
            const SizedBox(height: 15),
            _buildStatusBar('💖 心情值', mood),
            const SizedBox(height: 30),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildActionButton(
                  icon: Icons.fastfood,
                  label: '喂食',
                  onTap: () => _openFeedDialog(),
                ),
                _buildActionButton(
                  icon: Icons.bathtub,
                  label: '洗澡',
                  onTap: () => _openCleanDialog(),
                ),
                _buildActionButton(
                  icon: Icons.favorite,
                  label: '玩耍',
                  onTap: () => _openPlayDialog(),
                ),
                _buildActionButton(
                  icon: Icons.home,
                  label: '小屋',
                  onTap: () => _openRoomDialog(),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black12,
                    blurRadius: 5,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        '📋 每日任务',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '$todayDate',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (dailyTasks.isEmpty)
                    const Center(
                      child: Text(
                        '暂无任务',
                        style: TextStyle(color: AppColors.inkSoft),
                      ),
                    )
                  else
                    ...dailyTasks.map((task) {
                      final completed = task['completed'] ?? false;
                      final current = task['current_count'] ?? 0;
                      final target = task['target_count'] ?? 1;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Text(
                              task['icon'] ?? '📌',
                              style: const TextStyle(fontSize: 20),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    task['task_name'] ?? '',
                                    style: TextStyle(
                                      fontSize: 14,
                                      decoration: completed
                                          ? TextDecoration.lineThrough
                                          : null,
                                      color: completed
                                          ? AppColors.inkSoft
                                          : AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  LinearProgressIndicator(
                                    value: target > 0
                                        ? (current / target).clamp(0.0, 1.0)
                                        : 0,
                                    backgroundColor: AppColors.inkSoft,
                                    color: completed
                                        ? Colors.green
                                        : AppColors.pinkDeep,
                                    minHeight: 6,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (completed)
                              const Icon(
                                Icons.check_circle,
                                color: Colors.green,
                                size: 22,
                              )
                            else
                              Text(
                                '$current/$target',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.inkSoft,
                                ),
                              ),
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: completed
                                    ? Colors.green[50]
                                    : AppColors.white,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '+${task['reward'] ?? 0}❤️',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: completed
                                      ? Colors.green
                                      : AppColors.pinkDeep,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                ],
              ),
            ),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: () => _openQADialog(),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Text('💬', style: TextStyle(fontSize: 28)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '每日问答',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            qaCompleted
                                ? '✅ 今日已完成'
                                : (qaQuestion.isNotEmpty
                                      ? qaQuestion
                                      : '点击获取今日问题'),
                            style: TextStyle(
                              fontSize: 13,
                              color: qaCompleted
                                  ? Colors.green
                                  : AppColors.inkSoft,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    if (!qaCompleted)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          '+10❤️',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.pinkDeep,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: () {
                if (!challengeCompleted) _openChallengeDialog();
              },
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Text('🎯', style: TextStyle(fontSize: 28)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '默契挑战',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            challengeCompleted
                                ? '✅ 今日已完成'
                                : '测试你和$currentChar的默契度！',
                            style: TextStyle(
                              fontSize: 13,
                              color: challengeCompleted
                                  ? Colors.green
                                  : AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!challengeCompleted)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.white,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Text(
                          '+20❤️',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.pinkDeep,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: () => _openLoveChallengesDialog(),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: const [
                    BoxShadow(
                      color: Colors.black12,
                      blurRadius: 5,
                      offset: Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Text('✅', style: TextStyle(fontSize: 28)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '100件小事',
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '已完成 ${completedChallenges.length}/100 件',
                            style: TextStyle(
                              fontSize: 13,
                              color: completedChallenges.isEmpty
                                  ? AppColors.inkSoft
                                  : AppColors.pinkDeep,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Text(
                        '${(completedChallenges.length / 100 * 100).toStringAsFixed(0)}%',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.pinkDeep,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Container(
              padding: const EdgeInsets.all(15),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(20),
                boxShadow: const [
                  BoxShadow(
                    color: Colors.black12,
                    blurRadius: 5,
                    offset: Offset(0, 2),
                  ),
                ],
              ),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 28,
                    backgroundImage: AssetImage(
                      _charAvatars[currentChar] ??
                          AlianImage[currentChar] ??
                          'assets/image/people.png',
                    ),
                    onBackgroundImageError: (_, __) =>
                        const Icon(Icons.person, color: AppColors.pinkDeep),
                  ),
                  const SizedBox(width: 15),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: AppColors.pinkSoft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        aiTalk,
                        style: const TextStyle(
                          fontSize: 15,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBar(String label, double value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(
            fontSize: 16,
            color: AppColors.ink,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: LinearProgressIndicator(
            value: value / 100,
            backgroundColor: AppColors.inkSoft,
            color: AppColors.pinkDeep,
            minHeight: 14,
          ),
        ),
      ],
    );
  }

  Widget _buildActionButton({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    return ElevatedButton(
      onPressed: onTap,
      style: ElevatedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: AppColors.pinkDeep,
        side: const BorderSide(color: AppColors.pinkDeep, width: 1),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        elevation: 0,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 3),
          Text(label, style: const TextStyle(fontSize: 13)),
        ],
      ),
    );
  }

  // 修复喂食/洗澡/玩耍对话框的崩溃问题
  void _openFeedDialog() {
    final foodItems = bagItems
        .where((item) => item['item_type'] == 'food')
        .toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择食物'),
        content: foodItems.isEmpty
            ? const Text('背包里没有食物，先去商城购买吧！')
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: ListBody(
                    children: foodItems.map((item) {
                      return ListTile(
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              item['icon'] ?? '🍪',
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                        ),
                        title: Text(item['item_name']),
                        subtitle: Text('×${item['quantity']}'),
                        onTap: () {
                          Navigator.pop(context);
                          _feedPet(item['item_name']);
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  void _openCleanDialog() {
    final cleanItems = bagItems
        .where((item) => item['item_type'] == 'clean')
        .toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择清洁用品'),
        content: cleanItems.isEmpty
            ? const Text('背包里没有清洁用品，先去商城购买吧！')
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: ListBody(
                    children: cleanItems.map((item) {
                      return ListTile(
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              item['icon'] ?? '🧴',
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                        ),
                        title: Text(item['item_name']),
                        subtitle: Text('×${item['quantity']}'),
                        onTap: () {
                          Navigator.pop(context);
                          _cleanPet(item['item_name']);
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  void _openPlayDialog() {
    final toyItems = bagItems
        .where((item) => item['item_type'] == 'toy')
        .toList();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('选择玩具'),
        content: toyItems.isEmpty
            ? const Text('背包里没有玩具，先去商城购买吧！')
            : ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 200),
                child: SingleChildScrollView(
                  child: ListBody(
                    children: toyItems.map((item) {
                      return ListTile(
                        leading: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Center(
                            child: Text(
                              item['icon'] ?? '⚽',
                              style: const TextStyle(fontSize: 22),
                            ),
                          ),
                        ),
                        title: Text(item['item_name']),
                        subtitle: Text('×${item['quantity']}'),
                        onTap: () {
                          Navigator.pop(context);
                          _playWithPet(item['item_name']);
                        },
                      );
                    }).toList(),
                  ),
                ),
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
        ],
      ),
    );
  }

  void _openQADialog() {
    final answerController = TextEditingController(text: qaAnswer);

    if (qaQuestion.isEmpty && !qaCompleted) {
      _generateQA();
    }

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Center(
            child: Text('💬 每日问答', style: TextStyle(fontSize: 20)),
          ),
          content: qaLoading
              ? const SizedBox(
                  height: 100,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(color: AppColors.pinkDeep),
                        SizedBox(height: 10),
                        Text('正在思考...'),
                      ],
                    ),
                  ),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.pinkSoft,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Text(
                        qaQuestion.isNotEmpty ? qaQuestion : '今天你最开心的事是什么？',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(height: 15),
                    if (qaCompleted) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Colors.green[50],
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              '你的回答：',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSoft,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              qaAnswer,
                              style: const TextStyle(fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '✅ 今日已完成！',
                        style: TextStyle(
                          color: Colors.green,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ] else ...[
                      TextField(
                        controller: answerController,
                        maxLines: 3,
                        decoration: InputDecoration(
                          hintText: '写下你的回答...',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12),
                            borderSide: const BorderSide(
                              color: AppColors.pinkLine,
                            ),
                          ),
                          filled: true,
                          fillColor: Colors.white,
                          contentPadding: const EdgeInsets.all(12),
                        ),
                      ),
                    ],
                  ],
                ),
          actions: [
            if (!qaCompleted)
              TextButton(
                onPressed: () async {
                  final answer = answerController.text.trim();
                  if (answer.isNotEmpty) {
                    setDialogState(() => qaLoading = true);
                    Navigator.pop(context);
                    await _submitQA(answer);
                  }
                },
                child: const Text(
                  '提交',
                  style: TextStyle(
                    color: AppColors.pinkDeep,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭'),
            ),
          ],
        ),
      ),
    );
  }

  void _openChallengeDialog() {
    _startChallenge();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: Center(
            child: Text(
              '🎯 默契挑战  ${challengeRound + 1}/3',
              style: const TextStyle(fontSize: 18),
            ),
          ),
          content: challengeLoading
              ? const SizedBox(
                  height: 120,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CircularProgressIndicator(color: AppColors.pinkDeep),
                        SizedBox(height: 10),
                        Text('正在出题...'),
                      ],
                    ),
                  ),
                )
              : challengeRound >= 3
              ? SizedBox(
                  height: 180,
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          challengeScore == 3
                              ? '🎉'
                              : challengeScore == 2
                              ? '👍'
                              : challengeScore == 1
                              ? '😅'
                              : '💔',
                          style: const TextStyle(fontSize: 50),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          '$challengeScore / 3',
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.bold,
                            color: AppColors.pinkDeep,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          challengeScore == 3
                              ? '完美默契！'
                              : challengeScore == 2
                              ? '默契不错！'
                              : challengeScore == 1
                              ? '还需了解～'
                              : '继续加油！',
                          style: const TextStyle(fontSize: 16),
                        ),
                      ],
                    ),
                  ),
                )
              : challengeQuestions.isNotEmpty
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.pinkSoft,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                      ),
                      child: Text(
                        challengeQuestions[challengeRound]['question'],
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                    const SizedBox(height: 15),
                    ...List.generate(3, (index) {
                      final optionLabel = String.fromCharCode(65 + index);
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: SizedBox(
                          width: double.infinity,
                          child: OutlinedButton(
                            onPressed: () {
                              setDialogState(() {});
                              _answerChallenge(optionLabel).then((_) {
                                setDialogState(() {});
                              });
                            },
                            style: OutlinedButton.styleFrom(
                              side: const BorderSide(color: AppColors.pinkDeep),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  AppRadius.pill,
                                ),
                              ),
                              padding: const EdgeInsets.symmetric(
                                vertical: 12,
                                horizontal: 16,
                              ),
                            ),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '$optionLabel. ${challengeQuestions[challengeRound]['options'][index]}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: AppColors.ink,
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ],
                )
              : const SizedBox(
                  height: 100,
                  child: Center(child: Text('加载中...')),
                ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }

  void _openLoveChallengesDialog() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Center(
            child: Text('✅ 100件小事', style: TextStyle(fontSize: 20)),
          ),
          content: SizedBox(
            width: double.maxFinite,
            height: 400,
            child: Column(
              children: [
                // Progress bar
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.pinkSoft,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            '进度',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          Text(
                            '${completedChallenges.length} / 100',
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: AppColors.pinkDeep,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: completedChallenges.length / 100,
                          backgroundColor: Colors.white,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            AppColors.pinkDeep,
                          ),
                          minHeight: 8,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                // Category filter
                SizedBox(
                  height: 30,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    children:
                        [
                          '全部',
                          '约会',
                          '生活',
                          '娱乐',
                          '甜蜜',
                          '冒险',
                          '纪念',
                          '成长',
                          '浪漫',
                          '旅行',
                          '未来',
                        ].map((cat) {
                          final isSelected = challengeFilter == cat;
                          return Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: ChoiceChip(
                              label: Text(
                                cat,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: isSelected
                                      ? Colors.white
                                      : AppColors.inkSoft,
                                ),
                              ),
                              selected: isSelected,
                              onSelected: (selected) {
                                setDialogState(() => challengeFilter = cat);
                              },
                              selectedColor: AppColors.pinkDeep,
                              backgroundColor: AppColors.inkSoft,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                              ),
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              visualDensity: VisualDensity.compact,
                            ),
                          );
                        }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                // Challenge list
                Expanded(
                  child: ListView.builder(
                    itemCount: PetConfig.loveChallenges.length,
                    itemBuilder: (context, index) {
                      final challenge = PetConfig.loveChallenges[index];
                      if (challengeFilter != '全部' &&
                          challenge['category'] != challengeFilter) {
                        return const SizedBox.shrink();
                      }
                      final isCompleted = completedChallenges.contains(index);
                      return Container(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          dense: true,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 0,
                          ),
                          leading: Text(
                            challenge['emoji'],
                            style: TextStyle(
                              fontSize: 22,
                              decoration: isCompleted
                                  ? TextDecoration.none
                                  : TextDecoration.none,
                            ),
                          ),
                          title: Text(
                            challenge['title'],
                            style: TextStyle(
                              fontSize: 14,
                              decoration: isCompleted
                                  ? TextDecoration.lineThrough
                                  : TextDecoration.none,
                              color: isCompleted
                                  ? AppColors.inkSoft
                                  : AppColors.ink,
                            ),
                          ),
                          subtitle: Text(
                            challenge['category'],
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.inkSoft,
                            ),
                          ),
                          trailing: Checkbox(
                            value: isCompleted,
                            onChanged: (value) {
                              setDialogState(() {
                                _toggleChallenge(index);
                              });
                            },
                            activeColor: AppColors.pinkDeep,
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }

  void _openRoomDialog() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => Dialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          child: Container(
            width: 340,
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '🏠 我的小屋',
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Container(
                  height: 140,
                  width: double.maxFinite,
                  decoration: BoxDecoration(
                    color: Color(int.parse(roomWallpaper)),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    border: Border.all(color: AppColors.inkSoft),
                  ),
                  child: roomFurniture.isEmpty
                      ? const Center(
                          child: Text(
                            '空荡荡的小屋\n点击下方装饰它～',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: AppColors.inkSoft,
                              fontSize: 13,
                            ),
                          ),
                        )
                      : Padding(
                          padding: const EdgeInsets.all(8),
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: List.generate(roomFurniture.length, (
                              index,
                            ) {
                              final f = roomFurniture[index];
                              return GestureDetector(
                                onLongPress: () {
                                  setDialogState(() {
                                    roomFurniture.removeAt(index);
                                  });
                                  _saveRoomData();
                                },
                                child: Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withOpacity(0.7),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Center(
                                    child: Text(
                                      f['emoji'] ?? '📦',
                                      style: const TextStyle(fontSize: 22),
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                        ),
                ),
                Text(
                  '长按家具可移除',
                  style: TextStyle(fontSize: 11, color: AppColors.inkSoft),
                ),
                const SizedBox(height: 8),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '🎨 壁纸',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 40,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: PetConfig.wallpaperOptions.length,
                    itemBuilder: (context, index) {
                      final wp = PetConfig.wallpaperOptions[index];
                      final isSelected = roomWallpaper == wp['color'];
                      return GestureDetector(
                        onTap: () {
                          setDialogState(() {});
                          _changeWallpaper(
                            wp['color'],
                            wp['price'] as int,
                          ).then((_) {
                            setDialogState(() {});
                          });
                        },
                        child: Container(
                          margin: const EdgeInsets.only(right: 6),
                          width: 46,
                          height: 36,
                          decoration: BoxDecoration(
                            color: Color(int.parse(wp['color'])),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isSelected
                                  ? AppColors.pinkDeep
                                  : AppColors.inkSoft,
                              width: isSelected ? 2 : 1,
                            ),
                          ),
                          child: isSelected
                              ? const Icon(
                                  Icons.check,
                                  size: 14,
                                  color: AppColors.pinkDeep,
                                )
                              : null,
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '🛋️ 家具商城',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 160,
                  child: ListView.builder(
                    scrollDirection: Axis.horizontal,
                    itemCount: PetConfig.furnitureItems.length,
                    itemBuilder: (context, index) {
                      final entry = PetConfig.furnitureItems.entries.elementAt(
                        index,
                      );
                      return GestureDetector(
                        onTap: () {
                          setDialogState(() {});
                          _buyFurniture(entry.key).then((_) {
                            setDialogState(() {});
                          });
                        },
                        child: Container(
                          width: 80,
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                entry.value['emoji'],
                                style: const TextStyle(fontSize: 22),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                entry.key,
                                style: const TextStyle(fontSize: 11),
                                overflow: TextOverflow.ellipsis,
                                maxLines: 1,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                '${entry.value['price']}❤️',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.red,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('关闭', style: TextStyle(fontSize: 16)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _openCostumeDialog() {
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
          title: const Center(
            child: Text('👗 宠物装扮', style: TextStyle(fontSize: 20)),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (equippedCostumes.isNotEmpty) ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      '✨ 已装备',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: equippedCostumes.entries.map((e) {
                      final slotName =
                          {
                            'head': '头部',
                            'face': '脸部',
                            'neck': '颈部',
                            'body': '身体',
                            'back': '背部',
                          }[e.key] ??
                          e.key;
                      return Chip(
                        label: Text(
                          '$slotName ${e.value['emoji']} ${e.value['name']}',
                        ),
                        deleteIcon: const Icon(Icons.close, size: 18),
                        onDeleted: () {
                          setDialogState(() {});
                          _unequipCostume(e.key).then((_) {
                            setDialogState(() {});
                          });
                        },
                        backgroundColor: AppColors.white,
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 10),
                ],
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    '🛒 装扮商城',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 200,
                  child: GridView.builder(
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          childAspectRatio: 0.85,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                    itemCount: PetConfig.costumeItems.length,
                    itemBuilder: (context, index) {
                      final entry = PetConfig.costumeItems.entries.elementAt(
                        index,
                      );
                      final slot = entry.value['slot'];
                      final isEquipped =
                          equippedCostumes[slot]?['name'] == entry.key;
                      return GestureDetector(
                        onTap: () {
                          setDialogState(() {});
                          _buyCostume(entry.key).then((_) {
                            setDialogState(() {});
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: isEquipped
                                ? const Color(0xFFE8F5E9)
                                : AppColors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: isEquipped
                                ? Border.all(color: Colors.green, width: 2)
                                : null,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                entry.value['emoji'],
                                style: const TextStyle(fontSize: 26),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                entry.key,
                                style: const TextStyle(fontSize: 12),
                              ),
                              Text(
                                '${entry.value['price']}❤️',
                                style: const TextStyle(
                                  fontSize: 10,
                                  color: Colors.red,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('关闭', style: TextStyle(fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}
