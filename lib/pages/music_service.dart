import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/config/music_config.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 收藏表名（已在 Supabase 建表）
const String musicCollectionsTable = 'music_collections';

/// 收藏夹：id 无意义，用 (user_id, folder_name) 唯一标识一个文件夹
class MusicCollection {
  final int? dbId;
  final String userId;
  final String folderName;
  List<int> songIds;

  MusicCollection({
    this.dbId,
    required this.userId,
    required this.folderName,
    List<int>? songIds,
  }) : songIds = songIds ?? [];

  bool contains(int songId) => songIds.contains(songId);
}

/// 加载当前用户的所有收藏夹（每次进页面调用，实现跨设备同步）
Future<List<MusicCollection>> loadCollections() async {
  try {
    final res = await Supabase.instance.client
        .from(musicCollectionsTable)
        .select()
        .eq('user_id', currentUserId)
        .order('id', ascending: true);
    return res.map((e) {
      final ids = (e['song_ids'] ?? '').toString();
      return MusicCollection(
        dbId: e['id'] as int?,
        userId: e['user_id'] as String,
        folderName: e['folder_name'] as String,
        songIds: ids.isEmpty
            ? []
            : ids
                  .split(',')
                  .map((s) => int.tryParse(s.trim()) ?? 0)
                  .where((i) => i > 0)
                  .toList(),
      );
    }).toList();
  } catch (e) {
    print('加载收藏夹失败: $e');
    return [];
  }
}

/// 新建收藏夹
Future<bool> createCollection(String folderName) async {
  try {
    await Supabase.instance.client.from(musicCollectionsTable).insert({
      'user_id': currentUserId,
      'folder_name': folderName,
      'song_ids': '',
    });
    return true;
  } catch (e) {
    print('创建收藏夹失败: $e');
    return false;
  }
}

/// 删除收藏夹
Future<bool> deleteCollection(int dbId) async {
  try {
    await Supabase.instance.client
        .from(musicCollectionsTable)
        .delete()
        .eq('id', dbId)
        .eq('user_id', currentUserId);
    return true;
  } catch (e) {
    print('删除收藏夹失败: $e');
    return false;
  }
}

/// 向收藏夹添加歌曲
Future<bool> addSongToCollection(int dbId, int songId) async {
  try {
    final res = await Supabase.instance.client
        .from(musicCollectionsTable)
        .select('song_ids')
        .eq('id', dbId)
        .eq('user_id', currentUserId)
        .maybeSingle();
    final ids = ((res?['song_ids'] ?? '').toString().split(
      ',',
    )).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    final idStr = songId.toString();
    if (!ids.contains(idStr)) ids.add(idStr);
    await Supabase.instance.client
        .from(musicCollectionsTable)
        .update({'song_ids': ids.join(',')})
        .eq('id', dbId)
        .eq('user_id', currentUserId);
    return true;
  } catch (e) {
    print('添加歌曲到收藏夹失败: $e');
    return false;
  }
}

/// 从收藏夹移除歌曲
Future<bool> removeSongFromCollection(int dbId, int songId) async {
  try {
    final res = await Supabase.instance.client
        .from(musicCollectionsTable)
        .select('song_ids')
        .eq('id', dbId)
        .eq('user_id', currentUserId)
        .maybeSingle();
    final ids = ((res?['song_ids'] ?? '').toString().split(','))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty && s != songId.toString())
        .toList();
    await Supabase.instance.client
        .from(musicCollectionsTable)
        .update({'song_ids': ids.join(',')})
        .eq('id', dbId)
        .eq('user_id', currentUserId);
    return true;
  } catch (e) {
    print('从收藏夹移除歌曲失败: $e');
    return false;
  }
}

// ==================== 最近播放 ====================

/// 记录一次播放
Future<void> recordMusicPlay(int songId) async {
  try {
    await Supabase.instance.client.from(musicPlayHistory).insert({
      'user_id': currentUserId,
      'song_id': songId,
      'played_at': DateTime.now().toIso8601String(),
    });
  } catch (e) {
    print('记录播放失败: $e');
  }
}

/// 最近播放（按歌曲去重，返回最近 limit 首 + 播放次数/时间）
Future<List<Map<String, dynamic>>> loadRecentMusicPlays({int limit = 8}) async {
  try {
    final res = await Supabase.instance.client
        .from(musicPlayHistory)
        .select('song_id, played_at')
        .eq('user_id', currentUserId)
        .order('played_at', ascending: false)
        .limit(200);
    final map = <int, Map<String, dynamic>>{};
    final total = <int, int>{};
    for (final r in res) {
      final sid = (r['song_id'] as num?)?.toInt() ?? 0;
      if (sid <= 0) continue;
      total[sid] = (total[sid] ?? 0) + 1;
      if (!map.containsKey(sid)) {
        map[sid] = {
          'song_id': sid,
          'last_played_at': r['played_at'].toString(),
        };
      }
    }
    final list = map.values.toList();
    list.sort(
      (a, b) => (b['last_played_at'] as String).compareTo(
        a['last_played_at'] as String,
      ),
    );
    return list.take(limit).map((m) {
      final sid = m['song_id'] as int;
      return {
        'song': allSongs.where((s) => s.id == sid).firstOrNull,
        'play_count': total[sid] ?? 0,
        'last_played_at': m['last_played_at'],
      };
    }).toList();
  } catch (e) {
    print('加载最近播放失败: $e');
    return [];
  }
}

// ==================== 听歌周/月报 ====================

/// 统计某段时间内的收听数据（start 为本地时间起点）
Future<Map<String, dynamic>> loadMusicStats({required DateTime start}) async {
  final empty = {
    'total_plays': 0,
    'distinct_songs': 0,
    'per_day': <String, int>{},
    'hour_slots': <String, int>{
      '深夜(0-5点)': 0,
      '清晨(6-11点)': 0,
      '午后(12-17点)': 0,
      '夜晚(18-23点)': 0,
    },
    'per_song': <int, int>{},
  };
  try {
    final res = await Supabase.instance.client
        .from(musicPlayHistory)
        .select('song_id, played_at')
        .eq('user_id', currentUserId)
        .gte('played_at', start.toIso8601String());
    final perDay = <String, int>{};
    final hourSlots = <String, int>{
      '深夜(0-5点)': 0,
      '清晨(6-11点)': 0,
      '午后(12-17点)': 0,
      '夜晚(18-23点)': 0,
    };
    final perSong = <int, int>{};
    for (final r in res) {
      final sid = (r['song_id'] as num?)?.toInt() ?? 0;
      if (sid <= 0) continue;
      perSong[sid] = (perSong[sid] ?? 0) + 1;
      final t = DateTime.tryParse(r['played_at'].toString());
      if (t == null) continue;
      final day = '${t.month}/${t.day}';
      perDay[day] = (perDay[day] ?? 0) + 1;
      final h = t.hour;
      if (h <= 5)
        hourSlots['深夜(0-5点)'] = hourSlots['深夜(0-5点)']! + 1;
      else if (h <= 11)
        hourSlots['清晨(6-11点)'] = hourSlots['清晨(6-11点)']! + 1;
      else if (h <= 17)
        hourSlots['午后(12-17点)'] = hourSlots['午后(12-17点)']! + 1;
      else
        hourSlots['夜晚(18-23点)'] = hourSlots['夜晚(18-23点)']! + 1;
    }
    return {
      'total_plays': res.length,
      'distinct_songs': perSong.length,
      'per_day': perDay,
      'hour_slots': hourSlots,
      'per_song': perSong,
    };
  } catch (e) {
    print('加载听歌统计失败: $e');
    return empty;
  }
}
