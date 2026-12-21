import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../global.dart';

/// 世界线：把「群聊」和「私聊」串成同一个世界。
///
/// - 私聊 prompt 注入【群里最近聊过的事】→ 群里说过的事，私聊里有人顺口提起
/// - 群聊 prompt 注入【你和用户私聊里最近说过的话】→ 私聊里说的事，群里有延续
///
/// 摘要缓存 10 分钟，避免每条消息都打一次数据库。
class WorldLineService {
  WorldLineService._();
  static final WorldLineService instance = WorldLineService._();

  static const Duration _cacheTtl = Duration(minutes: 10);

  String _groupDigest = '';
  DateTime? _groupDigestAt;
  final Map<String, _DigestCache> _privateDigests = {};
  String _cacheUid = '';

  /// 退出登录 / 切换账号时清空摘要缓存
  void clearCache() {
    _groupDigest = '';
    _groupDigestAt = null;
    _privateDigests.clear();
    _cacheUid = '';
  }

  void _syncUid() {
    if (_cacheUid == currentUserId) return;
    _groupDigest = '';
    _groupDigestAt = null;
    _privateDigests.clear();
    _cacheUid = currentUserId;
  }

  /// 群聊最近的世界线摘要（给私聊 prompt 用）
  Future<String> groupDigest() async {
    _syncUid();
    final at = _groupDigestAt;
    if (at != null && DateTime.now().difference(at) < _cacheTtl) {
      return _groupDigest;
    }
    if (currentUserId.isEmpty) return '';
    try {
      final since = DateTime.now()
          .subtract(const Duration(hours: 24))
          .toIso8601String();
      final data = await Supabase.instance.client
          .from(chatTable)
          .select()
          .eq('user_id', currentIntUserId)
          .gt('create_time', since)
          .order('create_time', ascending: false)
          .limit(14);

      final lines = <String>[];
      for (final row in data.reversed) {
        final sender = (row['sender'] ?? '').toString();
        if (sender == 'topic' || sender == 'system') continue;
        final text = plainChatText((row['message'] ?? '').toString());
        if (text.isEmpty) continue;
        final who = sender == 'user' ? '用户' : sender;
        lines.add('$who：$text');
      }

      _groupDigest = lines.isEmpty
          ? ''
          : '\n【世界线：Alian家族群里最近24小时的聊天（你也在群里）】\n'
                '${lines.join('\n')}\n'
                '（只在话题自然时顺口提一句或关心一下，不要生硬复述，也不要每次都提。'
                '群里发生过的事你都看在眼里，记得谁和谁关系好。）';
      _groupDigestAt = DateTime.now();
      return _groupDigest;
    } catch (e) {
      debugPrint('世界线-群摘要失败: $e');
      return '';
    }
  }

  /// 某个角色和用户私聊的最近摘要（给群聊 prompt 用）
  Future<String> privateDigest(String characterName) async {
    _syncUid();
    final cached = _privateDigests[characterName];
    if (cached != null && DateTime.now().difference(cached.at) < _cacheTtl) {
      return cached.text;
    }
    if (currentUserId.isEmpty) return '';

    final config = characterConfigs[characterName];
    if (config == null) return '';
    try {
      final since = DateTime.now()
          .subtract(const Duration(hours: 24))
          .toIso8601String();
      final data = await Supabase.instance.client
          .from(config.chatTable)
          .select()
          .eq('user_id', currentUserId)
          .gt('create_time', since)
          .order('create_time', ascending: false)
          .limit(6);

      final lines = <String>[];
      for (final row in data.reversed) {
        final sender = (row['sender'] ?? '').toString();
        final text = plainChatText((row['message'] ?? '').toString());
        if (text.isEmpty) continue;
        final who = sender == 'user' ? '用户' : '你';
        lines.add('$who：$text');
      }

      final text = lines.isEmpty
          ? ''
          : '\n【世界线：你和用户私聊里最近说过的话（只有你知道）】\n'
                '${lines.join('\n')}\n'
                '（在群里可以自然地关心一句或带一嘴，但别把私聊细节全抖出来，'
                '也不要说「昨晚私聊」这种话，别人不知道你们私下聊过。）';
      _privateDigests[characterName] = _DigestCache(text, DateTime.now());
      return text;
    } catch (e) {
      debugPrint('世界线-私聊摘要($characterName)失败: $e');
      return '';
    }
  }
}

class _DigestCache {
  final String text;
  final DateTime at;
  _DigestCache(this.text, this.at);
}

/// 把消息协议剥成「人话」，供世界线摘要使用
String plainChatText(String raw) {
  var text = raw.trim();
  if (text.isEmpty) return '';

  final quote = RegExp(r'^【回复(.+?)的消息】[^\n]*\n([\s\S]*)$').firstMatch(text);
  if (quote != null) text = (quote.group(2) ?? '').trim();

  if (text.startsWith('[图片:')) return '[发了张照片]';
  if (text.startsWith('[语音:')) {
    final inner = text.substring(
      4,
      text.endsWith(']') ? text.length - 1 : text.length,
    );
    final parts = inner.split('|');
    final spoken = parts.length > 2 ? parts[2].trim() : '';
    return spoken.isEmpty ? '[发了条语音]' : '[语音] $spoken';
  }
  if (text.startsWith('[转账:')) return '[转了一笔钱]';
  if (text.startsWith('[礼物:')) {
    final inner = text.substring(
      4,
      text.endsWith(']') ? text.length - 1 : text.length,
    );
    final gift = inner.split('|').first.trim();
    return gift.isEmpty ? '[送了礼物]' : '[送了礼物：$gift]';
  }
  if (text.startsWith('[通话:')) return '[通了个电话]';
  if (text.startsWith('[拍一拍]')) {
    text = text.replaceFirst('[拍一拍]', '').trim();
  }

  text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (text.length > 36) text = '${text.substring(0, 36)}…';
  return text;
}
