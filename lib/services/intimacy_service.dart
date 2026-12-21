import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/constants.dart';

/// 亲密度（命定值）按账号 + 角色隔离。
///
/// 以前 `fate_value` 存在 `character_settings` 里，只按 `character_id` 更新，
/// 所有账号共用同一份亲密度。现在改成：
/// - 云端：`user_settings`（user_id 是 TEXT，存账号 UUID），key = `fate_value_<charId>`
/// - 本机：`fate_value_<uid>_<charId>`
/// - 首次读取时把旧的全局值迁移一次，之后不再读 `character_settings.fate_value`
class IntimacyService {
  IntimacyService._();
  static final IntimacyService instance = IntimacyService._();

  final Map<int, Future<void>> _pending = {};

  String _localKey(int charId) => 'fate_value_${currentUserId}_$charId';
  String _cloudKey(int charId) => 'fate_value_$charId';
  String _migratedKey(int charId) => 'fate_migrated_${currentUserId}_$charId';

  Future<int> load(int charId) async {
    final uid = currentUserId;
    if (uid.isEmpty) return 0;
    final prefs = await SharedPreferences.getInstance();
    final local = prefs.getInt(_localKey(charId));
    if (local != null) return local;

    var value = 0;
    // 1) 云端（换设备也能同步）
    try {
      final row = await Supabase.instance.client
          .from('user_settings')
          .select('setting_value')
          .eq('user_id', uid)
          .eq('setting_key', _cloudKey(charId))
          .limit(1)
          .maybeSingle();
      final raw = row?['setting_value']?.toString();
      if (raw != null) value = int.tryParse(raw) ?? 0;
    } catch (e) {
      debugPrint('读取亲密度失败($charId): $e');
    }

    // 2) 旧数据迁移：只在当前账号没迁移过时读一次全局 fate_value
    if (value == 0 && !(prefs.getBool(_migratedKey(charId)) ?? false)) {
      try {
        final legacy = await Supabase.instance.client
            .from(settingTable)
            .select('fate_value')
            .eq('character_id', charId)
            .limit(1)
            .maybeSingle();
        final old = (legacy?['fate_value'] as num?)?.toInt() ?? 0;
        if (old > 0) {
          value = old;
          await _writeCloud(uid, charId, value);
          // 旧值只有一份、无法区分账号：迁移后清零，
          // 否则下一个登录的账号会再"继承"一次同一份亲密度。
          try {
            await Supabase.instance.client
                .from(settingTable)
                .update({'fate_value': 0})
                .eq('character_id', charId)
                .eq('fate_value', old);
          } catch (e) {
            debugPrint('清零旧亲密度失败($charId): $e');
          }
        }
      } catch (e) {
        debugPrint('迁移旧亲密度失败($charId): $e');
      }
      await prefs.setBool(_migratedKey(charId), true);
    }

    await prefs.setInt(_localKey(charId), value);
    return value;
  }

  /// 增加/减少亲密度，返回最新值。同一角色的多次调用会串行执行。
  Future<int> add(int charId, int delta) async {
    final uid = currentUserId;
    if (uid.isEmpty) return 0;
    final previous = _pending[charId] ?? Future<void>.value();
    final task = previous.then((_) async {
      final current = await load(charId);
      final next = current + delta;
      final safe = next < 0 ? 0 : next;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_localKey(charId), safe);
      await _writeCloud(uid, charId, safe);
      return safe;
    });
    final chained = task.then((_) {}, onError: (_) {});
    _pending[charId] = chained;
    try {
      return await task;
    } finally {
      if (identical(_pending[charId], chained)) {
        _pending.remove(charId);
      }
    }
  }

  Future<void> _writeCloud(String uid, int charId, int value) async {
    try {
      await Supabase.instance.client.from('user_settings').upsert({
        'user_id': uid,
        'setting_key': _cloudKey(charId),
        'setting_value': value.toString(),
        'value_type': 'int',
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'user_id,setting_key');
    } catch (e) {
      debugPrint('保存亲密度失败($charId): $e');
    }
  }

  /// 退出登录时清掉本机缓存（云端仍在，下次登录可恢复）
  Future<void> clearLocalCache() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (key.startsWith('fate_value_') || key.startsWith('fate_migrated_')) {
        await prefs.remove(key);
      }
    }
    _pending.clear();
  }
}
