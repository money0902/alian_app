import 'dart:convert';
import 'dart:math';

import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 语音来电：台词生成、通话记录、低频来电判断
class VoiceCallService {
  static final VoiceCallService instance = VoiceCallService._();
  VoiceCallService._();

  final Random _random = Random();

  /// 正在通话中（避免同时弹两个来电）
  static bool inCall = false;

  /// 上次掷骰子的时间（节流用）
  DateTime? _lastAttempt;

  static const List<String> _fallbackScript = [
    '喂？在忙吗。',
    '没什么事，就是突然想听听你的声音。',
    '你今天……还好吗？',
    '嗯，那就好。那我先挂了，早点睡。',
  ];

  /// 生成 3~5 句通话台词
  Future<List<String>> generateScript(
    String charName, {
    bool outgoing = true,
  }) async {
    final profile = await getCharacter(charName);
    final base = (profile?.baseSetting ?? '').trim();
    final dialogue = (profile?.dialogueSetting ?? '').trim();

    try {
      final res = await callZhipu(
        messages: [
          {
            'role': 'system',
            'content':
                '''
你是$charName。
你的人设：${base.isEmpty ? '一个真诚、话不多的人。' : base}
你的说话风格：${dialogue.isEmpty ? '口语化，像真的在打电话。' : dialogue}

现在${outgoing ? '用户给你打了一通电话，你接起来' : '你主动给用户打了一通电话，对方接起来了'}。
请写 4 句你会在电话里说的话：
1. 第一句是接通后的第一句，要自然，别像客服
2. 中间可以有停顿、犹豫、追问
3. 每句不超过 30 个字
4. 不要写旁白、不要写动作、不要加引号、不要加"（笑）"这类提示
只输出 JSON 字符串数组，例如 ["喂？","怎么突然打电话。"]
''',
          },
          {'role': 'user', 'content': '（接通了）'},
        ],
      ).timeout(const Duration(seconds: 25));

      final lines = _parseLines(res.body);
      if (lines.isNotEmpty) return lines.take(5).toList();
    } catch (e) {
      debugPrint('通话台词生成失败: $e');
    }

    return List<String>.from(_fallbackScript);
  }

  /// 用户在通话里说了一句，生成角色的下一句
  Future<String> generateReply(String charName, List<String> transcript) async {
    final profile = await getCharacter(charName);
    final base = (profile?.baseSetting ?? '').trim();

    try {
      final history = transcript.map((line) => line).join('\n');
      final res = await callZhipu(
        messages: [
          {
            'role': 'system',
            'content':
                '''
你是$charName，正在和用户打电话。
你的人设：${base.isEmpty ? '一个真诚的人。' : base}
下面是这通电话到目前为止的内容（"我"是用户，"你"是电话里的对方）：
$history

请接着说你的一句回应，不超过 30 字，像真的在电话里说话。
不要旁白、不要动作描写、不要引号，只输出这一句话本身。
''',
          },
          {'role': 'user', 'content': '（等你说）'},
        ],
      ).timeout(const Duration(seconds: 20));

      final content = _extractContent(res.body).trim();
      if (content.isNotEmpty) {
        return content.replaceAll(RegExp(r'^["“]|["”]$'), '').trim();
      }
    } catch (e) {
      debugPrint('通话回复生成失败: $e');
    }
    return '嗯，我听着呢。';
  }

  /// 挂断后把通话记录写进聊天：`[通话:秒数|out]`
  Future<void> recordCall({
    required String charName,
    required int seconds,
    required bool outgoing,
  }) async {
    if (seconds < 1) return;
    final config = characterConfigs[charName];
    if (config == null || currentUserId.isEmpty) return;

    try {
      await Supabase.instance.client.from(config.chatTable).insert({
        'sender': outgoing ? 'user' : 'ai',
        'message': '[通话:$seconds|${outgoing ? "out" : "in"}]',
        'create_time': DateTime.now().toIso8601String(),
        'user_id': currentUserId,
      });
      notifyDataChanged('chat');
    } catch (e) {
      debugPrint('通话记录写入失败: $e');
    }
  }

  /// 聊天列表可见时调用：大概每天最多一通，白天到深夜
  Future<String?> pickIncomingCall() async {
    if (currentUserId.isEmpty) return null;
    if (inCall) return null;

    final now = DateTime.now();
    if (now.hour < 9 || now.hour >= 23) return null;

    // 10 分钟内最多掷一次骰子，避免一直在列表页就天天秒接来电
    if (_lastAttempt != null &&
        now.difference(_lastAttempt!) < const Duration(minutes: 10)) {
      return null;
    }
    _lastAttempt = now;

    final prefs = await SharedPreferences.getInstance();
    final today = todayLocalKey();
    final incomingKey = 'voice_call_incoming_date_${currentUserId}';
    if (prefs.getString(incomingKey) == today) return null;

    if (_random.nextDouble() > 0.3) return null;

    final online = characterConfigs.keys
        .where((name) => getCharacterStatus(name) == 'online')
        // 偏好设置：关掉「主动来电」的角色不参与抽选
        .where((name) {
          final id = characterConfigs[name]?.dbCharId;
          return id == null ||
              PreferencesService.instance.boolFor(id, PrefKeys.incomingCall);
        })
        .toList();
    if (online.isEmpty) return null;

    final name = online[_random.nextInt(online.length)];
    await prefs.setString(incomingKey, today);
    return name;
  }

  String _extractContent(String body) {
    try {
      final data = json.decode(body);
      final choices = data['choices'];
      if (choices is List && choices.isNotEmpty) {
        return (choices[0]['message']?['content'] ?? '').toString();
      }
    } catch (_) {}
    return body;
  }

  List<String> _parseLines(String body) {
    final content = _extractContent(body);
    final text = content.trim();
    final start = text.indexOf('[');
    final end = text.lastIndexOf(']');
    if (start != -1 && end > start) {
      try {
        final list = json.decode(text.substring(start, end + 1));
        if (list is List) {
          return list
              .map(
                (e) =>
                    e.toString().replaceAll(RegExp(r'^["“]|["”]$'), '').trim(),
              )
              .where((e) => e.isNotEmpty && e.length <= 80)
              .toList();
        }
      } catch (_) {}
    }
    return text
        .split('\n')
        .map((e) => e.replaceFirst(RegExp(r'^[\-•\*\d\.\)\s]+'), '').trim())
        .map((e) => e.replaceAll(RegExp(r'^["“]|["”]$'), '').trim())
        .where((e) => e.isNotEmpty && !e.startsWith('```') && e.length <= 80)
        .toList();
  }
}
