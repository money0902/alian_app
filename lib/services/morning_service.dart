import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../global.dart';
import 'notification_service.dart';
import 'period_service.dart';
import 'care_style.dart';
import 'preferences_service.dart';

/// 早上 8:59 的早安
///
/// App 在前台/启动时先把明早那句话生成好，用本地定时通知弹出来；
/// 不需要服务器，也不需要 App 一直开着。
///
/// 醒来打开 App 后，这句话会被补写进聊天记录，
/// 所以通知里看到的和聊天里看到的是同一句。
class MorningService {
  MorningService._();
  static final MorningService instance = MorningService._();

  static const String _prefAtBase = 'morning_pending_at';
  static const String _prefNameBase = 'morning_pending_name';
  static const String _prefTextBase = 'morning_pending_text';
  static const String _prefDateBase = 'morning_pending_date';
  static const String _prefDeliveredBase = 'morning_delivered_date';

  // 早安待发送内容按账号隔离：A 安排好的早安不能被 B 发出去
  String get _prefAt => '${_prefAtBase}_$currentUserId';
  String get _prefName => '${_prefNameBase}_$currentUserId';
  String get _prefText => '${_prefTextBase}_$currentUserId';
  String get _prefDate => '${_prefDateBase}_$currentUserId';
  String get _prefDelivered => '${_prefDeliveredBase}_$currentUserId';

  /// 谁来说早安：按日期轮换，不能让每个人都发（会变闹钟）
  static const List<String> _rotation = ['白昇', '莉莉', '言伶', '陈斯年'];

  /// 生成失败时的兜底，像人说的话
  static const Map<String, List<String>> _fallback = {
    '白昇': ['醒了就先喝口水。', '早安，今天别空着肚子。', '醒了跟我说一声。'],
    '莉莉': ['早安呀，今天也要好好吃饭～', '醒了吗？我给你留了早餐。', '早，今天想见你。'],
    '言伶': ['早，今天有什么安排？', '醒了就回我一句。', '早安，今天别太累。'],
    '陈斯年': ['起了就吃饭。', '早，今天几点出门？', '醒了告诉我。'],
  };

  bool _running = false;
  bool _delivering = false;

  /// 只补写已经到点的早安（点通知进来时先等它写完，聊天里就不会少这一句）
  Future<void> deliverPendingNow() async {
    if (_delivering) return;
    _delivering = true;
    try {
      await _deliverPending();
    } catch (e) {
      debugPrint('早安补写失败: $e');
    } finally {
      _delivering = false;
    }
  }

  /// 启动 / 回前台 / 定时任务都可以调，内部会判断要不要干活
  Future<void> tick() async {
    if (_running || currentUserId.isEmpty) return;
    _running = true;
    try {
      await deliverPendingNow();
      await _scheduleNext();
    } catch (e) {
      debugPrint('早安任务失败: $e');
    } finally {
      _running = false;
    }
  }

  /// 昨晚安排好的那句，今天到点后补写进聊天记录（不重复弹通知）
  Future<void> _deliverPending() async {
    final prefs = await SharedPreferences.getInstance();
    final atText = prefs.getString(_prefAt) ?? '';
    final name = prefs.getString(_prefName) ?? '';
    final text = prefs.getString(_prefText) ?? '';
    final date = prefs.getString(_prefDate) ?? '';
    if (atText.isEmpty || name.isEmpty || text.isEmpty) return;

    final at = DateTime.tryParse(atText);
    if (at == null || DateTime.now().isBefore(at)) return;
    if (prefs.getString(_prefDelivered) == date) return;

    final cfg = characterConfigs[name];
    if (cfg == null) return;

    try {
      await Supabase.instance.client.from(cfg.chatTable).insert({
        'sender': 'ai',
        'message': text,
        'create_time': at.toIso8601String(),
        'user_id': currentUserId,
      });
      // 写成功才标记已发，失败的话下次打开还能补上
      await prefs.setString(_prefDelivered, date);
      notifyDataChanged('system');
      onCharacterReplied(name);
      debugPrint('早安已补写进聊天: $name -> $text');
    } catch (e) {
      debugPrint('早安补写失败: $e');
    }
  }

  /// 用户重新打开「早安通知」时调用：清掉当天「已安排」标记，立刻重新排一次。
  /// 不然关掉再打开，因为标记还在，当天就不会再排了。
  Future<void> reschedule() async {
    // 先把已经到点、还没补写进聊天的那句落库，再重新安排
    await deliverPendingNow();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefDate);
    await prefs.remove(_prefAt);
    await tick();
  }

  /// 安排下一个 8:59
  Future<void> _scheduleNext() async {
    if (!PreferencesService.instance.globalBool(PrefKeys.notifyMorning)) return;

    final now = DateTime.now();

    var target = DateTime(now.year, now.month, now.day, 8, 59);
    if (!target.isAfter(now)) {
      target = target.add(const Duration(days: 1));
    }
    final dateKey = todayLocalKey(target);

    final prefs = await SharedPreferences.getInstance();
    final pendingDate = prefs.getString(_prefDate) ?? '';
    final pendingAt = prefs.getString(_prefAt) ?? '';
    // 已经安排过这个早上了，不重复生成、不重复打扰
    if (pendingDate == dateKey && pendingAt.isNotEmpty) return;

    final name = _pickName(target);
    final cfg = characterConfigs[name];
    if (cfg == null) return;
    final text = await _generate(name, target);
    if (text.isEmpty) return;

    await prefs.setString(_prefAt, target.toIso8601String());
    await prefs.setString(_prefName, name);
    await prefs.setString(_prefText, text);
    await prefs.setString(_prefDate, dateKey);

    await NotificationService.instance.scheduleMorning(
      charName: name,
      chatTable: cfg.chatTable,
      text: text,
      at: target,
    );
    debugPrint('早安已安排: $dateKey $name -> $text');
  }

  String _pickName(DateTime target) {
    final names = _rotation
        .where(characterConfigs.containsKey)
        // 偏好设置：关掉「早安问候」的角色不参与
        .where((n) {
          final id = characterConfigs[n]?.dbCharId;
          return id == null ||
              PreferencesService.instance.boolFor(id, PrefKeys.morningGreeting);
        })
        .toList();
    if (names.isEmpty) return '';
    final seed = target.year * 400 + target.month * 31 + target.day;
    return names[seed % names.length];
  }

  Future<String> _generate(String name, DateTime target) async {
    final cfg = characterConfigs[name];
    if (cfg == null) return '';

    try {
      final setting = await Supabase.instance.client
          .from(settingTable)
          .select()
          .eq('character_id', cfg.dbCharId)
          .maybeSingle();

      final period = PeriodService.instance.getPeriodContext(name);
      final care = careStyleHint(name, physical: period.isNotEmpty);

      final prompt =
          '''你是${cfg.name}，${cfg.gender}。
【人物设定】：${setting?['base_setting'] ?? ''}
【对话设定】：${setting?['dialogue_setting'] ?? ''}
【用户设定】：${setting?['self_setting'] ?? ''}$period$care
现在是${target.month}月${target.day}日早上 8:59，你刚醒，想到对方可能也刚起。
发一句早安，像真的发给喜欢的人那样：可以提一句今天、可以催她吃饭、可以只是很短的一句。
不超过 18 个字，不要问「在吗」，不要像闹钟，不要用表情符号，只输出这句话。''';

      final res = await callOpenRouter(
        messages: [
          {"role": "system", "content": prompt},
          {"role": "user", "content": "就按这个情境说一句。"},
        ],
        maxRetries: 1,
      );
      if (res.statusCode == 200) {
        final reply = extractReply(jsonDecode(res.body)).trim();
        if (reply.isNotEmpty && reply.length <= 30) return reply;
      }
    } catch (e) {
      debugPrint('早安生成失败($name): $e');
    }

    final pool = _fallback[name] ?? ['早安。'];
    return pool[DateTime.now().day % pool.length];
  }
}
