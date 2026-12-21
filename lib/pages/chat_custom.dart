import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'custom_character.dart';
import 'custom_character_service.dart';
import 'dart:async';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'char_alian_editing.dart';
import 'package:alian_app_2_0/global.dart';

class ChatCustomPage extends StatefulWidget {
  final int charId;
  const ChatCustomPage({super.key, required this.charId});

  @override
  State<ChatCustomPage> createState() => _ChatCustomPageState();
}

class _ChatCustomPageState extends State<ChatCustomPage> {
  final CustomCharacterService _service = CustomCharacterService();
  final TextEditingController _msgController = TextEditingController();
  final ScrollController _scrollController = ScrollController();
  final ImagePicker _picker = ImagePicker();

  CustomCharacter? _character;
  List<ChatLogCustom> _messages = [];
  bool _isLoading = true;
  bool _isSending = false;
  bool _isAiTyping = false;

  int _bottomPanelState = 0;

  Timer? _inactiveTimer;
  DateTime? _lastActiveTime;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _msgController.dispose();
    _scrollController.dispose();
    _inactiveTimer?.cancel();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      _character = await _service.getById(widget.charId);
      _messages = await _service.getChatLogs(widget.charId);

      if (_messages.isEmpty &&
          _character!.openingLine != null &&
          _character!.openingLine!.isNotEmpty) {
        await _service.saveChatLog(
          charId: widget.charId,
          sender: "ai",
          message: _character!.openingLine!,
        );
        _messages.add(
          ChatLogCustom(
            id: DateTime.now().millisecond,
            charId: widget.charId,
            sender: "ai",
            message: _character!.openingLine!,
            createTime: DateTime.now(),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("加载失败：$e")));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
        scrollToBottom(_scrollController);
      }
    }
  }

  bool _shouldShowTime(int index) {
    if (index == 0) return true;
    final current = _messages[index].createTime;
    final prev = _messages[index - 1].createTime;
    return current.difference(prev).inMinutes >= 5;
  }

  void _insertEmoji(String emoji) {
    setState(() {
      _msgController.text += emoji;
    });
  }

  bool _isTimeQuestion(String text) {
    const keywords = ['几点', '什么时候', '几点了', '现在几点', '几点钟', '现在几点了'];
    return keywords.any((k) => text.contains(k));
  }

  String _getTimeAnswer() {
    final beijingNow = DateTime.now().toUtc().add(const Duration(hours: 8));
    final hour = beijingNow.hour.toString().padLeft(2, '0');
    final minute = beijingNow.minute.toString().padLeft(2, '0');
    return "现在已经$hour:$minute了哦。";
  }

  Future<void> _sendMessage() async {
    _lastActiveTime = DateTime.now();
    final text = _msgController.text.trim();
    if (text.isEmpty || _isSending || _character == null) return;

    setState(() {
      _isSending = true;
      _isAiTyping = true;
      _bottomPanelState = 0;
    });

    await _service.saveChatLog(
      charId: widget.charId,
      sender: "user",
      message: text,
    );

    if (mounted) {
      setState(() {
        _messages.add(
          ChatLogCustom(
            id: DateTime.now().millisecond,
            charId: widget.charId,
            sender: "user",
            message: text,
            createTime: DateTime.now(),
          ),
        );
        _msgController.clear();
      });
    }
    scrollToBottom(_scrollController);

    if (_isTimeQuestion(text)) {
      final reply = _getTimeAnswer();
      await _service.saveChatLog(
        charId: widget.charId,
        sender: "ai",
        message: reply,
      );
      if (mounted) {
        setState(() {
          _messages.add(
            ChatLogCustom(
              id: DateTime.now().millisecond + 1,
              charId: widget.charId,
              sender: "ai",
              message: reply,
              createTime: DateTime.now(),
            ),
          );
          _isSending = false;
          _isAiTyping = false;
        });
      }
      scrollToBottom(_scrollController);
      return;
    }

    try {
      final relationshipTone = getRelationshipStatus(_character!.closeness);
      final res = await http
          .post(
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
角色名：${_character!.name}
性格：${_character!.personality}
对话风格：${_character!.dialogSetting}
共同经历：${_character!.events}
用户介绍：${_character!.userSelfSetting}
当前关系：$relationshipTone
请根据关系调整语气：
- 厌恶：冷漠、不耐烦、不想理人，说话简短带刺
- 陌生：客气、疏远、礼貌但有距离感
- 相熟：礼貌但不亲密，普通朋友语气
- 熟人：比较自然、偶尔会主动关心
- 朋友：轻松随意，会分享小事
- 好朋友：亲近、会撒娇、会吐槽
- 挚友：无话不谈、完全信任、语气亲昵
- 知己：灵魂契合、懂你、温柔又懂你
- 相爱：甜蜜、黏人、撒娇、满眼都是你，会主动表达爱意

严格遵循人设和关系语气，简短自然回复，不超过30字。

你必须在回复末尾附加一行情绪标签（独占一行），格式为：
[EMOTION:喜欢] 或 [EMOTION:讨厌]
判断标准：如果用户的消息会让这个角色感到开心/好感增加就写[EMOTION:喜欢]，如果生气/反感就写[EMOTION:讨厌]。
""",
                },
                {"role": "user", "content": text},
              ],
              "temperature": 0.7,
            }),
          )
          .timeout(const Duration(seconds: 30));

      final data = json.decode(res.body);
      String rawReply = extractReply(data);

      String emotion = "喜欢";
      String reply = rawReply;
      final emotionMatch = RegExp(r'\[EMOTION:(喜欢|讨厌)\]').firstMatch(rawReply);
      if (emotionMatch != null) {
        emotion = emotionMatch.group(1) ?? "喜欢";
        reply = rawReply
            .replaceFirst(RegExp(r'\n?\[EMOTION:(喜欢|讨厌)\]'), '')
            .trim();
      }

      bool isLiked = emotion == "喜欢";
      int delta = isLiked ? 1 : -1;
      int newCloseness = (_character!.closeness + delta).clamp(-100, 100);

      await _service.updateCharacter(widget.charId, {
        'closeness': newCloseness,
      });
      _character = await _service.getById(widget.charId);

      try {
        await Supabase.instance.client.from(lovetransactions).insert({
          'user_id': currentUserId,
          'transaction_type': 'chat',
          'amount': delta,
          'description': '和${_character!.name}聊天：${isLiked ? '好感+1' : '好感-1'}',
        });
      } catch (_) {}

      await _service.saveChatLog(
        charId: widget.charId,
        sender: "ai",
        message: reply,
      );

      if (mounted) {
        setState(() {
          _messages.add(
            ChatLogCustom(
              id: DateTime.now().millisecond + 1,
              charId: widget.charId,
              sender: "ai",
              message: reply,
              createTime: DateTime.now(),
            ),
          );
          _isSending = false;
          _isAiTyping = false;
        });
      }
      scrollToBottom(_scrollController);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSending = false;
          _isAiTyping = false;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("发送失败")));
      }
    }
  }

  Future<void> _sendImage() async {
    _lastActiveTime = DateTime.now();
    final XFile? img = await _picker.pickImage(source: ImageSource.gallery);
    if (img == null) return;

    setState(() {
      _isSending = true;
      _isAiTyping = true;
      _bottomPanelState = 0;
    });

    await _service.saveChatLog(
      charId: widget.charId,
      sender: "user",
      message: "[图片]",
    );

    if (mounted) {
      setState(() {
        _messages.add(
          ChatLogCustom(
            id: DateTime.now().millisecond,
            charId: widget.charId,
            sender: "user",
            message: "[图片]",
            createTime: DateTime.now(),
          ),
        );
      });
    }
    scrollToBottom(_scrollController);

    try {
      final bytes = await File(img.path).readAsBytes();
      final base64Img = base64Encode(bytes);

      final res = await http
          .post(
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
                  "content": "你是${_character!.name}，能看懂图片。用符合人设的语气回复，不超过30字。",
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
              "temperature": 0.7,
            }),
          )
          .timeout(const Duration(seconds: 30));

      final data = json.decode(res.body);
      final reply = extractReply(data);

      await _service.saveChatLog(
        charId: widget.charId,
        sender: "ai",
        message: reply,
      );

      if (mounted) {
        setState(() {
          _messages.add(
            ChatLogCustom(
              id: DateTime.now().millisecond + 1,
              charId: widget.charId,
              sender: "ai",
              message: reply,
              createTime: DateTime.now(),
            ),
          );
          _isSending = false;
          _isAiTyping = false;
        });
      }
      scrollToBottom(_scrollController);
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSending = false;
          _isAiTyping = false;
        });
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("图片发送失败")));
      }
    }
  }

  void _startInactiveCheck() {
    _lastActiveTime = DateTime.now();
    _inactiveTimer?.cancel();
    _inactiveTimer = Timer.periodic(const Duration(seconds: 10), (timer) {
      if (_lastActiveTime == null) return;
      final now = DateTime.now();
      final diff = now.difference(_lastActiveTime!);
      if (diff.inSeconds >= 600) {
        _sendInactiveMsg();
        _lastActiveTime = now;
      }
    });
  }

  Future<void> _sendInactiveMsg() async {
    final list = ["你在干嘛呀？", "怎么不理我啦～", "我好想你哦～", "你在忙什么呢？"];
    final msg = list[DateTime.now().microsecond % list.length];

    await _service.saveChatLog(
      charId: widget.charId,
      sender: "ai",
      message: msg,
    );

    if (mounted) {
      setState(() {
        _messages.add(
          ChatLogCustom(
            id: 9999,
            charId: widget.charId,
            sender: "ai",
            message: msg,
            createTime: DateTime.now(),
          ),
        );
      });
      scrollToBottom(_scrollController);
    }
  }

  Widget _buildTypingIndicator() {
    return _CustomTypingDots();
  }

  Widget _buildAvatar(bool isUser) {
    if (isUser) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: CircleAvatar(
        radius: 16,
        backgroundColor: AppColors.pinkSoft,
        child: ClipOval(
          child:
              (_character?.avatarUrl == null || _character!.avatarUrl.isEmpty)
              ? Icon(Icons.person, color: AppColors.pinkDeep, size: 20)
              : Image.network(
                  _character!.avatarUrl,
                  width: 32,
                  height: 32,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) =>
                      Icon(Icons.person, color: AppColors.pinkDeep, size: 20),
                ),
        ),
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
        title: Text(
          _character?.name ?? "AI",
          style: const TextStyle(color: AppColors.ink, fontSize: 20),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.menu, color: AppColors.ink, size: 28),
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      CharAlianEditingPage(charId: widget.charId),
                ),
              ).then((_) {
                _loadData();
              });
            },
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length + (_isAiTyping ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return _buildTypingBubble();
                      }
                      final msg = _messages[index];
                      final isUser = msg.sender == "user";
                      return Column(
                        children: [
                          if (_shouldShowTime(index))
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 6),
                              child: Text(
                                formatTime(msg.createTime),
                                style: const TextStyle(
                                  color: AppColors.inkSoft,
                                  fontSize: 12,
                                ),
                              ),
                            ),
                          Row(
                            mainAxisAlignment: isUser
                                ? MainAxisAlignment.end
                                : MainAxisAlignment.start,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              if (!isUser) _buildAvatar(isUser),
                              Flexible(
                                child: Container(
                                  margin: const EdgeInsets.symmetric(
                                    vertical: 4,
                                  ),
                                  padding: const EdgeInsets.all(12),
                                  constraints: BoxConstraints(
                                    maxWidth:
                                        MediaQuery.of(context).size.width *
                                        0.65,
                                  ),
                                  decoration: BoxDecoration(
                                    color: isUser
                                        ? AppColors.pink
                                        : Colors.white,
                                    borderRadius: BorderRadius.only(
                                      topLeft: const Radius.circular(16),
                                      topRight: const Radius.circular(16),
                                      bottomLeft: Radius.circular(
                                        isUser ? 16 : 4,
                                      ),
                                      bottomRight: Radius.circular(
                                        isUser ? 4 : 16,
                                      ),
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0x0DB07A8C),
                                        blurRadius: 4,
                                        offset: const Offset(0, 2),
                                      ),
                                    ],
                                  ),
                                  child: Text(
                                    msg.message,
                                    style: TextStyle(
                                      color: isUser
                                          ? Colors.white
                                          : AppColors.ink,
                                      fontSize: 16,
                                    ),
                                  ),
                                ),
                              ),
                            ],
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
                          style: TextStyle(
                            color: AppColors.inkSoft,
                            fontSize: 12,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  GestureDetector(
                    onTap: _sendImage,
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
                            Icons.photo,
                            color: AppColors.pinkDeep,
                            size: 32,
                          ),
                        ),
                        const SizedBox(height: 4),
                        const Text(
                          "图片",
                          style: TextStyle(
                            color: AppColors.inkSoft,
                            fontSize: 12,
                          ),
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
                    controller: _msgController,
                    onSubmitted: (_) => _sendMessage(),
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
                      horizontal: 20,
                      vertical: 14,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(30),
                    ),
                  ),
                  onPressed: _isSending ? null : _sendMessage,
                  child: const Text(
                    "发送",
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

  Widget _buildTypingBubble() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _buildAvatar(false),
        Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomLeft: Radius.circular(4),
              bottomRight: Radius.circular(16),
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0x0DB07A8C),
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: _buildTypingIndicator(),
        ),
      ],
    );
  }
}

class _CustomTypingDots extends StatefulWidget {
  const _CustomTypingDots();

  @override
  State<_CustomTypingDots> createState() => _CustomTypingDotsState();
}

class _CustomTypingDotsState extends State<_CustomTypingDots>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  int _currentDot = 0;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController(
            vsync: this,
            duration: const Duration(milliseconds: 900),
          )
          ..addListener(() {
            final progress = _controller.value;
            final newDot = (progress * 3).floor() % 3;
            if (newDot != _currentDot) {
              setState(() => _currentDot = newDot);
            }
          })
          ..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(3, (i) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          width: _currentDot == i ? 10 : 7,
          height: _currentDot == i ? 10 : 7,
          decoration: BoxDecoration(
            color: _currentDot == i ? AppColors.pinkDeep : AppColors.pinkLine,
            shape: BoxShape.circle,
          ),
        );
      }),
    );
  }
}
