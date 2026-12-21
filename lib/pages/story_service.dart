import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../global.dart';
import '../config/story_config.dart';

// ==================== 剧情进度（本地保存） ====================
const String _storyProgressKeyBase = 'story_progress'; // 已解锁到第几章（默认1）
const String _storyCompletedKeyBase = 'story_completed'; // 已完成（已生成过经历）的章节列表
const String _storySyncMarkKeyBase = 'story_sync_mark'; // 最后同步时间戳(毫秒)

// 剧情进度按账号隔离，避免切号后把 A 的进度同步到 B
String get _storyProgressKey => '${_storyProgressKeyBase}_$currentUserId';
String get _storyCompletedKey => '${_storyCompletedKeyBase}_$currentUserId';
String get _storySyncMarkKey => '${_storySyncMarkKeyBase}_$currentUserId';

/// 读取剧情进度：返回已解锁的最大章节号
Future<int> loadStoryProgress() async {
  final prefs = await SharedPreferences.getInstance();
  return prefs.getInt(_storyProgressKey) ?? 1;
}

/// 读取已完成（已生成过经历）的章节号集合
Future<Set<String>> loadCompletedChapters() async {
  final prefs = await SharedPreferences.getInstance();
  return (prefs.getStringList(_storyCompletedKey) ?? []).toSet();
}

/// 启动/进入剧情页时：把本地进度与云端双向同步（时间戳新者胜）
Future<void> syncStoryProgress() async {
  try {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    final cloud = await Supabase.instance.client
        .from(storySync)
        .select('progress, completed, updated_at')
        .eq('user_id', uid)
        .maybeSingle();

    final prefs = await SharedPreferences.getInstance();
    final localMark = prefs.getDouble(_storySyncMarkKey) ?? 0;

    if (cloud == null) {
      // 云端还没有 → 本地推上去
      await _pushStoryToCloud();
      return;
    }

    final cloudTime =
        DateTime.tryParse(
          cloud['updated_at'].toString(),
        )?.millisecondsSinceEpoch ??
        0;

    if (cloudTime > localMark) {
      // 云端更新 → 覆盖本地
      final progress = (cloud['progress'] as num?)?.toInt() ?? 1;
      final completedRaw = cloud['completed']?.toString() ?? '[]';
      final List<String> completed = [];
      try {
        completed.addAll((json.decode(completedRaw) as List).cast<String>());
      } catch (_) {}
      await prefs.setInt(_storyProgressKey, progress);
      await prefs.setStringList(_storyCompletedKey, completed);
      await prefs.setDouble(_storySyncMarkKey, cloudTime.toDouble());
      debugPrint('主线剧情：已从云端同步进度(第$progress章, 完成${completed.length}章)');
    } else if (localMark > cloudTime) {
      // 本地更新 → 推上云端
      await _pushStoryToCloud();
    }
  } catch (e) {
    debugPrint('主线剧情云同步失败(读): $e');
  }
}

/// 把本地剧情进度整体推到云端（last-write-wins）
Future<void> _pushStoryToCloud() async {
  try {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final progress = prefs.getInt(_storyProgressKey) ?? 1;
    final completed = prefs.getStringList(_storyCompletedKey) ?? [];
    await Supabase.instance.client.from(storySync).upsert({
      'user_id': uid,
      'progress': progress,
      'completed': json.encode(completed),
      'updated_at': DateTime.now().toIso8601String(),
    });
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    await prefs.setDouble(_storySyncMarkKey, nowMs.toDouble());
  } catch (e) {
    debugPrint('主线剧情云同步失败(写): $e');
  }
}

/// 首次通关：解锁下一章 + 为出场角色生成经历 + 主动发一条聊天消息
Future<void> completeChapter(StoryChapter chapter) async {
  final prefs = await SharedPreferences.getInstance();

  // 只允许触发一次（重看不再重复生成）
  final done = (prefs.getStringList(_storyCompletedKey) ?? []).toSet();
  if (done.contains(chapter.id.toString())) return;
  done.add(chapter.id.toString());
  await prefs.setStringList(_storyCompletedKey, done.toList());

  // 解锁下一章
  final progress = prefs.getInt(_storyProgressKey) ?? 1;
  if (chapter.id >= progress) {
    await prefs.setInt(_storyProgressKey, chapter.id + 1);
  }

  // 本地进度变化后立即同步到云端
  unawaited(_pushStoryToCloud());

  // 为每个出场角色生成经历
  if (chapter.uniqueCharacters.isEmpty) return;
  for (final name in chapter.uniqueCharacters) {
    await _generateExperienceForChar(name, chapter);
  }
  debugPrint(
    '主线剧情 第${chapter.id}章完成，已为 ${chapter.uniqueCharacters.join('、')} 更新经历',
  );
}

Future<void> _generateExperienceForChar(
  String name,
  StoryChapter chapter,
) async {
  final config = getConfigByName(name);
  if (config == null) return;

  final character = await getCharacter(name);
  final sentence = await _askSoulSentence(config, character, chapter);

  try {
    // 1. 存入经历表（带账号；线上表还没加列时退回旧格式）
    final payload = <String, dynamic>{
      'character_id': config.dbCharId,
      'chapter_id': chapter.id,
      'scene_note': chapter.sceneNote,
      'text': sentence,
      'create_time': DateTime.now().toIso8601String(),
    };
    try {
      await Supabase.instance.client.from(characterExperiences).insert({
        ...payload,
        'user_id': currentUserId,
      });
    } catch (_) {
      await Supabase.instance.client.from(characterExperiences).insert(payload);
    }

    // 2. 主动发一条聊天消息（与该经历同一句话）
    await Supabase.instance.client.from(config.chatTable).insert({
      'sender': 'ai',
      'message': sentence,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });

    onCharacterReplied(name);
    globalDelayedReplyChar.value = name;
    globalDelayedReplyTick.value++;
  } catch (e) {
    debugPrint('经历写入失败($name): $e');
  }
}

/// 以角色第一人称视角生成一句话经历/主动消息
Future<String> _askSoulSentence(
  CharacterConfig config,
  Character? character,
  StoryChapter chapter,
) async {
  // 剧情摘要（取最后若干句，足够了解这一幕就够了）
  final lastLines = chapter.lines.length > 12
      ? chapter.lines.sublist(chapter.lines.length - 12)
      : chapter.lines;
  final summary = lastLines
      .map((l) => '${l.speaker ?? '旁白'}：${l.text}')
      .join('\n');

  final base = character?.baseSetting ?? config.name;
  final dialogue = character?.dialogueSetting ?? '';
  final events = character?.events ?? '';
  final self = character?.selfSetting ?? '';

  final prompt =
      """你是${config.name}，${config.gender}。
【人物设定】：$base
【对话设定】：$dialogue
【共同经历】：$events
【用户设定】：$self

你刚刚和小熳一起经历了这样的剧情（章节「${chapter.title}」，节点：${chapter.sceneNote}）：
$summary

现在，请你以${config.name}的第一人称视角，在心里写下一句关于这次经历的感想。
要求：一句话，不超过30字，不要复述台词，要像你自己内心自然浮现的话，符合你的人设和语气。
只输出这一句话，不要加引号。""";

  try {
    final res = await callOpenRouter(
      messages: [
        {'role': 'system', 'content': prompt},
        {'role': 'user', 'content': '写下这句感想。'},
      ],
      maxRetries: 2,
    );
    if (res.statusCode != 200) return _fallbackSentence(chapter);
    if (res.body.trim().isEmpty) return _fallbackSentence(chapter);
    final data = json.decode(res.body);
    final reply = extractReply(data, '');
    if (reply.isEmpty) return _fallbackSentence(chapter);
    return reply;
  } catch (_) {
    return _fallbackSentence(chapter);
  }
}

String _fallbackSentence(StoryChapter chapter) {
  return '和小熳一起经历的这段时光（${chapter.sceneNote}），我会一直记得。';
}
