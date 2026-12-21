import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'character_settings.dart';
import 'dart:async';
import 'package:alian_app_2_0/global.dart';

class CharTestPage extends StatefulWidget {
  const CharTestPage({super.key});

  @override
  State<CharTestPage> createState() => _CharTestPageState();
}

class _CharTestPageState extends State<CharTestPage> {
  final List<Map<String, dynamic>> _messages = [];
  final TextEditingController _controller = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  bool isLoading = false;
  final ScrollController _scrollController = ScrollController();
  bool _isLoadingHistory = true;

  Timer? inactiveTimer;
  DateTime? _lastActiveTime;

  int _bottomPanelState = 0;

  Map<String, dynamic> _settings = {};
  bool settingsLoaded = false;

  // 命定值变量
  int _fateValue = 0;

  // 新增：定时检查提醒的Timer
  Timer? habitCheckTimer;

  @override
  void initState() {
    super.initState();
    _loadChatHistory();
    _loadCharacterSettings();
    _loadFateValue();
    // 新增：启动定时提醒检查
    _startHabitReminderCheck();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  // 启动每分钟一次的定时提醒检查（修复：聊天页也能触发提醒）
  void _startHabitReminderCheck() {
    habitCheckTimer = Timer.periodic(const Duration(minutes: 1), (timer) async {
      await _checkAndTriggerHabitReminders();
    });
  }

  // 检查当前时间是否有需要触发的提醒
  Future<void> _checkAndTriggerHabitReminders() async {
    final now = TimeOfDay.now();
    final currentTimeStr =
        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";

    try {
      // 从数据库获取所有提醒
      final habits = await Supabase.instance.client
          .from(habitreminder)
          .select()
          .eq('user_id', currentUserId)
          .eq('target_alian', '莉莉'); // 只检查当前角色的提醒

      for (final habit in habits) {
        if (habit['remind_time'] == currentTimeStr) {
          await _triggerHabitReminderMessage(habit['habit']);
        }
      }
    } catch (e) {
      debugPrint("检查提醒失败: $e");
    }
  }

  // 触发AI生成提醒消息并保存到聊天记录
  Future<void> _triggerHabitReminderMessage(String habit) async {
    try {
      // 调用AI生成提醒文案
      final response = await http.post(
        Uri.parse(url),
        headers: {
          "Authorization": "Bearer $apiKey",
          "Content-Type": "application/json",
        },
        body: json.encode({
          "model": model,
          "messages": [
            {
              "role": "system",
              "content":
                  """
              你是莉莉，一个温柔可爱的角色。
              【人物设定】：${_settings['base_setting'] ?? defaultCharacters['莉莉']!.baseSetting}
              【对话设定】：${_settings['dialogue_setting'] ?? defaultCharacters['莉莉']!.dialogueSetting}
              【用户设定】：${_settings['self_setting'] ?? defaultCharacters['莉莉']!.selfSetting}
              现在你要提醒用户去做：$habit，用符合人设的温柔语气说一句话，不超过30字。
              """,
            },
          ],
        }),
      );

      final data = json.decode(response.body);
      final reply = extractReply(data);

      // 保存到聊天表
      await Supabase.instance.client.from(charalianseven).insert({
        'sender': 'ai',
        'message': reply,
        'image_path': null,
        'create_time': DateTime.now().toIso8601String(),
        'user_id': currentUserId,
      });

      // 更新聊天列表并滚动到底部
      if (mounted) {
        setState(() {
          _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
        });
        scrollToBottom(_scrollController);
      }
    } catch (e) {
      debugPrint("生成提醒消息失败: $e");
    }
  }

  // 加载命定值
  Future<void> _loadFateValue() async {
    try {
      final data = await Supabase.instance.client
          .from(settingTable)
          .select('fate_value')
          .eq('character_id', globalChar0Id)
          .single();
      if (mounted) {
        setState(() {
          _fateValue = data['fate_value'] ?? 0;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _fateValue = 0;
        });
      }
    }
  }

  // 更新命定值（+1）
  Future<void> _increaseFateValue() async {
    final newValue = _fateValue + 1;
    setState(() {
      _fateValue = newValue;
    });
    await Supabase.instance.client
        .from(settingTable)
        .update({'fate_value': newValue})
        .eq('character_id', globalChar0Id);
  }

  Future<void> _loadCharacterSettings() async {
    try {
      final data = await Supabase.instance.client
          .from(settingTable)
          .select()
          .eq('character_id', globalChar0Id)
          .single();
      if (mounted) {
        setState(() {
          _settings = data;
          settingsLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          //final defaultChar = defaultCharacters['莉莉']!;
          _settings = {
            //'base_setting': defaultChar.baseSetting,
            //'dialogue_setting': defaultChar.dialogueSetting,
            //'event_setting': defaultChar.events,
            //'self_setting': defaultChar.selfSetting,
          };
          settingsLoaded = true;
        });
      }
    }
  }

  Future<void> _loadChatHistory() async {
    try {
      final uid = currentUserId;

      final userData = await Supabase.instance.client
          .from(charalianseven)
          .select()
          .eq('user_id', uid)
          .order('create_time', ascending: true);

      final nullData = await Supabase.instance.client
          .from(charalianseven)
          .select()
          .filter('user_id', 'is', 'null')
          .order('create_time', ascending: true);

      final data = [...userData, ...nullData];
      data.sort(
        (a, b) => DateTime.parse(
          a['create_time'],
        ).compareTo(DateTime.parse(b['create_time'])),
      );

      if (mounted) {
        setState(() {
          _messages.addAll(
            data.map((e) {
              return {
                "role": e['sender'] ?? "",
                "text": e['message'] ?? "",
                "image": e['image_path'],
                "time": DateTime.parse(e['create_time']),
              };
            }),
          );
          _isLoadingHistory = false;
        });

        // 🔑 关键：消息列表渲染完成后，延迟20ms再滚动，确保布局计算完成
        WidgetsBinding.instance.addPostFrameCallback((_) {
          Future.delayed(const Duration(milliseconds: 20), () {
            scrollToBottom(_scrollController);
          });
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingHistory = false);
      }
    }
  }

  Future<void> _saveMessage({
    required String sender,
    String? text,
    String? imagePath,
  }) async {
    await Supabase.instance.client.from(charalianseven).insert({
      'sender': sender,
      'message': text,
      'image_path': imagePath,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });
  }

  bool _shouldShowTime(int index) {
    if (index == 0) return true;
    final currentTime = _messages[index]['time'] as DateTime;
    final previousTime = _messages[index - 1]['time'] as DateTime;
    return currentTime.difference(previousTime).inMinutes.abs() >= 5;
  }

  // 🔴 关键：判断用户是否在问时间
  bool _isTimeQuestion(String text) {
    final keywords = ['几点', '什么时候', '几点了', '现在几点', '几点钟', '现在几点了'];
    return keywords.any((k) => text.contains(k));
  }

  // 🔴 关键：直接生成时间回答
  String _getTimeAnswer() {
    final beijingNow = DateTime.now().toUtc().add(const Duration(hours: 8));
    final hour = beijingNow.hour.toString().padLeft(2, '0');
    final minute = beijingNow.minute.toString().padLeft(2, '0');
    return "现在是北京时间$hour:$minute。";
  }

  Future<void> _sendMessage() async {
    _lastActiveTime = DateTime.now();
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    await _saveMessage(sender: 'user', text: text);
    await _increaseFateValue();

    if (mounted) {
      setState(() {
        _messages.add({"role": "user", "text": text, "time": DateTime.now()});
        _controller.clear();
        isLoading = true;
        _bottomPanelState = 0;
      });
    }

    scrollToBottom(_scrollController);

    // 🔴 关键：如果是时间问题，直接自己回答，不调用AI！
    if (_isTimeQuestion(text)) {
      final reply = _getTimeAnswer();
      await _saveMessage(sender: 'ai', text: reply);

      if (mounted) {
        setState(() {
          _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
          isLoading = false;
        });
      }
      scrollToBottom(_scrollController);
      return; // 直接return，不执行后面的AI请求
    }

    // 不是时间问题，正常调用AI
    final res = await http.post(
      Uri.parse(url),
      headers: {
        "Authorization": "Bearer $apiKey",
        "Content-Type": "application/json",
      },
      body: json.encode({
        "model": model,
        "messages": [
          {
            "role": "system",
            "content":
                """
              你是莉莉，一个女生。
              【人物设定】：${_settings['base_setting'] ?? defaultCharacters['莉莉']!.baseSetting}
              【对话设定】：${_settings['dialogue_setting'] ?? defaultCharacters['莉莉']!.dialogueSetting}
              【共同经历】：${_settings['event_setting'] ?? ''}
              【用户设定】：${_settings['self_setting'] ?? defaultCharacters['莉莉']!.selfSetting}
              所有回答严格遵循以上设定，说话不超过30字
              """,
          },
          {"role": "user", "content": text},
        ],
      }),
    );

    final data = json.decode(res.body);
    final reply = extractReply(data);

    await _saveMessage(sender: 'ai', text: reply);

    if (mounted) {
      setState(() {
        _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
        isLoading = false;
      });
    }

    scrollToBottom(_scrollController);
  }

  Future<void> sendImage() async {
    _lastActiveTime = DateTime.now();
    final XFile? img = await _picker.pickImage(source: ImageSource.gallery);
    if (img == null) return;

    await _saveMessage(sender: 'user', imagePath: img.path);

    if (mounted) {
      setState(() {
        _messages.add({
          "role": "user",
          "image": img.path,
          "time": DateTime.now(),
        });
        isLoading = true;
        _bottomPanelState = 0;
      });
    }

    scrollToBottom(_scrollController);

    final bytes = await img.readAsBytes();
    final base64Img = base64Encode(bytes);

    final res = await http.post(
      Uri.parse(url),
      headers: {
        "Authorization": "Bearer $apiKey",
        "Content-Type": "application/json",
      },
      body: json.encode({
        "model": model,
        "messages": [
          {
            "role": "system",
            "content": """
              你是莉莉，可爱温柔的机器人，能看懂图片。
              """,
          },
          {
            "role": "user",
            "content": [
              {"type": "text", "text": "描述这张图片"},
              {
                "type": "image_url",
                "image_url": {"url": "data:image/jpeg;base64,$base64Img"},
              },
            ],
          },
        ],
      }),
    );

    final data = json.decode(res.body);
    final reply = extractReply(data);

    await _saveMessage(sender: 'ai', text: reply);

    if (mounted) {
      setState(() {
        _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
        isLoading = false;
      });
    }

    scrollToBottom(_scrollController);
  }

  void _insertEmoji(String emoji) {
    setState(() {
      _controller.text += emoji;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        title: const Text(
          '莉莉',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 22,
            fontWeight: FontWeight.w500,
          ),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.menu, color: AppColors.ink),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => CharacterSettingsPage(characterId: 1),
                ),
              ).then((_) {
                _loadCharacterSettings();
                _loadFateValue();
              });
            },
          ),
        ],
      ),
      backgroundColor: AppColors.cream,

      body: Column(
        children: [
          Expanded(
            child: _isLoadingHistory
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    controller: _scrollController,
                    reverse: false,
                    physics: const ClampingScrollPhysics(),
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      final msg = _messages[index];
                      final isUser = (msg["role"] ?? "") == "user";
                      return Column(
                        children: [
                          if (_shouldShowTime(index))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 8),
                              child: Text(
                                formatTime(msg["time"]),
                                style: const TextStyle(
                                  color: AppColors.inkSoft,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          Align(
                            alignment: isUser
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              margin: const EdgeInsets.symmetric(vertical: 6),
                              padding: const EdgeInsets.all(12),
                              constraints: BoxConstraints(
                                maxWidth:
                                    MediaQuery.of(context).size.width * 0.7,
                              ),
                              decoration: BoxDecoration(
                                color: isUser ? AppColors.pink : Colors.white,
                                borderRadius: BorderRadius.circular(
                                  AppRadius.md,
                                ),
                              ),
                              child:
                                  msg.containsKey("image") &&
                                      msg["image"] != null
                                  ? Image.file(File(msg["image"]), height: 180)
                                  : Text(
                                      msg["text"] ?? "",
                                      style: TextStyle(
                                        fontSize: 18,
                                        color: isUser
                                            ? Colors.white
                                            : AppColors.ink,
                                      ),
                                    ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
          ),

          if (_bottomPanelState == 1)
            Container(
              height: 100,
              decoration: const BoxDecoration(
                color: Colors.transparent,
                border: Border(
                  top: BorderSide(color: AppColors.inkSoft, width: 0.5),
                ),
              ),
              child: Row(
                children: [
                  const SizedBox(width: 16),
                  GestureDetector(
                    onTap: () {
                      setState(() {
                        _bottomPanelState = 2;
                      });
                    },
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Container(
                          width: 60,
                          height: 60,
                          decoration: BoxDecoration(
                            color: AppColors.cream,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: AppColors.pinkSoft,
                              width: 1,
                            ),
                          ),
                          child: const Icon(
                            Icons.emoji_emotions,
                            color: AppColors.pinkDeep,
                            size: 32,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          "表情包",
                          style: TextStyle(color: AppColors.inkSoft),
                        ),
                      ],
                    ),
                  ),
                  const Spacer(),
                ],
              ),
            ),

          if (_bottomPanelState == 2)
            Container(
              height: 250,
              color: Colors.white,
              child: GridView.builder(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                ),
                itemCount: emojis.length,
                itemBuilder: (context, index) {
                  return GestureDetector(
                    onTap: () => _insertEmoji(emojis[index]),
                    child: Center(
                      child: Text(
                        emojis[index],
                        style: const TextStyle(fontSize: 28),
                      ),
                    ),
                  );
                },
              ),
            ),

          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: Colors.white,
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _controller,
                    onSubmitted: (text) => _sendMessage(),
                    decoration: InputDecoration(
                      hintText: '输入消息...',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: const BorderSide(color: AppColors.pinkDeep),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                        borderSide: BorderSide(color: AppColors.pinkSoft),
                      ),
                      filled: true,
                      fillColor: AppColors.cream,
                    ),
                  ),
                ),
                const SizedBox(width: 8),

                GestureDetector(
                  onTap: () {
                    setState(() {
                      if (_bottomPanelState == 0) {
                        _bottomPanelState = 1;
                      } else {
                        _bottomPanelState = 0;
                      }
                    });
                  },
                  child: CircleAvatar(
                    backgroundColor: AppColors.pinkDeep,
                    child: const Icon(Icons.add, color: Colors.white),
                  ),
                ),

                const SizedBox(width: 8),

                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 24,
                      vertical: 16,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  onPressed: _sendMessage,
                  child: const Text(
                    '发送',
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // 10分钟未互动，主动发消息
  void _startInactiveCheck() {
    _lastActiveTime = DateTime.now();

    inactiveTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      if (_lastActiveTime == null) return;

      final now = DateTime.now();
      final difference = now.difference(_lastActiveTime!);

      if (difference.inSeconds >= 10 * 60) {
        _sendInactiveMessage();
        _lastActiveTime = now;
      }
    });
  }

  // 生成主动消息
  Future<void> _sendInactiveMessage() async {
    final List<String> prompts = [
      "你在干嘛呀？",
      "怎么不理我啦～",
      "你在不在呀？",
      "我好想你哦～",
      "你在忙什么呢？",
      "是不是忘记我啦？",
    ];
    final text = prompts[DateTime.now().microsecond % prompts.length];

    await Supabase.instance.client.from(charalianseven).insert({
      'sender': 'ai',
      'message': text,
      'image_path': null,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });

    if (mounted) {
      setState(() {
        _messages.add({"role": "ai", "text": text, "time": DateTime.now()});
      });
      scrollToBottom(_scrollController);
    }
  }
}
