import 'dart:convert';
import 'dart:math';

import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// 小游戏：邀请判断、战绩、赛后联动（发消息 + 写记忆）。
/// 全部复用现有聊天表与 character_memories，不新增表。
class GameService {
  GameService._();
  static final GameService instance = GameService._();

  final Random _random = Random();

  static const String gameDdz = '斗地主';
  static const String gameDraw = '你画我猜';
  static const String gameQuiz = '默契问答';
  static const String gameGomoku = '五子棋';
  static const String gameNumber = '猜数字';
  static const String gameFlip = '记忆翻牌';
  static const String gameBlackjack = '21点';
  static const String gameIdiom = '成语接龙';
  static const String gameDice = '吹牛骰';
  static const String gameAeroplane = '飞行棋';

  /// 角色是否在线（在线才会应约）
  bool isOnline(String name) => getCharacterStatus(name) == 'online';

  List<String> get allCharacters => characterConfigs.keys.toList();

  List<String> get onlineCharacters => allCharacters.where(isOnline).toList();

  /// 婉拒的话，按人设换几句
  static const Map<String, List<String>> _declineLines = {
    '莉莉': ['现在不太方便诶，晚点我找你玩好不好？', '我在外面呢，回去再陪你玩～'],
    '言伶': ['刚下排练，累得不想动啦，下次一定。', '现在不行哦，晚点好不好？'],
    '沈颜': ['还在开会，等我忙完这阵。', '现在抽不开身，晚点陪你。'],
    '陈斯年': ['手上有事，过会儿再说。', '这会儿不行，等我忙完。'],
    '谢意': ['我在图书馆呢，回去再玩～', '现在不太方便，晚点找你。'],
    '白昇': ['刚下班，先让我缓一会儿。', '现在有点累，改天陪你打。'],
    '司木楠': ['还在班上，走不开。', '这会儿忙，晚点。'],
  };

  static const Map<String, List<String>> _acceptLines = {
    '莉莉': ['来呀来呀！我肯定赢你～', '好啊，输的人请喝奶茶！'],
    '言伶': ['行，陪你玩一局。', '来吧，别嫌我菜。'],
    '沈颜': ['好，我打两把。', '可以，正好歇一会儿。'],
    '陈斯年': ['来，速战速决。', '行，我陪你玩。'],
    '谢意': ['好呀，我刚好在休息。', '来！我最近手气不错。'],
    '白昇': ['行，陪你玩会儿。', '来一局吧。'],
    '司木楠': ['好，玩一局。', '可以，正好闲着。'],
  };

  String declineLine(String name) {
    final pool = _declineLines[name];
    if (pool == null || pool.isEmpty) return '现在不太方便，晚点吧。';
    return pool[_random.nextInt(pool.length)];
  }

  String acceptLine(String name) {
    final pool = _acceptLines[name];
    if (pool == null || pool.isEmpty) return '好，来吧。';
    return pool[_random.nextInt(pool.length)];
  }

  // ==================== 战绩（本地） ====================

  String _statKey(String game) => 'game_stat_${currentUserId}_$game';

  Future<Map<String, int>> stats(String game) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getStringList(_statKey(game)) ?? const [];
    var win = 0;
    var lose = 0;
    for (final item in raw) {
      if (item == 'w') win++;
      if (item == 'l') lose++;
    }
    return {'win': win, 'lose': lose};
  }

  Future<void> recordResult(String game, bool win) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = List<String>.from(prefs.getStringList(_statKey(game)) ?? []);
    raw.add(win ? 'w' : 'l');
    // 只留最近 200 局
    while (raw.length > 200) {
      raw.removeAt(0);
    }
    await prefs.setStringList(_statKey(game), raw);
  }

  // ==================== 赛后总结（退出游戏后统一发） ====================

  static const String _pendingKeyBase = 'game_pending_results';

  String get _pendingKey => '${_pendingKeyBase}_$currentUserId';

  /// 一局结束只在本机记一笔，**不立刻**发消息、不立刻写记忆。
  /// 等用户退出游戏回到活动中心时，由 [flushPendingSummaries] 统一总结。
  Future<void> onGameFinished({
    required String game,
    required List<String> opponents,
    required bool win,
    bool tie = false,
    String detail = '',
  }) async {
    if (opponents.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = List<String>.from(prefs.getStringList(_pendingKey) ?? const []);
    raw.add(
      jsonEncode({
        'game': game,
        'names': opponents,
        'win': win,
        'tie': tie,
        'detail': detail,
        'at': DateTime.now().toIso8601String(),
      }),
    );
    // 只留最近 50 局，防止一直不回来攒太多
    while (raw.length > 50) {
      raw.removeAt(0);
    }
    await prefs.setStringList(_pendingKey, raw);
  }

  /// 回到活动中心时调用：把这段时间玩过的对局合并成一句总结，
  /// 陪你玩的每个角色各发一条消息 + 写进记忆，然后清空待发记录。
  Future<void> flushPendingSummaries() async {
    if (currentUserId.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    final raw = List<String>.from(prefs.getStringList(_pendingKey) ?? const []);
    if (raw.isEmpty) return;

    // 先清空，避免重复发送；发失败也不重试，宁可不发也不刷屏
    await prefs.remove(_pendingKey);

    // 角色 -> 游戏 -> 对局列表
    final Map<String, Map<String, List<_GameResult>>> byName = {};
    for (final item in raw) {
      try {
        final map = jsonDecode(item) as Map<String, dynamic>;
        final game = (map['game'] ?? '').toString();
        if (game.isEmpty) continue;
        final result = _GameResult(
          win: map['win'] == true,
          tie: map['tie'] == true,
          detail: (map['detail'] ?? '').toString(),
        );
        final names =
            (map['names'] as List?)?.map((e) => e.toString()) ?? const [];
        for (final name in names) {
          if (!characterConfigs.containsKey(name)) continue;
          byName
              .putIfAbsent(name, () => {})
              .putIfAbsent(game, () => [])
              .add(result);
        }
      } catch (e) {
        debugPrint('游戏结果解析失败: $e');
      }
    }

    for (final entry in byName.entries) {
      final name = entry.key;
      final games = entry.value;
      final config = characterConfigs[name];
      if (config == null || games.isEmpty) continue;

      final summary = _summaryLine(name, games);
      try {
        await Supabase.instance.client.from(config.chatTable).insert({
          'sender': 'ai',
          'message': summary,
          'create_time': DateTime.now().toIso8601String(),
          'user_id': currentUserId,
        });
        notifyDataChanged('chat');
      } catch (e) {
        debugPrint('游戏总结写入聊天失败: $e');
      }

      try {
        await _writeMemory(
          name: name,
          charId: config.dbCharId,
          value: _memoryValue(games),
        );
      } catch (e) {
        debugPrint('游戏总结写入记忆失败: $e');
      }
    }
  }

  /// 玩家回到活动中心时的一句话总结（按角色口吻）
  String _summaryLine(String name, Map<String, List<_GameResult>> games) {
    final parts = <String>[];
    for (final entry in games.entries) {
      // 去掉每句自带的句尾符号，统一由这里补，避免出现「？。」
      parts.add(
        _gameSummary(
          entry.key,
          entry.value,
        ).replaceFirst(RegExp(r'[。！？；，、\s]+$'), ''),
      );
    }
    final closing = _summaryClosing[name];
    final body = '${parts.join('；')}。';
    return closing == null ? body : '$body$closing';
  }

  /// 每个角色收尾的口头习惯，避免七个角色一模一样
  static const Map<String, String> _summaryClosing = {
    '莉莉': '下次还来玩嘛～',
    '言伶': '下次再玩。',
    '沈颜': '改天再陪你玩。',
    '陈斯年': '下次继续。',
    '谢意': '下次我认真点。',
    '白昇': '改天再打。',
    '司木楠': '回头再来。',
  };

  String _gameSummary(String game, List<_GameResult> list) {
    final wins = list.where((r) => r.win).length;
    final loses = list.where((r) => !r.win && !r.tie).length;
    final ties = list.where((r) => r.tie).length;

    if (game == gameDdz) {
      if (list.length == 1) {
        final r = list.first;
        final d = r.detail.isEmpty ? '' : '，${r.detail}';
        if (r.win) return '刚才那局斗地主你赢了$d，算你厉害';
        if (r.tie) return '这局斗地主打平$d，下次分个胜负';
        return ['刚才那局斗地主我赢了$d，服不服', '这局我手气好$d，再来一局'][_random.nextInt(2)];
      }
      final tail = loses > 0 ? '你赢了$wins局，输了$loses局' : '$wins局全赢，一局没让我';
      return '刚才陪你打了${list.length}局斗地主，$tail';
    }

    if (game != gameDraw) {
      if (list.length == 1) return _otherGameSummary(game, list.first);
      // 同一个角色连着玩了好几局：合并成一句，别只提第一局
      return '刚才陪你玩了${list.length}局$game，'
          '你赢$wins局，我赢$loses局${ties > 0 ? '，平$ties局' : ''}';
    }

    if (list.length == 1) {
      final r = list.first;
      final d = r.detail.isEmpty ? '' : '，${r.detail}';
      if (r.win) return '你画的我基本都猜到了$d，画功有进步';
      if (r.tie) return '你画我猜打平了$d，下次再分高下';
      return ['你画的那个我硬是没看出来$d，下次画慢点', '这局没猜出来$d，我认输'][_random.nextInt(2)];
    }
    final tail = loses > 0 ? '你赢了$wins轮，输了$loses轮' : '$wins轮全对，一局没让我';
    return '刚才玩了几轮你画我猜，$tail${ties > 0 ? '，还有$ties轮平' : ''}';
  }

  /// 除斗地主 / 你画我猜之外的其它小游戏（都是单局结算）
  String _otherGameSummary(String game, _GameResult r) {
    final d = r.detail.isEmpty ? '' : '，${r.detail}';
    if (r.tie) {
      final lines = {
        gameQuiz: '默契问答$d，勉强算了解我',
        gameGomoku: '五子棋下满了$d，谁也没赢',
        gameNumber: '猜数字$d',
        gameFlip: '翻牌配对打平$d，记性差不多',
        gameBlackjack: '21 点不赚不亏$d，下次分个胜负',
        gameIdiom: '成语接龙$d',
        gameDice: '吹牛骰打平$d，再来',
        gameAeroplane: '飞行棋$d，谁也没先到',
      };
      return lines[game] ?? '$game打平了$d';
    }
    if (r.win) {
      final lines = {
        gameQuiz: '默契问答$d，我的事你记得挺清楚',
        gameGomoku: '五子棋你赢了$d，算你厉害',
        gameNumber: '猜数字$d，这都被你读到了',
        gameFlip: '翻牌配对$d，你记性比我好',
        gameBlackjack: '21 点$d，手气不错',
        gameIdiom: '成语接龙$d，我接不上了',
        gameDice: '吹牛骰你留到了最后$d，胆子挺大',
        gameAeroplane: '飞行棋你先到终点$d，厉害',
      };
      return lines[game] ?? '$game你赢了$d';
    }
    final lines = {
      gameQuiz: '默契问答$d，我的事你得多记记',
      gameGomoku: '五子棋我赢了$d，再来一局？',
      gameNumber: '猜数字$d，差一点',
      gameFlip: '翻牌配对$d，这张我记住了',
      gameBlackjack: '21 点$d，我筹码比你多',
      gameIdiom: '成语接龙你卡住了$d',
      gameDice: '吹牛骰你开错了$d，下把看清楚',
      gameAeroplane: '飞行棋我先到终点了$d',
    };
    return lines[game] ?? '$game我赢了$d';
  }

  /// 写进记忆的事实句（第三人称，方便以后召回）
  String _memoryValue(Map<String, List<_GameResult>> games) {
    final parts = <String>[];
    for (final entry in games.entries) {
      final wins = entry.value.where((r) => r.win).length;
      final loses = entry.value.where((r) => !r.win && !r.tie).length;
      final ties = entry.value.where((r) => r.tie).length;
      parts.add(
        '${entry.key} ${entry.value.length}局，用户赢$wins局我赢$loses局'
        '${ties > 0 ? '平$ties局' : ''}',
      );
    }
    return '和用户玩${parts.join('；')}';
  }

  Future<void> _writeMemory({
    required String name,
    required int charId,
    required String value,
  }) async {
    const key = '事实·游戏';
    final uid = currentUserId;
    final existing = await Supabase.instance.client
        .from(characterMemoryTable)
        .select('id, value')
        .eq('character_id', charId)
        .eq('user_id', uid)
        .eq('key', key)
        .maybeSingle();

    if (existing != null) {
      final old = (existing['value'] ?? '').toString();
      final merged = old.isEmpty
          ? value
          : (old.contains(value) ? old : '$old；$value');
      await Supabase.instance.client
          .from(characterMemoryTable)
          .update({
            'value': merged.length > 180
                ? merged.substring(merged.length - 180)
                : merged,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('id', existing['id']);
    } else {
      await Supabase.instance.client.from(characterMemoryTable).insert({
        'character_id': charId,
        'user_id': uid,
        'key': key,
        'value': value,
        'created_at': DateTime.now().toIso8601String(),
      });
    }
  }

  // ==================== 角色主动邀请 ====================

  static const String _inviteDateKey = 'game_invite_date';

  /// 打开游戏页时掷一次：一天最多一次，25% 概率
  Future<String?> maybeInvite() async {
    final prefs = await SharedPreferences.getInstance();
    final today = todayLocalKey();
    if (prefs.getString(_inviteDateKey) == today) return null;
    if (_random.nextDouble() > 0.25) return null;
    final online = onlineCharacters;
    if (online.isEmpty) return null;
    final name = online[_random.nextInt(online.length)];
    await prefs.setString(_inviteDateKey, today);
    return name;
  }

  String inviteLine(String name, String game) {
    switch (name) {
      case '莉莉':
        return '陪我玩一局$game嘛，我保证不耍赖！';
      case '言伶':
        return '要不要来一局$game？我正好有空。';
      case '沈颜':
        return '$game，来一局？输的请客。';
      case '陈斯年':
        return '有空吗，来一局$game。';
      case '谢意':
        return '我在休息，来玩$game吗？';
      case '白昇':
        return '闲着也是闲着，来局$game？';
      case '司木楠':
        return '来一局$game吧，正好换换脑子。';
      default:
        return '来一局$game？';
    }
  }
}

/// 一局游戏的结果（本地暂存，退出游戏后再统一总结）
class _GameResult {
  const _GameResult({
    required this.win,
    required this.tie,
    required this.detail,
  });

  final bool win;
  final bool tie;
  final String detail;
}
