import 'dart:convert';
import 'dart:math';

import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'transfer_service.dart';
import '../services/intimacy_service.dart';

/// ==================== 礼物系统 ====================
///
/// 闭环：Love → 送礼物 → 加亲密度 → 角色当场回应
///       → 第二天发朋友圈 → 有一定概率回礼
///
/// 注意：Love 是「所有角色亲密度之和 + 收支明细之和」算出来的，
/// 所以送礼要同时做两件事：
///   1. 写一条负数 lovetransactions（扣 Love）
///   2. 给 fate_value 加亲密度（涨亲密）
/// 然后重算一次 balances，两边就一致了。

class GiftItem {
  const GiftItem({
    required this.key,
    required this.name,
    required this.emoji,
    required this.price,
    required this.affection,
    required this.desc,
    required this.replies,
  });

  final String key;
  final String name;
  final String emoji;

  /// 需要的 Love
  final int price;

  /// 送出去增加多少亲密度
  final int affection;

  /// 一句话说明
  final String desc;

  /// LLM 失败时的兜底回应
  final List<String> replies;
}

const List<GiftItem> giftCatalog = [
  GiftItem(
    key: 'milktea',
    name: '一杯热奶茶',
    emoji: '🧋',
    price: 6,
    affection: 3,
    desc: '三分糖，去冰。',
    replies: ['……你怎么知道我想喝这个。', '谢谢，我收下了。'],
  ),
  GiftItem(
    key: 'tanghulu',
    name: '一串糖葫芦',
    emoji: '🍡',
    price: 8,
    affection: 4,
    desc: '路边看到就顺手买了。',
    replies: ['这么甜的东西，你倒是记得我。', '哈，你还真买了。'],
  ),
  GiftItem(
    key: 'daisy',
    name: '一束小雏菊',
    emoji: '💐',
    price: 12,
    affection: 6,
    desc: '不隆重，但一直开着。',
    replies: ['花我插起来了，放窗边。', '谢谢……我会好好养着的。'],
  ),
  GiftItem(
    key: 'letter',
    name: '手写卡片',
    emoji: '💌',
    price: 18,
    affection: 8,
    desc: '字写得不好，但都是真的。',
    replies: ['我读了两遍。', '这个我收起来了，不还你。'],
  ),
  GiftItem(
    key: 'mug',
    name: '猫爪杯',
    emoji: '🐾',
    price: 22,
    affection: 9,
    desc: '杯底有一只猫爪。',
    replies: ['以后喝水就用它了。', '挺可爱的，跟你一样。'],
  ),
  GiftItem(
    key: 'scarf',
    name: '一条围巾',
    emoji: '🧣',
    price: 28,
    affection: 11,
    desc: '天冷了，别硬扛。',
    replies: ['我戴着呢，挺暖的。', '你倒是先想着我冷不冷。'],
  ),
  GiftItem(
    key: 'vinyl',
    name: '一张黑胶唱片',
    emoji: '💿',
    price: 36,
    affection: 14,
    desc: '你说过喜欢的那张。',
    replies: ['这张我找了好久。', '今晚就放它。'],
  ),
  GiftItem(
    key: 'starlight',
    name: '一盏星星灯',
    emoji: '✨',
    price: 42,
    affection: 16,
    desc: '关灯之后会亮一整晚。',
    replies: ['房间里现在都是星星。', '亮着的时候，像有人在等我。'],
  ),
  GiftItem(
    key: 'cake',
    name: '一个生日蛋糕',
    emoji: '🎂',
    price: 66,
    affection: 22,
    desc: '不是生日也可以吃。',
    replies: ['今天又不是我生日……但我很开心。', '许个愿吧，我陪你一起。'],
  ),
  GiftItem(
    key: 'ring',
    name: '一对戒指',
    emoji: '💍',
    price: 88,
    affection: 30,
    desc: '一人一只，谁也别摘。',
    replies: ['……你知道自己在送什么吧。', '我戴上了。你别反悔。'],
  ),
];

class GiftService {
  static final GiftService instance = GiftService._();
  GiftService._();

  final Random _random = Random();

  /// 送礼物。成功返回 {ok: true, reply: ...}；失败返回 {ok: false, error: ...}
  Future<Map<String, dynamic>> sendGift({
    required String characterName,
    required GiftItem gift,
    String note = '',
  }) async {
    if (currentUserId.isEmpty) {
      return {'ok': false, 'error': '请先登录'};
    }

    try {
      final config = characterConfigs[characterName];
      if (config == null) {
        return {'ok': false, 'error': '找不到这个角色'};
      }

      final balance = await refreshLove();
      if (balance < gift.price) {
        return {'ok': false, 'error': 'Love 不够，还差 ${gift.price - balance}'};
      }

      // 1) 原子扣款：失败就直接返回，不再用读到的旧余额覆盖
      final newBalance = await spendLove(gift.price);
      if (newBalance == null) {
        return {'ok': false, 'error': 'Love 不够，请刷新后重试'};
      }

      try {
        // 2) 加亲密度（按账号隔离，失败会抛）
        await IntimacyService.instance.add(config.dbCharId, gift.affection);
      } catch (e) {
        // 关键步骤失败：把 Love 原路退回，避免白扣
        await creditLove(gift.price);
        debugPrint('送礼关键步骤失败，已退回 Love: $e');
        return {'ok': false, 'error': '送礼失败，Love 已退回'};
      }

      // 3) 记账：失败只影响流水，不阻塞已经成功的送礼
      try {
        await Supabase.instance.client.from(lovetransactions).insert({
          'user_id': currentUserId,
          'transaction_type': 'expense',
          'amount': -gift.price,
          'description': '送给$characterName·${gift.name}',
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('礼物流水写入失败(不阻塞): $e');
      }

      // 3) 记录礼物（表还没建时不阻塞送礼本身，只是少了「第二天朋友圈/回礼」）
      try {
        await Supabase.instance.client.from('gift_records').insert({
          'user_id': currentUserId,
          'char_name': characterName,
          'char_id': config.dbCharId,
          'gift_key': gift.key,
          'gift_name': gift.name,
          'price': gift.price,
          'affection': gift.affection,
          'note': note,
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('礼物记录写入失败（请在 Supabase 执行 supabase/gift_records.sql）: $e');
      }

      // 4) 聊天里留两张消息：礼物卡片 + 角色回应
      //    这一步失败不回滚 Love：礼物已经送出，扣款是有效的
      final now = DateTime.now();
      var reply = '礼物已经送到啦';
      try {
        await Supabase.instance.client.from(config.chatTable).insert({
          'sender': 'user',
          'message': '[礼物:${gift.name}|${gift.price}|$note]',
          'create_time': now.toIso8601String(),
          'user_id': currentUserId,
        });

        final generated = await _generateReply(
          characterName: characterName,
          gift: gift,
          note: note,
        );
        if (generated.trim().isNotEmpty) reply = generated;

        await Supabase.instance.client.from(config.chatTable).insert({
          'sender': 'ai',
          'message': reply,
          'create_time': now.add(const Duration(seconds: 2)).toIso8601String(),
          'user_id': currentUserId,
        });
      } catch (e) {
        debugPrint('礼物消息写入失败: $e');
      }

      // 5) 通知界面刷新
      notifyDataChanged('chat');
      notifyDataChanged('gift');

      return {'ok': true, 'reply': reply};
    } catch (e) {
      debugPrint('送礼失败: $e');
      return {'ok': false, 'error': '送礼失败，请稍后再试'};
    }
  }

  Future<String> _generateReply({
    required String characterName,
    required GiftItem gift,
    String note = '',
  }) async {
    final profile = await getCharacter(characterName);
    final base = (profile?.baseSetting ?? '').trim();
    final dialogue = (profile?.dialogueSetting ?? '').trim();

    try {
      final res = await callZhipu(
        messages: [
          {
            'role': 'system',
            'content':
                '''
你是$characterName。
你的人设：${base.isEmpty ? '一个普通但真诚的人。' : base}
你的说话风格：${dialogue.isEmpty ? '口语化、简短。' : dialogue}

用户刚刚送了你一件礼物：${gift.name}（${gift.desc}）${note.isNotEmpty ? '，附带一句话：$note' : ''}。
请用你自己的方式回应，1 到 2 句话，总共不超过 40 字。
不要客套模板，不要说"感谢您的礼物"这种客服话，要有情绪、有细节。
只输出 JSON 字符串数组，例如 ["……你怎么知道我想要这个。","我收下了。"]
''',
          },
          {'role': 'user', 'content': '我送你的，收下吧。'},
        ],
      ).timeout(const Duration(seconds: 20));

      final data = json.decode(res.body);
      final choices = data['choices'];
      if (choices is List && choices.isNotEmpty) {
        final content = (choices[0]['message']?['content'] ?? '').toString();
        final lines = _parseLines(content);
        if (lines.isNotEmpty) {
          return lines.take(2).join(' ');
        }
        if (content.trim().isNotEmpty) return content.trim();
      }
    } catch (e) {
      debugPrint('礼物回应生成失败: $e');
    }

    return gift.replies[_random.nextInt(gift.replies.length)];
  }

  List<String> _parseLines(String content) {
    final text = content.trim();
    final start = text.indexOf('[');
    final end = text.lastIndexOf(']');
    if (start != -1 && end > start) {
      try {
        final list = json.decode(text.substring(start, end + 1));
        if (list is List) {
          return list
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList();
        }
      } catch (_) {}
    }
    return text
        .split('\n')
        .map((e) => e.replaceAll(RegExp(r'^["“]|["”]$'), '').trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  /// 和转账一致的读取方式：直接取 users.love，同步到全局
  Future<int> refreshLove() async {
    if (currentUserId.isEmpty) return globalLoveNotifier.value;
    try {
      final user = await Supabase.instance.client
          .from(tableusers)
          .select('love')
          .eq('id', currentUserId)
          .maybeSingle();
      final love = (user?['love'] as int?) ?? globalLoveNotifier.value;
      updateGlobalLove(love);
      return love;
    } catch (e) {
      debugPrint('读取 Love 失败: $e');
      return globalLoveNotifier.value;
    }
  }

  /// 启动时补做「第二天」的事：朋友圈晒礼物 + 偶尔回礼
  Future<void> processPendingGifts() async {
    if (currentUserId.isEmpty) return;

    try {
      final prefs = await SharedPreferences.getInstance();
      final today = todayLocalKey();
      final checkedKey = 'gift_pending_checked_${currentUserId}_$today';
      if (prefs.getString(checkedKey) == today) return;

      final rows = await Supabase.instance.client
          .from('gift_records')
          .select()
          .eq('user_id', currentUserId)
          .order('created_at', ascending: false)
          .limit(30);

      final now = DateTime.now();
      for (final row in rows) {
        final createdAt = DateTime.tryParse(
          (row['created_at'] ?? '').toString(),
        )?.toLocal();
        if (createdAt == null) continue;
        // 当天送的不打扰，隔一天再补
        if (now.difference(createdAt).inHours < 18) continue;

        final charName = (row['char_name'] ?? '').toString();
        final giftName = (row['gift_name'] ?? '礼物').toString();
        final recordId = row['id'];

        if (row['moment_posted'] != true) {
          await _postMoment(
            charName: charName,
            charId: (row['char_id'] as int?) ?? 0,
            giftName: giftName,
            note: (row['note'] ?? '').toString(),
          );
          await Supabase.instance.client
              .from('gift_records')
              .update({'moment_posted': true})
              .eq('id', recordId);
        }

        if (row['repaid'] != true && _random.nextDouble() < 0.3) {
          final amount = 5 + _random.nextInt(11);
          await TransferService.instance.sendTransfer(
            senderType: 'ai',
            senderName: charName,
            amount: amount,
            message: '回你的礼，收下。',
          );
          await Supabase.instance.client
              .from('gift_records')
              .update({'repaid': true})
              .eq('id', recordId);
        } else if (row['repaid'] != true) {
          // 这次不回礼也标记掉，避免每天反复掷骰子
          await Supabase.instance.client
              .from('gift_records')
              .update({'repaid': true})
              .eq('id', recordId);
        }
      }

      await prefs.setString(checkedKey, today);
    } catch (e) {
      debugPrint('处理礼物回礼失败: $e');
    }
  }

  Future<void> _postMoment({
    required String charName,
    required int charId,
    required String giftName,
    String note = '',
  }) async {
    final profile = await getCharacter(charName);
    final base = (profile?.baseSetting ?? '').trim();

    String content = '';
    try {
      final res = await callZhipu(
        messages: [
          {
            'role': 'system',
            'content':
                '''
你是$charName。${base.isEmpty ? '' : '你的人设：$base'}
昨天有人送了你「$giftName」${note.isNotEmpty ? '，还留了一句：$note' : ''}。
请写一条朋友圈，1 到 2 句话，不超过 45 字。
像真人随手发的，不要写"感谢某某送的礼物"这种客套话，不要加引号，不要写话题标签。
''',
          },
          {'role': 'user', 'content': '写吧。'},
        ],
      ).timeout(const Duration(seconds: 20));

      final data = json.decode(res.body);
      final choices = data['choices'];
      if (choices is List && choices.isNotEmpty) {
        content = (choices[0]['message']?['content'] ?? '').toString().trim();
        content = content.replaceAll(RegExp(r'^["“]|["”]$'), '').trim();
      }
    } catch (_) {}

    if (content.isEmpty) {
      content = note.isNotEmpty
          ? '昨天收到的$giftName，还有那句话。都留着。'
          : '昨天收到的$giftName，摆在那儿一整天了。';
    }

    try {
      await Supabase.instance.client.from(tableMoments).insert({
        'user_id': charId,
        'user_name': charName,
        'content': content,
        'created_at': DateTime.now().toIso8601String(),
      });
      notifyDataChanged('moment');
    } catch (e) {
      debugPrint('礼物朋友圈发布失败: $e');
    }
  }

  /// 最近送出的礼物（给礼物页展示）
  Future<List<Map<String, dynamic>>> recentGifts({int limit = 10}) async {
    if (currentUserId.isEmpty) return const [];
    try {
      final rows = await Supabase.instance.client
          .from('gift_records')
          .select()
          .eq('user_id', currentUserId)
          .order('created_at', ascending: false)
          .limit(limit);
      return List<Map<String, dynamic>>.from(rows);
    } catch (_) {
      return const [];
    }
  }

  /// 某个角色收到的礼物数
  Future<int> giftCountOf(String charName) async {
    if (currentUserId.isEmpty) return 0;
    try {
      final rows = await Supabase.instance.client
          .from('gift_records')
          .select('id')
          .eq('user_id', currentUserId)
          .eq('char_name', charName);
      return rows.length;
    } catch (_) {
      return 0;
    }
  }
}
