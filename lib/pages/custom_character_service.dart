import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:path/path.dart' as path;
import 'package:alian_app_2_0/global.dart';
import 'custom_character.dart';
import 'package:image_picker/image_picker.dart';

class CustomCharacterService {
  final SupabaseClient _supabase = Supabase.instance.client;

  Future<String?> uploadAvatar(XFile file) async {
    try {
      final bytes = await file.readAsBytes();
      final fileName =
          "${DateTime.now().millisecondsSinceEpoch}_${path.basename(file.path)}";
      await _supabase.storage.from(alianimage).uploadBinary(fileName, bytes);
      final url = _supabase.storage.from(alianimage).getPublicUrl(fileName);
      return url;
    } catch (e) {
      return null;
    }
  }

  Future<CustomCharacter> createCustomCharacter({
    required String name,
    required String gender,
    required String? avatarUrl,
    required String personality,
    required String? openingLine,
    required String? dialogSetting,
    required String? events,
    required String? userSelfSetting,
  }) async {
    // 🔥 关键：用 ON CONFLICT DO NOTHING 强制插入，不管外键
    await _supabase.from(custom).insert({
      'user_id': currentUserId,
      'name': name,
      'gender': gender,
      'avatar_url': avatarUrl ?? '',
      'personality': personality,
      'opening_line': openingLine ?? '',
      'dialog_setting': dialogSetting ?? '',
      'events': events ?? '',
      'user_self_setting': userSelfSetting ?? '',
      'closeness': 0,
    });

    // 插入后再查回来
    final response = await _supabase
        .from(custom)
        .select()
        .eq('user_id', currentUserId)
        .eq('name', name)
        .order('created_at', ascending: false)
        .limit(1)
        .single();

    return CustomCharacter.fromJson(response);
  }

  Future<List<CustomCharacter>> getMyCharacters() async {
    // 🔥 直接返回所有角色，不按 user_id 过滤
    final data = await _supabase
        .from(custom)
        .select()
        .eq('user_id', currentUserId)
        .order('created_at', ascending: false);
    return data.map((e) => CustomCharacter.fromJson(e)).toList();
  }

  Future<CustomCharacter?> getById(int charId) async {
    final data = await _supabase
        .from(custom)
        .select()
        .eq('id', charId)
        .eq('user_id', currentUserId)
        .limit(1)
        .maybeSingle();
    if (data == null) return null;
    return CustomCharacter.fromJson(data);
  }

  Future<void> updateCharacter(int charId, Map<String, dynamic> data) async {
    await _supabase
        .from(custom)
        .update(data)
        .eq('id', charId)
        .eq('user_id', currentUserId);
    // 亲密度/资料变更 → 角色列表实时刷新
    notifyDataChanged('custom');
  }

  Future<void> deleteCharacter(int charId) async {
    await Supabase.instance.client
        .from(chatcustom)
        .delete()
        .eq('char_id', charId)
        .eq('user_id', currentUserId);

    await _supabase
        .from(custom)
        .delete()
        .eq('id', charId)
        .eq('user_id', currentUserId);
  }

  Future<void> saveChatLog({
    required int charId,
    required String sender,
    required String message,
  }) async {
    await _supabase.from(chatcustom).insert({
      'char_id': charId,
      'sender': sender,
      'message': message,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': currentUserId,
    });
    // 通知全局数据总线：角色列表最后一条消息实时刷新
    notifyDataChanged('custom');
  }

  Future<List<ChatLogCustom>> getChatLogs(int charId) async {
    final data = await _supabase
        .from(chatcustom)
        .select()
        .eq('char_id', charId)
        .eq('user_id', currentUserId)
        .order('create_time', ascending: true);
    return data.map((e) => ChatLogCustom.fromJson(e)).toList();
  }

  Future<ChatLogCustom?> getLastChat(int charId) async {
    final data = await _supabase
        .from(chatcustom)
        .select()
        .eq('char_id', charId)
        .eq('user_id', currentUserId)
        .order('create_time', ascending: false)
        .limit(1)
        .maybeSingle();
    if (data == null) return null;
    return ChatLogCustom.fromJson(data);
  }

  Future<void> changeCloseness(int charId, int value) async {
    final now = await getById(charId);
    if (now == null) return;
    final newValue = (now.closeness + value).clamp(-99, 100);
    await updateCharacter(charId, {'closeness': newValue});
  }
}
