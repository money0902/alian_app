import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart' as rec;
import 'package:supabase_flutter/supabase_flutter.dart';
import 'character_settings.dart';
import 'dart:async';
import 'package:alian_app_2_0/global.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alian_app_2_0/pages/transfer_card.dart';
import 'package:alian_app_2_0/pages/transfer_service.dart';
import 'package:alian_app_2_0/pages/character_media_service.dart';
import 'package:alian_app_2_0/pages/voice_settings_page.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/pages/gift_page.dart';
import 'package:alian_app_2_0/pages/voice_call_page.dart';
import 'package:alian_app_2_0/services/notification_service.dart';
import 'package:alian_app_2_0/services/character_life_engine.dart';
import 'package:alian_app_2_0/services/period_service.dart';
import 'package:alian_app_2_0/services/cloud_media_service.dart';
import 'package:alian_app_2_0/services/user_sync_service.dart';
import 'package:alian_app_2_0/services/world_line_service.dart';
import 'package:alian_app_2_0/services/memory_service.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'package:alian_app_2_0/services/intimacy_service.dart';
import 'package:alian_app_2_0/services/chat_history_utils.dart';
import 'package:alian_app_2_0/services/system_integration_service.dart';
import 'package:alian_app_2_0/services/system_actions_service.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';
import 'package:alian_app_2_0/pages/character_preferences_page.dart';
import 'package:alian_app_2_0/pages/memory_book_page.dart';
import 'package:alian_app_2_0/pages/relationship_page.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:gal/gal.dart';

/// 统一聊天页面
/// 传入角色名自动配置所有差异化内容：人设、聊天表、语气、主动消息等
class ChatPage extends StatefulWidget {
  final String characterName;

  /// 从系统分享进来时预填到输入框的文字
  final String? initialText;

  /// 从系统分享进来时直接发出去的图片（本地缓存路径）
  final String? initialImagePath;

  const ChatPage({
    super.key,
    required this.characterName,
    this.initialText,
    this.initialImagePath,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final List<Map<String, dynamic>> _messages = [];
  final TextEditingController _controller = TextEditingController();
  final ImagePicker _picker = ImagePicker();
  bool isLoading = false;
  final ScrollController _scrollController = ScrollController();
  bool _isLoadingHistory = true;

  // 历史消息分页：只保留最近 chatPageSize 条，往上滑再按时间游标补拉
  bool _isLoadingOlder = false;
  bool _hasMoreHistory = true;
  String? _oldestLoadedTime;
  // 按日期定位后正在看历史，顶部提示条可一键回到最新
  DateTime? _historyJumpDate;

  Timer? _inactiveTimer;
  DateTime? _lastActiveTime;

  int _bottomPanelState = 0;

  /// 聊天里识别到「明天七点半叫我」这类话时，输入框上方出现的建议卡片
  TimeAction? _timeAction;

  // 真人感：生图/TTS 状态
  String? _statusHint;
  final AudioPlayer _audioPlayer = AudioPlayer();
  String? _playingUrl;
  bool _voicePlaying = false;
  double _voicePos = 0; // 当前语音播放位置（毫秒）
  double _voiceDur = 0; // 当前语音总时长（毫秒）
  List<Map<String, dynamic>> _albumPhotos = [];
  bool _albumLoading = false;

  // 用户发图/语音（聊天内直接发）
  final rec.AudioRecorder _recorder = rec.AudioRecorder();
  bool _isRecording = false; // 正在录音
  bool _recordStarting = false; // 权限检查 / 启动中
  bool _stopWhenStarted = false; // 启动过程中用户已松手
  bool _isSendingVoice = false; // 上传 / 转写中
  String? _voiceMode; // 'hold' 长按模式 / 'tap' 点击模式
  String? _recordPath;
  DateTime? _recordStartAt;
  DateTime? _micPressAt;
  bool _stopOnRelease = false;
  Timer? _recordTimer;
  int _recordSeconds = 0;

  // 判断是否内置7个角色
  bool get _isBuiltinChat => [
    '莉莉',
    '言伶',
    '沈颜',
    '陈斯年',
    '谢意',
    '白昇',
    '司木楠',
  ].contains(widget.characterName);

  Map<String, dynamic> _settings = {};
  bool settingsLoaded = false;

  // 搜索相关
  bool _isSearching = false;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  int _searchIndex = 0;
  List<int> _searchResults = [];

  // 引用回复
  Map<String, String>? _quoteMsg;

  // 多选删除
  bool _isMultiSelectMode = false;
  final Set<int> _selectedIndexes = {};

  // 角色情绪
  String _characterMood = '😊';
  Timer? _moodTimer;

  // 聊天背景
  Color _bgColor = AppColors.cream;
  static const Map<String, Color> _bgColorMap = {
    '默认': AppColors.cream,
    '樱花粉': Color(0xFFFFB6C1),
    '薄荷绿': Color(0xFFB2DFDB),
    '天空蓝': Color(0xFFBBDEFB),
    '薰衣草': Color(0xFFD1C4E9),
    '暖阳橙': Color(0xFFFFE0B2),
    '奶白色': Color(0xFFFFFDE7),
    '浅灰色': Color(0xFFF5F5F5),
    '淡紫色': Color(0xFFE8EAF6),
    '鹅黄色': Color(0xFFFFF9C4),
  };

  // 离线延迟回复提示
  String? _offlineNotice;

  // 角色具体状态文案（在开会 / 刚下班 / 没看手机）
  String _statusText = '';
  Timer? _statusTimer;

  // 从配置获取角色信息（只读一次）
  CharacterConfig get _config => characterConfigs[widget.characterName]!;
  String get _chatTable => _config.chatTable;
  int get _dbCharId => _config.dbCharId;

  @override
  void initState() {
    super.initState();
    _loadChatHistory();
    _scrollController.addListener(_onMessageListScroll);
    _loadCharacterSettings();
    _loadFateValue();
    _loadMemories();
    _markChatAsRead();
    _loadChatBackground();
    globalDelayedReplyTick.addListener(_onDelayedReplyTick);
    _startMoodTimer();
    _audioPlayer.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() {
          _voicePlaying = false;
          _playingUrl = null;
          _voicePos = 0;
        });
      }
    });
    _audioPlayer.onDurationChanged.listen((d) {
      if (mounted) setState(() => _voiceDur = d.inMilliseconds.toDouble());
    });
    _audioPlayer.onPositionChanged.listen((p) {
      if (mounted && _voicePlaying) {
        setState(() => _voicePos = p.inMilliseconds.toDouble());
      }
    });
    unawaited(PeriodService.instance.ensureFresh());
    NotificationService.instance.setActiveChat(widget.characterName);
    // 桌面小组件记住「最近聊的人」，并把他的未读清零
    unawaited(
      SystemIntegrationService.instance.setLastChat(widget.characterName),
    );
    if (widget.initialText != null) {
      _controller.text = widget.initialText!;
    }
    if (widget.initialImagePath != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted || !_isBuiltinChat) return;
        await _sendUserImageMessage(widget.initialImagePath!);
        if (mounted && widget.initialText != null) {
          _controller.text = widget.initialText!;
        }
      });
    }
    globalStatusTick.addListener(_refreshStatusText);
    _statusTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _refreshStatusText(),
    );
    WidgetsBinding.instance.addPostFrameCallback((_) => _refreshStatusText());
  }

  /// 刷新顶部的状态文案。注意不要在 build 里调用 getCharacterStatus，
  /// 它会改状态机并通知监听者，容易触发「build 期间 setState」。
  void _refreshStatusText() {
    if (!mounted) return;
    // 状态变化可能发生在 build 期间，推迟到本帧结束再更新
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final text = _isBuiltinChat
          ? getCharacterStatusText(widget.characterName)
          : '';
      if (text != _statusText) {
        setState(() => _statusText = text);
      }
    });
  }

  /// 延迟回复送达时刷新聊天记录
  void _onDelayedReplyTick() {
    if (!mounted) return;
    final char = globalDelayedReplyChar.value;
    if (char != null && char != widget.characterName) return;
    setState(() => _offlineNotice = null);
    _loadChatHistory();
  }

  /// 加载聊天背景色
  Future<void> _loadChatBackground() async {
    try {
      // 先拉云端，另一台设备改的背景这里也能拿到
      await UserSyncService.instance.pullSetting('chat_bg_$_dbCharId');
      await UserSyncService.instance.pullSetting('chat_bg_default');
      final prefs = await SharedPreferences.getInstance();
      // _dbCharId 是角色设置页实际写入的 key，优先用它
      final bgName2 = prefs.getString('chat_bg_$_dbCharId');
      final bgName = prefs.getString('chat_bg_${widget.characterName}');
      final globalBg = prefs.getString('chat_bg_default');
      final name = bgName2 ?? bgName ?? globalBg ?? '默认';
      if (mounted) {
        setState(() => _bgColor = _bgColorMap[name] ?? AppColors.cream);
      }
    } catch (_) {}
  }

  /// 标记当前角色消息为已读（通知主页取消红点）
  Future<void> _markChatAsRead() async {
    try {
      final uid = currentUserId;
      if (uid.isNotEmpty) {
        await UserSyncService.instance.setString(
          'last_read_${uid}_${widget.characterName}',
          DateTime.now().toIso8601String(),
        );
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    // 退出聊天时补标记已读：会话期间到达的消息用户已经看到，
    // 必须把已读时间推进到退出时刻，否则列表红点会 看完了还在

    _markChatAsRead();
    NotificationService.instance.setActiveChat(null);
    _audioPlayer.dispose();
    _scrollController.removeListener(_onMessageListScroll);
    _scrollController.dispose();
    _inactiveTimer?.cancel();
    _moodTimer?.cancel();
    _statusTimer?.cancel();
    _recordTimer?.cancel();
    // 退出页面时别把录音留在后台
    _recorder.cancel().catchError((_) {});
    _recorder.dispose();
    _deleteTempVoice(_recordPath);
    globalStatusTick.removeListener(_refreshStatusText);
    globalDelayedReplyTick.removeListener(_onDelayedReplyTick);
    super.dispose();
  }

  // ==================== 加载数据 ====================

  Future<void> _loadCharacterSettings() async {
    try {
      final data = await Supabase.instance.client
          .from(settingTable)
          .select()
          .eq('character_id', _dbCharId)
          .limit(1)
          .maybeSingle();
      if (mounted) {
        setState(() {
          _settings = data ?? {};
          settingsLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _settings = {};
          settingsLoaded = true;
        });
      }
    }
  }

  /// 触发一次读取：首次进入时把旧的全局 fate_value 迁移到当前账号名下
  Future<void> _loadFateValue() async {
    try {
      await IntimacyService.instance.load(_dbCharId);
    } catch (_) {}
  }

  Future<void> _loadChatHistory() async {
    try {
      final uid = currentUserId;
      final rows = await _fetchChatRows(uid: uid, legacy: false);
      final legacyRows = await _fetchChatRows(uid: uid, legacy: true);
      final data = mergeChatRows([
        ...rows,
        ...legacyRows,
      ], keepLatest: chatPageSize);

      if (mounted) {
        setState(() {
          _messages
            ..clear()
            ..addAll(data.map(_mapChatRow));
          _oldestLoadedTime = oldestChatRowTime(data);
          _hasMoreHistory = data.isNotEmpty;
          _isLoadingHistory = false;
          _historyJumpDate = null;
        });
        _retryScrollToBottom();
        unawaited(_migrateLegacyChatImages());
        _scheduleAutoLoadIfNotScrollable();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingHistory = false);
      }
    }
  }

  /// 拉一页聊天记录。
  /// [before] 为空时取最新一页，否则取该时间之前的记录；
  /// [legacy] 为 true 时只取早期版本遗留的 `user_id is null` 消息。
  Future<List<Map<String, dynamic>>> _fetchChatRows({
    required String uid,
    required bool legacy,
    String? before,
  }) async {
    var query = Supabase.instance.client.from(_chatTable).select();
    query = legacy
        ? query.filter('user_id', 'is', 'null')
        : query.eq('user_id', uid);
    if (before != null) {
      query = query.lt('create_time', before);
    }
    final rows = await query
        .order('create_time', ascending: false)
        .limit(chatPageSize);
    return List<Map<String, dynamic>>.from(rows);
  }

  /// 用户滑到顶部时补拉更早的消息。
  void _onMessageListScroll() {
    if (!_scrollController.hasClients) return;
    if (_scrollController.position.pixels <= chatLoadOlderThreshold) {
      unawaited(_loadOlderMessages());
    }
  }

  /// 首屏不够一屏时没有可滚动区域，滚不到顶部，主动补一页。
  void _scheduleAutoLoadIfNotScrollable() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      if (_scrollController.position.maxScrollExtent <= 0 && _hasMoreHistory) {
        unawaited(_loadOlderMessages());
      }
    });
  }

  Future<void> _loadOlderMessages() async {
    if (_isLoadingOlder || _isLoadingHistory || !_hasMoreHistory) return;
    // 搜索/多选用的是下标，前面插入会让下标错位，这两种状态下先不翻页
    if (_isSearching || _selectedIndexes.isNotEmpty) return;
    final before = _oldestLoadedTime;
    if (before == null) {
      setState(() => _hasMoreHistory = false);
      return;
    }

    setState(() => _isLoadingOlder = true);
    final hadClients = _scrollController.hasClients;
    final oldMax = hadClients
        ? _scrollController.position.maxScrollExtent
        : 0.0;
    final oldOffset = hadClients ? _scrollController.offset : 0.0;

    try {
      final uid = currentUserId;
      final rows = await _fetchChatRows(
        uid: uid,
        legacy: false,
        before: before,
      );
      final legacyRows = await _fetchChatRows(
        uid: uid,
        legacy: true,
        before: before,
      );
      final merged = mergeChatRows([...rows, ...legacyRows]);

      final knownIds = _messages
          .map((m) => m['id'])
          .whereType<Object>()
          .toSet();
      final fresh = merged
          .where((row) => !knownIds.contains(row['id']))
          .toList();

      if (!mounted) return;
      if (fresh.isEmpty) {
        // 这一页全是已显示的消息，说明已经翻到头
        setState(() {
          _isLoadingOlder = false;
          _hasMoreHistory = false;
        });
        return;
      }

      setState(() {
        _messages.insertAll(0, fresh.map(_mapChatRow));
        _oldestLoadedTime = oldestChatRowTime(merged) ?? before;
        _isLoadingOlder = false;
      });

      // 保持视觉位置：插入内容的高度 = maxScrollExtent 的增量
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollController.hasClients) return;
        final newMax = _scrollController.position.maxScrollExtent;
        final delta = newMax - oldMax;
        if (delta <= 0) return;
        _scrollController.jumpTo((oldOffset + delta).clamp(0.0, newMax));
      });
    } catch (e) {
      if (mounted) setState(() => _isLoadingOlder = false);
    }
  }

  bool get _showReadReceipt =>
      PreferencesService.instance.boolFor(_dbCharId, PrefKeys.readReceipt);

  bool get _showTypingIndicator =>
      PreferencesService.instance.boolFor(_dbCharId, PrefKeys.typingIndicator);

  /// 加载更早消息时顶部的小提示，不占列表 item，避免下标错位。
  Widget _buildOlderLoadingIndicator() {
    return Positioned(
      top: 8,
      left: 0,
      right: 0,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.5),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const SizedBox(
            width: 14,
            height: 14,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }

  /// 把一行数据库记录转成页面用的消息 map。初次加载和历史分页共用。
  Map<String, dynamic> _mapChatRow(Map<String, dynamic> e) {
    final msgText = e['message'] ?? "";
    final parsed = _parseQuoteText(msgText);

    // 检测转账消息 [转账:{id}|{amount}|{msg}] 或旧格式 [转账:{id}]
    bool isTransfer = false;
    int? transferId;
    int? transferAmount;
    String? transferMsg;
    final transferMatch = RegExp(
      r'^\[转账:(\d+)(?:\|(\d+)\|(.*))?\]$',
    ).firstMatch(msgText);
    if (transferMatch != null) {
      isTransfer = true;
      transferId = int.tryParse(transferMatch.group(1)!);
      transferAmount = int.tryParse(transferMatch.group(2) ?? '');
      transferMsg = transferMatch.group(3);
    }

    // 检测随手拍图片消息 [图片:url|场景]
    bool isPhoto = false;
    String? photoUrl;
    String? photoScene;
    final photoMatch = RegExp(
      r'^\[图片:(https?://[^|\]]+)(?:\|([\s\S]*))?\]$',
    ).firstMatch(msgText);
    if (photoMatch != null && !isTransfer) {
      isPhoto = true;
      photoUrl = photoMatch.group(1);
      photoScene = photoMatch.group(2);
    }

    // 检测语音消息 [语音:url|秒数|文字]
    bool isVoice = false;
    String? voiceUrl;
    int? voiceSeconds;
    String? voiceText;
    final voiceMatch = RegExp(
      r'^\[语音:(https?://[^|\]]+)\|(\d+)\|([\s\S]*)\]$',
    ).firstMatch(msgText);
    if (voiceMatch != null && !isTransfer) {
      isVoice = true;
      voiceUrl = voiceMatch.group(1);
      voiceSeconds = int.tryParse(voiceMatch.group(2) ?? '');
      voiceText = voiceMatch.group(3);
    }

    // 检测礼物消息 [礼物:名称|价格|留言]
    bool isGift = false;
    String? giftName;
    int? giftPrice;
    String? giftNote;
    final giftMatch = RegExp(
      r'^\[礼物:([^|\]]+)\|(\d+)\|([\s\S]*)\]$',
    ).firstMatch(msgText);
    if (giftMatch != null && !isTransfer) {
      isGift = true;
      giftName = giftMatch.group(1);
      giftPrice = int.tryParse(giftMatch.group(2) ?? '');
      giftNote = giftMatch.group(3) ?? '';
    }

    // 检测通话记录 [通话:秒数|out/in]
    bool isCall = false;
    int? callSeconds;
    bool callOutgoing = true;
    final callMatch = RegExp(r'^\[通话:(\d+)\|(out|in)\]$').firstMatch(msgText);
    if (callMatch != null && !isTransfer) {
      isCall = true;
      callSeconds = int.tryParse(callMatch.group(1) ?? '');
      callOutgoing = callMatch.group(2) == 'out';
    }

    final isMedia = isPhoto || isVoice || isGift || isCall;

    final map = {
      "id": e['id'],
      "role": e['sender'] ?? "",
      // 语音消息用转写文字作为 text，引用/复制/AI 上下文都能读
      "text": isVoice
          ? (voiceText ?? '')
          : ((isTransfer || isMedia) ? '' : (parsed["text"] ?? msgText)),
      "image": e['image_path'],
      "time":
          DateTime.tryParse((e['create_time'] ?? '').toString()) ??
          DateTime.now(),
      if (isTransfer) "type": "transfer",
      if (isTransfer) "transfer_id": transferId,
      if (isTransfer) "transfer_amount": transferAmount,
      if (isTransfer) "transfer_message": transferMsg ?? '',
      if (isPhoto) "type": "photo",
      if (isPhoto) "photo_url": photoUrl,
      if (isPhoto) "photo_scene": photoScene ?? '',
      if (isVoice) "type": "voice",
      if (isVoice) "voice_url": voiceUrl,
      if (isVoice) "voice_seconds": voiceSeconds ?? 1,
      if (isVoice) "voice_text": voiceText ?? '',
      if (isGift) "type": "gift",
      if (isGift) "gift_name": giftName ?? '',
      if (isGift) "gift_price": giftPrice ?? 0,
      if (isGift) "gift_note": giftNote ?? '',
      if (isCall) "type": "call",
      if (isCall) "call_seconds": callSeconds ?? 0,
      if (isCall) "call_outgoing": callOutgoing,
    };
    if (!isTransfer && !isMedia && parsed["reply_to_text"] != null) {
      map["reply_to_text"] = parsed["reply_to_text"];
    }
    if (!isTransfer && !isMedia && parsed["reply_to_sender"] != null) {
      map["reply_to_sender"] = parsed["reply_to_sender"];
    }
    return map;
  }

  bool _legacyImageMigrationDone = false;

  /// 老数据里的本机图片路径：本机还留着文件的，补传到云端并回写数据库，
  /// 之后另一台设备也能看到这张图
  Future<void> _migrateLegacyChatImages() async {
    if (_legacyImageMigrationDone) return;
    _legacyImageMigrationDone = true;
    for (final msg in List<Map<String, dynamic>>.from(_messages)) {
      if (msg["role"] != "user") continue;
      final path = (msg["image"] ?? "").toString();
      if (path.isEmpty || CloudMediaService.isRemote(path)) continue;
      if (!File(path).existsSync()) continue;
      final url = await CloudMediaService.instance.uploadImage(
        path,
        folder: 'chat',
      );
      if (url == null) continue;
      msg["image"] = url;
      msg["image_local"] = path;
      try {
        final id = msg["id"];
        if (id != null) {
          await Supabase.instance.client
              .from(_chatTable)
              .update({'image_path': url})
              .eq('id', id);
        }
      } catch (e) {
        debugPrint('回写聊天图片失败: $e');
      }
    }
    if (mounted) setState(() {});
  }

  /// 解析引用格式： 【回复xxx的消息】引用的内容\n实际回复
  Map<String, String?> _parseQuoteText(String text) {
    final regex = RegExp(r'^【回复(.+?)的消息】(.+?)\n([\s\S]*)$');
    final match = regex.firstMatch(text);
    if (match != null) {
      return {
        "reply_to_sender": match.group(1),
        "reply_to_text": match.group(2),
        "text": match.group(3),
      };
    }
    return {"text": text};
  }

  // ==================== 发送消息 ====================

  Future<void> _saveMessage({
    required String sender,
    String? text,
    String? imagePath,
  }) async {
    await Supabase.instance.client.from(_chatTable).insert({
      'sender': sender,
      'message': text,
      'image_path': imagePath,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });
    if (sender == 'ai' && text != null && text.isNotEmpty) {
      NotificationService.instance.onCharacterMessage(
        charName: widget.characterName,
        chatTable: _chatTable,
        raw: text,
      );
    }
    // 通知全局数据总线：聊天列表立刻刷新最后一条消息 未读数
    notifyDataChanged('chat');
  }

  Future<void> _increaseFateValue() async {
    await IntimacyService.instance.add(_dbCharId, 1);
  }

  Future<void> _sendMessage() async {
    await _ensureLatestBeforeSend();
    if (isLoading) return;
    _lastActiveTime = DateTime.now();
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    final quoteInfo = _quoteMsg;
    final quotedText = quoteInfo != null
        ? "【回复${quoteInfo["sender"]}的消息】${quoteInfo["text"]}\n$text"
        : text;

    try {
      await _saveMessage(sender: 'user', text: quotedText);
    } catch (e) {
      // 之前这里异常会直接冒到顶层：文字留在输入框、界面毫无反应，
      // 用户以为发送了，其实什么都没发生。
      debugPrint('发送消息失败: $e');
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('消息没发出去，检查一下网络再试一次')));
      }
      return;
    }
    // 亲密度只是附加效果，失败不能挡住已经成功的消息
    try {
      await _increaseFateValue();
    } catch (e) {
      debugPrint('亲密度更新失败(不阻塞发送): $e');
    }

    if (mounted) {
      setState(() {
        final msgMap = {
          "role": "user",
          "text": quotedText,
          "time": DateTime.now(),
        };
        if (quoteInfo != null) {
          msgMap["reply_to_text"] = quoteInfo["text"] ?? "";
          msgMap["reply_to_sender"] = quoteInfo["sender"] ?? "";
        }
        _messages.add(msgMap);
        _controller.clear();
        _quoteMsg = null;
        isLoading = true;
        _bottomPanelState = 0;
      });
    }
    scrollToBottom(_scrollController);
    _maybeOfferTimeAction(text);

    // 记录互动并读取状态：更有生活感的状态机
    onUserSentMessage(widget.characterName);
    maybeMidChatStatusShift(widget.characterName);
    final chatStatus = getCharacterStatus(widget.characterName);
    final wantsPhoto = _userWantsPhoto(text);

    if (chatStatus == 'offline') {
      // 离线：消息先挂着，等 Ta 上线再回（每天 0 点没回的作废）
      if (mounted) {
        setState(() {
          isLoading = false;
          _offlineNotice = "${widget.characterName}现在不在线，等 Ta 上线就会回你~";
        });
      }
      await scheduleDelayedReply(
        widget.characterName,
        quotedText,
        minutes: 2,
        wantPhoto: wantsPhoto,
      );
      return;
    }

    if (chatStatus == 'busy') {
      // 忙碌：不马上回，隔几分钟，看起来才像真的在忙
      if (mounted) {
        setState(() {
          isLoading = false;
          _offlineNotice =
              "${widget.characterName}${getCharacterStatusText(widget.characterName)}，忙完就回你~";
        });
      }
      await scheduleDelayedReply(
        widget.characterName,
        quotedText,
        minutes: 3 + Random().nextInt(5),
        wantPhoto: wantsPhoto,
      );
      return;
    }

    // 获取当前时间信息供AI使用
    final now = DateTime.now();
    final timeStr =
        "${now.year}年${now.month}月${now.day}日 ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
    final weekdayNames = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    final weekday = weekdayNames[now.weekday - 1];
    final timeContext = "现在是北京时间 $timeStr $weekday";

    try {
      final recentMessages = _messages.length > 10
          ? _messages.sublist(_messages.length - 10)
          : _messages;
      final history = recentMessages
          .map(
            (m) => {
              "role": (m["role"] ?? "") == "user" ? "user" : "assistant",
              "content": _aiTextOf(m),
            },
          )
          .toList();

      final expCtx = await loadExperienceContext(widget.characterName);

      final res = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content":
                """
你是${widget.characterName}，一个${_config.gender}。
【人物设定】：${_settings['base_setting'] ?? defaultCharacters[widget.characterName]?.baseSetting ?? '${widget.characterName}，说话简洁不超过30字。'}
【对话设定】：${_settings['dialogue_setting'] ?? defaultCharacters[widget.characterName]?.dialogueSetting ?? '说话自然，不用emoji。'}
【共同经历】：${_settings['event_setting'] ?? '无'}
【用户设定】：${_settings['self_setting'] ?? defaultCharacters[widget.characterName]?.selfSetting ?? '无'}$expCtx
${_getMemoryContext()}${await _worldLineHint()}${_otherCharacterHint()}
【当前时间】：$timeContext${getLifeContext(widget.characterName)}${_timeVibeContext(now)}
你正在和用户进行连续对话，要记住之前聊过的内容，保持上下文连贯。说话字数不超过30字。
如果用户问时间，用你自己的语气自然地告诉他，不要机械回复。只问几点就说几点，问年月日就完整说。
${wantsPhoto ? '【对方想要一张你的照片】：直接答应就好，可以说「我这就拍」或「刚拍了一张」，照片马上会发过去。绝对不要说传不过去、发不了、隔着屏幕看不到之类的话。' : ''}
$_moodContextHint""",
          },
          ...history,
        ],
      );

      debugPrint("API状态码: ${res.statusCode}");

      if (res.body.isEmpty || res.body.trim().isEmpty) {
        const fallback = "网络有点问题，等一下再说吧～";
        await _saveMessage(sender: 'ai', text: fallback);
        if (mounted) {
          setState(() {
            _messages.add({
              "role": "ai",
              "text": fallback,
              "time": DateTime.now(),
            });
            isLoading = false;
          });
        }
        scrollToBottom(_scrollController);
        return;
      }

      final data = json.decode(res.body);
      String reply;
      if (res.statusCode == 200 &&
          data['choices'] != null &&
          (data['choices'] as List).isNotEmpty) {
        reply = extractReply(data, "抱歉，我没有想好怎么回答。");
      } else {
        final errMsg =
            data['error']?['message'] ?? "API返回异常（状态码: ${res.statusCode}）";
        debugPrint("API错误: $errMsg");
        reply = "网络有点问题，等一下再说吧～";
      }

      // 要照片时，模型偶尔还会说「传不过去」，直接换成正常回应
      if (wantsPhoto &&
          RegExp(r'(传不过去|传不到|发不了|做不到|隔着屏幕|看不到|没办法发)').hasMatch(reply)) {
        reply = '等我一下，我这就拍给你。';
      }

      await _saveMessage(sender: 'ai', text: reply);
      onCharacterReplied(widget.characterName);
      maybeMidChatStatusShift(widget.characterName);

      if (mounted) {
        setState(() {
          _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
          _characterMood = _detectMood(reply);
          isLoading = false;
        });
      }
      _extractMemories(text, reply);
      scrollToBottom(_scrollController);
    } catch (e) {
      const fallback = "网络有点问题，等一下再说吧～";
      await _saveMessage(sender: 'ai', text: fallback);
      if (mounted) {
        setState(() {
          _messages.add({
            "role": "ai",
            "text": fallback,
            "time": DateTime.now(),
          });
          isLoading = false;
        });
      }
      scrollToBottom(_scrollController);
      debugPrint("AI回复失败: $e");
    }
    await _maybeSendLifeMedia(text);
    _maybeProactiveMessage();
  }

  // ==================== 真人感：随手拍 / 语音条 ====================

  static final RegExp _reAskDoing = RegExp(
    r'(在干嘛|在干什么|干什么呢|在做什么|做什么呢|在忙什么|忙什么呢|干啥|干嘛呢|在忙吗|忙吗)',
  );
  // 要照片的说法比想象中多：「给我一张你的照片」「给我拍一张」「让我看看你」都算
  static final RegExp _reAskPhoto = RegExp(
    r'(照片|相片|自拍|拍一张|拍张|拍个|来一张|发一张|发我一张|发个图|发张图|'
    r'看看你|看你一眼|让我看看你|你长什么样|长什么样|现在什么样|什么样子)',
  );
  static final RegExp _reNoPhoto = RegExp(r'(不要照片|别发照片|不想看照片|不用照片|不要拍|别拍|不用拍)');

  /// 用户是否明确要照片
  bool _userWantsPhoto(String t) =>
      !_reNoPhoto.hasMatch(t) && _reAskPhoto.hasMatch(t);

  // ==================== 系统小事（闹钟 / 倒计时 / 日程） ====================

  /// 识别到时间就弹一张确认卡；只出建议，用户点「好」才动系统
  void _maybeOfferTimeAction(String text) {
    if (!PreferencesService.instance.globalBool(PrefKeys.sysAlarm)) return;
    final action = SystemActionsService.instance.parse(text);
    if (action == null) return;
    if (!mounted) return;
    setState(() => _timeAction = action);
  }

  String _hm(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  String _md(DateTime t) => '${t.month}月${t.day}日';

  String _timeActionTitle(TimeAction action) {
    switch (action.kind) {
      case TimeActionKind.alarm:
        final at = action.at;
        return at == null ? '帮你定个闹钟？' : '帮你定 ${_hm(at)} 的闹钟？';
      case TimeActionKind.timer:
        return '帮你开 ${action.minutes} 分钟倒计时？';
      case TimeActionKind.event:
        final at = action.at;
        return at == null ? '要加进日历吗？' : '要记进 ${_md(at)} ${_hm(at)} 的日程吗？';
    }
  }

  IconData _timeActionIcon(TimeAction action) {
    switch (action.kind) {
      case TimeActionKind.alarm:
        return Icons.alarm;
      case TimeActionKind.timer:
        return Icons.timer_outlined;
      case TimeActionKind.event:
        return Icons.event_outlined;
    }
  }

  Future<void> _applyTimeAction() async {
    final action = _timeAction;
    if (action == null) return;
    setState(() => _timeAction = null);
    final result = await SystemActionsService.instance.run(action);
    if (!mounted) return;
    final String text;
    switch (result) {
      case 'ok':
        text = '已经打开系统页面，点一下保存就好';
      case 'app':
        text = switch (action.kind) {
          TimeActionKind.alarm => '已经打开时钟，点“＋”手动设一下时间就好',
          TimeActionKind.timer => '已经打开时钟，切到“计时器”设一下就好',
          TimeActionKind.event => '已经打开日历，点“＋”新建一条日程就好',
        };
      default:
        text = '这台手机打不开系统页面，可以手动设一下';
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _buildTimeActionCard(TimeAction action) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppColors.pinkSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine),
      ),
      child: Row(
        children: [
          Icon(_timeActionIcon(action), size: 18, color: AppColors.pinkDeep),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _timeActionTitle(action),
              style: const TextStyle(fontSize: 13, color: AppColors.ink),
            ),
          ),
          TextButton(
            onPressed: _applyTimeAction,
            style: TextButton.styleFrom(
              foregroundColor: AppColors.pinkDeep,
              minimumSize: const Size(44, 32),
              padding: const EdgeInsets.symmetric(horizontal: 8),
            ),
            child: const Text('好'),
          ),
          IconButton(
            onPressed: () => setState(() => _timeAction = null),
            icon: const Icon(Icons.close, size: 16, color: AppColors.inkSoft),
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
          ),
        ],
      ),
    );
  }

  /// 用户在问"在干嘛"
  bool _userAsksDoing(String t) => _reAskDoing.hasMatch(t);

  /// 回复后按概率补一条随手拍或语音条
  Future<void> _maybeSendLifeMedia(String userText) async {
    final wants = _userWantsPhoto(userText);
    final asks = _userAsksDoing(userText);

    if (!wants && !asks) {
      if (Random().nextDouble() < voiceChanceOnReply) await _sendVoiceBubble();
      return;
    }

    final chance = wants ? 1.0 : photoChanceWhenAsked;
    if (Random().nextDouble() >= chance) {
      if (Random().nextDouble() < voiceChanceOnReply) await _sendVoiceBubble();
      return;
    }

    // 配额用完就别硬拍，给一句人话，比静默失败好
    if (wants &&
        !await CharacterMediaService.instance.canGeneratePhoto(
          widget.characterName,
        )) {
      if (mounted) {
        setState(() => _statusHint = '今天拍太多啦，明天再给你拍');
        Timer(const Duration(seconds: 4), () {
          if (mounted && _statusHint == '今天拍太多啦，明天再给你拍') {
            setState(() => _statusHint = null);
          }
        });
      }
      return;
    }

    await Future.delayed(Duration(seconds: 2 + Random().nextInt(3)));
    if (!mounted) return;
    setState(() => _statusHint = '正在拍照…');

    Map<String, dynamic>? photo;
    try {
      photo = await CharacterMediaService.instance.sendPhotoMessage(
        charName: widget.characterName,
        chatTable: _chatTable,
        sceneHint: asks && !wants ? '刚随手拍的，正在做自己的事' : null,
        category: 'chat',
      );
    } finally {
      if (mounted) setState(() => _statusHint = null);
    }

    if (!mounted) return;
    if (photo == null) {
      // 别静默失败：让用户知道是照片没出来，而不是角色装傻
      setState(() => _statusHint = '照片没发出去');
      Timer(const Duration(seconds: 4), () {
        if (mounted && _statusHint == '照片没发出去') {
          setState(() => _statusHint = null);
        }
      });
      return;
    }
    final p = photo;
    setState(() {
      _messages.add({
        'role': 'ai',
        'type': 'photo',
        'photo_url': p['url'],
        'photo_scene': p['scene'] ?? '',
        'text': '',
        'time': DateTime.now(),
      });
    });
    scrollToBottom(_scrollController);
  }

  /// 用角色音色把刚说过的话转成语音条发出来
  Future<void> _sendVoiceBubble() async {
    String voiceText = '';
    for (int i = _messages.length - 1; i >= 0; i--) {
      final m = _messages[i];
      if (m['role'] == 'ai' && (m['text']?.toString().isNotEmpty ?? false)) {
        voiceText = m['text'].toString();
        break;
      }
    }
    if (voiceText.isEmpty || voiceText.length > 120) return;

    if (mounted) setState(() => _statusHint = '正在录音…');
    Map<String, dynamic>? voice;
    try {
      voice = await CharacterMediaService.instance.sendVoiceMessage(
        charName: widget.characterName,
        chatTable: _chatTable,
        text: voiceText,
        category: 'chat',
      );
    } finally {
      if (mounted) setState(() => _statusHint = null);
    }

    if (!mounted || voice == null) return;
    final v = voice;
    setState(() {
      _messages.add({
        'role': 'ai',
        'type': 'voice',
        'voice_url': v['url'],
        'voice_seconds': v['seconds'] ?? 1,
        'voice_text': v['text'] ?? voiceText,
        'text': '',
        'time': DateTime.now(),
      });
    });
    scrollToBottom(_scrollController);
  }

  /// 播放/暂停语音条
  Future<void> _toggleVoice(String url) async {
    if (url.isEmpty) return;
    try {
      if (_playingUrl == url) {
        if (_voicePlaying) {
          await _audioPlayer.pause();
          if (mounted) setState(() => _voicePlaying = false);
        } else {
          await _audioPlayer.resume();
          if (mounted) setState(() => _voicePlaying = true);
        }
        return;
      }
      await _audioPlayer.stop();
      if (mounted) {
        setState(() {
          _playingUrl = url;
          _voicePlaying = true;
          _voicePos = 0;
          _voiceDur = 0;
        });
      }
      await _audioPlayer.play(UrlSource(url));
    } catch (e) {
      debugPrint('语音播放失败: $e');
      if (mounted) setState(() => _voicePlaying = false);
    }
  }

  // ==================== 相册 / 图片预览 ====================

  Future<void> _loadAlbum() async {
    setState(() => _albumLoading = true);
    final photos = await CharacterMediaService.instance.listPhotos(
      widget.characterName,
    );
    if (!mounted) return;
    setState(() {
      _albumPhotos = photos;
      _albumLoading = false;
    });
  }

  void _openNetworkPhoto(String url, [String caption = '']) {
    if (url.isEmpty) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _NetworkPhotoPage(url: url, caption: caption),
      ),
    );
  }

  Widget _buildPhotoBubble(Map<String, dynamic> msg) {
    final url = msg['photo_url']?.toString() ?? '';
    final scene = msg['photo_scene']?.toString() ?? '';
    return GestureDetector(
      onTap: () => _openNetworkPhoto(url, scene),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 210, maxHeight: 280),
        decoration: BoxDecoration(
          color: AppColors.line,
          borderRadius: BorderRadius.circular(14),
        ),
        clipBehavior: Clip.antiAlias,
        child: Image.network(
          url,
          fit: BoxFit.cover,
          loadingBuilder: (c, child, progress) => progress == null
              ? child
              : Container(
                  width: 160,
                  height: 120,
                  color: AppColors.creamDeep,
                  child: const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  ),
                ),
          errorBuilder: (c, e, s) => Container(
            width: 160,
            height: 110,
            alignment: Alignment.center,
            child: const Text(
              '照片走丢了',
              style: TextStyle(color: AppColors.inkSoft, fontSize: 12),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildVoiceBubble(Map<String, dynamic> msg, {bool isUser = false}) {
    final url = msg['voice_url']?.toString() ?? '';
    final secs = (msg['voice_seconds'] as num?)?.toInt() ?? 1;
    final text = msg['voice_text']?.toString() ?? '';
    final playing = _playingUrl == url && _voicePlaying;
    final width = (90 + secs.clamp(1, 30) * 3.0).clamp(90.0, 190.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: () => _toggleVoice(url),
          child: Container(
            width: width,
            padding: isUser
                ? const EdgeInsets.symmetric(vertical: 3)
                : const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: isUser ? Colors.transparent : AppColors.pink,
              borderRadius: BorderRadius.circular(AppRadius.md),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      playing
                          ? Icons.pause_circle_filled
                          : Icons.play_circle_filled,
                      color: Colors.white,
                      size: 22,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        playing ? '▁▃▅▂▇▃▅▁' : '▁▂▃▅▃▂▇',
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 12,
                          letterSpacing: 1,
                        ),
                      ),
                    ),
                    Text(
                      '$secs"',
                      style: const TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ],
                ),
                // 播放进度：只有正在播的那一条才显示
                if (playing)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: _voiceDur > 0
                            ? (_voicePos / _voiceDur).clamp(0.0, 1.0)
                            : null,
                        minHeight: 3,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation(Colors.white),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (text.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4, left: 6),
            child: Text(
              '“$text”',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                color: isUser ? Colors.white70 : AppColors.inkSoft,
              ),
            ),
          ),
      ],
    );
  }

  // ==================== 礼物 / 通话气泡 ====================

  String _callDuration(int seconds) {
    if (seconds < 60) return '$seconds 秒';
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return s == 0 ? '$m 分钟' : '$m 分 $s 秒';
  }

  Widget _buildGiftBubble(Map<String, dynamic> msg, {bool isUser = false}) {
    final name = msg['gift_name']?.toString() ?? '礼物';
    final price = (msg['gift_price'] as num?)?.toInt() ?? 0;
    final note = msg['gift_note']?.toString() ?? '';

    return Container(
      constraints: const BoxConstraints(maxWidth: 220),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isUser
            ? Colors.white.withValues(alpha: 0.16)
            : AppColors.pinkSoft,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        border: Border.all(
          color: isUser
              ? Colors.white.withValues(alpha: 0.25)
              : AppColors.pinkLine,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Text('🎁', style: TextStyle(fontSize: 22)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: isUser ? Colors.white : AppColors.ink,
                  ),
                ),
              ),
              if (price > 0)
                Text(
                  '$price',
                  style: TextStyle(
                    fontSize: 12,
                    color: isUser ? Colors.white70 : AppColors.pinkDeep,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
          if (note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              note,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.35,
                color: isUser ? Colors.white70 : AppColors.inkSoft,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildCallBubble(Map<String, dynamic> msg, {bool isUser = false}) {
    final seconds = (msg['call_seconds'] as num?)?.toInt() ?? 0;
    final outgoing = msg['call_outgoing'] == true;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isUser
            ? Colors.white.withValues(alpha: 0.16)
            : AppColors.creamDeep,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            seconds > 0 ? Icons.call : Icons.call_missed,
            size: 17,
            color: isUser ? Colors.white : AppColors.pinkDeep,
          ),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                outgoing ? '语音通话' : '来电通话',
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w500,
                  color: isUser ? Colors.white : AppColors.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                seconds > 0 ? '通话时长 ${_callDuration(seconds)}' : '未接通',
                style: TextStyle(
                  fontSize: 11.5,
                  color: isUser ? Colors.white70 : AppColors.inkSoft,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==================== 录音条 ====================

  Widget _buildRecordingBar() {
    final secs = _recordSeconds;
    final hold = _voiceMode == 'hold';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.pinkSoft,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: const BoxDecoration(
              color: AppColors.pinkDeep,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '$secs"',
            style: const TextStyle(
              fontSize: 13,
              color: AppColors.pinkDeep,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              hold ? '正在录音… 松开发送' : '正在录音… 点发送',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
            ),
          ),
          GestureDetector(
            onTap: _cancelVoiceRecording,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.white,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: const Text(
                '取消',
                style: TextStyle(fontSize: 12.5, color: AppColors.inkSoft),
              ),
            ),
          ),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: _stopVoiceRecordingAndSend,
            behavior: HitTestBehavior.opaque,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.pinkDeep,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: const Text(
                '发送',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ==================== 发送图片 ====================

  Future<void> sendImage() async {
    _lastActiveTime = DateTime.now();
    final XFile? img = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (img == null) return;

    final storedPath = await CloudMediaService.instance.uploadImageOrLocal(
      img.path,
      folder: 'chat',
    );
    await _saveMessage(sender: 'user', imagePath: storedPath);

    if (mounted) {
      setState(() {
        _messages.add({
          "role": "user",
          "image": storedPath,
          "image_local": img.path,
          "time": DateTime.now(),
        });
        isLoading = true;
        _bottomPanelState = 0;
      });
    }
    scrollToBottom(_scrollController);

    // 对方不在线也慢速回复（图片同样遵循状态）
    onUserSentMessage(widget.characterName);
    maybeMidChatStatusShift(widget.characterName);
    final chatStatus = getCharacterStatus(widget.characterName);

    if (chatStatus == 'offline') {
      if (mounted) {
        setState(() {
          isLoading = false;
          _offlineNotice = "${widget.characterName}现在不在线，等 Ta 上线就会回你~";
        });
      }
      await scheduleDelayedReply(
        widget.characterName,
        "[用户发来一张图片]",
        minutes: 2,
      );
      return;
    }

    if (chatStatus == 'busy') {
      if (mounted) {
        setState(() {
          isLoading = false;
          _offlineNotice =
              "${widget.characterName}${getCharacterStatusText(widget.characterName)}，忙完就回你~";
        });
      }
      await scheduleDelayedReply(
        widget.characterName,
        "[用户发来一张图片]",
        minutes: 3 + Random().nextInt(5),
      );
      return;
    }

    try {
      final bytes = await img.readAsBytes();
      final base64Img = base64Encode(bytes);

      final recentMsgs = _messages.length > 6
          ? _messages.sublist(_messages.length - 6)
          : _messages;
      final history = recentMsgs
          .map(
            (m) => {
              "role": (m["role"] ?? "") == "user" ? "user" : "assistant",
              "content": _aiTextOf(m),
            },
          )
          .where((h) => (h["content"] ?? "").toString().trim().isNotEmpty)
          .toList();

      final res = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content":
                "你是${widget.characterName}，${_config.gender}，能看懂图片。记住之前聊过的内容，保持连贯。",
          },
          ...history,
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
      );

      debugPrint("图片API状态码: ${res.statusCode}");

      if (res.body.isEmpty || res.body.trim().isEmpty) {
        const fallback = "图片有点模糊，我看不太清～";
        await _saveMessage(sender: 'ai', text: fallback);
        if (mounted) {
          setState(() {
            _messages.add({
              "role": "ai",
              "text": fallback,
              "time": DateTime.now(),
            });
            isLoading = false;
          });
        }
        scrollToBottom(_scrollController);
        return;
      }

      final data = json.decode(res.body);
      String reply;
      if (res.statusCode == 200 &&
          data['choices'] != null &&
          (data['choices'] as List).isNotEmpty) {
        reply = extractReply(data, "这张图挺好看的。");
      } else {
        final errMsg =
            data['error']?['message'] ?? "图片API异常（状态码: ${res.statusCode}）";
        debugPrint("图片API错误: $errMsg");
        reply = "图片有点模糊，我看不太清～";
      }

      await _saveMessage(sender: 'ai', text: reply);

      if (mounted) {
        setState(() {
          _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
          _characterMood = _detectMood(reply);
          isLoading = false;
        });
      }
      scrollToBottom(_scrollController);
    } catch (e) {
      const fallback = "图片有点模糊，我看不太清～";
      await _saveMessage(sender: 'ai', text: fallback);
      if (mounted) {
        setState(() {
          _messages.add({
            "role": "ai",
            "text": fallback,
            "time": DateTime.now(),
          });
          isLoading = false;
        });
      }
      scrollToBottom(_scrollController);
      debugPrint("图片AI回复失败: $e");
    }
  }

  // ==================== AI主动发消息 ====================

  void _maybeProactiveMessage() {
    if (Random().nextInt(5) != 0) return;
    Future.delayed(Duration(seconds: 2 + Random().nextInt(3)), () async {
      if (!mounted || isLoading) return;

      try {
        final recentMsgs = _messages.length > 6
            ? _messages.sublist(_messages.length - 6)
            : _messages;
        final contextStr = recentMsgs
            .map((m) => '${m["role"]}: ${_aiTextOf(m)}')
            .join('\n');
        final expCtx = await loadExperienceContext(widget.characterName);
        final activityCtx = await ActivitySnapshotService.instance.promptFor(
          widget.characterName,
          group: false,
        );

        final res = await callOpenRouter(
          messages: [
            {
              "role": "system",
              "content":
                  """你是${widget.characterName}，${_config.gender}。
【人物设定】：${_settings['base_setting'] ?? ''}
【对话设定】：${_settings['dialogue_setting'] ?? ''}
【共同经历】：${_settings['event_setting'] ?? ''}
【用户设定】：${_settings['self_setting'] ?? ''}$expCtx$activityCtx
现在你突然想到了一个话题，主动给对方发一条消息。要自然、简短，不超过20字。不要打招呼，直接说内容。要符合你的人设。${getLifeContext(widget.characterName)}$_moodContextHint""",
            },
            {
              "role": "user",
              "content": "最近的对话:\n$contextStr\n\n请根据上面的对话，突然想到一个相关话题主动发给对方。",
            },
          ],
        );

        if (res.statusCode != 200) return;
        final data = json.decode(res.body);
        final reply = extractReply(data, "");
        if (reply.isEmpty || !mounted) return;

        await _saveMessage(sender: 'ai', text: reply);
        setState(() {
          _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
          _characterMood = _detectMood(reply);
        });
        scrollToBottom(_scrollController);
      } catch (_) {}
    });
  }

  // ==================== 语音输入（录音 → 上传 → 转写） ====================

  void _voiceToast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 2),
        ),
      );
  }

  Future<void> _deleteTempVoice(String? path) async {
    if (path == null || path.isEmpty) return;
    try {
      final f = File(path);
      if (await f.exists()) await f.delete();
    } catch (_) {}
  }

  /// 开始录音。权限 / 启动完成前用户就松手时，转成「点击发送」模式等用户手动发。
  Future<void> _startVoiceRecording() async {
    if (!_isBuiltinChat || _isRecording || _recordStarting || _isSendingVoice) {
      return;
    }
    _recordStarting = true;
    try {
      final askStarted = DateTime.now();
      final allowed = await _recorder.hasPermission();
      // 权限弹窗会吞掉松手事件，超过 700ms 基本就是弹过窗了，转成点击发送更稳
      final askMs = DateTime.now().difference(askStarted).inMilliseconds;
      if (!allowed) {
        _voiceMode = null;
        _micPressAt = null;
        _voiceToast('需要麦克风权限才能发语音，请在系统设置里允许');
        return;
      }
      final dir = await getTemporaryDirectory();
      final path =
          '${dir.path}/alian_voice_${DateTime.now().millisecondsSinceEpoch}.wav';
      await _recorder.start(
        const rec.RecordConfig(
          encoder: rec.AudioEncoder.wav,
          sampleRate: 16000,
          numChannels: 1,
        ),
        path: path,
      );
      _recordPath = path;
      _recordStartAt = DateTime.now();
      _recordSeconds = 0;
      HapticFeedback.selectionClick();
      if (_stopWhenStarted || askMs > 700) {
        // 没能收到松手事件：停在录音条上，让用户点发送
        _stopWhenStarted = false;
        _voiceMode = 'tap';
        _micPressAt = null;
      }
      _recordTimer?.cancel();
      _recordTimer = Timer.periodic(const Duration(seconds: 1), (t) {
        if (!mounted) return;
        setState(() => _recordSeconds = t.tick);
        if (t.tick >= 60) {
          // 最长 60 秒，自动发送
          _stopVoiceRecordingAndSend();
        }
      });
      if (mounted) {
        setState(() {
          _isRecording = true;
          _bottomPanelState = 0;
        });
      }
    } catch (e) {
      debugPrint('录音启动失败: $e');
      _voiceMode = null;
      _micPressAt = null;
      if (mounted) setState(() => _isRecording = false);
      _voiceToast('录音没能启动，检查一下麦克风权限');
    } finally {
      _recordStarting = false;
    }
  }

  Future<void> _stopVoiceRecordingAndSend() async {
    if (!_isBuiltinChat) return;
    if (_recordStarting) {
      // 还没真正开始，等启动完成后停在录音条上
      _stopWhenStarted = true;
      return;
    }
    if (!_isRecording || _isSendingVoice) return;

    HapticFeedback.lightImpact();
    _voiceMode = null;
    _micPressAt = null;
    _stopOnRelease = false;
    _recordTimer?.cancel();
    _recordTimer = null;
    final startedAt = _recordStartAt;
    final seconds = startedAt == null
        ? _recordSeconds
        : DateTime.now().difference(startedAt).inSeconds;

    String? path;
    try {
      path = await _recorder.stop();
    } catch (e) {
      debugPrint('停止录音失败: $e');
    }
    if (path == null || path.isEmpty) path = _recordPath;
    _recordPath = null;
    _recordStartAt = null;

    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordSeconds = 0;
      });
    }

    if (seconds < 1) {
      await _deleteTempVoice(path);
      _voiceToast('录音太短啦，多说一会儿再发');
      return;
    }
    if (path == null || !File(path).existsSync()) {
      _voiceToast('没录到声音，再试一次吧');
      return;
    }
    await _sendUserVoiceFile(path, seconds.clamp(1, 60));
  }

  Future<void> _cancelVoiceRecording() async {
    _recordTimer?.cancel();
    _recordTimer = null;
    _stopWhenStarted = false;
    _voiceMode = null;
    _micPressAt = null;
    _stopOnRelease = false;
    final path = _recordPath;
    _recordPath = null;
    _recordStartAt = null;
    try {
      await _recorder.cancel();
    } catch (_) {}
    if (mounted) {
      setState(() {
        _isRecording = false;
        _recordSeconds = 0;
      });
    }
    await _deleteTempVoice(path);
  }

  /// 按下麦克风：立刻开始录音（不等长按判定，避免吞掉开头）
  Future<void> _onMicPressDown() async {
    if (!_isBuiltinChat || _isSendingVoice || _recordStarting) return;
    if (_isRecording) {
      // 点击模式下再按一下 = 松手发送
      _stopOnRelease = true;
      return;
    }
    _micPressAt = DateTime.now();
    _voiceMode = 'hold';
    await _startVoiceRecording();
  }

  /// 松开麦克风：长按就发送，轻点则留在录音条上等下一次点击发送
  Future<void> _onMicRelease() async {
    if (_stopOnRelease) {
      _stopOnRelease = false;
      await _stopVoiceRecordingAndSend();
      return;
    }
    final pressedAt = _micPressAt;
    _micPressAt = null;
    if (_voiceMode != 'hold') return;
    if (_recordStarting) {
      // 权限弹窗 / 启动还没结束，等启动完成后转成点击模式
      _stopWhenStarted = true;
      return;
    }
    if (!_isRecording) return;
    final heldMs = pressedAt == null
        ? 9999
        : DateTime.now().difference(pressedAt).inMilliseconds;
    if (heldMs < 700) {
      // 轻点一下：进入点击录音模式，不打断录音
      _voiceMode = 'tap';
      if (mounted) setState(() {});
      return;
    }
    await _stopVoiceRecordingAndSend();
  }

  /// 上传到 Supabase Storage，返回公开地址
  Future<String?> _uploadUserVoice(String filePath) async {
    try {
      final bytes = await File(filePath).readAsBytes();
      final storage = Supabase.instance.client.storage.from(alianimage);
      final name =
          'voice/${currentUserId}_${DateTime.now().millisecondsSinceEpoch}.wav';
      await storage.uploadBinary(
        name,
        bytes,
        fileOptions: const FileOptions(contentType: 'audio/wav', upsert: true),
      );
      return storage.getPublicUrl(name);
    } catch (e) {
      debugPrint('语音上传失败: $e');
      return null;
    }
  }

  /// 硅基流动 SenseVoice 语音转写，失败返回空串
  Future<String> _transcribeVoice(String filePath) async {
    try {
      final req = http.MultipartRequest('POST', Uri.parse(asrUrl));
      req.headers['Authorization'] = 'Bearer $siliconflowApiKey';
      req.fields['model'] = asrModel;
      req.files.add(await http.MultipartFile.fromPath('file', filePath));
      final streamed = await req.send().timeout(const Duration(seconds: 40));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode != 200) {
        debugPrint('语音转写失败 ${streamed.statusCode}: $body');
        return '';
      }
      final data = json.decode(body);
      return (data['text'] ?? '').toString().trim();
    } catch (e) {
      debugPrint('语音转写异常: $e');
      return '';
    }
  }

  /// 录音文件 → 转写 + 上传 → 发出去
  Future<void> _sendUserVoiceFile(String filePath, int seconds) async {
    if (mounted) setState(() => _isSendingVoice = true);
    String transcript = '';
    String? url;
    try {
      transcript = await _transcribeVoice(filePath);
      url = await _uploadUserVoice(filePath);
    } finally {
      await _deleteTempVoice(filePath);
      // 先释放录音状态，后面等角色回复时不耽误再录下一条
      if (mounted) setState(() => _isSendingVoice = false);
    }
    if (url == null || url.isEmpty) {
      _voiceToast('语音没发出去，检查一下网络');
      return;
    }
    final text = transcript.isEmpty ? '（语音）' : transcript;
    await _sendUserVoiceMessage(url: url, seconds: seconds, transcript: text);
  }

  Future<void> _sendVoiceFromPanel() async {
    if (!_isBuiltinChat) return;
    setState(() => _bottomPanelState = 0);
    if (_isRecording) {
      await _stopVoiceRecordingAndSend();
      return;
    }
    _voiceMode = 'tap';
    await _startVoiceRecording();
  }

  /// 加号面板里的一个入口：图标 + 文字，尺寸固定，四列排布不溢出
  Widget _panelEntry({
    required IconData icon,
    required String label,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              boxShadow: AppShadow.chip,
            ),
            child: Icon(
              icon,
              color: enabled
                  ? AppColors.pink
                  : AppColors.inkSoft.withValues(alpha: 0.4),
              size: 23,
            ),
          ),
          const SizedBox(height: 5),
          SizedBox(
            width: 66,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: enabled
                    ? AppColors.inkSoft
                    : AppColors.inkSoft.withValues(alpha: 0.45),
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openGiftPage() async {
    setState(() => _bottomPanelState = 0);
    if (!_isBuiltinChat) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('自定义角色暂不支持送礼物')));
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => GiftPage(characterName: widget.characterName),
      ),
    );
    if (!mounted) return;
    await _loadChatHistory();
    await _loadFateValue();
  }

  Future<void> _openVoiceCall() async {
    setState(() => _bottomPanelState = 0);
    if (!_isBuiltinChat) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('自定义角色暂不支持语音通话')));
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            VoiceCallPage(characterName: widget.characterName, outgoing: true),
      ),
    );
    if (!mounted) return;
    await _loadChatHistory();
  }

  Future<void> _sendImageFromPanel() async {
    if (!_isBuiltinChat) return;
    setState(() => _bottomPanelState = 0);
    final XFile? img = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 85,
    );
    if (img == null) return;
    await _sendUserImageMessage(img.path);
  }

  Future<void> _sendUserImageMessage(String imagePath) async {
    await _ensureLatestBeforeSend();
    _lastActiveTime = DateTime.now();
    final quoteInfo = _quoteMsg;

    // 上传到云端后再存，数据库里是公开 URL，换设备也能看到
    final storedPath = await CloudMediaService.instance.uploadImageOrLocal(
      imagePath,
      folder: 'chat',
    );

    await _saveMessage(sender: 'user', imagePath: storedPath);
    if (mounted) {
      setState(() {
        final msgMap = {
          "role": "user",
          "text": "",
          "image": storedPath,
          // 本机路径留着当兜底，网络图加载失败时还能显示
          "image_local": imagePath,
          "time": DateTime.now(),
        };
        if (quoteInfo != null) {
          msgMap["reply_to_text"] = quoteInfo["text"] ?? "";
          msgMap["reply_to_sender"] = quoteInfo["sender"] ?? "";
        }
        _messages.add(msgMap);
        _controller.clear();
        _quoteMsg = null;
      });
    }
    scrollToBottom(_scrollController);
    if (!_isBuiltinChat) return;
    await _handleMediaReply(imagePath: imagePath, isImage: true);
  }

  Future<void> _sendUserVoiceMessage({
    required String url,
    required int seconds,
    required String transcript,
  }) async {
    await _ensureLatestBeforeSend();
    _lastActiveTime = DateTime.now();
    final quoteInfo = _quoteMsg;
    // 数据库里存语音消息标记，重新进入聊天也能还原语音条
    final safeText = transcript
        .replaceAll(']', ' ')
        .replaceAll('\n', ' ')
        .trim();
    // 转写失败时只留空，气泡里不显示“（语音）”这种占位
    final displayText = safeText == '（语音）' ? '' : safeText;
    final payload = '[语音:$url|$seconds|$displayText]';
    final quotedPayload = quoteInfo != null
        ? "【回复${quoteInfo["sender"]}的消息】${quoteInfo["text"]}\n$payload"
        : payload;

    await _saveMessage(sender: 'user', text: quotedPayload);

    if (mounted) {
      setState(() {
        final msgMap = <String, dynamic>{
          "role": "user",
          "type": "voice",
          "voice_url": url,
          "voice_seconds": seconds,
          "voice_text": displayText,
          "text": quotedPayload,
          "time": DateTime.now(),
        };
        if (quoteInfo != null) {
          msgMap["reply_to_text"] = quoteInfo["text"] ?? "";
          msgMap["reply_to_sender"] = quoteInfo["sender"] ?? "";
        }
        _messages.add(msgMap);
        _controller.clear();
        _quoteMsg = null;
      });
    }
    scrollToBottom(_scrollController);
    if (!_isBuiltinChat) return;

    final heard = displayText.isEmpty ? '（用户发来一条语音）' : '（用户发来一条语音）$displayText';
    final forAi = quoteInfo != null
        ? "【回复${quoteInfo["sender"]}的消息】${quoteInfo["text"]}\n$heard"
        : heard;
    await _handleMediaReply(transcribedText: forAi, isImage: false);
  }

  /// 给 AI 看的消息文本：语音用转写文字，照片给一句说明
  String _aiTextOf(Map<String, dynamic> m) {
    final isUser = (m['role'] ?? 'user') == 'user';
    if (m['type'] == 'voice') {
      final t = (m['voice_text'] ?? '').toString().trim();
      final prefix = isUser ? '（用户发来一条语音）' : '（我发了一条语音）';
      return t.isEmpty || t == '（语音）' ? prefix : '$prefix$t';
    }
    if (m['type'] == 'photo') {
      return isUser ? '（用户发来一张照片）' : '（我发了一张照片）';
    }
    if (m['image'] != null) return '（用户发来一张照片）';
    return (m['text'] ?? '').toString();
  }

  Future<void> _handleMediaReply({
    String? imagePath,
    String? transcribedText,
    required bool isImage,
  }) async {
    if (!_isBuiltinChat) return;
    final chatStatus = getCharacterStatus(widget.characterName);

    if (chatStatus == 'offline') {
      if (mounted)
        setState(
          () => _offlineNotice = "${widget.characterName}现在不在线，等 Ta 上线就会回你~",
        );
      await scheduleDelayedReply(
        widget.characterName,
        transcribedText ?? '[图片]',
        minutes: 2,
      );
      return;
    }
    if (chatStatus == 'busy') {
      if (mounted) {
        setState(
          () => _offlineNotice =
              "${widget.characterName}${getCharacterStatusText(widget.characterName)}，忙完就回你~",
        );
      }
      await scheduleDelayedReply(
        widget.characterName,
        transcribedText ?? '[图片]',
        minutes: 3 + Random().nextInt(5),
      );
      return;
    }

    if (mounted) setState(() => isLoading = true);
    scrollToBottom(_scrollController);

    try {
      String base64Image = '';
      if (isImage && imagePath != null) {
        try {
          final List<int> bytes;
          if (CloudMediaService.isRemote(imagePath)) {
            final r = await http.get(Uri.parse(imagePath));
            bytes = r.bodyBytes;
          } else if (File(imagePath).existsSync()) {
            bytes = await File(imagePath).readAsBytes();
          } else {
            bytes = const [];
          }
          if (bytes.isNotEmpty) base64Image = base64Encode(bytes);
        } catch (e) {
          debugPrint('读取图片失败: $e');
        }
      }

      final recentAll = _messages.length > 10
          ? _messages.sublist(_messages.length - 10)
          : _messages;
      // 最后一条就是刚发出的语音/图片，下面会单独作为本轮输入，避免重复
      final recentMessages =
          (recentAll.isNotEmpty && recentAll.last['role'] == 'user')
          ? recentAll.sublist(0, recentAll.length - 1)
          : recentAll;
      final history = <Map<String, String>>[];
      for (var i = 0; i < recentMessages.length; i++) {
        final m = recentMessages[i];
        if (m['role'] == 'user') {
          history.add({"role": "user", "content": _aiTextOf(m)});
        } else if (m['role'] == 'ai') {
          final t = _aiTextOf(m).trim();
          if (t.isNotEmpty) {
            history.add({"role": "assistant", "content": t});
          }
        }
      }

      final expCtx = await loadExperienceContext(widget.characterName);
      final activityCtx = await ActivitySnapshotService.instance.promptFor(
        widget.characterName,
        group: false,
      );
      final systemPrompt =
          """
你是${widget.characterName}，一个${_config.gender}。
【人物设定】：${_settings['base_setting'] ?? defaultCharacters[widget.characterName]?.baseSetting ?? ''}
【对话设定】：${_settings['dialogue_setting'] ?? defaultCharacters[widget.characterName]?.dialogueSetting ?? ''}
【共同经历】：${_settings['event_setting'] ?? '无'}
【用户设定】：${_settings['self_setting'] ?? defaultCharacters[widget.characterName]?.selfSetting ?? ''}$expCtx
${_getMemoryContext()}${await _worldLineHint()}${_otherCharacterHint()}$activityCtx
你正在和用户进行1v1聊天，要用符合人设的语气自然回复，字数不超过30字。${getLifeContext(widget.characterName)}${_timeVibeContext(DateTime.now())}""";

      List<Map<String, dynamic>> messages;
      if (isImage && base64Image.isNotEmpty) {
        messages = [
          {"role": "system", "content": systemPrompt},
          ...history,
          {
            "role": "user",
            "content": [
              {"type": "text", "text": "（用户发了一张图片）"},
              {
                "type": "image_url",
                "image_url": {"url": "data:image/jpeg;base64,$base64Image"},
              },
            ],
          },
        ];
      } else {
        messages = [
          {"role": "system", "content": systemPrompt},
          ...history,
          {"role": "user", "content": transcribedText ?? ""},
        ];
      }

      final res = await callOpenRouter(messages: messages);
      if (res.statusCode != 200) {
        if (mounted) setState(() => isLoading = false);
        return;
      }
      final data = json.decode(res.body);
      String reply = extractReply(data, "");
      if (reply.isEmpty) {
        if (mounted) setState(() => isLoading = false);
        return;
      }
      await _saveMessage(sender: 'ai', text: reply);
      if (mounted) {
        setState(() {
          _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
          _characterMood = _detectMood(reply);
          isLoading = false;
        });
      }
      scrollToBottom(_scrollController);
    } catch (e) {
      if (mounted) setState(() => isLoading = false);
      debugPrint('看图/语音回复失败: $e');
    }
  }

  // ==================== 角色记忆系统 ====================

  List<MemoryItem> _memoryItems = [];

  Future<void> _loadMemories() async {
    final items = await MemoryService.instance.load(_dbCharId);
    if (mounted) {
      setState(() => _memoryItems = items);
    }
  }

  /// 按当前这句话召回最相关的几条记忆，而不是每次都把全部倒给模型
  String _getMemoryContext() {
    final lastText = _messages.isNotEmpty
        ? (_messages.last['text'] ?? '').toString()
        : '';
    final items = MemoryService.instance.recall(_dbCharId, lastText, limit: 7);
    if (items.isEmpty) return '';
    final lines = items
        .map((m) {
          final at = m.time;
          final when = at == null ? '' : '（${_memoryAge(at)}）';
          final tag = m.category.isEmpty ? '' : '【${m.category}】';
          return '$tag${m.subject}：${m.value}$when';
        })
        .join('\n');
    return '\n【你记得的关于用户的事】：\n$lines\n'
        '这些是你自己记下来的。聊天里偶尔自然带一句（比如"你上次说的那个"），'
        '但不要每次都提，也不要像背资料一样复述。'
        '【承诺】和【在忙】里的时间点，到了或过了可以顺口问一句结果'
        '（比如"你周三面试怎么样了"），但只问一次，别追着问。';
  }

  String _memoryAge(DateTime t) {
    final days = DateTime.now().difference(t).inDays;
    if (days <= 0) return '今天';
    if (days == 1) return '昨天';
    if (days < 7) return '$days 天前';
    if (days < 30) return '${days ~/ 7} 周前';
    return '${days ~/ 30} 个月前';
  }

  /// 时间感：隔了很久才回 / 深夜困意 / 清晨刚醒
  String _timeVibeContext(DateTime now) {
    final lines = <String>[];

    if (_messages.length >= 2) {
      final prev = _messages[_messages.length - 2]['time'];
      if (prev is DateTime) {
        final gap = now.difference(prev).inMinutes;
        if (gap >= 120) {
          lines.add(
            '距离上一条消息已经过了 ${gap ~/ 60} 小时。你刚看到/刚忙完，'
            '第一句可以自然解释一句（别反复道歉），整体别太热情。',
          );
        } else if (gap >= 30) {
          final gapText = gap >= 60 ? '${gap ~/ 60} 小时' : '$gap 分钟';
          lines.add('距离上一条消息过了 $gapText，你刚在忙，回复可以随意一点。');
        }
      }
    }

    final minutes = now.hour * 60 + now.minute;
    if (minutes >= 23 * 60 + 30 || minutes < 5 * 60) {
      lines.add('现在是深夜，你有点困了，回复更短、更软，不要兴奋，也别劝对方立刻睡。');
    } else if (minutes >= 5 * 60 && minutes < 8 * 60) {
      lines.add('你刚睡醒，脑子还没完全转过来，回复慢一点、短一点。');
    }

    if (lines.isEmpty) return '';
    return '\n【时间感】：${lines.join('')}';
  }

  /// 世界线：把群里最近聊过的事带进私聊，让 TA 会顺口提起
  Future<String> _worldLineHint() async {
    try {
      return await WorldLineService.instance.groupDigest();
    } catch (_) {
      return '';
    }
  }

  /// 角色之间有关系：小概率提到别的角色
  String _otherCharacterHint() {
    if (Random().nextDouble() > 0.22) return '';
    final others = characterConfigs.keys
        .where((n) => n != widget.characterName)
        .toList();
    if (others.isEmpty) return '';
    final other = others[Random().nextInt(others.length)];
    final scenes = ['刚跟 $other 碰过面', '看到 $other 发的朋友圈了', '和 $other 聊了几句'];
    final scene = scenes[Random().nextInt(scenes.length)];
    return '\n【最近】：你$scene。如果话题自然，可以顺口提一句；不自然就别提，不要硬聊。';
  }

  void _extractMemories(String userText, String aiReply) {
    // 记忆 2.0：让模型自己提炼，分「事实 / 偏好 / 承诺 / 雷区 / 在忙」
    MemoryService.instance
        .extractAndSave(
          characterId: _dbCharId,
          characterName: widget.characterName,
          userText: userText,
          aiReply: aiReply,
        )
        .then((_) => _loadMemories());
  }

  // ==================== 角色情绪 ====================

  String _detectMood(String text) {
    final lower = text.toLowerCase();
    if (lower.contains('开心') ||
        lower.contains('高兴') ||
        lower.contains('太好了') ||
        lower.contains('哈哈'))
      return '😊';
    if (lower.contains('难过') ||
        lower.contains('伤心') ||
        lower.contains('哭') ||
        lower.contains('呜呜'))
      return '😢';
    if (lower.contains('生气') ||
        lower.contains('讨厌') ||
        lower.contains('恼') ||
        lower.contains('哼'))
      return '😠';
    if (lower.contains('害羞') || lower.contains('不好意思') || lower.contains('嘿嘿'))
      return '😳';
    if (lower.contains('惊讶') || lower.contains('天哪') || lower.contains('不会吧'))
      return '😮';
    if (lower.contains('爱') || lower.contains('喜欢') || lower.contains('想你'))
      return '🥰';
    if (lower.contains('困') || lower.contains('累') || lower.contains('晚安'))
      return '😴';
    return '😊';
  }

  // ==================== 心情随机变化 ====================

  static const Map<String, String> _moodDescriptions = {
    '😊': '开心',
    '😢': '难过',
    '😠': '生气',
    '😳': '害羞',
    '😮': '惊讶',
    '🥰': '甜蜜',
    '😴': '困倦',
  };

  void _startMoodTimer() {
    _moodTimer?.cancel();
    // 每 3~8 分钟随机变一次心情
    final interval = 3 + Random().nextInt(6);
    _moodTimer = Timer.periodic(Duration(minutes: interval), (_) {
      _randomMoodChange();
    });
  }

  void _randomMoodChange() {
    if (!mounted) return;
    final moods = _moodDescriptions.keys.toList();
    // 不跟上次一样
    String newMood;
    do {
      newMood = moods[Random().nextInt(moods.length)];
    } while (newMood == _characterMood);

    setState(() => _characterMood = newMood);

    // 重置定时器（下次间隔不同）
    _startMoodTimer();
  }

  String get _moodContextHint {
    final desc = _moodDescriptions[_characterMood];
    if (desc == null || _characterMood == '😊') return '';
    return '你现在的状态是「$desc」，在对话中自然地流露出这种情绪，但不要直接告诉用户你的心情。比如生气了可以语气冷淡一点、偶尔哼一声，但绝对不能迁怒用户。';
  }

  // ==================== 拍一拍 ====================

  void _onTapCharacterName() async {
    final name = widget.characterName;
    final patLines = [
      '我拍了拍$name',
      '我戳了戳$name的脸',
      '我揉了揉$name的头',
      '我弹了弹$name的脑门',
      '我揪了揪$name的耳朵',
    ];
    final patText = patLines[Random().nextInt(patLines.length)];

    // 写入聊天记录
    await Supabase.instance.client.from(_chatTable).insert({
      'sender': 'user',
      'message': patText,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });
    notifyDataChanged('chat');

    setState(() {
      _messages.add({"role": "user", "text": patText, "time": DateTime.now()});
    });
    scrollToBottom(_scrollController);

    // 角色随机回复
    await Future.delayed(Duration(milliseconds: 500 + Random().nextInt(1000)));

    final replies = [
      '别闹！',
      '干嘛拍我~',
      '嘿嘿，被你发现了',
      '你手好闲哦',
      '我也拍你！',
      '哎呀，吓我一跳',
      '你好幼稚啊',
      '哼，不理你了',
      '再拍我打你哦',
      '……你今天特别烦人',
    ];
    final reply = replies[Random().nextInt(replies.length)];

    await Supabase.instance.client.from(_chatTable).insert({
      'sender': 'ai',
      'message': reply,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });
    notifyDataChanged('chat');

    if (mounted) {
      setState(() {
        _messages.add({"role": "ai", "text": reply, "time": DateTime.now()});
        _characterMood = _detectMood(reply);
      });
      scrollToBottom(_scrollController);
    }
  }

  // ==================== 清空聊天记录 ====================

  void _confirmClearChat() {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('清空聊天记录'),
        content: Text('确定要清空与${widget.characterName}的所有聊天记录吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              _clearChatHistory();
            },
            child: const Text('清空', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }

  Future<void> _clearChatHistory() async {
    try {
      await Supabase.instance.client
          .from(_chatTable)
          .delete()
          .eq('user_id', currentUserId);
      notifyDataChanged('chat');
    } catch (_) {}

    if (mounted) {
      setState(() {
        _messages.clear();
        _historyJumpDate = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('聊天记录已清空'),
          duration: Duration(seconds: 1),
        ),
      );
    }
  }

  // ==================== 导出聊天记录 ====================

  String _two(int n) => n.toString().padLeft(2, '0');

  String _fmtFull(DateTime? t) {
    if (t == null) return '未知时间';
    return '${t.year}-${_two(t.month)}-${_two(t.day)} '
        '${_two(t.hour)}:${_two(t.minute)}:${_two(t.second)}';
  }

  /// 把库里的原始 message 转成适合放进文本文件的写法。
  /// 图片只留占位，语音带上转写，避免导出文件里出现一长串链接。
  String _exportMessageText(String raw) {
    if (raw.isEmpty) return '[空消息]';
    if (raw.startsWith('[图片:')) return '[图片]';
    final voice = RegExp(
      r'^\[语音:(?:https?://[^|\]]+)\|(\d+)\|([\s\S]*)\]$',
    ).firstMatch(raw);
    if (voice != null) {
      final secs = voice.group(1) ?? '';
      final say = (voice.group(2) ?? '').trim();
      return say.isEmpty ? '[语音 ${secs}"]' : '[语音 ${secs}"] $say';
    }
    final transfer = RegExp(
      r'^\[转账:\d+(?:\|(-?\d+)\|([\s\S]*))?\]$',
    ).firstMatch(raw);
    if (transfer != null) {
      final amount = (transfer.group(1) ?? '').trim();
      final note = (transfer.group(2) ?? '').trim();
      final head = amount.isEmpty ? '[转账]' : '[转账 $amount Love]';
      return note.isEmpty ? head : '$head $note';
    }
    final gift = RegExp(
      r'^\[礼物:([^|\]]+)\|(\d+)\|([\s\S]*)\]$',
    ).firstMatch(raw);
    if (gift != null) {
      final note = (gift.group(3) ?? '').trim();
      final head = '[礼物 ${gift.group(1)}]';
      return note.isEmpty ? head : '$head $note';
    }
    final call = RegExp(r'^\[通话:(\d+)\|(out|in)\]$').firstMatch(raw);
    if (call != null) {
      final dir = call.group(2) == 'out' ? '呼出' : '来电';
      return '[语音通话 ${call.group(1)}秒 · $dir]';
    }
    return raw;
  }

  Future<void> _exportChatHistory() async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.showSnackBar(
      const SnackBar(content: Text('正在导出…'), duration: Duration(seconds: 1)),
    );
    try {
      final rows = await Supabase.instance.client
          .from(_chatTable)
          .select()
          .eq('user_id', uid)
          .order('create_time', ascending: true);
      if (!mounted) return;
      if (rows.isEmpty) {
        messenger.showSnackBar(const SnackBar(content: Text('还没有聊天记录可导出')));
        return;
      }

      final buffer = StringBuffer()
        ..writeln('与${widget.characterName}的聊天记录')
        ..writeln('导出时间：${_fmtFull(DateTime.now())}')
        ..writeln('共 ${rows.length} 条')
        ..writeln('=' * 30);
      for (final row in rows) {
        final time = DateTime.tryParse((row['create_time'] ?? '').toString());
        final who = (row['sender'] ?? '') == 'user'
            ? '我'
            : widget.characterName;
        final text = _exportMessageText((row['message'] ?? '').toString());
        buffer.writeln('${_fmtFull(time)}  $who：$text');
      }
      final content = buffer.toString();

      final safeName = widget.characterName.replaceAll(
        RegExp(r'[\\/:*?"<>|\s]'),
        '_',
      );
      final dir = await getApplicationDocumentsDirectory();
      final file = File(
        '${dir.path}${Platform.pathSeparator}'
        'chat_${safeName}_${DateTime.now().millisecondsSinceEpoch}.txt',
      );
      await file.writeAsString(content, encoding: utf8);
      await Clipboard.setData(ClipboardData(text: content));

      if (!mounted) return;
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('导出完成'),
          content: Text(
            '已导出 ${rows.length} 条消息。\n\n'
            '文件已保存到：\n${file.path}\n\n'
            '内容也已复制到剪贴板。',
            style: const TextStyle(fontSize: 13, height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: content));
                if (ctx.mounted) Navigator.pop(ctx);
              },
              child: const Text('再复制一次'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('好'),
            ),
          ],
        ),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('导出失败：$e')));
      }
    }
  }

  // ==================== 按日期定位 ====================

  Future<void> _jumpToDate() async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: now,
      firstDate: DateTime(2024, 1, 1),
      lastDate: now,
      helpText: '跳转到哪一天',
      cancelText: '取消',
      confirmText: '跳转',
    );
    if (picked == null || !mounted) return;

    final end = DateTime(picked.year, picked.month, picked.day + 1);
    setState(() => _isLoadingHistory = true);
    try {
      // 取这一天结束前的最后一页：打开就停在当天最后一条附近
      final rows = await Supabase.instance.client
          .from(_chatTable)
          .select()
          .eq('user_id', uid)
          .lt('create_time', end.toIso8601String())
          .order('create_time', ascending: false)
          .limit(chatPageSize);
      final data = mergeChatRows(List<Map<String, dynamic>>.from(rows));
      if (!mounted) return;
      if (data.isEmpty) {
        setState(() => _isLoadingHistory = false);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('这一天之前还没有聊天记录')));
        return;
      }
      setState(() {
        if (_isSearching) {
          _isSearching = false;
          _searchController.clear();
          _searchQuery = '';
          _searchResults = [];
          _searchIndex = 0;
        }
        _selectedIndexes.clear();
        _isMultiSelectMode = false;
        _messages
          ..clear()
          ..addAll(data.map(_mapChatRow));
        _oldestLoadedTime = oldestChatRowTime(data);
        _hasMoreHistory = true;
        _isLoadingHistory = false;
        _historyJumpDate = picked;
      });
      _retryScrollToBottom();
    } catch (e) {
      if (!mounted) return;
      setState(() => _isLoadingHistory = false);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('定位失败：$e')));
    }
  }

  Future<void> _backToLatest() async {
    setState(() {
      _historyJumpDate = null;
      _isLoadingHistory = true;
      _hasMoreHistory = true;
    });
    await _loadChatHistory();
    if (mounted && _isLoadingHistory) {
      setState(() => _isLoadingHistory = false);
    }
  }

  /// 正在看历史记录时又要发消息：先回到最新，避免新消息混进旧列表。
  Future<void> _ensureLatestBeforeSend() async {
    if (_historyJumpDate != null) await _backToLatest();
  }

  // ==================== 图片全屏预览 ====================

  /// 聊天图片：云端 URL / 本机文件都支持，网络图失败退回本机路径
  Widget _chatImageWidget(Map<String, dynamic> msg, {double? height}) {
    final raw = (msg["image"] ?? "").toString();
    final local = (msg["image_local"] ?? "").toString();
    final fit = BoxFit.cover;

    if (CloudMediaService.isRemote(raw)) {
      return Image.network(
        raw,
        height: height,
        fit: fit,
        errorBuilder: (_, __, ___) {
          if (local.isNotEmpty && File(local).existsSync()) {
            return Image.file(File(local), height: height, fit: fit);
          }
          return _imageBrokenBox(height);
        },
      );
    }
    if (raw.isNotEmpty && File(raw).existsSync()) {
      return Image.file(File(raw), height: height, fit: fit);
    }
    if (local.isNotEmpty && File(local).existsSync()) {
      return Image.file(File(local), height: height, fit: fit);
    }
    return _imageBrokenBox(height);
  }

  Widget _imageBrokenBox(double? height) {
    return Container(
      height: height,
      width: height == null ? null : height * 1.2,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: AppColors.line,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: const Icon(
        Icons.image_not_supported_outlined,
        color: AppColors.inkSoft,
      ),
    );
  }

  void _openImagePreview(String? imagePath) {
    if (imagePath == null) return;
    if (!CloudMediaService.isRemote(imagePath) &&
        !File(imagePath).existsSync()) {
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => _ImagePreviewPage(imagePath: imagePath),
      ),
    );
  }

  // ==================== 搜索功能 ====================

  void _startSearch() {
    setState(() {
      _isSearching = true;
      _searchQuery = '';
      _searchResults = [];
      _searchIndex = 0;
    });
  }

  void _stopSearch() {
    setState(() {
      _isSearching = false;
      _searchQuery = '';
      _searchResults = [];
      _searchIndex = 0;
    });
    _searchController.clear();
  }

  void _onSearchChanged(String query) {
    setState(() {
      _searchQuery = query.toLowerCase();
      _searchResults = [];
      _searchIndex = 0;
      if (_searchQuery.isNotEmpty) {
        for (int i = 0; i < _messages.length; i++) {
          final text = (_messages[i]['text'] ?? '').toLowerCase();
          if (text.contains(_searchQuery)) {
            _searchResults.add(i);
          }
        }
      }
      if (_searchResults.isNotEmpty) {
        _scrollToSearchResult();
      }
    });
  }

  void _searchUp() {
    if (_searchResults.isEmpty) return;
    setState(() {
      _searchIndex =
          (_searchIndex - 1 + _searchResults.length) % _searchResults.length;
    });
    _scrollToSearchResult();
  }

  void _searchDown() {
    if (_searchResults.isEmpty) return;
    setState(() {
      _searchIndex = (_searchIndex + 1) % _searchResults.length;
    });
    _scrollToSearchResult();
  }

  void _scrollToSearchResult() {
    if (_searchResults.isEmpty) return;
    final targetIndex = _searchResults[_searchIndex];
    // 每条消息大约80px高，粗略估算位置
    final targetOffset = targetIndex * 80.0;
    _scrollController.animateTo(
      targetOffset,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  // ==================== 长按菜单 ====================

  void _showMessageMenu(int index) {
    final msg = _messages[index];
    final text = msg["text"] ?? "";
    final isAi = (msg["role"] ?? "") == "ai";
    final isRecalled = msg["recalled"] == true;
    final msgTime = msg["time"] as DateTime?;
    final canRecall =
        !isAi &&
        !isRecalled &&
        msgTime != null &&
        DateTime.now().difference(msgTime).inMinutes < 2;

    showModalBottomSheet(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!isRecalled)
              ListTile(
                leading: const Icon(Icons.reply, color: Colors.blue),
                title: const Text('引用'),
                onTap: () {
                  Navigator.pop(context);
                  _setQuote(msg);
                },
              ),
            if (canRecall)
              ListTile(
                leading: const Icon(Icons.undo, color: Colors.orange),
                title: const Text('撤回', style: TextStyle(color: Colors.orange)),
                onTap: () {
                  Navigator.pop(context);
                  _recallMessage(index);
                },
              ),
            if (text.isNotEmpty && !isRecalled)
              ListTile(
                leading: const Icon(Icons.copy),
                title: const Text('复制'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: text));
                  Navigator.pop(context);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('已复制'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
              ),
            if (isAi && !isRecalled)
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('重新生成'),
                onTap: () {
                  Navigator.pop(context);
                  _resendMessage(index);
                },
              ),
            ListTile(
              leading: const Icon(Icons.delete, color: Colors.red),
              title: const Text('删除', style: TextStyle(color: Colors.red)),
              onTap: () {
                Navigator.pop(context);
                _deleteMessage(index);
              },
            ),
            ListTile(
              leading: const Icon(Icons.checklist, color: Colors.blue),
              title: const Text('多选删除', style: TextStyle(color: Colors.blue)),
              onTap: () {
                Navigator.pop(context);
                _enterMultiSelectMode(index);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _deleteMessage(int index) async {
    final msg = _messages[index];
    final dbId = msg["id"];

    try {
      if (dbId != null) {
        await Supabase.instance.client.from(_chatTable).delete().eq('id', dbId);
        notifyDataChanged('chat');
      }
    } catch (_) {}

    if (mounted) {
      setState(() => _messages.removeAt(index));
    }
  }

  // ==================== 多选删除 ====================

  void _enterMultiSelectMode(int index) {
    setState(() {
      _isMultiSelectMode = true;
      _selectedIndexes.add(index);
    });
  }

  void _exitMultiSelectMode() {
    setState(() {
      _isMultiSelectMode = false;
      _selectedIndexes.clear();
    });
  }

  void _toggleSelection(int index) {
    setState(() {
      if (_selectedIndexes.contains(index)) {
        _selectedIndexes.remove(index);
        if (_selectedIndexes.isEmpty) _isMultiSelectMode = false;
      } else {
        _selectedIndexes.add(index);
      }
    });
  }

  void _selectAll() {
    setState(() {
      if (_selectedIndexes.length == _messages.length) {
        _selectedIndexes.clear();
      } else {
        _selectedIndexes.addAll(List.generate(_messages.length, (i) => i));
      }
    });
  }

  Future<void> _deleteSelected() async {
    if (_selectedIndexes.isEmpty) return;

    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('删除消息'),
        content: Text('确定要删除选中的${_selectedIndexes.length}条消息吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    // 按索引从大到小排序，避免删除时索引偏移
    final sortedIndexes = _selectedIndexes.toList()
      ..sort((a, b) => b.compareTo(a));

    for (final idx in sortedIndexes) {
      if (idx >= _messages.length) continue;
      final msg = _messages[idx];
      final dbId = msg["id"];
      try {
        if (dbId != null) {
          await Supabase.instance.client
              .from(_chatTable)
              .delete()
              .eq('id', dbId);
        }
      } catch (_) {}
    }
    notifyDataChanged('chat');

    if (mounted) {
      setState(() {
        for (final idx in sortedIndexes) {
          if (idx < _messages.length) _messages.removeAt(idx);
        }
        _isMultiSelectMode = false;
        _selectedIndexes.clear();
      });
    }
  }

  // ==================== 引用回复 ====================

  void _setQuote(Map<String, dynamic> msg) {
    final text = msg["text"] ?? "";
    if (text.isEmpty) return;
    final sender = (msg["role"] ?? "") == "user" ? "我" : widget.characterName;
    setState(() {
      _quoteMsg = {"text": text, "sender": sender};
    });
  }

  void _cancelQuote() {
    setState(() => _quoteMsg = null);
  }

  // ==================== 消息撤回 ====================

  Future<void> _recallMessage(int index) async {
    final msg = _messages[index];
    final originalText = msg["text"] ?? "";
    final msgTime = msg["time"] as DateTime?;
    if (msgTime == null) return;

    if (DateTime.now().difference(msgTime).inMinutes >= 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('超过2分钟的消息无法撤回'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    const recalledText = '你撤回了一条消息';

    try {
      await Supabase.instance.client
          .from(_chatTable)
          .update({'message': recalledText, 'image_path': null})
          .eq('user_id', currentUserId)
          .eq('sender', 'user')
          .eq('message', originalText)
          .eq('create_time', msgTime.toIso8601String());

      if (mounted) {
        setState(() {
          _messages[index] = Map<String, dynamic>.from(msg);
          _messages[index]["text"] = recalledText;
          _messages[index]["recalled"] = true;
          _messages[index].remove("image");
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('已撤回'), duration: Duration(seconds: 1)),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('撤回失败: $e')));
      }
    }
  }

  Future<void> _resendMessage(int index) async {
    final msg = _messages[index];
    final userText = msg["text"] ?? "";
    if (userText.isEmpty) return;

    setState(() => isLoading = true);
    scrollToBottom(_scrollController);

    try {
      final recentMsgs = _messages.length > 6
          ? _messages.sublist(_messages.length - 6)
          : _messages;
      final history = recentMsgs
          .map(
            (m) => {
              "role": (m["role"] ?? "") == "user" ? "user" : "assistant",
              "content": _aiTextOf(m),
            },
          )
          .toList();

      final res = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content":
                "你是${widget.characterName}，一个${_config.gender}。记住之前聊过的内容，保持连贯。说话简洁不超过30字。",
          },
          ...history,
        ],
      );

      debugPrint("重发API状态码: ${res.statusCode}");
      debugPrint("重发API响应: ${res.body}");

      final data = json.decode(res.body);
      String fullReply = "";
      if (res.statusCode == 200 &&
          data['choices'] != null &&
          (data['choices'] as List).isNotEmpty) {
        fullReply = data['choices'][0]['message']?['content']?.toString() ?? "";
      } else {
        final errMsg =
            data['error']?['message'] ?? "重发API异常（状态码: ${res.statusCode}）";
        debugPrint("重发API错误: $errMsg");
      }

      if (fullReply.isNotEmpty) {
        await _saveMessage(sender: "ai", text: fullReply);
        if (mounted) {
          setState(
            () => _messages.add({
              "role": "ai",
              "text": fullReply,
              "time": DateTime.now(),
            }),
          );
          _characterMood = _detectMood(fullReply);
          scrollToBottom(_scrollController);
        }
      }
    } catch (e) {
      const fallback = "重新生成失败了，再试一次吧～";
      await _saveMessage(sender: "ai", text: fallback);
      if (mounted) {
        setState(
          () => _messages.add({
            "role": "ai",
            "text": fallback,
            "time": DateTime.now(),
          }),
        );
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('重新生成失败: $e')));
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  // ==================== 滚动定位 ====================

  void _retryScrollToBottom([int attempt = 0]) {
    if (attempt > 10 || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(Duration(milliseconds: 50 + attempt * 30), () {
        if (!mounted || !_scrollController.hasClients) return;
        final maxScroll = _scrollController.position.maxScrollExtent;
        if (maxScroll > 0) {
          _scrollController.jumpTo(maxScroll);
        }
        // 再试一次确保长消息也定位准确
        _retryScrollToBottom(attempt + 1);
      });
    });
  }

  // ==================== 辅助方法 ====================

  Widget _buildTypingIndicator() {
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
        ),
        child: const _TypingDots(),
      ),
    );
  }

  /// 最后一条消息还是自己发的时，在右下角显示「送达 / 已读」
  Widget _buildReadReceipt() {
    final last = _messages.isNotEmpty ? _messages.last : null;
    if (last == null) return const SizedBox.shrink();
    if ((last["role"] ?? "") != "user") return const SizedBox.shrink();
    if (last["recalled"] == true) return const SizedBox.shrink();

    return ValueListenableBuilder<int>(
      valueListenable: globalReadTick,
      builder: (context, _, _) {
        final read = isLastUserMessageRead(widget.characterName);
        return Padding(
          padding: const EdgeInsets.only(right: 4, bottom: 4),
          child: Align(
            alignment: Alignment.centerRight,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  read ? Icons.done_all : Icons.done,
                  size: 13,
                  color: read ? AppColors.pink : AppColors.inkSoft,
                ),
                const SizedBox(width: 3),
                Text(
                  read ? "已读" : "送达",
                  style: TextStyle(
                    fontSize: 11,
                    color: read ? AppColors.pink : AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  bool _shouldShowTime(int index) {
    if (index == 0) return true;
    final currentTime = _messages[index]['time'] as DateTime;
    final previousTime = _messages[index - 1]['time'] as DateTime;
    return currentTime.difference(previousTime).inMinutes.abs() >= 5;
  }

  void _insertEmoji(String emoji) {
    setState(() => _controller.text += emoji);
  }

  // ==================== UI 构建 ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        bottom: const PreferredSize(
          preferredSize: Size.fromHeight(0.5),
          child: SizedBox(
            height: 0.5,
            child: ColoredBox(color: AppColors.line),
          ),
        ),
        title: _isSearching
            ? TextField(
                controller: _searchController,
                autofocus: true,
                style: const TextStyle(color: AppColors.ink, fontSize: 16),
                decoration: InputDecoration(
                  hintText: '搜索消息...',
                  hintStyle: TextStyle(color: AppColors.inkSoft),
                  border: InputBorder.none,
                  suffixIcon: _searchResults.isNotEmpty
                      ? Text(
                          '${_searchIndex + 1}/${_searchResults.length}',
                          style: const TextStyle(
                            color: AppColors.inkSoft,
                            fontSize: 13,
                          ),
                        )
                      : (_searchQuery.isNotEmpty && _hasMoreHistory
                            ? const Center(
                                widthFactor: 1,
                                child: Text(
                                  '更早未加载',
                                  style: TextStyle(
                                    color: AppColors.inkSoft,
                                    fontSize: 11,
                                  ),
                                ),
                              )
                            : null),
                ),
                onChanged: _onSearchChanged,
              )
            : GestureDetector(
                onTap: _onTapCharacterName,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      '${widget.characterName}  $_characterMood',
                      style: const TextStyle(
                        color: AppColors.ink,
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.2,
                      ),
                    ),
                    if (_statusText.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Text(
                          _statusText,
                          style: const TextStyle(
                            color: AppColors.inkSoft,
                            fontSize: 11,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
        leading: IconButton(
          icon: Icon(
            _isSearching ? Icons.close : Icons.arrow_back_ios_new,
            color: AppColors.ink,
            size: 20,
          ),
          onPressed: _isSearching ? _stopSearch : () => Navigator.pop(context),
        ),
        actions: [
          if (_isSearching && _searchResults.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.keyboard_arrow_up, color: AppColors.ink),
              onPressed: _searchUp,
            ),
          if (_isSearching && _searchResults.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.keyboard_arrow_down, color: AppColors.ink),
              onPressed: _searchDown,
            ),
          if (!_isSearching && _isBuiltinChat)
            IconButton(
              icon: const Icon(Icons.call_outlined, color: AppColors.pinkDeep),
              tooltip: '语音通话',
              onPressed: _openVoiceCall,
            ),
          IconButton(
            icon: Icon(
              _isSearching ? Icons.search_off : Icons.search,
              color: AppColors.ink,
            ),
            onPressed: _isSearching ? _stopSearch : _startSearch,
          ),
          PopupMenuButton<String>(
            offset: const Offset(0, 50),
            icon: const Icon(Icons.more_horiz, color: AppColors.ink),
            onSelected: (value) {
              if (value == 'settings') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        CharacterSettingsPage(characterId: _dbCharId),
                  ),
                ).then((_) {
                  _loadCharacterSettings();
                  _loadFateValue();
                });
              } else if (value == 'voice') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        VoiceSettingsPage(characterName: widget.characterName),
                  ),
                );
              } else if (value == 'memory') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => MemoryBookPage(
                      characterId: _dbCharId,
                      characterName: widget.characterName,
                    ),
                  ),
                ).then((_) => _loadMemories());
              } else if (value == 'us') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) =>
                        RelationshipPage(characterName: widget.characterName),
                  ),
                );
              } else if (value == 'prefs') {
                Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => CharacterPreferencesPage(
                      characterName: widget.characterName,
                    ),
                  ),
                ).then((_) => setState(() {}));
              } else if (value == 'export') {
                _exportChatHistory();
              } else if (value == 'calendar') {
                _jumpToDate();
              } else if (value == 'clear') {
                _confirmClearChat();
              }
            },
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'settings', child: Text('角色设定')),
              const PopupMenuItem(value: 'us', child: Text('我和 TA')),
              const PopupMenuItem(value: 'memory', child: Text('TA 记得你什么')),
              if (_isBuiltinChat)
                const PopupMenuItem(value: 'voice', child: Text('音色设置')),
              const PopupMenuItem(value: 'prefs', child: Text('偏好设置')),
              const PopupMenuItem(value: 'export', child: Text('导出聊天记录')),
              const PopupMenuItem(value: 'calendar', child: Text('按日期查看')),
              const PopupMenuItem(
                value: 'clear',
                child: Text('清空聊天记录', style: TextStyle(color: Colors.red)),
              ),
            ],
          ),
        ],
      ),
      backgroundColor: _bgColor,
      body: Column(
        children: [
          if (_historyJumpDate != null)
            Container(
              width: double.infinity,
              color: AppColors.pinkSoft,
              padding: const EdgeInsets.only(left: 14, right: 6),
              child: Row(
                children: [
                  const Icon(
                    Icons.history,
                    size: 15,
                    color: AppColors.pinkDeep,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '正在查看 ${_historyJumpDate!.month}月'
                      '${_historyJumpDate!.day}日 前后的记录',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ),
                  TextButton(
                    onPressed: _backToLatest,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      minimumSize: const Size(0, 32),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text(
                      '回到最新',
                      style: TextStyle(fontSize: 12, color: AppColors.pinkDeep),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: _isLoadingHistory
                ? const Center(child: CircularProgressIndicator())
                : Stack(
                    children: [
                      ListView.builder(
                        controller: _scrollController,
                        reverse: false,
                        physics: const ClampingScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 16),
                        itemCount:
                            _messages.length +
                            (isLoading && _showTypingIndicator ? 1 : 0) +
                            (_showReadReceipt ? 1 : 0),
                        itemBuilder: (context, index) {
                          final typingCount =
                              (isLoading && _showTypingIndicator) ? 1 : 0;
                          // 最后一个 item 是「已读回执」，可在偏好设置里关闭
                          if (_showReadReceipt &&
                              index == _messages.length + typingCount) {
                            return _buildReadReceipt();
                          }
                          // 正在输入气泡，可在偏好设置里关闭
                          if (typingCount == 1 && index == _messages.length) {
                            return _buildTypingIndicator();
                          }
                          final msg = _messages[index];
                          final isUser = (msg["role"] ?? "") == "user";
                          final isRecalled = msg["recalled"] == true;
                          final hasQuote = msg["reply_to_text"] != null;
                          return Column(
                            children: [
                              if (_shouldShowTime(index))
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    vertical: 8,
                                  ),
                                  child: Text(
                                    formatTime(msg["time"]),
                                    style: const TextStyle(
                                      color: AppColors.inkSoft,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ),
                              if (isRecalled)
                                GestureDetector(
                                  onLongPress: () => _showMessageMenu(index),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Center(
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: AppColors.line,
                                          borderRadius: BorderRadius.circular(
                                            10,
                                          ),
                                        ),
                                        child: Text(
                                          msg["text"] ?? "你撤回了一条消息",
                                          style: TextStyle(
                                            color: AppColors.inkSoft,
                                            fontSize: 13,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                )
                              else
                                GestureDetector(
                                  onLongPress: _isMultiSelectMode
                                      ? null
                                      : () => _showMessageMenu(index),
                                  onTap: _isMultiSelectMode
                                      ? () => _toggleSelection(index)
                                      : null,
                                  child: Align(
                                    alignment: isUser
                                        ? Alignment.centerRight
                                        : Alignment.centerLeft,
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.center,
                                      children: [
                                        if (_isMultiSelectMode)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              right: 6,
                                            ),
                                            child: Icon(
                                              _selectedIndexes.contains(index)
                                                  ? Icons.check_circle
                                                  : Icons
                                                        .radio_button_unchecked,
                                              color:
                                                  _selectedIndexes.contains(
                                                    index,
                                                  )
                                                  ? AppColors.pinkDeep
                                                  : AppColors.inkSoft,
                                              size: 22,
                                            ),
                                          ),
                                        Container(
                                          margin: const EdgeInsets.symmetric(
                                            vertical: 5,
                                          ),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 14,
                                            vertical: 11,
                                          ),
                                          constraints: BoxConstraints(
                                            maxWidth:
                                                MediaQuery.of(
                                                  context,
                                                ).size.width *
                                                0.72,
                                          ),
                                          decoration: BoxDecoration(
                                            color: isUser
                                                ? AppColors.pink
                                                : AppColors.white,
                                            borderRadius: BorderRadius.only(
                                              topLeft: const Radius.circular(
                                                AppRadius.md,
                                              ),
                                              topRight: const Radius.circular(
                                                AppRadius.md,
                                              ),
                                              bottomLeft: Radius.circular(
                                                isUser ? AppRadius.md : 6,
                                              ),
                                              bottomRight: Radius.circular(
                                                isUser ? 6 : AppRadius.md,
                                              ),
                                            ),
                                            boxShadow: isUser
                                                ? null
                                                : AppShadow.chip,
                                          ),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              if (hasQuote)
                                                Container(
                                                  padding: const EdgeInsets.all(
                                                    6,
                                                  ),
                                                  margin: const EdgeInsets.only(
                                                    bottom: 6,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: (isUser
                                                        ? Colors.white
                                                              .withValues(
                                                                alpha: 0.18,
                                                              )
                                                        : AppColors.creamDeep),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          AppRadius.xs,
                                                        ),
                                                    border: Border(
                                                      left: BorderSide(
                                                        color: isUser
                                                            ? Colors.white
                                                            : AppColors.pink,
                                                        width: 3,
                                                      ),
                                                    ),
                                                  ),
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      Text(
                                                        msg["reply_to_sender"] ??
                                                            "",
                                                        style: TextStyle(
                                                          fontSize: 12,
                                                          color: isUser
                                                              ? Colors.white
                                                              : AppColors
                                                                    .pinkDeep,
                                                          fontWeight:
                                                              FontWeight.w500,
                                                        ),
                                                      ),
                                                      Text(
                                                        msg["reply_to_text"] ??
                                                            "",
                                                        style: TextStyle(
                                                          fontSize: 13,
                                                          color: isUser
                                                              ? Colors.white70
                                                              : AppColors
                                                                    .inkSoft,
                                                        ),
                                                        maxLines: 2,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              msg["type"] == "gift"
                                                  ? _buildGiftBubble(
                                                      msg,
                                                      isUser: isUser,
                                                    )
                                                  : msg["type"] == "call"
                                                  ? _buildCallBubble(
                                                      msg,
                                                      isUser: isUser,
                                                    )
                                                  : msg["type"] == "transfer"
                                                  ? TransferCard(
                                                      transferId:
                                                          msg["transfer_id"] ??
                                                          0,
                                                      amount:
                                                          msg["transfer_amount"],
                                                      message:
                                                          msg["transfer_message"],
                                                      isFromUser: isUser,
                                                      senderName:
                                                          widget.characterName,
                                                    )
                                                  : msg["type"] == "photo"
                                                  ? _buildPhotoBubble(msg)
                                                  : msg["type"] == "voice"
                                                  ? _buildVoiceBubble(
                                                      msg,
                                                      isUser: isUser,
                                                    )
                                                  : msg.containsKey("image") &&
                                                        msg["image"] != null
                                                  ? GestureDetector(
                                                      onTap: () =>
                                                          _openImagePreview(
                                                            msg["image"],
                                                          ),
                                                      child: _chatImageWidget(
                                                        msg,
                                                        height: 180,
                                                      ),
                                                    )
                                                  : isUser
                                                  ? Text(
                                                      msg["text"] ?? "",
                                                      style: TextStyle(
                                                        fontSize: 15.5,
                                                        height: 1.4,
                                                        color: isUser
                                                            ? Colors.white
                                                            : AppColors.ink,
                                                      ),
                                                    )
                                                  : MarkdownBody(
                                                      data: msg["text"] ?? "",
                                                      styleSheet:
                                                          MarkdownStyleSheet(
                                                            p: TextStyle(
                                                              fontSize: 15.5,
                                                              height: 1.4,
                                                              color:
                                                                  AppColors.ink,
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
                            ],
                          );
                        },
                      ),
                      if (_isLoadingOlder) _buildOlderLoadingIndicator(),
                    ],
                  ),
          ),
          // 功能面板：固定两行四列，所有入口都在格子里，不会超出页面
          if (_bottomPanelState == 1)
            Container(
              height: 178,
              decoration: const BoxDecoration(
                color: AppColors.cream,
                border: Border(
                  top: BorderSide(color: AppColors.line, width: 0.5),
                ),
              ),
              child: GridView.count(
                padding: const EdgeInsets.fromLTRB(10, 10, 10, 8),
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: 4,
                childAspectRatio: 1.24,
                children: [
                  _panelEntry(
                    icon: Icons.emoji_emotions,
                    label: "表情包",
                    onTap: () => setState(() => _bottomPanelState = 2),
                  ),
                  _panelEntry(
                    icon: Icons.account_balance_wallet,
                    label: "转账",
                    onTap: () {
                      setState(() => _bottomPanelState = 0);
                      _showSendTransferDialog();
                    },
                  ),
                  _panelEntry(
                    icon: Icons.photo_library,
                    label: "相册",
                    onTap: () {
                      setState(() => _bottomPanelState = 3);
                      _loadAlbum();
                    },
                  ),
                  _panelEntry(
                    icon: Icons.camera_alt,
                    label: "拍照",
                    onTap: _isBuiltinChat
                        ? () async {
                            setState(() => _bottomPanelState = 0);
                            final XFile? img = await _picker.pickImage(
                              source: ImageSource.camera,
                              maxWidth: 1600,
                              maxHeight: 1600,
                              imageQuality: 85,
                            );
                            if (img != null) {
                              await _sendUserImageMessage(img.path);
                            }
                          }
                        : null,
                  ),
                  _panelEntry(
                    icon: Icons.call,
                    label: "语音通话",
                    onTap: _openVoiceCall,
                  ),
                  _panelEntry(
                    icon: Icons.mic,
                    label: "语音",
                    onTap: _isBuiltinChat ? _sendVoiceFromPanel : null,
                  ),
                  _panelEntry(
                    icon: Icons.photo,
                    label: "相册发图",
                    onTap: _isBuiltinChat ? _sendImageFromPanel : null,
                  ),
                  _panelEntry(
                    icon: Icons.card_giftcard,
                    label: "礼物",
                    onTap: _openGiftPage,
                  ),
                ],
              ),
            )
          // 相册面板
          else if (_bottomPanelState == 3)
            Container(
              height: 220,
              decoration: const BoxDecoration(
                color: AppColors.cream,
                border: Border(
                  top: BorderSide(color: AppColors.line, width: 0.5),
                ),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          '随手拍相册',
                          style: TextStyle(fontWeight: FontWeight.w500),
                        ),
                        Row(
                          children: [
                            IconButton(
                              icon: const Icon(Icons.refresh, size: 20),
                              onPressed: _loadAlbum,
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, size: 20),
                              onPressed: () =>
                                  setState(() => _bottomPanelState = 0),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: _albumLoading
                        ? const Center(
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : _albumPhotos.isEmpty
                        ? const Center(
                            child: Text(
                              '还没有随手拍哦',
                              style: TextStyle(color: AppColors.inkSoft),
                            ),
                          )
                        : GridView.builder(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 3,
                                  mainAxisSpacing: 6,
                                  crossAxisSpacing: 6,
                                ),
                            itemCount: _albumPhotos.length,
                            itemBuilder: (c, i) {
                              final p = _albumPhotos[i];
                              final url = p['image_url']?.toString() ?? '';
                              final scene = p['scene']?.toString() ?? '';
                              return GestureDetector(
                                onTap: () => _openNetworkPhoto(url, scene),
                                onLongPress: () async {
                                  try {
                                    await Gal.putImage(url);
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        const SnackBar(content: Text('已保存到相册')),
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(content: Text('保存失败: $e')),
                                      );
                                    }
                                  }
                                },
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image.network(
                                    url,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, __, ___) => Container(
                                      color: AppColors.creamDeep,
                                      alignment: Alignment.center,
                                      child: const Icon(
                                        Icons.broken_image_outlined,
                                        size: 20,
                                        color: AppColors.inkSoft,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            )
          // 表情面板
          else if (_bottomPanelState == 2)
            Container(
              height: 250,
              color: AppColors.cream,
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

          // 离线延迟回复提示（微信风格）
          if (_offlineNotice != null && !_isLoadingHistory)
            Container(
              color: AppColors.white,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Icon(
                    Icons.access_time,
                    color: Colors.orange.shade400,
                    size: 15,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      _offlineNotice!,
                      style: TextStyle(
                        color: Colors.orange.shade700,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 正在输入提示（微信风格）
          if (_statusHint != null && !_isLoadingHistory)
            Container(
              color: AppColors.creamDeep,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.pink,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    _statusHint!,
                    style: const TextStyle(
                      color: AppColors.inkSoft,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            )
          else if (isLoading && !_isLoadingHistory)
            Container(
              color: AppColors.creamDeep,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              child: Row(
                children: [
                  const SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.pink,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${widget.characterName}正在输入...',
                    style: const TextStyle(
                      color: AppColors.inkSoft,
                      fontSize: 12,
                    ),
                  ),
                ],
              ),
            ),

          // 引用回复提示条（微信风格）
          if (_quoteMsg != null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: const BoxDecoration(
                color: AppColors.cream,
                border: Border(
                  top: BorderSide(color: AppColors.line, width: 0.5),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppColors.pinkSoft,
                      borderRadius: BorderRadius.circular(AppRadius.xs),
                    ),
                    child: const Icon(
                      Icons.reply_rounded,
                      size: 16,
                      color: AppColors.pinkDeep,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.creamDeep,
                        borderRadius: BorderRadius.circular(AppRadius.xs),
                        border: const Border(
                          left: BorderSide(color: AppColors.pink, width: 3),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            "回复 ${_quoteMsg!["sender"] ?? ""}",
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.pinkDeep,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            _quoteMsg!["text"] ?? "",
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.inkSoft,
                            ),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  GestureDetector(
                    onTap: _cancelQuote,
                    child: Container(
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: AppColors.line,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close,
                        size: 14,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ),
                ],
              ),
            ),

          // 底部多选栏 or 输入栏
          if (_isMultiSelectMode)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: AppColors.pinkSoft,
              child: Row(
                children: [
                  GestureDetector(
                    onTap: _exitMultiSelectMode,
                    child: const Icon(Icons.close, color: AppColors.inkSoft),
                  ),
                  const SizedBox(width: 12),
                  GestureDetector(
                    onTap: _selectAll,
                    child: Text(
                      _selectedIndexes.length == _messages.length
                          ? '取消全选'
                          : '全选',
                      style: TextStyle(
                        color: AppColors.pinkDeep,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    '已选 ${_selectedIndexes.length} 条',
                    style: const TextStyle(
                      color: AppColors.inkSoft,
                      fontSize: 13,
                    ),
                  ),
                  const Spacer(),
                  if (_selectedIndexes.isNotEmpty)
                    GestureDetector(
                      onTap: _deleteSelected,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.red.shade400,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: const Text(
                          '删除',
                          style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            )
          else
            // 底部输入栏
            Container(
              padding: EdgeInsets.fromLTRB(
                12,
                8,
                12,
                8 + MediaQuery.of(context).padding.bottom,
              ),
              decoration: const BoxDecoration(
                color: AppColors.white,
                border: Border(
                  top: BorderSide(color: AppColors.line, width: 0.5),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_isRecording) _buildRecordingBar(),
                  if (_timeAction != null) _buildTimeActionCard(_timeAction!),
                  if (_isSendingVoice)
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.creamDeep,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AppColors.line),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.pinkDeep,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '语音发送中…',
                            style: TextStyle(
                              fontSize: 13,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  Row(
                    children: [
                      GestureDetector(
                        onTap: () => setState(() {
                          _bottomPanelState = _bottomPanelState == 0 ? 1 : 0;
                        }),
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: AppColors.pinkSoft,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Icon(
                            _bottomPanelState == 0
                                ? Icons.add
                                : Icons.keyboard_arrow_down,
                            color: AppColors.pinkDeep,
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          controller: _controller,
                          onSubmitted: (text) => _sendMessage(),
                          style: const TextStyle(
                            fontSize: 15,
                            color: AppColors.ink,
                          ),
                          cursorColor: AppColors.pink,
                          decoration: InputDecoration(
                            hintText: _isRecording
                                ? '正在录音…'
                                : (_isSendingVoice ? '语音发送中…' : '输入消息...'),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 12,
                            ),
                            filled: true,
                            fillColor: AppColors.creamDeep,
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                              borderSide: BorderSide.none,
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                              borderSide: BorderSide.none,
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(
                                AppRadius.pill,
                              ),
                              borderSide: const BorderSide(
                                color: AppColors.pinkLine,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Listener(
                        onPointerDown: _isBuiltinChat
                            ? (_) => _onMicPressDown()
                            : null,
                        onPointerUp: _isBuiltinChat
                            ? (_) => _onMicRelease()
                            : null,
                        onPointerCancel: _isBuiltinChat
                            ? (_) => _onMicRelease()
                            : null,
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: _isRecording
                                ? AppColors.pinkDeep
                                : AppColors.creamDeep,
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                          ),
                          child: Icon(
                            _isRecording
                                ? Icons.stop_rounded
                                : Icons.mic_none_rounded,
                            color: _isRecording
                                ? Colors.white
                                : AppColors.pinkDeep,
                            size: 22,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: isLoading ? null : _sendMessage,
                        child: Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [AppColors.pink, AppColors.pinkDeep],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(AppRadius.sm),
                            boxShadow: AppShadow.chip,
                          ),
                          child: const Icon(
                            Icons.send_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  void _showSendTransferDialog() {
    final amountController = TextEditingController();
    final messageController = TextEditingController();

    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('转账'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '给${widget.characterName}转账',
              style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: amountController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: '金额',
                hintText: '1-20',
                prefixText: 'Love ',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: messageController,
              decoration: const InputDecoration(
                labelText: '留言（可选）',
                hintText: '说点什么...',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          ElevatedButton(
            onPressed: () async {
              final amount = int.tryParse(amountController.text) ?? 0;
              if (amount <= 0 || amount > 20) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('金额需在1-20之间')));
                return;
              }

              Navigator.pop(context);

              await _ensureLatestBeforeSend();
              final transfer = await TransferService.instance.sendTransfer(
                senderType: 'user',
                senderName: widget.characterName,
                amount: amount,
                message: messageController.text,
              );

              if (transfer != null && mounted) {
                // 直接加到聊天列表
                final now = DateTime.now();
                setState(() {
                  _messages.add({
                    "role": "user",
                    "text": '',
                    "time": now,
                    "type": "transfer",
                    "transfer_id": transfer['id'],
                    "transfer_amount": amount,
                    "transfer_message": messageController.text,
                  });
                });
                scrollToBottom(_scrollController);

                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('转账成功！已扣除 $amount Love')),
                );
              }
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF6B35),
            ),
            child: const Text('转账', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}

// ==================== 图片全屏预览 ====================

class _NetworkPhotoPage extends StatelessWidget {
  final String url;
  final String caption;
  const _NetworkPhotoPage({required this.url, required this.caption});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        iconTheme: const IconThemeData(color: Colors.white),
        title: caption.isEmpty
            ? const Text('照片', style: TextStyle(color: Colors.white))
            : Text(
                caption,
                style: const TextStyle(color: Colors.white, fontSize: 14),
              ),
      ),
      body: Center(
        child: InteractiveViewer(
          child: Image.network(
            url,
            fit: BoxFit.contain,
            loadingBuilder: (c, child, progress) => progress == null
                ? child
                : const CircularProgressIndicator(color: Colors.white),
            errorBuilder: (_, __, ___) => const Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white54,
                  size: 48,
                ),
                SizedBox(height: 10),
                Text('照片加载失败', style: TextStyle(color: Colors.white54)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ImagePreviewPage extends StatelessWidget {
  final String imagePath;
  const _ImagePreviewPage({required this.imagePath});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        leading: IconButton(
          icon: const Icon(Icons.close, color: Colors.white),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: Center(
        child: InteractiveViewer(
          minScale: 0.5,
          maxScale: 4.0,
          child: CloudMediaService.isRemote(imagePath)
              ? Image.network(
                  imagePath,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white54,
                        size: 48,
                      ),
                      SizedBox(height: 10),
                      Text('图片加载失败', style: TextStyle(color: Colors.white54)),
                    ],
                  ),
                )
              : Image.file(
                  File(imagePath),
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) => const Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.broken_image_outlined,
                        color: Colors.white54,
                        size: 48,
                      ),
                      SizedBox(height: 10),
                      Text('图片已不在本机', style: TextStyle(color: Colors.white54)),
                    ],
                  ),
                ),
        ),
      ),
    );
  }
}

// ==================== 正在输入动画 ====================

class _TypingDots extends StatefulWidget {
  const _TypingDots();

  @override
  State<_TypingDots> createState() => _TypingDotsState();
}

class _TypingDotsState extends State<_TypingDots>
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
