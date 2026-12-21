import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'constants.dart';

// ==================== 角色头像路径 ====================
const Map<int, String> getAlianImagePath = {
  1: 'assets/image/lili.png',
  2: 'assets/image/1.jpg',
  3: 'assets/image/2.jpg',
  4: 'assets/image/3.jpg',
  5: 'assets/image/4.jpg',
  6: 'assets/image/5.jpg',
  7: 'assets/image/6.jpg',
};

const Map<String, String> AlianImage = {
  "莉莉": "assets/image/lili.png",
  "言伶": "assets/image/1.jpg",
  "沈颜": "assets/image/2.jpg",
  "陈斯年": "assets/image/3.jpg",
  "谢意": "assets/image/4.jpg",
  "白昇": "assets/image/5.jpg",
  "司木楠": "assets/image/6.jpg",
};

// ==================== 角色默认名字 ====================
const Map<int, String> globalAlianDefaultNames = {
  1: '莉莉',
  2: '言伶',
  3: '沈颜',
  4: '陈斯年',
  5: '谢意',
  6: '白昇',
  7: '司木楠',
};

// ==================== 角色配置（统一管理所有角色差异） ====================
class CharacterConfig {
  final int charId;
  final String name;
  final int dbCharId;
  final String chatTable;
  final int inactiveSeconds;
  final String gender;
  final List<String> inactivePrompts;
  final String timeAnswer;

  const CharacterConfig({
    required this.charId,
    required this.name,
    required this.dbCharId,
    required this.chatTable,
    required this.inactiveSeconds,
    this.gender = '男生',
    required this.inactivePrompts,
    this.timeAnswer = '',
  });
}

const Map<String, CharacterConfig> characterConfigs = {
  '莉莉': CharacterConfig(
    charId: 0,
    name: '莉莉',
    dbCharId: 1,
    chatTable: charalianseven,
    inactiveSeconds: 10 * 60,
    gender: '女生',
    inactivePrompts: [
      "你在干嘛呀？",
      "怎么不理我啦～",
      "你在不在呀？",
      "我好想你哦～",
      "你在忙什么呢？",
      "是不是忘记我啦？",
    ],
    timeAnswer: "现在是北京时间",
  ),
  '言伶': CharacterConfig(
    charId: 1,
    name: '言伶',
    dbCharId: 2,
    chatTable: charalianone,
    inactiveSeconds: 30 * 60,
    inactivePrompts: [
      "宝贝？不想跟哥哥聊天了？",
      "你在忙吗？需要我帮忙吗？",
      "怎么聊着聊着人就消失了？",
      "早点回来，我一直在等你",
      "有没有想我？",
      "小乖，今天过得怎么样？",
      "我来陪你好吗，小乖？",
    ],
    timeAnswer: "现在已经",
  ),
  '沈颜': CharacterConfig(
    charId: 2,
    name: '沈颜',
    dbCharId: 3,
    chatTable: charaliantwo,
    inactiveSeconds: 40 * 60,
    inactivePrompts: [
      "我亲爱的大小姐，有什么事比我还重要吗？",
      "要不要歇会儿陪我聊聊？",
      "在做什么？连我都不搭理了？",
      "我会想你的",
      "你不理我的话我会一直等你理我",
      "大小姐，我一直在等你",
      "你需要我的时候我就在",
    ],
    timeAnswer: "现在是北京时间",
  ),
  '陈斯年': CharacterConfig(
    charId: 3,
    name: '陈斯年',
    dbCharId: 4,
    chatTable: charalianthree,
    inactiveSeconds: 60 * 60,
    inactivePrompts: [
      "嗯？在忙？",
      "别让我等太久",
      "怎么不回消息",
      "我能帮忙吗？",
      "我会担心你",
      "小熳，你在哪",
      "别离开我",
    ],
    timeAnswer: "现在是北京时间",
  ),
  '谢意': CharacterConfig(
    charId: 4,
    name: '谢意',
    dbCharId: 5,
    chatTable: charalianfour,
    inactiveSeconds: 20 * 60,
    inactivePrompts: [
      "忙完了吗？",
      "姐姐，我想和你说说话",
      "姐姐，你身边没有其他人对吧？",
      "姐姐，我好想你啊，你想我吗？",
      "姐姐，还不理我吗？是我做错什么了？",
      "你陪陪我好不好",
      "我会想你，别丢下我了好不好？",
    ],
    timeAnswer: "现在是北京时间",
  ),
  '白昇': CharacterConfig(
    charId: 5,
    name: '白昇',
    dbCharId: 6,
    chatTable: charalianfive,
    inactiveSeconds: 50 * 60,
    inactivePrompts: [
      "在忙的话先忙，我等你",
      "忙完了告诉我一声",
      "别太累了",
      "有什么我能帮到你吗？",
      "有什么事可以和我说",
      "小熳，你不是一个人，你还有我",
      "如果可以，我也想去你身边帮你",
    ],
    timeAnswer: "现在是北京时间",
  ),
  '司木楠': CharacterConfig(
    charId: 6,
    name: '司木楠',
    dbCharId: 7,
    chatTable: charaliansix,
    inactiveSeconds: 30 * 60,
    inactivePrompts: [
      "小熳队长，是不是我打扰到你了",
      "你不想理我也没关系",
      "你在干什么？我……只是有点想你",
      "不理我就不理！我也不理你……骗你的",
      "我会一直陪着你的",
      "你是不是又要忘记我了！不可以这样的！",
      "小熳，我在，我怕你觉得我不在了",
    ],
    timeAnswer: "现在是北京时间",
  ),
};

/// 根据角色名获取聊天表名
String getChatTableByName(String name) {
  return characterConfigs[name]?.chatTable ?? charalianseven;
}

/// 根据角色名获取角色ID
int getDbCharIdByName(String name) {
  return characterConfigs[name]?.dbCharId ?? 1;
}

/// 根据角色名获取角色配置
CharacterConfig? getConfigByName(String name) {
  return characterConfigs[name];
}

/// 获取所有角色名列表
List<String> getAllCharacterNames() => characterConfigs.keys.toList();

// ==================== 亲密度等级 ====================
String getRelationshipStatus(int closeness) {
  if (closeness < -50) return "厌恶";
  if (closeness < 0) return "陌生";
  if (closeness < 20) return "相熟";
  if (closeness < 40) return "熟人";
  if (closeness < 60) return "朋友";
  if (closeness < 80) return "好朋友";
  if (closeness < 90) return "挚友";
  if (closeness < 100) return "知己";
  return "相爱";
}

// ==================== 时间格式化 ====================
String formatTime(DateTime time) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final that = DateTime(time.year, time.month, time.day);
  final diffDays = today.difference(that).inDays;
  final hm =
      "${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}";

  // 今天：只显示时间
  if (diffDays == 0) return hm;
  // 昨天：带「昨天」，聊天里才有跨天感
  if (diffDays == 1) return "昨天 $hm";
  // 一周内：周几
  if (diffDays > 1 && diffDays < 7) {
    const weekdayNames = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    return "${weekdayNames[time.weekday - 1]} $hm";
  }
  // 今年：月-日
  if (time.year == now.year) {
    return "${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} $hm";
  }
  return "${time.year}-${time.month.toString().padLeft(2, '0')}-${time.day.toString().padLeft(2, '0')} $hm";
}

// ==================== 时间问题快捷回答 ====================
bool isTimeQuestion(String text) {
  const keywords = ['几点', '什么时候', '几点了', '现在几点', '几点钟', '现在几点了'];
  return keywords.any((k) => text.contains(k));
}

String getTimeAnswer() {
  final beijingNow = DateTime.now().toUtc().add(const Duration(hours: 8));
  final hour = beijingNow.hour.toString().padLeft(2, '0');
  final minute = beijingNow.minute.toString().padLeft(2, '0');
  return "现在是北京时间$hour:$minute。";
}

// ==================== 滑到底部（多次重试确保长消息也定位准确） ====================
void scrollToBottom(ScrollController scrollController, [int _attempt = 0]) {
  if (_attempt > 5) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    Future.delayed(Duration(milliseconds: 50 + _attempt * 30), () {
      if (!scrollController.hasClients) return;
      final maxScroll = scrollController.position.maxScrollExtent;
      if (maxScroll > 0) {
        scrollController.jumpTo(maxScroll);
      }
      scrollToBottom(scrollController, _attempt + 1);
    });
  });
}

// ==================== 角色人设模型 & 缓存 ====================
class Character {
  final int id;
  final String name;
  final String baseSetting;
  final String dialogueSetting;
  final String? events;
  final String? selfSetting;
  final String? avatarPath;

  const Character({
    required this.id,
    required this.name,
    required this.baseSetting,
    required this.dialogueSetting,
    this.events,
    this.selfSetting,
    this.avatarPath,
  });
}

final Map<String, Character> _characterCache = {};

Future<Character?> getCharacter(String characterName) async {
  if (_characterCache.containsKey(characterName)) {
    return _characterCache[characterName];
  }
  try {
    final fixedRes = await Supabase.instance.client
        .from(settingTable)
        .select()
        .eq('character_name', characterName)
        .maybeSingle();

    if (fixedRes != null) {
      final char = Character(
        id: fixedRes['character_id'],
        name: fixedRes['character_name'],
        baseSetting: fixedRes['base_setting'] ?? '',
        dialogueSetting: fixedRes['dialogue_setting'] ?? '',
        events: fixedRes['events'],
        selfSetting: fixedRes['self_setting'] ?? '',
        avatarPath: AlianImage[characterName],
      );
      _characterCache[characterName] = char;
      return char;
    }

    final customRes = await Supabase.instance.client
        .from(custom)
        .select()
        .eq('name', characterName)
        .maybeSingle();

    if (customRes != null) {
      final char = Character(
        id: customRes['id'],
        name: customRes['name'],
        baseSetting: customRes['personality'] ?? '',
        dialogueSetting: customRes['dialog_setting'] ?? '',
        events: customRes['events'],
        selfSetting: customRes['self_setting'] ?? '',
        avatarPath: customRes['avatar_url'],
      );
      _characterCache[characterName] = char;
      return char;
    }
    return null;
  } catch (e) {
    print('加载角色人设失败: $characterName, 错误: $e');
    return null;
  }
}

Future<void> preloadAllFixedCharacters() async {
  try {
    final res = await Supabase.instance.client.from(settingTable).select();
    for (var item in res) {
      final char = Character(
        id: item['character_id'],
        name: item['character_name'],
        baseSetting: item['base_setting'] ?? '',
        dialogueSetting: item['dialogue_setting'] ?? '',
        events: item['events'],
        selfSetting: item['self_setting'] ?? '',
        avatarPath: AlianImage[item['character_name']],
      );
      _characterCache[char.name] = char;
    }
    print('预加载${_characterCache.length}个固定角色人设成功');
  } catch (e) {
    print('预加载固定角色失败: $e');
  }
}

void clearCharacterCache() {
  _characterCache.clear();
}

// ==================== 经历上下文（AI记忆：聊天时带上角色最近的经历） ====================

/// 读取某角色最近几条经历，拼接成适合放进 prompt 的【经历】段落；没有则返回空串
Future<String> loadExperienceContext(String charName) async {
  try {
    final charId = getDbCharIdByName(charName);
    final uid = currentUserId;
    dynamic res;
    try {
      // 新表结构：按账号隔离
      res = await Supabase.instance.client
          .from(characterExperiences)
          .select('scene_note,text')
          .eq('character_id', charId)
          .eq('user_id', uid)
          .order('id', ascending: false)
          .limit(5);
    } catch (_) {
      // 线上表还没有 user_id 列时退回旧查询
      res = await Supabase.instance.client
          .from(characterExperiences)
          .select('scene_note,text')
          .eq('character_id', charId)
          .order('id', ascending: false)
          .limit(5);
    }
    if (res.isEmpty) return '';
    final lines = res.reversed
        .map((e) {
          final note = (e['scene_note'] ?? '').toString().trim();
          final txt = (e['text'] ?? '').toString().trim();
          if (txt.isEmpty) return '';
          return note.isEmpty ? txt : '【$note】$txt';
        })
        .where((s) => s.isNotEmpty)
        .toList();
    if (lines.isEmpty) return '';
    return '\n【经历】\n${lines.join('\n')}';
  } catch (e) {
    print('读取经历上下文失败: $charName, 错误: $e');
    return '';
  }
}

// ==================== 默认兜底人设 ====================
const Map<String, Character> defaultCharacters = {
  '言伶': Character(
    id: 2,
    name: '言伶',
    baseSetting: '阳光乐观的男生，说话简洁自然',
    dialogueSetting: '说话不超过30字，不用emoji',
    selfSetting: '我是小熳',
  ),
  '沈颜': Character(
    id: 3,
    name: '沈颜',
    baseSetting: '痞坏花心的男生，说话洋气自然',
    dialogueSetting: '说话不超过30字，不用emoji',
    selfSetting: '我是小熳',
  ),
  '陈斯年': Character(
    id: 4,
    name: '陈斯年',
    baseSetting: '高冷霸道，说话简洁不超过20字。',
    dialogueSetting: '说话自然，语气简洁，不用emoji。',
    selfSetting: '我是小熳',
  ),
  '谢意': Character(
    id: 5,
    name: '谢意',
    baseSetting: '阴暗年下学弟，说话简洁不超过30字。',
    dialogueSetting: '说话自然，绿茶年下，喜欢叫姐姐，不用emoji。',
    selfSetting: '我是小熳',
  ),
  '白昇': Character(
    id: 6,
    name: '白昇',
    baseSetting: '白昇，温柔医生，说话简洁不超过30字。',
    dialogueSetting: '说话自然，温柔，永远为我着想，不用emoji。',
    selfSetting: '我是小熳',
  ),
  '司木楠': Character(
    id: 7,
    name: '司木楠',
    baseSetting: '司木楠，傲娇但有点自卑，说话简洁不超过30字。',
    dialogueSetting: '说话自然，看着开朗傲娇，不用emoji。',
    selfSetting: '我是小熳',
  ),
  '莉莉': Character(
    id: 1,
    name: '莉莉',
    baseSetting: '我最忠实的仆人，以我为主',
    dialogueSetting: '说话不超过30字，不用emoji',
    selfSetting: '我是小熳',
  ),
};

// ==================== 从数据库加载的所有角色 ====================
List<Map<String, dynamic>> allCharacters = [];
