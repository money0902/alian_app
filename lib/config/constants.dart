import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'secret_vault.dart';

// ==================== Supabase 配置 ====================
// 真实值保存在本机加密保险箱（%APPDATA%\alian_app\secrets.dat，Windows DPAPI），
// 代码与仓库中不再出现任何密钥；新电脑执行 `dart tool/secrets_tool.dart set` 录入。
String get supabaseUrl => SecretVault.supabaseUrl;
String get supabaseAnonKey => SecretVault.supabaseAnonKey;

// ==================== 大模型 AI 配置（硅基流动 SiliconFlow） ====================

// 全部模型统一走硅基流动：DeepSeek-V4.1-Flash（原生多模态，能看图，输出为文本）
String get siliconflowApiKey => SecretVault.siliconflowApiKey;
const String siliconflowChatUrl =
    "https://api.siliconflow.cn/v1/chat/completions";
final String model = "deepseek-ai/DeepSeek-V4.1-Flash";

// 兼容旧变量名（callOpenRouter / callZhipu 等沿用）
final String url = siliconflowChatUrl;
String get apiKey => siliconflowApiKey;
final String urlsili = siliconflowChatUrl;
String get apiKeysili => siliconflowApiKey;
final String modelsili = model;

// 群聊同样使用硅基流动 DeepSeek-V4.1-Flash
const String zhipuUrl = siliconflowChatUrl;
String get zhipuApiKey => siliconflowApiKey;
const String zhipuModel = "deepseek-ai/DeepSeek-V4.1-Flash";

// 回退链：统一为同一模型重试，避免混入其他厂商模型导致行为不一致
const List<String> fallbackModels = [];

// ==================== 生图 / 语音（硅基流动） ====================
const String imageGenUrl = "https://api.siliconflow.cn/v1/images/generations";

/// 生图模型回退链（硅基流动会不定期下线/禁用免费模型，按顺序自动降级）
const List<String> imageGenModels = [
  "Tongyi-MAI/Z-Image-Turbo",
  "Tongyi-MAI/Z-Image",
  "Qwen/Qwen-Image",
  "Kwai-Kolors/Kolors",
];
const String imageGenModel = "Tongyi-MAI/Z-Image-Turbo";
const String ttsUrl = "https://api.siliconflow.cn/v1/audio/speech";
const String ttsModel = "FunAudioLLM/CosyVoice2-0.5B";
const String asrUrl = "https://api.siliconflow.cn/v1/audio/transcriptions";
const String asrModel = "FunAudioLLM/SenseVoiceSmall";

// 8 个系统预置音色（App 内"声音调试"页可按角色更换）
const Map<String, String> presetVoices = {
  'alex': '沉稳男声',
  'benjamin': '低沉男声',
  'charles': '磁性男声',
  'david': '欢快男声',
  'anna': '沉稳女声',
  'bella': '激情女声',
  'claire': '温柔女声',
  'diana': '欢快女声',
};

/// 每个角色的默认音色（用户未在 App 内调整时使用）
const Map<String, String> defaultVoiceByCharacter = {
  '莉莉': 'diana',
  '言伶': 'alex',
  '沈颜': 'charles',
  '陈斯年': 'benjamin',
  '谢意': 'david',
  '白昇': 'alex',
  '司木楠': 'david',
};

// ==================== 真人感触发概率 / 配额 ====================
/// 主动消息附带随手拍的概率
const double photoChanceOnProactive = 0.30;

/// 被问"在干嘛"时附带随手拍的概率
const double photoChanceWhenAsked = 0.40;

/// 主动消息附带语音条的概率
const double voiceChanceOnProactive = 0.20;

/// 文字回复后补发语音条的概率
const double voiceChanceOnReply = 0.10;

/// 每角色每天最多生成的照片数
const int dailyPhotoLimit = 5;

/// 角色发朋友圈时改成"图文动态"的概率
const double momentPhotoChance = 0.30;

/// 每角色每天最多发几条带图朋友圈（独立计数，不占单聊配额）
const int dailyMomentPhotoLimit = 1;

/// 用户在朋友圈评论后，角色接话的概率（图片评论必回）
const double momentCommentReplyChance = 0.70;

// ==================== 安全解析API响应 ====================
String extractReply(dynamic data, [String fallback = '']) {
  try {
    final choices = data['choices'];
    if (choices is List && choices.isNotEmpty) {
      final msg = choices[0]['message'];
      if (msg != null) {
        final content = msg['content'];
        if (content != null && content.toString().trim().isNotEmpty) {
          final text = content.toString().trim();
          if (text.length > 80) {
            final extracted = _extractFinalReply(text);
            if (extracted != null && extracted.isNotEmpty) return extracted;
          }
          return text;
        }
        final reasoning = msg['reasoning'];
        if (reasoning != null && reasoning.toString().trim().isNotEmpty) {
          final text = reasoning.toString().trim();
          if (text.length > 80) {
            final extracted = _extractFinalReply(text);
            if (extracted != null && extracted.isNotEmpty) return extracted;
          }
          return text;
        }
      }
    }
  } catch (_) {}
  return fallback;
}

String? _extractFinalReply(String text) {
  // 1. 先从引号中提取（「」""''）
  final quotePatterns = [
    RegExp(r'[「「](.+?)[」」]'),
    RegExp(r'"(.+?)"'),
    RegExp(r'"(.+?)"'),
    RegExp(r'\u2018(.+?)\u2019'),
  ];
  for (final p in quotePatterns) {
    final matches = p.allMatches(text).toList();
    if (matches.isNotEmpty) {
      final last = matches.last.group(1);
      if (last != null && last.length <= 50) return last.trim();
    }
  }

  // 2. 按行扫描，找最短的独立行（排除明显的思考行）
  final lines = text
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  final skipPatterns = [
    '让我',
    '根据',
    '分析',
    '用户',
    '现在',
    '试试',
    '最终',
    '计算',
    'We need',
    'Make sure',
    'So something',
    'Alternatively',
    'Keep in',
    'Count',
    'Alternatively',
    'the user',
  ];
  final candidates = lines
      .where((l) => l.length <= 30 && !skipPatterns.any((p) => l.contains(p)))
      .toList();
  if (candidates.isNotEmpty) return candidates.last;

  // 3. 取最后一行非空文本
  if (lines.isNotEmpty) {
    final last = lines.last;
    if (last.length <= 50) return last;
  }
  return null;
}

/// 提取完整回复（用于日记小作文等需要完整长文本的场景，不做短文本截断）
String extractFullReply(dynamic data, [String fallback = '']) {
  try {
    final choices = data['choices'];
    if (choices is List && choices.isNotEmpty) {
      final msg = choices[0]['message'];
      if (msg != null) {
        final content = msg['content'];
        if (content != null && content.toString().trim().isNotEmpty) {
          return _stripThinking(content.toString().trim());
        }
        final reasoning = msg['reasoning'];
        if (reasoning != null && reasoning.toString().trim().isNotEmpty) {
          return _stripThinking(reasoning.toString().trim());
        }
      }
    }
  } catch (_) {}
  return fallback;
}

/// 去掉思考/推理前缀，只保留真正要说的内容
String _stripThinking(String text) {
  // 常见思考结束标识：取最后一个标记之后的内容
  final markers = [
    ' response>',
    '响应：',
    '回复：',
    '</think>',
    ' response',
    '</think>',
    ' response',
    ' response',
    ' response',
    '响应内容',
    '最终回答',
    '</think>',
  ];
  for (final m in markers) {
    final idx = text.lastIndexOf(m);
    if (idx >= 0) {
      final after = text.substring(idx + m.length).trim();
      if (after.isNotEmpty) return after;
    }
  }
  return text.trim();
}

// ==================== 群聊 AI 调用（与主模型同一硅基流动接口） ====================

Future<http.Response> callZhipu({
  required List<Map<String, dynamic>> messages,
}) async {
  try {
    final response = await http
        .post(
          Uri.parse(zhipuUrl),
          headers: {
            "Authorization": "Bearer $zhipuApiKey",
            "Content-Type": "application/json",
          },
          body: json.encode({
            "model": zhipuModel,
            "messages": messages,
            "max_tokens": 1024,
          }),
        )
        .timeout(const Duration(seconds: 60));
    return response;
  } catch (e) {
    print("群聊AI调用失败: $e");
    return http.Response('{"error":"$e"}', 500);
  }
}

// ==================== 主模型调用（硅基流动，含自动重试） ====================

Future<http.Response> callOpenRouter({
  required List<Map<String, dynamic>> messages,
  String? forceModel,
  int maxRetries = 3,
}) async {
  final modelsToTry = [
    forceModel ?? model,
    ...fallbackModels.where((m) => m != model),
  ];
  int retryCount = 0;
  http.Response lastResponse = http.Response('', 200);
  for (final tryModel in modelsToTry) {
    if (retryCount >= maxRetries) break;
    try {
      final response = await http
          .post(
            Uri.parse(url),
            headers: {
              "Authorization": "Bearer $apiKey",
              "Content-Type": "application/json",
            },
            body: json.encode({
              "model": tryModel,
              "messages": messages,
              "max_tokens": 1024,
            }),
          )
          .timeout(const Duration(seconds: 90));
      lastResponse = response;
      if (response.statusCode == 200) {
        if (response.body.isEmpty || response.body.trim().isEmpty) {
          print("⚠️ 模型 $tryModel 返回空body，尝试下一个...");
          retryCount++;
          continue;
        }
        final data = json.decode(response.body);
        if (data['choices'] != null && (data['choices'] as List).isNotEmpty) {
          return response;
        }
        print("⚠️ 模型 $tryModel 返回空choices，尝试下一个...");
        retryCount++;
        continue;
      }
      if (response.statusCode == 429) {
        // 硅基流动限流/余额/额度问题：重试意义不大，直接返回
        print("⚠️ 硅基流动限流或额度不足(429)，响应: ${response.body}");
        return response;
      }
      print(
        "⚠️ 模型 $tryModel 返回状态码 ${response.statusCode}，响应: ${response.body}",
      );
      retryCount++;
      await Future.delayed(Duration(seconds: 1 * retryCount));
    } catch (e) {
      print("⚠️ 模型 $tryModel 请求异常: $e");
      retryCount++;
      await Future.delayed(Duration(seconds: 1 * retryCount));
    }
  }
  return lastResponse;
}

// ==================== 头像存储桶 ====================
const String alianimage = "alian_image";

// ==================== 数据库表名 ====================
const String chatTable = "chat_logs_group";
const String settingTable = "character_settings";
const String custom = "custom_characters";
const String chatcustom = "chat_logs_custom";
const String tableusers = "users";
const String habitreminder = "habit_reminders";
const String habitCheckins = "habit_checkins";
const String habitBadges = "habit_badges";
const String bags = "bag";
const String lovetransactions = "love_transactions";
const String memorycheckins = "memory_checkins";
const String momentcomments = "moment_comments";
const String momentlikes = "moment_likes";
const String tableMoments = "moments";
const String petdead = "pet_dead_history";
const String tablepets = "pet_user_pets";
const String stardiary = "star_diary";
const String tomatorecords = "tomato_records";
const String checkin = "user_checkin";
const String memories = "user_memories";
const String characterMemoryTable = "character_memories";
const String characterExperiences = "character_experiences";
const String anniversaries = "anniversaries";
const String focusAchievements = "focus_achievements";
const String petGrowthAlbum = "pet_growth_album";
const String memoryMilestones = "memory_milestones";
const String storySync = "story_sync";
const String musicPlayHistory = "music_play_history";
const String loveTransfers = "love_transfers";

// ==================== 聊天表名（按角色） ====================
const String charalianone = "chat_logs_1";
const String charaliantwo = "chat_logs_2";
const String charalianthree = "chat_logs_3";
const String charalianfour = "chat_logs_4";
const String charalianfive = "chat_logs_5";
const String charaliansix = "chat_logs_6";
const String charalianseven = "chat_logs_test";

// ==================== 角色 ID ====================
const int globalChar0Id = 1; // 莉莉
const int globalChar1Id = 2; // 言伶
const int globalChar2Id = 3; // 沈颜
const int globalChar3Id = 4; // 陈斯年
const int globalChar4Id = 5; // 谢意
const int globalChar5Id = 6; // 白昇
const int globalChar6Id = 7; // 司木楠

// ==================== 用户 ID ====================
String globalUserId = "";

/// 获取当前登录用户的UUID，从SharedPreferences读取
Future<String> getCurrentUserId() async {
  final prefs = await SharedPreferences.getInstance();
  final userStr = prefs.getString('currentUser');
  if (userStr != null) {
    final user = json.decode(userStr);
    final id = user['id'];
    if (id != null) return id.toString();
  }
  return prefs.getString('localUserId') ?? "";
}

/// 同步获取当前用户ID（使用已缓存的globalUserId）
String get currentUserId => globalUserId;

/// 旧表（moments / moment_comments / moment_likes / chat_logs_group）
/// 的 user_id 是 INTEGER，而账号主键是 UUID。
/// 用 FNV-1a 把 UUID 稳定映射成整数，保证同一账号每次得到相同的值，
/// 同时避开角色 id（1~7）和旧的 0 / null。
int accountIntIdFromUid(String uid) {
  if (uid.isEmpty) return 0;
  var hash = 0x811C9DC5;
  for (final code in uid.codeUnits) {
    hash ^= code;
    hash = (hash * 0x01000193) & 0xFFFFFFFF;
  }
  return 1000 + (hash % 2000000000);
}

/// 当前账号在「整数 user_id」旧表里的 id
int get currentIntUserId => accountIntIdFromUid(globalUserId);

/// 判断旧表里的 user_id 是否属于当前账号
bool isCurrentIntUserId(dynamic value) {
  if (value == null) return false;
  final v = int.tryParse(value.toString());
  if (v == null) return false;
  return v == currentIntUserId;
}

// ==================== 全局 Love 值同步 ====================
/// 所有页面监听这个 notifier 来同步 love 值
final ValueNotifier<int> globalLoveNotifier = ValueNotifier<int>(0);

/// 更新全局 love 值（任何地方增减 love 后调用）
void updateGlobalLove(int newLove) {
  globalLoveNotifier.value = newLove;
}

// ==================== 全局数据变更总线（解决"前端慢一步"问题） ====================
/// 任何页面写库成功后调用 [notifyDataChanged]，
/// 需要同步刷新的页面用 [DataRefreshWatcher] 监听即可实时更新。
///
/// 分类（category）用于避免"发一条消息就全应用乱刷新"：
/// - chat      单人聊天消息变更（chat_page 发消息/收到回复）
/// - group     群聊消息变更（char_group）
/// - custom    自定义角色聊天变更（chat_custom / custom_character_service）
/// - diary     日记保存（星历图标、连续天数）
/// - moment    朋友圈发圈/评论/点赞
/// - system    后台任务写入聊天表（延迟回复、主动聊天、转账回复、
///             习惯提醒、日记角色回复等），聊天列表需要跟随刷新
///
/// 值格式：`分类#微秒时间戳`，时间戳保证连续同分类通知也会触发。
final ValueNotifier<String> globalDataTick = ValueNotifier<String>('');

/// 发出数据变更通知（写库成功后调用）
void notifyDataChanged(String category) {
  globalDataTick.value = '$category#${DateTime.now().microsecondsSinceEpoch}';
}

/// 监听指定分类的数据变更并防抖刷新的工具。
/// 页面在 initState 里 attach()，dispose 里 detach()。
class DataRefreshWatcher {
  final Set<String> categories;
  final Future<void> Function() onRefresh;
  final Duration delay;
  Timer? _timer;
  VoidCallback? _listener;
  bool _attached = false;

  DataRefreshWatcher({
    required this.categories,
    required this.onRefresh,
    this.delay = const Duration(milliseconds: 400),
  });

  void attach() {
    if (_attached) return;
    _attached = true;
    _listener = _handleTick;
    globalDataTick.addListener(_listener!);
  }

  void _handleTick() {
    final raw = globalDataTick.value;
    if (raw.isEmpty) return;
    final category = raw.split('#').first;
    if (!categories.contains(category)) return;
    _timer?.cancel();
    _timer = Timer(delay, () {
      if (!_attached) return;
      onRefresh();
    });
  }

  void detach() {
    if (_listener != null) globalDataTick.removeListener(_listener!);
    _listener = null;
    _attached = false;
    _timer?.cancel();
    _timer = null;
  }
}

// ==================== 表情包列表 ====================
const List<String> emojis = [
  '😊',
  '😂',
  '😍',
  '😘',
  '😗',
  '😎',
  '😭',
  '😢',
  '🤗',
  '🤔',
  '😴',
  '😇',
  '😠',
  '😮',
  '😜',
  '😝',
  '👍',
  '👎',
  '❤️',
  '🔥',
  '✨',
  '🎉',
  '💖',
  '💔',
  '☕',
  '🍓',
  '🍰',
  '🌸',
  '🌙',
  '☀️',
  '🌈',
  '🍀',
  '🐱',
  '🐶',
  '🐰',
  '🐻',
  '🐼',
  '🐨',
  '🐯',
  '🦁',
  '👋',
  '🙌',
  '👏',
  '🤝',
  '✌️',
  '🤞',
  '💪',
  '🙏',
  '😐',
];

// ==================== 日历节日 ====================
final Map<String, String> festivals = {
  '01-01': '元旦',
  '01-31': '国际拥抱日',
  '02-14': '情人节',
  '03-08': '妇女节',
  '03-14': '白色情人节',
  '04-01': '愚人节',
  '05-01': '劳动节',
  '05-20': '520表白日',
  '05-21': '我愿意日',
  '06-01': '儿童节',
  '06-21': '夏至',
  '07-07': '七夕节',
  '08-14': '绿色情人节',
  '09-10': '教师节',
  '10-01': '国庆节',
  '10-31': '万圣节',
  '11-11': '双十一',
  '12-24': '平安夜',
  '12-25': '圣诞节',
  '12-31': '跨年夜',
};
