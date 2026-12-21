import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../global.dart';
import 'preferences_service.dart';

/// 通知栏直接回复：不打开 App，回一句就进聊天。
///
/// App 活着时走 [submit] 立即入库；
/// App 被杀掉时系统会起一个后台 isolate，只能先把文字存盘，下次进来由 [flush] 补发。
class DirectReplyService {
  DirectReplyService._();
  static final DirectReplyService instance = DirectReplyService._();

  static const String _prefPending = 'direct_reply_pending';
  static const int _maxPending = 20;

  bool _flushing = false;

  bool get supported => !kIsWeb && Platform.isAndroid;

  /// 主 isolate：通知里的「回复」按钮
  Future<bool> submit({required String payload, required String text}) async {
    if (!supported) return false;
    if (!PreferencesService.instance.globalBool(PrefKeys.sysQuickReply)) {
      return false;
    }
    final cleaned = text.trim();
    if (cleaned.isEmpty) return false;

    final parsed = _parsePayload(payload);
    if (parsed == null) return false;
    return _deliver(parsed.$1, parsed.$2, cleaned, DateTime.now());
  }

  /// 后台 isolate 只写盘（不改数据库，也不调插件以外的能力）
  static Future<void> storePending({
    required String payload,
    required String text,
  }) async {
    final cleaned = text.trim();
    if (cleaned.isEmpty || payload.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _decodeList(prefs.getString(_prefPending));
      list.add({
        'payload': payload,
        'text': cleaned,
        'at': DateTime.now().millisecondsSinceEpoch,
      });
      while (list.length > _maxPending) {
        list.removeAt(0);
      }
      await prefs.setString(_prefPending, jsonEncode(list));
    } catch (e) {
      debugPrint('暂存通知回复失败: $e');
    }
  }

  /// 启动 / 回前台：把后台 isolate 存下的回复补发掉
  Future<void> flush() async {
    if (!supported || _flushing) return;
    _flushing = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefPending);
      if (raw == null || raw.isEmpty) return;
      final list = _decodeList(raw);
      if (list.isEmpty) return;

      final failed = <Map<String, dynamic>>[];
      for (final item in list) {
        final payload = (item['payload'] ?? '').toString();
        final text = (item['text'] ?? '').toString();
        final at = DateTime.fromMillisecondsSinceEpoch(
          (item['at'] as num?)?.toInt() ??
              DateTime.now().millisecondsSinceEpoch,
        );
        final parsed = _parsePayload(payload);
        var ok = false;
        if (parsed != null) {
          ok = await _deliver(parsed.$1, parsed.$2, text, at);
        }
        // 网络没通就留着下次再试，最多留 20 条
        if (!ok && parsed != null) failed.add(item);
      }

      if (failed.isEmpty) {
        await prefs.remove(_prefPending);
      } else {
        await prefs.setString(_prefPending, jsonEncode(failed));
      }
    } catch (e) {
      debugPrint('补发通知回复失败: $e');
    } finally {
      _flushing = false;
    }
  }

  /// payload = `角色|聊天表|正文`
  (String, String)? _parsePayload(String payload) {
    final parts = payload.split('|');
    if (parts.isEmpty || parts.first.isEmpty) return null;
    final char = parts.first;
    final cfg = characterConfigs[char];
    if (cfg == null) return null;
    final table = parts.length > 1 && parts[1].isNotEmpty
        ? parts[1]
        : cfg.chatTable;
    return (char, table);
  }

  Future<bool> _deliver(
    String char,
    String table,
    String text,
    DateTime at,
  ) async {
    try {
      if (currentUserId.isEmpty) return false;
      await Supabase.instance.client.from(table).insert({
        'sender': 'user',
        'message': text,
        'create_time': at.toIso8601String(),
        'user_id': currentUserId,
      });
      // 角色怎么回交给已有的延迟回复队列，和 App 内发消息同一套逻辑
      await scheduleDelayedReply(
        char,
        text,
        delay: const Duration(seconds: 2),
        sentAt: at,
      );
      notifyDataChanged('chat');
      return true;
    } catch (e) {
      debugPrint('通知回复发送失败($char): $e');
      return false;
    }
  }

  static List<Map<String, dynamic>> _decodeList(String? raw) {
    if (raw == null || raw.isEmpty) return [];
    try {
      final data = json.decode(raw);
      if (data is List) {
        return data
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
      }
    } catch (_) {}
    return [];
  }
}
