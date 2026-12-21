import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/story_config.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/notification_service.dart';
import 'package:alian_app_2_0/services/period_service.dart';
import 'package:alian_app_2_0/services/care_style.dart';
import 'package:alian_app_2_0/services/user_sync_service.dart';
import 'package:alian_app_2_0/services/world_line_service.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'chat_page.dart';
import 'group_members_page.dart';
import 'group_relations.dart';
import 'group_summary_sheet.dart';

/// Alian 家族群聊
///
/// 设计目标：像一个真群，而不是七个客服排队回话。
/// - 只有「在线且不忙」的角色才可能发言
/// - 每条消息最多 2 人回，每人最多 2 条
/// - 同一角色 8 分钟冷却；3 分钟内全群最多 4 条
/// - 会冷场，会拆台，会自己聊起来（每天最多 2 次）
class CharGroupPage extends StatefulWidget {
  const CharGroupPage({super.key});

  @override
  State<CharGroupPage> createState() => _CharGroupPageState();
}

class _CharGroupPageState extends State<CharGroupPage> {
  final List<Map<String, dynamic>> _messages = [];
  final TextEditingController _controller = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _scrollController = ScrollController();
  final Random _random = Random();

  bool _isLoadingHistory = true;
  bool _isReplying = false;
  String? _typingName;
  String? _pendingTrigger;

  /// 正在引用的消息：{sender, text}
  Map<String, String>? _quote;

  /// 第几条消息上被谁贴了什么表情（只在本次会话里有效）
  final Map<int, List<Map<String, String>>> _reactions = {};
  final List<Timer> _reactionTimers = [];

  /// 角色名 → 人设
  final Map<String, Map<String, dynamic>> _profiles = {};

  List<String> _onlineNames = [];
  DateTime _lastUserActivity = DateTime.now();

  Timer? _statusTimer;
  Timer? _ambientTimer;

  int _topicUsedToday = 0;
  int _ambientUsedToday = 0;

  late final DataRefreshWatcher _dataWatcher;

  // ==================== 节奏参数 ====================
  static const int _cooldownMinutes = 8; // 同一角色冷却
  static const int _windowMinutes = 3; // 统计窗口
  static const int _windowMaxMessages = 4; // 窗口内全群上限
  static const int _topicDailyLimit = 3;
  static const int _ambientDailyLimit = 2;

  @override
  void initState() {
    super.initState();
    _dataWatcher = DataRefreshWatcher(
      categories: {'system'},
      onRefresh: _loadChatHistory,
    )..attach();
    _markGroupAsRead();
    _bootstrap();
    NotificationService.instance.setActiveChat(
      NotificationService.groupChatName,
    );
  }

  Future<void> _bootstrap() async {
    await _loadDailyCounters();
    await _loadProfiles();
    await _loadChatHistory();
    _refreshOnline();
    _maybeShowGestureTip();
    _statusTimer = Timer.periodic(const Duration(seconds: 45), (_) {
      if (mounted) _refreshOnline();
    });
    _ambientTimer = Timer.periodic(const Duration(seconds: 90), (_) {
      _maybeAmbientChat();
    });
  }

  @override
  void dispose() {
    _markGroupAsRead();
    NotificationService.instance.setActiveChat(null);
    _dataWatcher.detach();
    _statusTimer?.cancel();
    _ambientTimer?.cancel();
    for (final timer in _reactionTimers) {
      timer.cancel();
    }
    _reactionTimers.clear();
    _controller.dispose();
    _inputFocus.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ==================== 基础数据 ====================

  String get _todayKey {
    final now = DateTime.now();
    return '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  }

  Future<void> _loadDailyCounters() async {
    final prefs = await SharedPreferences.getInstance();
    _topicUsedToday =
        prefs.getInt('group_topic_${currentUserId}_$_todayKey') ?? 0;
    _ambientUsedToday =
        prefs.getInt('group_ambient_${currentUserId}_$_todayKey') ?? 0;
  }

  Future<void> _bumpTopicCounter() async {
    _topicUsedToday++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      'group_topic_${currentUserId}_$_todayKey',
      _topicUsedToday,
    );
    if (mounted) setState(() {});
  }

  Future<void> _bumpAmbientCounter() async {
    _ambientUsedToday++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(
      'group_ambient_${currentUserId}_$_todayKey',
      _ambientUsedToday,
    );
  }

  Future<void> _loadProfiles() async {
    try {
      final data = await Supabase.instance.client
          .from(settingTable)
          .select(
            'character_name, base_setting, dialogue_setting, event_setting, '
            'fate_value',
          );
      for (final row in data) {
        final name = (row['character_name'] ?? '').toString();
        if (name.isEmpty) continue;
        _profiles[name] = Map<String, dynamic>.from(row);
      }
    } catch (e) {
      debugPrint('读取角色人设失败: $e');
    }
  }

  Future<void> _loadChatHistory() async {
    try {
      final data = await Supabase.instance.client
          .from(chatTable)
          .select()
          .eq('user_id', currentIntUserId)
          .order('create_time', ascending: true);

      if (!mounted) return;
      setState(() {
        _reactions.clear();
        _messages
          ..clear()
          ..addAll(
            data.map((e) {
              final raw = (e['message'] ?? '').toString();
              final parsed = _parseQuote(raw);
              return <String, dynamic>{
                'sender': e['sender'] ?? '',
                'text': parsed['text'] ?? raw,
                'time':
                    DateTime.tryParse((e['create_time'] ?? '').toString()) ??
                    DateTime.now(),
                if (parsed['sender'] != null)
                  'reply_to_sender': parsed['sender'],
                if (parsed['quoted'] != null) 'reply_to_text': parsed['quoted'],
              };
            }),
          );
        _isLoadingHistory = false;
      });
      scrollToBottom(_scrollController);
    } catch (e) {
      debugPrint('群聊历史加载失败: $e');
      if (mounted) setState(() => _isLoadingHistory = false);
    }
  }

  Future<void> _markGroupAsRead() async {
    try {
      final uid = currentUserId;
      if (uid.isEmpty) return;
      final key = 'last_read_${uid}_Alian家族群聊';
      final value = DateTime.now().toIso8601String();
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
      // 跨设备同步已读位置
      await UserSyncService.instance.setString(key, value);
    } catch (_) {}
  }

  void _refreshOnline() {
    final online = characterConfigs.keys
        .where((name) => getCharacterStatus(name) == 'online')
        .toList();
    if (!mounted) return;
    setState(() => _onlineNames = online);
  }

  /// 第一次进群时提示一下手势，不然没人知道头像能点
  Future<void> _maybeShowGestureTip() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final uid = currentUserId.isEmpty ? 'guest' : currentUserId;
      final key = 'group_gesture_tip_$uid';
      if (prefs.getBool(key) == true) return;
      await prefs.setBool(key, true);
      await Future.delayed(const Duration(milliseconds: 900));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('点头像可私聊 · 双击头像拍一拍 · 长按消息可引用'),
          duration: Duration(seconds: 4),
        ),
      );
    } catch (_) {}
  }

  /// 解析引用格式： 【回复xxx的消息】引用的内容\n实际回复
  Map<String, String?> _parseQuote(String raw) {
    final match = RegExp(r'^【回复(.+?)的消息】([^\n]*)\n([\s\S]*)$').firstMatch(raw);
    if (match == null) return {'text': raw};
    return {
      'sender': match.group(1),
      'quoted': match.group(2),
      'text': match.group(3),
    };
  }

  Future<DateTime> _saveMessage({
    required String sender,
    required String text,
  }) async {
    // chat_logs_group.user_id 是 integer：用账号 UUID 映射出的稳定整数，
    // 绝不能写 null（无主消息会对所有账号可见）。
    final createTime = DateTime.now();
    final uid = currentIntUserId;
    if (uid == 0) return createTime;
    final payload = <String, dynamic>{
      'sender': sender,
      'message': text,
      'create_time': createTime.toIso8601String(),
      'user_id': uid,
    };

    try {
      await Supabase.instance.client.from(chatTable).insert(payload);
    } catch (e) {
      debugPrint(
        '群聊写入失败(sender=$sender, uid=${currentUserId.isEmpty ? "空" : currentUserId}): $e',
      );
      // 不再降级写入无主消息：宁可这条失败，也不能污染其他账号的群聊
      return createTime;
    }

    if (sender != 'user' && sender != 'topic' && sender != 'system') {
      NotificationService.instance.onCharacterMessage(
        charName: NotificationService.groupChatName,
        chatTable: chatTable,
        raw: text,
      );
    }
    notifyDataChanged('group');
    return createTime;
  }

  void _append(
    String sender,
    String text, {
    DateTime? time,
    String? replyToSender,
    String? replyToText,
  }) {
    if (!mounted) return;
    setState(() {
      _messages.add({
        'sender': sender,
        'text': text,
        'time': time ?? DateTime.now(),
        if (replyToSender != null) 'reply_to_sender': replyToSender,
        if (replyToText != null) 'reply_to_text': replyToText,
      });
    });
    scrollToBottom(_scrollController);
  }

  /// 角色是否还在冷却期内
  bool _inCooldown(String name) {
    final cutoff = DateTime.now().subtract(
      const Duration(minutes: _cooldownMinutes),
    );
    for (var i = _messages.length - 1; i >= 0; i--) {
      final msg = _messages[i];
      final time = msg['time'] as DateTime;
      if (time.isBefore(cutoff)) break;
      if (msg['sender'] == name) return true;
    }
    return false;
  }

  /// 最近窗口内 AI 已经说了几句（含话题卡后的一串回复）
  int _aiMessagesInWindow() {
    final cutoff = DateTime.now().subtract(
      const Duration(minutes: _windowMinutes),
    );
    return _messages.where((m) {
      final sender = m['sender'];
      if (sender == 'user' || sender == 'topic' || sender == 'system') {
        return false;
      }
      return (m['time'] as DateTime).isAfter(cutoff);
    }).length;
  }

  String? _lastSpeaker() {
    for (var i = _messages.length - 1; i >= 0; i--) {
      final sender = _messages[i]['sender'];
      if (sender != 'user' && sender != 'topic' && sender != 'system') {
        return sender as String;
      }
    }
    return null;
  }

  // ==================== 发送 ====================

  Future<void> _sendMessage() async {
    final text = _controller.text.trim();
    if (text.isEmpty) return;

    final quote = _quote;
    final quotedPreview = (quote?['text'] ?? '').replaceAll('\n', ' ').trim();
    final payload = quote == null
        ? text
        : '【回复${quote['sender']}的消息】$quotedPreview\n$text';

    _lastUserActivity = DateTime.now();
    _controller.clear();

    final sentAt = await _saveMessage(sender: 'user', text: payload);
    final index = _messages.length;
    _append(
      'user',
      text,
      time: sentAt,
      replyToSender: quote?['sender'],
      replyToText: quote == null ? null : quotedPreview,
    );
    if (mounted) setState(() => _quote = null);
    _scheduleReaction(index, text);

    if (_isReplying) {
      // 这一轮还没说完，先把这句话记下来，等他们说完再回
      _pendingTrigger = payload;
      return;
    }
    await _respondTo(payload);
  }

  Future<void> _respondTo(String trigger, {bool fromTopic = false}) async {
    if (_isReplying) return;

    final forcedList = mentionedNames(trigger);
    final online = _onlineNames
        .where((name) => forcedList.contains(name) || !_inCooldown(name))
        .toList();

    // ===== 被 @ 的人：先单独回，再让其他人顺着上下文加入 =====
    if (forcedList.isNotEmpty) {
      _isReplying = true;
      try {
        for (var i = 0; i < forcedList.length; i++) {
          if (!mounted) break;
          // 一次 @ 了两个人时，每人只说一句，避免整屏都是回复
          await _replyAsMentioned(
            forcedList[i],
            trigger,
            maxLines: forcedList.length > 1 ? 1 : 2,
          );
        }
        if (mounted) await _letOthersJoin(forcedList, trigger);
      } finally {
        if (mounted) {
          setState(() {
            _isReplying = false;
            _typingName = null;
          });
        } else {
          _isReplying = false;
        }
      }

      final pending = _pendingTrigger;
      if (pending != null && mounted) {
        _pendingTrigger = null;
        await _respondTo(pending);
      }
      // 兜底：@ 的人万一没发出来，也不能让你垫底
      await _ensureNotUserLast(trigger);
      return;
    }

    // 不让你垫底：3 分钟 4 条和 8 分钟冷却只约束「追加发言」，
    // 你发的这句话本身一定有人接。
    final overBudget = _aiMessagesInWindow() >= _windowMaxMessages;

    var plan = <String>[];
    if (online.isNotEmpty) {
      plan = pickResponders(
        onlineNames: online,
        message: trigger,
        random: _random,
        lastSpeaker: _lastSpeaker(),
        // 超预算时只让一个人说一句，别刷屏
        maxResponders: overBudget ? 1 : 2,
        // 用户说的话一定有人接，绝不冷场
        silenceChance: 0,
      );
    }
    if (plan.isEmpty) {
      // 所有人都在冷却/在忙：挑一个人来接一句（在忙就回「在忙」）
      final fallbackName = _pickAnyone();
      if (fallbackName != null) plan = [fallbackName];
    }
    if (plan.isEmpty) return;

    _isReplying = true;
    if (mounted) setState(() => _typingName = nicknameOf(plan.first));
    try {
      // 并行生成，逐个揭晓，避免一人一句等太久
      final generated = await Future.wait(
        plan.map((name) async {
          final status = getCharacterStatus(name);
          if (status != 'online') {
            return MapEntry(name, <String>[_busyLine()]);
          }
          return MapEntry(
            name,
            await _generateLines(name, trigger, maxLines: 2),
          );
        }),
      );

      for (final entry in generated) {
        if (!mounted) break;
        await _reveal(entry.key, entry.value);
      }

      if (mounted && !fromTopic) {
        await _maybeFollowUp();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isReplying = false;
          _typingName = null;
        });
      } else {
        _isReplying = false;
      }
    }

    // 说话期间用户又发了一句：现在接着回
    final pending = _pendingTrigger;
    if (pending != null && mounted) {
      _pendingTrigger = null;
      await _respondTo(pending);
      return;
    }

    // 兜底：这一轮要是没发出来（网络/生成失败），也不能让你垫底
    await _ensureNotUserLast(trigger);
  }

  /// 挑一个能说话的人：优先挑刚说过话的（冷却可以为你让路），
  /// 再挑在线的，最后谁在群里谁上
  String? _pickAnyone() {
    final last = _lastSpeaker();
    if (last != null && groupMembers.containsKey(last)) return last;

    final online = _onlineNames.where(groupMembers.containsKey).toList();
    if (online.isNotEmpty) return online[_random.nextInt(online.length)];

    final all = groupMembers.keys.toList();
    if (all.isEmpty) return null;
    return all[_random.nextInt(all.length)];
  }

  /// 兜底保证：一轮结束时，最后一条不能是「我」发的
  ///
  /// 正常路径一定会有人回；这条只在生成失败 / 全员异常时兜底。
  Future<void> _ensureNotUserLast(String trigger) async {
    if (!mounted || _isReplying) return;
    if (_messages.isEmpty) return;
    if (_messages.last['sender'] != 'user') return;

    final name = _pickAnyone();
    if (name == null) return;

    _isReplying = true;
    try {
      final lines = getCharacterStatus(name) == 'online'
          ? await _generateLines(name, trigger, maxLines: 1)
          : <String>[_busyLine()];
      await _reveal(name, lines.isEmpty ? [_busyLine()] : lines);
    } finally {
      _isReplying = false;
      if (mounted) setState(() => _typingName = null);
    }
  }

  String _busyLine() {
    const lines = ['在忙，等下回你', '刚看到，等我把手上的事弄完', '现在不太方便，晚点找你'];
    return lines[_random.nextInt(lines.length)];
  }

  /// 被 @ 的人一定回；在忙就回一句在忙
  Future<void> _replyAsMentioned(
    String name,
    String trigger, {
    int maxLines = 2,
  }) async {
    if (!mounted) return;
    setState(() => _typingName = nicknameOf(name));
    final cue = trigger.startsWith('【回复')
        ? '用户在群里引用了你的话，接着说'
        : '用户在群里点了你的名字，直接对你说';
    final lines = getCharacterStatus(name) == 'online'
        ? await _generateLines(name, '$cue：$trigger', maxLines: maxLines)
        : <String>[_busyLine()];
    if (!mounted) return;
    await _reveal(name, lines);
  }

  /// 被 @ 的人说完之后，其他人可能顺着上下文加入
  ///
  /// 节奏：约 78% 有第一个加入者；其中约 28% 会有第二个。
  /// 一次 @ 了两个人时，加入概率会压低，避免一条消息炸出五六句。
  /// 仍然受「3 分钟最多 4 条」和每个人 8 分钟冷却限制。
  Future<void> _letOthersJoin(List<String> mentioned, String trigger) async {
    if (!mounted || mentioned.isEmpty) return;
    if (_aiMessagesInWindow() >= _windowMaxMessages) return;

    final crowded = mentioned.length > 1;
    if (_random.nextDouble() < (crowded ? 0.55 : 0.22)) return;

    final candidates = _onlineNames
        .where((n) => !mentioned.contains(n) && !_inCooldown(n))
        .toList();
    if (candidates.isEmpty) return;

    final lastMentioned = mentioned.last;
    final firstPick = pickResponders(
      onlineNames: candidates,
      message: trigger,
      random: _random,
      lastSpeaker: lastMentioned,
      maxResponders: 1,
      silenceChance: 0,
    );
    if (firstPick.isEmpty) return;
    final first = firstPick.first;

    final said = _lastTextOf(lastMentioned);
    final firstLines = await _generateLines(
      first,
      said.isEmpty
          ? trigger
          : '${nicknameOf(lastMentioned)} 刚在群里回我：「$said」。'
                '你顺着这个话题接一句，可以附和、拆台、补充或追问，一句话就够。',
      maxLines: 1,
    );
    await _reveal(first, firstLines);

    if (!mounted) return;
    if (_random.nextDouble() > (crowded ? 0.12 : 0.28)) return;
    if (_aiMessagesInWindow() >= _windowMaxMessages) return;

    final rest = candidates.where((n) => n != first).toList();
    if (rest.isEmpty) return;
    final secondPick = pickResponders(
      onlineNames: rest,
      message: trigger,
      random: _random,
      lastSpeaker: first,
      maxResponders: 1,
      silenceChance: 0,
    );
    if (secondPick.isEmpty) return;
    final second = secondPick.first;

    final lastSaid = _lastTextOf(first);
    final secondLines = await _generateLines(
      second,
      lastSaid.isEmpty ? trigger : '$first 刚接了一句：「$lastSaid」。你也插一句，别太长。',
      maxLines: 1,
    );
    await _reveal(second, secondLines);
  }

  String _lastTextOf(String name) {
    for (var i = _messages.length - 1; i >= 0; i--) {
      final msg = _messages[i];
      if (msg['sender'] != name) continue;
      final text = (msg['text'] ?? '').toString().trim();
      if (text.isNotEmpty) return text;
    }
    return '';
  }

  Future<void> _reveal(String name, List<String> lines) async {
    final clean = lines.where((l) => l.trim().isNotEmpty).take(2).toList();
    if (clean.isEmpty) return;

    if (mounted) setState(() => _typingName = nicknameOf(name));
    await Future.delayed(Duration(milliseconds: 1500 + _random.nextInt(2800)));
    if (!mounted) return;

    for (var i = 0; i < clean.length; i++) {
      if (i > 0) {
        await Future.delayed(
          Duration(milliseconds: 700 + _random.nextInt(900)),
        );
        if (!mounted) return;
      }
      final sentAt = await _saveMessage(sender: name, text: clean[i]);
      _append(name, clean[i], time: sentAt);
    }

    if (mounted) setState(() => _typingName = null);
  }

  /// 熟人之间偶尔接一句，一轮最多一次
  Future<void> _maybeFollowUp() async {
    if (_random.nextDouble() > 0.32) return;
    if (_aiMessagesInWindow() >= _windowMaxMessages) return;

    final speaker = _lastSpeaker();
    if (speaker == null) return;

    final candidates = _onlineNames
        .where((n) => n != speaker && !_inCooldown(n))
        // 熟人接得更勤；只是因为用户才认识的人，偶尔搭一句
        .where((n) => bondOf(n, speaker).close || _random.nextDouble() < 0.5)
        .toList();
    if (candidates.isEmpty) return;

    final name = candidates[_random.nextInt(candidates.length)];
    String? lastText;
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i]['sender'] == speaker) {
        lastText = _messages[i]['text']?.toString();
        break;
      }
    }
    if (lastText == null || lastText.isEmpty) return;

    final lines = await _generateLines(
      name,
      '$speaker 刚在群里说：「$lastText」。你接他一句，可以拆台、可以附和，一句话就够。',
      maxLines: 1,
    );
    await _reveal(name, lines);
  }

  // ==================== 表情回应 / 拍一拍 / 引用 ====================

  /// 用户说完一句话后，过几秒让 1–2 个人在气泡上贴个表情
  ///
  /// 不写进聊天记录，也不占「3 分钟 4 条」的额度：
  /// 只是让群里看起来有人一直在看。
  void _scheduleReaction(int index, String text) {
    if (text.trim().length < 2) return;

    late final Timer timer;
    timer = Timer(Duration(milliseconds: 1400 + _random.nextInt(3200)), () {
      _reactionTimers.remove(timer);
      if (!mounted) return;
      if (_random.nextDouble() > 0.42) return;
      if (_messages.length <= index) return;
      if (_messages[index]['recalled'] == true) return;

      final online = List<String>.from(_onlineNames);
      if (online.isEmpty) return;
      online.shuffle(_random);

      final count = _random.nextDouble() < 0.18 ? 2 : 1;
      final list = _reactions.putIfAbsent(index, () => []);
      for (final name in online.take(count)) {
        if (list.any((r) => r['name'] == name)) continue;
        list.add({'name': name, 'emoji': _reactionEmoji(name)});
      }
      if (list.isEmpty || !mounted) return;
      setState(() {});
    });
    _reactionTimers.add(timer);
  }

  String _reactionEmoji(String name) {
    const pool = {
      '莉莉': ['❤️', '🥰'],
      '言伶': ['👀', '🙂'],
      '沈颜': ['☕', '🌙'],
      '陈斯年': ['👍', '🙂'],
      '谢意': ['😂', '🤣'],
      '白昇': ['🌿', '☀️'],
      '司木楠': ['😒', '🙄'],
    };
    final list = pool[name];
    if (list == null || list.isEmpty) return '👍';
    return list[_random.nextInt(list.length)];
  }

  /// 双击头像拍一拍：群里留一条系统提示，被拍的人回一句
  Future<void> _pat(String name) async {
    final member = groupMembers[name];
    if (member == null) return;

    if (_isReplying) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('等 TA 把这句说完再拍～'),
            duration: Duration(seconds: 1),
          ),
        );
      }
      return;
    }

    // 刚说过话的人不重复回，避免连拍刷屏
    DateTime? lastSpoke;
    for (var i = _messages.length - 1; i >= 0; i--) {
      if (_messages[i]['sender'] == name) {
        lastSpoke = _messages[i]['time'] as DateTime?;
        break;
      }
    }
    final justSpoke =
        lastSpoke != null &&
        DateTime.now().difference(lastSpoke).inSeconds < 45;

    _lastUserActivity = DateTime.now();
    _isReplying = true;
    try {
      final label = '我拍了拍${member.nickname}';
      final sentAt = await _saveMessage(sender: 'user', text: '[拍一拍]$label');
      _append('user', '[拍一拍]$label', time: sentAt);

      // 拍一拍一定有回声，不让你垫底：
      // 在线且没刚说过 → 正常生成；刚说过/在忙 → 用角色词池回一句短的
      if (!mounted) return;
      final pool = member.fallback;
      final offline = getCharacterStatus(name) != 'online';
      List<String> lines;
      if (offline || justSpoke) {
        lines = [pool[_random.nextInt(pool.length)]];
      } else {
        setState(() => _typingName = nicknameOf(name));
        lines = await _generateLines(
          name,
          '你在群里被用户拍了拍，回一句自然的反应，一句话，别太长。',
          maxLines: 1,
        );
        if (lines.isEmpty) lines = [pool[_random.nextInt(pool.length)]];
      }
      await _reveal(name, lines);
    } finally {
      _isReplying = false;
      if (mounted) setState(() => _typingName = null);
    }

    final pending = _pendingTrigger;
    if (pending != null && mounted) {
      _pendingTrigger = null;
      await _respondTo(pending);
    }
  }

  /// 点头像：看资料卡，顺手能私聊或拍一拍
  Future<void> _showMemberCard(String name) async {
    final member = groupMembers[name];
    if (member == null) return;
    FocusScope.of(context).unfocus();

    final status = getCharacterStatus(name);
    final statusText = getCharacterStatusText(name);
    final persona = personaLine(_profiles[name]);

    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
          decoration: const BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppRadius.lg),
            ),
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ),
                const SizedBox(height: 18),
                _avatar(name, size: 62),
                const SizedBox(height: 10),
                Text(
                  member.nickname,
                  style: const TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  statusText.isEmpty
                      ? _statusLabel(status)
                      : '${_statusLabel(status)} · $statusText',
                  style: TextStyle(
                    fontSize: 12,
                    color: status == 'online'
                        ? const Color(0xFF57A867)
                        : AppColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  persona.isEmpty ? member.tagline : persona,
                  textAlign: TextAlign.center,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.5,
                    color: AppColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '和你：${member.withUser}',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.pinkDeep,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(sheetContext, 'chat'),
                        icon: const Icon(Icons.chat_bubble_outline, size: 17),
                        label: const Text('私聊'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.pinkDeep,
                          side: const BorderSide(color: AppColors.pinkLine),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => Navigator.pop(sheetContext, 'pat'),
                        icon: const Icon(Icons.touch_app_outlined, size: 17),
                        label: const Text('拍一拍'),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.ink,
                          side: const BorderSide(color: AppColors.line),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;
    if (action == 'chat') {
      Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => ChatPage(characterName: name)),
      );
    } else if (action == 'pat') {
      await _pat(name);
    }
  }

  // ==================== 长按：引用 / 复制 / 撤回 ====================

  void _showMessageMenu(int index) {
    final msg = _messages[index];
    final text = (msg['text'] ?? '').toString().trim();
    if (text.isEmpty || msg['recalled'] == true) return;
    FocusScope.of(context).unfocus();

    final isUser = msg['sender'] == 'user';
    final time = msg['time'] as DateTime?;
    final canRecall =
        isUser && time != null && DateTime.now().difference(time).inMinutes < 2;

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 6),
              ListTile(
                leading: const Icon(Icons.reply, color: AppColors.pinkDeep),
                title: const Text('引用'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  _setQuote(index);
                },
              ),
              ListTile(
                leading: const Icon(Icons.copy, color: AppColors.ink),
                title: const Text('复制'),
                onTap: () {
                  Clipboard.setData(ClipboardData(text: text));
                  Navigator.pop(sheetContext);
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('已复制'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
              ),
              if (canRecall)
                ListTile(
                  leading: const Icon(Icons.undo, color: Colors.orange),
                  title: const Text(
                    '撤回',
                    style: TextStyle(color: Colors.orange),
                  ),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _recallMessage(index);
                  },
                ),
              const SizedBox(height: 4),
            ],
          ),
        );
      },
    );
  }

  void _setQuote(int index) {
    final msg = _messages[index];
    final preview = _quotePreview((msg['text'] ?? '').toString());
    if (preview.isEmpty) return;
    final sender = msg['sender'] == 'user'
        ? '我'
        : nicknameOf((msg['sender'] ?? '').toString());
    setState(() => _quote = {'sender': sender, 'text': preview});
    _inputFocus.requestFocus();
  }

  void _cancelQuote() {
    if (!mounted) return;
    setState(() => _quote = null);
  }

  /// 引用条里显示的短句：媒体消息只显示类型，别把协议原样贴出来
  String _quotePreview(String raw) {
    final text = raw.trim();
    String body() => text.endsWith(']')
        ? text.substring(text.indexOf(':') + 1, text.length - 1)
        : text.substring(text.indexOf(':') + 1);

    if (text.startsWith('[图片:')) return '[图片]';
    if (text.startsWith('[语音:')) {
      final parts = body().split('|');
      final words = parts.length > 2 ? parts[2].trim() : '';
      return words.isEmpty ? '[语音]' : '[语音] $words';
    }
    if (text.startsWith('[转账:')) return '[转账]';
    if (text.startsWith('[礼物:')) {
      final parts = body().split('|');
      final gift = parts.isEmpty ? '' : parts.first.trim();
      return gift.isEmpty ? '[礼物]' : '[礼物] $gift';
    }
    if (text.startsWith('[通话:')) return '[语音通话]';
    if (text.startsWith('[拍一拍]')) {
      return text.replaceFirst('[拍一拍]', '');
    }
    return text.replaceAll('\n', ' ').trim();
  }

  Future<void> _recallMessage(int index) async {
    final msg = _messages[index];
    final msgTime = msg['time'] as DateTime?;
    if (msgTime == null) return;

    if (DateTime.now().difference(msgTime).inMinutes >= 2) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('超过 2 分钟的消息无法撤回'),
            duration: Duration(seconds: 2),
          ),
        );
      }
      return;
    }

    const recalledText = '你撤回了一条消息';
    final originalText = (msg['text'] ?? '').toString();
    final quotedText = msg['reply_to_text']?.toString();
    final quotedSender = (msg['reply_to_sender'] ?? '').toString();
    final dbText = quotedText == null
        ? originalText
        : '【回复$quotedSender的消息】${quotedText.replaceAll('\n', ' ')}\n$originalText';

    try {
      await Supabase.instance.client
          .from(chatTable)
          .update({'message': recalledText})
          .eq('sender', 'user')
          .eq('user_id', currentIntUserId)
          .eq('message', dbText)
          .gte(
            'create_time',
            msgTime.subtract(const Duration(seconds: 2)).toIso8601String(),
          )
          .lte(
            'create_time',
            msgTime.add(const Duration(seconds: 2)).toIso8601String(),
          );

      if (!mounted) return;
      setState(() {
        _messages[index] = {
          'sender': 'user',
          'text': recalledText,
          'time': msgTime,
          'recalled': true,
        };
        _reactions.remove(index);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已撤回'), duration: Duration(seconds: 1)),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('撤回失败: $e')));
      }
    }
  }

  // ==================== 人设 → 台词 ====================

  Future<List<String>> _generateLines(
    String name,
    String trigger, {
    bool ambient = false,
    int maxLines = 2,
  }) async {
    final member = groupMembers[name];
    if (member == null) return const [];

    final profile = _profiles[name] ?? const <String, dynamic>{};
    var base = (profile['base_setting'] ?? '').toString().trim();
    var dialogue = (profile['dialogue_setting'] ?? '').toString().trim();
    final digest = personaDigestForPrompt(profile);
    final personaTag = personaLine(profile);
    if (base.length > 900) base = base.substring(0, 900);
    if (dialogue.length > 450) dialogue = dialogue.substring(0, 450);

    final bonds = groupMembers.keys
        .where((n) => n != name)
        .map((n) {
          final bond = bondOf(name, n);
          return '- ${nicknameOf(n)}：${bond.level}。${bond.note}';
        })
        .join('\n');

    final recent = _messages.length > 16
        ? _messages.sublist(_messages.length - 16)
        : _messages;
    final contextStr = recent
        .map((m) {
          final sender = m['sender'] as String;
          final text = (m['text'] ?? '').toString();
          final display = switch (sender) {
            'user' => '我',
            'topic' => '群话题',
            'system' => '群系统',
            _ => nicknameOf(sender),
          };
          if (sender == 'system') {
            return '$display：${text.replaceFirst('[拍一拍]', '')}';
          }
          if (text.startsWith('[拍一拍]')) {
            return '$display：${text.replaceFirst('[拍一拍]', '')}';
          }
          final quoted = m['reply_to_text'];
          if (quoted != null) {
            return '$display：（回复${m['reply_to_sender'] ?? ''}：$quoted）$text';
          }
          return '$display：$text';
        })
        .join('\n');

    final now = DateTime.now();
    final weekdayNames = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];
    final timeContext =
        '${now.year}年${now.month}月${now.day}日 ${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')} ${weekdayNames[now.weekday - 1]}';

    // 世界线：你和用户私聊里说过的事，群里可以带一嘴
    var worldCtx = '';
    try {
      worldCtx = await WorldLineService.instance.privateDigest(name);
    } catch (_) {}

    // 活动快照：群里也可以自然地接一句，不要查岗
    String activityCtx = '';
    try {
      activityCtx = await ActivitySnapshotService.instance.promptFor(
        name,
        group: true,
      );
    } catch (_) {}

    // 情绪 / 身体 / 周期联动：她这几天不舒服时，群里每个人用各自的方式关心
    var bodyCtx = '';
    try {
      final period = PeriodService.instance.getPeriodContext(name);
      bodyCtx = '$period${careStyleHint(name, physical: period.isNotEmpty)}';
    } catch (_) {}

    final systemPrompt =
        '''
你在一个叫「Alian家族群聊」的微信群里聊天。

【你】${member.name}（群昵称 ${member.nickname}）—— ${member.tagline}
【你在群里的基调】${personaTag.isEmpty ? member.tagline : personaTag}
【你的人设（数据库原文）】${base.isEmpty ? '保持你平时说话的样子，别变成客服。' : base}
【你的关键档案】
${digest.isEmpty ? '（无）' : digest}
【你的说话风格】${dialogue.isEmpty ? '口语化、简短。' : dialogue}
【你和用户的关系】${member.withUser}
【你和群里其他人的关系】
$bonds$bodyCtx

【当前时间】$timeContext
【群里最近的聊天，从上到下】
$contextStr$worldCtx$activityCtx
''';

    final userPrompt =
        '''
【这一轮你要回应的内容】
$trigger

${ambient ? '【注意】没有人直接在跟你说话。你和群里另一个人随口聊两句，别对着用户说，也别问用户问题。' : ''}

【群聊规则】
1. 你只代表「$name」说话，绝不替别人发言，不写旁白，不加名字前缀。
2. 一次最多 $maxLines 条，每条不超过 26 个字，像真的在群里发微信。
3. 熟人之间可以敷衍、拆台、吐槽；不熟的人保持客气和距离感。
4. 不要每次都热情，也不要重复别人刚说过的话。
5. 这件事跟你无关时，可以只回一个很淡的反应。
6. 「关键档案」里的内在性格、恋爱观只用来决定你的反应，不要直接说出来，也不要念设定。
7. 你的人设是从数据库里读的，请严格贴合：口头禅、身份、说话习惯都要对得上，不要演成通用客服。
只输出 JSON 字符串数组，例如 ["来了","你说"]；不想说话就输出 []。
''';

    try {
      final res = await callZhipu(
        messages: [
          {'role': 'system', 'content': systemPrompt},
          {'role': 'user', 'content': userPrompt},
        ],
      ).timeout(const Duration(seconds: 16));
      final lines = _parseLines(res.body, maxLines);
      if (lines.isNotEmpty) return lines;
    } catch (e) {
      debugPrint('群聊生成失败($name): $e');
    }

    // 兜底：宁可短，也不要冷场
    final pool = member.fallback;
    return [pool[_random.nextInt(pool.length)]];
  }

  /// 从模型响应里取 choices[0].message.content，再解析成字符串数组
  List<String> _parseLines(String body, int maxLines) {
    if (body.trim().isEmpty) return const [];

    String content = body;
    try {
      final decoded = json.decode(body);
      if (decoded is Map && decoded['choices'] is List) {
        final choices = decoded['choices'] as List;
        if (choices.isNotEmpty && choices.first is Map) {
          final message = (choices.first as Map)['message'];
          if (message is Map && message['content'] != null) {
            content = message['content'].toString();
          }
        }
      }
    } catch (_) {
      // 不是 JSON 响应，按纯文本处理
    }

    content = content.trim();
    final fence = RegExp(
      r'```(?:json)?\s*([\s\S]*?)\s*```',
    ).firstMatch(content);
    if (fence != null) content = fence.group(1) ?? content;

    final lines = <String>[];
    final start = content.indexOf('[');
    final end = content.lastIndexOf(']');
    if (start != -1 && end > start) {
      try {
        final list = json.decode(content.substring(start, end + 1));
        if (list is List) {
          for (final item in list) {
            final text = item.toString().trim();
            if (text.isNotEmpty) lines.add(text);
          }
        }
      } catch (_) {}
    }

    if (lines.isEmpty) {
      for (final raw in content.split('\n')) {
        var line = raw.trim();
        if (line.isEmpty) continue;
        line = line
            .replaceFirst(RegExp(r'^[\-•\*\d\.\)\s]+'), '')
            .replaceFirst(RegExp(r'^\w{1,4}[：:]\s*'), '')
            .replaceAll(RegExp(r'^["“]|["”]$'), '')
            .trim();
        if (line.isNotEmpty && !line.startsWith('```')) lines.add(line);
      }
    }

    return lines
        .map((l) => l.replaceAll(RegExp(r'^["“]|["”]$'), '').trim())
        .where((l) => l.isNotEmpty && l.length <= 80)
        .take(maxLines)
        .toList();
  }

  // ==================== 群自己聊起来 ====================

  Future<void> _maybeAmbientChat() async {
    if (!mounted || _isReplying) return;
    // 偏好设置：账号级「群聊环境消息」开关
    if (!PreferencesService.instance.globalBool(PrefKeys.groupAmbient)) return;
    if (_ambientUsedToday >= _ambientDailyLimit) return;
    if (DateTime.now().difference(_lastUserActivity).inSeconds < 90) return;
    if (_random.nextDouble() > 0.28) return;

    final online = _onlineNames.where((n) => !_inCooldown(n)).toList();
    if (online.length < 2) return;

    // 找一对熟人，避免陌生人硬聊
    String? a;
    String? b;
    for (final x in online) {
      for (final y in online) {
        if (x == y) continue;
        if (bondOf(x, y).close) {
          a = x;
          b = y;
          break;
        }
      }
      if (a != null) break;
    }
    if (a == null || b == null) return;
    final starter = a;
    final responder = b;

    _isReplying = true;
    setState(() => _typingName = nicknameOf(starter));
    try {
      await _bumpAmbientCounter();
      final seed = ambientSeeds[_random.nextInt(ambientSeeds.length)];

      final first = await _generateLines(
        starter,
        '群里安静了一会儿。你随口开个头：「$seed」。',
        ambient: true,
        maxLines: 1,
      );
      await _reveal(starter, first);
      if (!mounted) return;

      final firstText = first.isNotEmpty ? first.first : seed;
      final second = await _generateLines(
        responder,
        '$starter 刚说：「$firstText」。你顺着接一句。',
        ambient: true,
        maxLines: 1,
      );
      await _reveal(responder, second);
    } finally {
      if (mounted) {
        setState(() {
          _isReplying = false;
          _typingName = null;
        });
      } else {
        _isReplying = false;
      }
    }
  }

  // ==================== 话题卡 ====================

  Future<void> _showTopicSheet() async {
    final remaining = _topicDailyLimit - _topicUsedToday;
    final topics = topicsOfDay(DateTime.now());

    final selected = await showModalBottomSheet<GroupTopic>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Container(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          decoration: const BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppRadius.lg),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.line,
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  const Icon(
                    Icons.forum_outlined,
                    color: AppColors.pinkDeep,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  const Text(
                    '今日话题',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '今天还能发 $remaining 次',
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (remaining <= 0)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 24),
                  child: Center(
                    child: Text(
                      '今天的话题卡用完啦，明天再来',
                      style: TextStyle(color: AppColors.inkSoft),
                    ),
                  ),
                )
              else
                ...topics.map(
                  (topic) => Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      onTap: () => Navigator.pop(sheetContext, topic),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 14,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.creamDeep,
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                        ),
                        child: Text(
                          topic.title,
                          style: const TextStyle(
                            fontSize: 15,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );

    if (selected == null || !mounted) return;

    await _bumpTopicCounter();
    final cardText = selected.title;
    await _saveMessage(sender: 'topic', text: cardText);
    _append('topic', cardText);

    // 话题卡是「挑事」的，最多 2 人接，每人 1-2 句
    _isReplying = false;
    await _respondTo(
      '群里有人丢了一个话题：「${selected.title}」。${selected.hint}。'
      '请按你自己的立场说一句，可以同意、可以反对、可以点名群里的人。',
      fromTopic: true,
    );
  }

  // ==================== UI ====================

  String _displayName(String sender) {
    if (sender == 'user') return '我';
    return nicknameOf(sender);
  }

  Color _charColor(String name) {
    switch (name) {
      case '莉莉':
        return AppColors.pinkDeep;
      case '言伶':
        return const Color(0xFF5B8DEF);
      case '沈颜':
        return const Color(0xFF8A6FD1);
      case '陈斯年':
        return const Color(0xFF3FA9A0);
      case '谢意':
        return const Color(0xFFE58A3A);
      case '白昇':
        return const Color(0xFF57A867);
      case '司木楠':
        return const Color(0xFFC9566F);
      default:
        return AppColors.inkSoft;
    }
  }

  bool _shouldShowTime(int index) {
    if (index == 0) return true;
    final current = _messages[index]['time'] as DateTime;
    final prev = _messages[index - 1]['time'] as DateTime;
    return current.difference(prev).inMinutes >= 5;
  }

  @override
  Widget build(BuildContext context) {
    final onlineCount = _onlineNames.length;

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'Alian家族群聊',
              style: TextStyle(
                color: AppColors.ink,
                fontSize: 17,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              '${groupMembers.length} 人 · $onlineCount 人在线',
              style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
            ),
          ],
        ),
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            color: AppColors.ink,
            size: 20,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.auto_awesome, color: AppColors.pinkDeep),
            tooltip: '这个群',
            onPressed: () => showGroupSummary(context, profiles: _profiles),
          ),
          IconButton(
            icon: const Icon(Icons.people_outline, color: AppColors.ink),
            tooltip: '群成员',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => GroupMembersPage(profiles: _profiles),
              ),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _isLoadingHistory
                ? const Center(child: CircularProgressIndicator())
                : ListView.builder(
                    controller: _scrollController,
                    padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                    itemCount: _messages.length + (_typingName != null ? 1 : 0),
                    itemBuilder: (context, index) {
                      if (index == _messages.length) {
                        return _buildTypingIndicator(_typingName ?? '');
                      }
                      return _buildMessage(index);
                    },
                  ),
          ),
          _buildInputBar(),
        ],
      ),
    );
  }

  Widget _buildMessage(int index) {
    final msg = _messages[index];
    final sender = (msg['sender'] ?? '').toString();
    final text = (msg['text'] ?? '').toString();

    if (sender == 'topic') {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Container(
            constraints: BoxConstraints(
              maxWidth: MediaQuery.of(context).size.width * 0.8,
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: AppColors.pinkSoft,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: AppColors.pinkLine),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  '今日话题',
                  style: TextStyle(
                    fontSize: 11,
                    color: AppColors.pinkDeep,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  text,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: AppColors.ink,
                    fontWeight: FontWeight.w500,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final isUser = sender == 'user';
    final color = _charColor(sender);
    final replyTo = msg['reply_to_text']?.toString();
    final replySender = (msg['reply_to_sender'] ?? '').toString();
    final recalled = msg['recalled'] == true || text == '你撤回了一条消息';
    final reactions = _reactions[index] ?? const <Map<String, String>>[];

    return Column(
      children: [
        if (_shouldShowTime(index))
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              formatTime(msg['time']),
              style: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
            ),
          ),
        if (recalled)
          _systemChip('你撤回了一条消息')
        else if (sender == 'system' || text.startsWith('[拍一拍]'))
          _systemChip(text.replaceFirst('[拍一拍]', ''))
        else if (isUser)
          GestureDetector(
            onLongPress: () => _showMessageMenu(index),
            child: Align(
              alignment: Alignment.centerRight,
              child: Container(
                margin: const EdgeInsets.symmetric(vertical: 4),
                padding: const EdgeInsets.all(12),
                constraints: BoxConstraints(
                  maxWidth: MediaQuery.of(context).size.width * 0.7,
                ),
                decoration: const BoxDecoration(
                  color: AppColors.pinkDeep,
                  borderRadius: BorderRadius.only(
                    topLeft: Radius.circular(AppRadius.md),
                    topRight: Radius.circular(AppRadius.md),
                    bottomLeft: Radius.circular(AppRadius.md),
                    bottomRight: Radius.circular(6),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (replyTo != null)
                      _quoteBlock(replySender, replyTo, onPink: true),
                    _userMessageText(text),
                  ],
                ),
              ),
            ),
          )
        else
          GestureDetector(
            onLongPress: () => _showMessageMenu(index),
            behavior: HitTestBehavior.translucent,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _interactiveAvatar(sender),
                const SizedBox(width: 8),
                Flexible(
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 4),
                    padding: const EdgeInsets.fromLTRB(12, 9, 12, 11),
                    constraints: BoxConstraints(
                      maxWidth: MediaQuery.of(context).size.width * 0.66,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      borderRadius: const BorderRadius.only(
                        topLeft: Radius.circular(AppRadius.md),
                        topRight: Radius.circular(AppRadius.md),
                        bottomLeft: Radius.circular(6),
                        bottomRight: Radius.circular(AppRadius.md),
                      ),
                      boxShadow: AppShadow.chip,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _displayName(sender),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: color,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        if (replyTo != null)
                          _quoteBlock(replySender, replyTo, onPink: false),
                        Text(
                          text,
                          style: const TextStyle(
                            fontSize: 15.5,
                            height: 1.4,
                            color: AppColors.ink,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        if (isUser && reactions.isNotEmpty)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 6, bottom: 4),
              child: Wrap(
                alignment: WrapAlignment.end,
                spacing: 4,
                runSpacing: 4,
                children: [
                  for (final r in reactions)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.white,
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        border: Border.all(color: AppColors.line, width: 0.6),
                      ),
                      child: Text(
                        '${r['emoji'] ?? ''} ${nicknameOf(r['name'] ?? '')}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _systemChip(String text) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Center(
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.of(context).size.width * 0.78,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppColors.line.withValues(alpha: 0.45),
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
          ),
        ),
      ),
    );
  }

  Widget _interactiveAvatar(String name) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _showMemberCard(name),
      onDoubleTap: () => _pat(name),
      child: _avatar(name, size: 36),
    );
  }

  Widget _quoteBlock(String sender, String text, {required bool onPink}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(8, 5, 8, 5),
      decoration: BoxDecoration(
        color: onPink
            ? Colors.white.withValues(alpha: 0.16)
            : AppColors.creamDeep,
        borderRadius: BorderRadius.circular(7),
        border: Border(
          left: BorderSide(
            color: onPink ? Colors.white70 : AppColors.pinkLine,
            width: 2.5,
          ),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            sender,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              color: onPink ? Colors.white : AppColors.pinkDeep,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            text,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: onPink ? Colors.white70 : AppColors.inkSoft,
            ),
          ),
        ],
      ),
    );
  }

  /// 用户气泡里的 @ 名字做一点高亮，一眼能看出点的是谁
  Widget _userMessageText(String text) {
    const style = TextStyle(color: Colors.white, fontSize: 15.5, height: 1.4);

    final tags = <String>{
      for (final name in groupMembers.keys) '@${nicknameOf(name)}',
      for (final name in groupMembers.keys) '@$name',
    }.toList()..sort((a, b) => b.length.compareTo(a.length));

    final pattern = RegExp(tags.map(RegExp.escape).join('|'));
    final spans = <TextSpan>[];
    var cursor = 0;
    for (final match in pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(0),
          style: const TextStyle(
            fontWeight: FontWeight.w700,
            backgroundColor: Color(0x33FFFFFF),
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return Text.rich(TextSpan(children: spans), style: style);
  }

  Widget _avatar(String name, {double size = 36}) {
    final asset = storyCharImages[name];
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: _charColor(name).withValues(alpha: 0.15),
        border: Border.all(color: AppColors.white, width: 1.5),
      ),
      clipBehavior: Clip.antiAlias,
      child: asset == null
          ? Center(
              child: Text(
                name.isNotEmpty ? name[0] : '?',
                style: TextStyle(
                  color: _charColor(name),
                  fontWeight: FontWeight.w600,
                  fontSize: size * 0.38,
                ),
              ),
            )
          : Image.asset(
              asset,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Center(
                child: Text(
                  name.isNotEmpty ? name[0] : '?',
                  style: TextStyle(
                    color: _charColor(name),
                    fontWeight: FontWeight.w600,
                    fontSize: size * 0.38,
                  ),
                ),
              ),
            ),
    );
  }

  // ==================== @ 指定人 ====================

  /// 选一个人 @：被 @ 的人一定回，回完其他人可能顺着上下文加入
  Future<void> _showMentionSheet() async {
    final names = groupMembers.keys.toList()
      ..sort((a, b) {
        final rankA = _statusRank(a);
        final rankB = _statusRank(b);
        if (rankA != rankB) return rankA.compareTo(rankB);
        return a.compareTo(b);
      });

    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (sheetContext) {
        return Container(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(sheetContext).size.height * 0.62,
          ),
          decoration: const BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppRadius.lg),
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 12),
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.line,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '要 @ 谁',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 2),
              const Text(
                '被点到的人一定会回（一次最多 2 个），其他人可能跟着聊',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 18),
                  itemCount: names.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 2),
                  itemBuilder: (context, index) {
                    final name = names[index];
                    final member = groupMembers[name]!;
                    final status = getCharacterStatus(name);
                    final statusText = getCharacterStatusText(name);
                    return InkWell(
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      onTap: () => Navigator.pop(sheetContext, name),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        child: Row(
                          children: [
                            _avatar(name, size: 38),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    member.nickname,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.ink,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    statusText.isEmpty
                                        ? member.tagline
                                        : '${_statusLabel(status)} · $statusText',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: status == 'online'
                                          ? const Color(0xFF57A867)
                                          : AppColors.inkSoft,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const Icon(
                              Icons.alternate_email,
                              size: 17,
                              color: AppColors.pinkDeep,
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
        );
      },
    );

    if (picked == null || !mounted) return;
    _insertMention(picked);
  }

  int _statusRank(String name) {
    final status = getCharacterStatus(name);
    if (status == 'online') return 0;
    if (status == 'busy') return 1;
    return 2;
  }

  String _statusLabel(String status) {
    if (status == 'online') return '在线';
    if (status == 'busy') return '忙碌';
    return '离线';
  }

  /// 把「@昵称 」插到光标处，然后回到输入框
  void _insertMention(String name) {
    final tag = '@${nicknameOf(name)} ';
    final text = _controller.text;
    var start = _controller.selection.start;
    var end = _controller.selection.end;
    if (start < 0 || start > text.length) start = text.length;
    if (end < 0 || end > text.length) end = text.length;
    if (end < start) {
      final tmp = start;
      start = end;
      end = tmp;
    }

    // 光标前已经有空格 / 行首就直接插，别插出双空格
    var insert = tag;
    if (start > 0 && !text[start - 1].trim().isEmpty) {
      insert = ' $tag';
    }

    final newText = text.replaceRange(start, end, insert);
    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + insert.length),
    );
    _inputFocus.requestFocus();
  }

  Widget _buildInputBar() {
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: const BoxDecoration(
        color: AppColors.white,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_quote != null) _buildQuoteBar(),
            Row(
              children: [
                if (PreferencesService.instance.globalBool(PrefKeys.groupTopic))
                  IconButton(
                    onPressed: _isReplying ? null : _showTopicSheet,
                    icon: const Icon(Icons.forum_outlined),
                    color: AppColors.pinkDeep,
                    tooltip: '发话题',
                    visualDensity: VisualDensity.compact,
                  ),
                IconButton(
                  onPressed: _showMentionSheet,
                  icon: const Icon(Icons.alternate_email),
                  color: AppColors.inkSoft,
                  tooltip: '@ 某人',
                  visualDensity: VisualDensity.compact,
                ),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    focusNode: _inputFocus,
                    onSubmitted: (_) => _sendMessage(),
                    textInputAction: TextInputAction.send,
                    decoration: InputDecoration(
                      hintText: '在群里说点什么…',
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      filled: true,
                      fillColor: AppColors.creamDeep,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide.none,
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: BorderSide.none,
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        borderSide: const BorderSide(color: AppColors.pinkLine),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  onTap: _sendMessage,
                  child: Container(
                    width: 42,
                    height: 42,
                    decoration: const BoxDecoration(
                      color: AppColors.pinkDeep,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.arrow_upward,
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
    );
  }

  Widget _buildQuoteBar() {
    final quote = _quote!;
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
      decoration: BoxDecoration(
        color: AppColors.creamDeep,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: const Border(
          left: BorderSide(color: AppColors.pinkLine, width: 2.5),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '回复 ${quote['sender'] ?? ''}',
                  style: const TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.pinkDeep,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  quote['text'] ?? '',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            onPressed: _cancelQuote,
            icon: const Icon(Icons.close, size: 16),
            color: AppColors.inkSoft,
            visualDensity: VisualDensity.compact,
            tooltip: '取消引用',
          ),
        ],
      ),
    );
  }

  Widget _buildTypingIndicator(String name) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          const SizedBox(width: 4),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(AppRadius.md),
              boxShadow: AppShadow.chip,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 10,
                  height: 10,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.8,
                    color: _charColor(name),
                  ),
                ),
                const SizedBox(width: 7),
                Text(
                  '$name 正在输入…',
                  style: const TextStyle(
                    color: AppColors.inkSoft,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
