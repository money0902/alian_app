import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../global.dart';

/// 记忆 2.0
///
/// 旧版是用正则抓「我叫 / 我喜欢」，只能记硬事实，还经常记成「喜好：你了」。
/// 现在改成让模型每聊一会儿提炼一次，分五类：
///
/// - 事实：名字、生日、城市、工作、身体情况
/// - 偏好：喜欢 / 讨厌 / 习惯
/// - 承诺：约好的事、时间点
/// - 雷区：明确不喜欢被怎样对待
/// - 在忙：最近在忙 / 担心的事（短期状态）
///
/// 数据库仍然用 character_memories，key 存「类别·主语」，不用改表。
const List<String> memoryCategories = ['事实', '偏好', '承诺', '雷区', '在忙'];

class MemoryItem {
  const MemoryItem({
    required this.id,
    required this.category,
    required this.subject,
    required this.value,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String category;
  final String subject;
  final String value;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  DateTime? get time => updatedAt ?? createdAt;

  String get label => category.isEmpty ? subject : '$category·$subject';
}

class MemoryService {
  MemoryService._();
  static final MemoryService instance = MemoryService._();

  final Map<int, List<MemoryItem>> _cache = {};
  final Map<int, DateTime> _lastExtractAt = {};
  String _cacheUid = '';

  /// 退出登录 / 切换账号时清空，避免把上一个账号的记忆喂给新账号
  void clearCache() {
    _cache.clear();
    _lastExtractAt.clear();
    _cacheUid = '';
  }

  /// 读取某个角色的全部记忆（带缓存）
  Future<List<MemoryItem>> load(int characterId, {bool force = false}) async {
    final uid = currentUserId;
    if (_cacheUid != uid) {
      _cache.clear();
      _cacheUid = uid;
    }
    if (!force && _cache.containsKey(characterId)) {
      return _cache[characterId]!;
    }

    final items = <MemoryItem>[];
    try {
      if (uid.isNotEmpty) {
        final mine = await Supabase.instance.client
            .from(characterMemoryTable)
            .select()
            .eq('character_id', characterId)
            .eq('user_id', uid)
            .order('updated_at', ascending: false);
        items.addAll(mine.map(_fromRow));
      }
      // 老数据没有 user_id
      final legacy = await Supabase.instance.client
          .from(characterMemoryTable)
          .select()
          .eq('character_id', characterId)
          .filter('user_id', 'is', 'null')
          .order('updated_at', ascending: false);
      for (final row in legacy) {
        final item = _fromRow(row);
        if (items.any((m) => m.label == item.label)) continue;
        items.add(item);
      }
    } catch (e) {
      debugPrint('记忆读取失败: $e');
    }

    final cleaned = items.where((m) => !_isJunk(m.value)).toList();
    _cache[characterId] = cleaned;
    return cleaned;
  }

  /// 按当前这句话的相关度召回，最多 [limit] 条
  ///
  /// 承诺 / 雷区权重最高，其次是在忙和事实；关键词命中会再加分。
  List<MemoryItem> recall(int characterId, String query, {int limit = 7}) {
    final items = _cache[characterId] ?? const <MemoryItem>[];
    if (items.isEmpty) return const [];

    final grams = _grams(query);
    final scored = items.map((m) {
      var score = switch (m.category) {
        '承诺' => 3.2,
        '雷区' => 3.0,
        '在忙' => 2.0,
        '事实' => 1.8,
        '偏好' => 1.4,
        _ => 1.0,
      };

      final hay = '${m.subject}${m.value}';
      for (final g in grams) {
        if (hay.contains(g)) score += 1.4;
      }

      final at = m.time;
      if (at != null) {
        final days = DateTime.now().difference(at).inDays;
        if (days <= 1) {
          score += 1.2;
        } else if (days <= 7) {
          score += 0.8;
        } else if (days <= 30) {
          score += 0.4;
        }
      }
      return MapEntry(m, score);
    }).toList()..sort((a, b) => b.value.compareTo(a.value));

    final picked = <MemoryItem>[];
    for (final e in scored) {
      if (picked.length >= limit) break;
      // 既不相关、也不是重要类别的，宁可不塞
      if (e.value < 1.2 && picked.isNotEmpty) continue;
      picked.add(e.key);
    }
    return picked;
  }

  /// 从一轮对话里提炼记忆（异步、节流，失败静默）
  Future<void> extractAndSave({
    required int characterId,
    required String characterName,
    required String userText,
    required String aiReply,
  }) async {
    final text = userText.trim();
    if (text.length < 4) return;

    // 同一角色 90 秒内只提炼一次，别把每条消息都拿去烧 token
    final now = DateTime.now();
    final last = _lastExtractAt[characterId];
    if (last != null && now.difference(last).inSeconds < 90) return;
    _lastExtractAt[characterId] = now;

    try {
      final res = await callZhipu(
        messages: [
          {
            'role': 'system',
            'content':
                '你是记忆整理器。从下面这段对话里，找出「值得长期记住的、关于用户的事」。\n'
                '只记这五类：\n'
                '- 事实：名字、生日、年龄、城市、工作/学校、家人、身体情况\n'
                '- 偏好：喜欢/讨厌的东西、口味、习惯\n'
                '- 承诺：约好要做的事、时间点（比如「周三面试」「下周一起看电影」）\n'
                '- 雷区：明确不喜欢被怎样对待、介意的事\n'
                '- 在忙：最近在忙/在担心的事（会过期的短期状态）\n'
                '不要记：寒暄、气话、跟你自己有关的事、一次性的闲聊、猜测。\n'
                '只输出 JSON 数组，最多 3 条，不要解释：\n'
                '[{"category":"事实","subject":"生日","value":"10月12日"}]\n'
                '没有值得记的就输出 []。',
          },
          {'role': 'user', 'content': '用户说：$text\n你的回复：$aiReply'},
        ],
      ).timeout(const Duration(seconds: 20));

      if (res.statusCode != 200) return;
      final content = extractReply(jsonDecode(res.body));
      final list = _parseArray(content);
      if (list.isEmpty) return;

      for (final raw in list.take(3)) {
        if (raw is! Map) continue;
        final category = (raw['category'] ?? '').toString().trim();
        final subject = (raw['subject'] ?? '').toString().trim();
        final value = (raw['value'] ?? '').toString().trim();
        if (!memoryCategories.contains(category)) continue;
        if (subject.isEmpty || subject.length > 12) continue;
        if (value.isEmpty || value.length > 60) continue;
        if (_isJunk(value)) continue;
        await _upsert(characterId, '$category·$subject', value);
      }

      await load(characterId, force: true);
    } catch (e) {
      debugPrint('记忆提炼失败($characterName): $e');
    }
  }

  Future<void> updateValue(int characterId, String id, String value) async {
    final v = value.trim();
    if (v.isEmpty) return;
    await Supabase.instance.client
        .from(characterMemoryTable)
        .update({'value': v, 'updated_at': DateTime.now().toIso8601String()})
        .eq('id', id);
    await load(characterId, force: true);
  }

  /// 外部写入一条记忆（成就、纪念日等），走和自动提炼同一套 upsert。
  Future<void> remember(
    int characterId,
    String key,
    String value, {
    int maxLength = 60,
  }) async {
    final k = key.trim();
    var v = value.trim();
    if (k.isEmpty || v.isEmpty) return;
    if (v.length > maxLength) v = v.substring(0, maxLength);
    try {
      await _upsert(characterId, k, v);
      await load(characterId, force: true);
    } catch (e) {
      debugPrint('写入记忆失败($key): $e');
    }
  }

  Future<void> remove(int characterId, String id) async {
    await Supabase.instance.client
        .from(characterMemoryTable)
        .delete()
        .eq('id', id);
    await load(characterId, force: true);
  }

  Future<void> _upsert(int characterId, String key, String value) async {
    final uid = currentUserId;
    final existing = await Supabase.instance.client
        .from(characterMemoryTable)
        .select('id')
        .eq('character_id', characterId)
        .eq('user_id', uid)
        .eq('key', key)
        .maybeSingle();

    if (existing != null) {
      await Supabase.instance.client
          .from(characterMemoryTable)
          .update({
            'value': value,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', existing['id']);
    } else {
      await Supabase.instance.client.from(characterMemoryTable).insert({
        'character_id': characterId,
        'user_id': uid,
        'key': key,
        'value': value,
        'created_at': DateTime.now().toIso8601String(),
      });
    }
  }

  MemoryItem _fromRow(Map<String, dynamic> row) {
    final key = (row['key'] ?? '').toString().trim();
    var category = '';
    var subject = key;
    for (final c in memoryCategories) {
      if (key.startsWith('$c·')) {
        category = c;
        subject = key.substring(c.length + 1);
        break;
      }
    }
    return MemoryItem(
      id: (row['id'] ?? '').toString(),
      category: category,
      subject: subject,
      value: (row['value'] ?? '').toString().trim(),
      createdAt: DateTime.tryParse((row['created_at'] ?? '').toString()),
      updatedAt: DateTime.tryParse((row['updated_at'] ?? '').toString()),
    );
  }

  /// 「你了」「我了不？」这种旧正则抓出来的碎片，别喂给模型
  bool _isJunk(String value) {
    final v = value.trim();
    if (v.isEmpty) return true;
    return RegExp(r'^[你我他她它们的了是不在有没？?！!，,。.…~～\s]+$').hasMatch(v);
  }

  /// 取模型返回里的 JSON 数组
  List<dynamic> _parseArray(String content) {
    final start = content.indexOf('[');
    final end = content.lastIndexOf(']');
    if (start < 0 || end <= start) return const [];
    try {
      final decoded = jsonDecode(content.substring(start, end + 1));
      return decoded is List ? decoded : const [];
    } catch (_) {
      return const [];
    }
  }

  /// 中文按 2 字滑窗切词，英文/数字按整词
  Set<String> _grams(String text) {
    final grams = <String>{};
    if (text.trim().isEmpty) return grams;
    for (final part in text.split(RegExp(r'[^\u4e00-\u9fa5A-Za-z0-9]+'))) {
      if (part.isEmpty) continue;
      if (part.length <= 3) {
        grams.add(part);
        continue;
      }
      for (var i = 0; i + 2 <= part.length; i++) {
        grams.add(part.substring(i, i + 2));
      }
    }
    return grams;
  }
}
