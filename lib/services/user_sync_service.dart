import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/constants.dart';
import 'cloud_media_service.dart';

/// 账号级数据同步。
///
/// 以前这些东西只存在本机：头像、聊天背景、角色音色、长安同伴、宠物问答、
/// 已读状态。现在统一写一份到 Supabase 的 user_settings 表，
/// 登录 / 启动时再拉回来，电脑和手机就能看到同一份。
///
/// 表没建的时候不会报错崩溃，只是退回「仅本机」。
class UserSyncService {
  UserSyncService._();

  static final UserSyncService instance = UserSyncService._();

  static const String settingsTable = 'user_settings';

  /// 需要随账号清理的本机 key 前缀（换账号登录时用）
  static const List<String> _accountKeyPrefixes = [
    'chat_bg_',
    'voice_',
    'last_read_',
    'pet_qa_',
    'char_prefs_',
    'claimed_transfer_',
    'challenge_claimed_',
    'widget_',
  ];
  static const List<String> _accountKeys = [
    'changan_companion',
    'story_progress',
    'story_completed',
    'story_sync_mark',
    'global_prefs',
  ];

  // ==================== 启动同步 ====================

  Future<void> startupSync() async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    await refreshProfile();
    await pullSettings();
    await migrateLocalAvatar();
  }

  // ==================== 用户资料 / 头像 ====================

  Future<Map<String, dynamic>?> fetchProfile() async {
    final uid = currentUserId;
    if (uid.isEmpty) return null;
    try {
      final row = await Supabase.instance.client
          .from(tableusers)
          .select()
          .eq('id', uid)
          .maybeSingle();
      if (row == null) return null;
      // 本地缓存永远不落密码
      return Map<String, dynamic>.from(row)..remove('password');
    } catch (e) {
      debugPrint('读取云端用户资料失败: $e');
      return null;
    }
  }

  /// 用云端资料覆盖本地缓存（昵称 / 头像 / 生日等）
  Future<Map<String, dynamic>?> refreshProfile() async {
    final row = await fetchProfile();
    if (row == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final localStr = prefs.getString('currentUser');
      final merged = <String, dynamic>{};
      if (localStr != null) {
        try {
          merged.addAll(Map<String, dynamic>.from(json.decode(localStr)));
        } catch (_) {}
      }
      merged.addAll(row);
      await prefs.setString('currentUser', json.encode(merged));
      return merged;
    } catch (e) {
      debugPrint('合并用户资料失败: $e');
      return row;
    }
  }

  /// 上传头像并写回 users.avatar_url，返回公开 URL
  Future<String?> uploadAvatar(String localPath) async {
    final uid = currentUserId;
    if (uid.isEmpty) return null;

    final url = await CloudMediaService.instance.uploadImage(
      localPath,
      folder: 'avatars',
    );
    if (url == null) return null;

    try {
      await Supabase.instance.client
          .from(tableusers)
          .update({'avatar_url': url})
          .eq('id', uid);

      final prefs = await SharedPreferences.getInstance();
      final userStr = prefs.getString('currentUser');
      if (userStr != null) {
        try {
          final user = Map<String, dynamic>.from(json.decode(userStr));
          user['avatar_url'] = url;
          user['avatar_path'] = localPath; // 本机缓存，换设备显示的是 url
          await prefs.setString('currentUser', json.encode(user));
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('头像写库失败: $e');
      return null;
    }
    return url;
  }

  /// 修历史数据：数据库里的 avatar_url 还是本机路径时，把本机文件补传上去
  Future<void> migrateLocalAvatar() async {
    final prefs = await SharedPreferences.getInstance();
    final userStr = prefs.getString('currentUser');
    if (userStr == null) return;

    Map<String, dynamic> user;
    try {
      user = Map<String, dynamic>.from(json.decode(userStr));
    } catch (_) {
      return;
    }

    final dbAvatar = (user['avatar_url'] ?? '').toString();
    final localAvatar = (user['avatar_path'] ?? '').toString();

    // 1) 云端存的是本机路径，且本机确实有这个文件 → 补传
    if (dbAvatar.isNotEmpty &&
        !CloudMediaService.isRemote(dbAvatar) &&
        File(dbAvatar).existsSync()) {
      await uploadAvatar(dbAvatar);
      return;
    }

    // 2) 本地有头像、云端还没有可用 URL → 把本机头像传上去
    if (localAvatar.isNotEmpty &&
        !CloudMediaService.isRemote(localAvatar) &&
        File(localAvatar).existsSync() &&
        !CloudMediaService.isRemote(dbAvatar)) {
      await uploadAvatar(localAvatar);
    }
  }

  /// 统一的头像取图逻辑：云端 URL 优先，其次本机文件
  static ImageProvider? avatarProvider(Map<String, dynamic>? user) {
    if (user == null) return null;
    final url = (user['avatar_url'] ?? '').toString();
    if (CloudMediaService.isRemote(url)) return NetworkImage(url);

    final path = (user['avatar_path'] ?? '').toString();
    if (CloudMediaService.isRemote(path)) return NetworkImage(path);
    if (path.isNotEmpty && File(path).existsSync())
      return FileImage(File(path));
    if (url.isNotEmpty && File(url).existsSync()) return FileImage(File(url));
    return null;
  }

  // ==================== 设置项 ====================

  Future<void> setString(String key, String value) =>
      _setValue(key, value, 'string');

  Future<void> setInt(String key, int value) => _setValue(key, value, 'int');

  Future<void> setDouble(String key, double value) =>
      _setValue(key, value, 'double');

  Future<void> setBool(String key, bool value) => _setValue(key, value, 'bool');

  Future<void> setStringList(String key, List<String> value) =>
      _setValue(key, value, 'stringList');

  Future<void> remove(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(key);
    final uid = currentUserId;
    if (uid.isEmpty) return;
    try {
      await Supabase.instance.client
          .from(settingsTable)
          .delete()
          .eq('user_id', uid)
          .eq('setting_key', key);
    } catch (e) {
      debugPrint('删除云端设置失败($key): $e');
    }
  }

  Future<void> _setValue(String key, Object value, String type) async {
    final prefs = await SharedPreferences.getInstance();
    await _writeLocal(prefs, key, value, type);

    final uid = currentUserId;
    if (uid.isEmpty) return;
    try {
      await Supabase.instance.client.from(settingsTable).upsert({
        'user_id': uid,
        'setting_key': key,
        'setting_value': _encode(value, type),
        'value_type': type,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      }, onConflict: 'user_id,setting_key');
    } catch (e) {
      debugPrint('同步设置失败($key): $e');
    }
  }

  /// 拉取当前账号的全部设置
  Future<void> pullSettings() async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    try {
      final rows = await Supabase.instance.client
          .from(settingsTable)
          .select('setting_key, setting_value, value_type')
          .eq('user_id', uid);
      final prefs = await SharedPreferences.getInstance();
      for (final row in rows) {
        final key = (row['setting_key'] ?? '').toString();
        final value = row['setting_value']?.toString();
        if (key.isEmpty || value == null) continue;
        final type = (row['value_type'] ?? 'string').toString();
        await _writeLocalByRaw(prefs, key, value, type);
      }
    } catch (e) {
      // 表还没建时静默退回本机
      debugPrint('拉取云端设置失败（若未建表请执行 supabase/user_sync.sql）: $e');
    }
  }

  /// 只拉某个 key，进页面前用，保证看到的是最新值
  Future<void> pullSetting(String key) async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    try {
      final row = await Supabase.instance.client
          .from(settingsTable)
          .select('setting_value, value_type, updated_at')
          .eq('user_id', uid)
          .eq('setting_key', key)
          .maybeSingle();
      if (row == null) return;
      final value = row['setting_value']?.toString();
      if (value == null) return;
      final type = (row['value_type'] ?? 'string').toString();
      final prefs = await SharedPreferences.getInstance();
      await _writeLocalByRaw(prefs, key, value, type);
    } catch (e) {
      debugPrint('拉取设置失败($key): $e');
    }
  }

  /// 退出登录时清掉账号级本机缓存，避免下个账号看到上个人的设置
  Future<void> clearLocalAccountSettings() async {
    final prefs = await SharedPreferences.getInstance();
    for (final key in prefs.getKeys().toList()) {
      if (_accountKeyPrefixes.any(key.startsWith) ||
          _accountKeys.contains(key)) {
        await prefs.remove(key);
      }
    }
  }

  // ==================== 内部工具 ====================

  Future<void> _writeLocal(
    SharedPreferences prefs,
    String key,
    Object value,
    String type,
  ) async {
    switch (type) {
      case 'int':
        await prefs.setInt(key, value as int);
        break;
      case 'double':
        await prefs.setDouble(key, (value as num).toDouble());
        break;
      case 'bool':
        await prefs.setBool(key, value as bool);
        break;
      case 'stringList':
        await prefs.setStringList(
          key,
          (value as List).map((e) => e.toString()).toList(),
        );
        break;
      default:
        await prefs.setString(key, value.toString());
    }
  }

  Future<void> _writeLocalByRaw(
    SharedPreferences prefs,
    String key,
    String raw,
    String type,
  ) async {
    switch (type) {
      case 'int':
        final v = int.tryParse(raw);
        if (v != null) await prefs.setInt(key, v);
        break;
      case 'double':
        final v = double.tryParse(raw);
        if (v != null) await prefs.setDouble(key, v);
        break;
      case 'bool':
        if (raw == 'true' || raw == 'false') {
          await prefs.setBool(key, raw == 'true');
        }
        break;
      case 'stringList':
        try {
          final list = (json.decode(raw) as List)
              .map((e) => e.toString())
              .toList();
          await prefs.setStringList(key, list);
        } catch (_) {}
        break;
      default:
        await prefs.setString(key, raw);
    }
  }

  static String _encode(Object value, String type) {
    if (type == 'stringList') return jsonEncode(value);
    if (type == 'string') return value.toString();
    return value.toString();
  }
}
