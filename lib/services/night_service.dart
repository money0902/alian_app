import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../global.dart';
import 'care_style.dart';
import 'notification_service.dart';
import 'period_service.dart';
import 'preferences_service.dart';

/// 睡前 22:50 的晚安
///
/// 和早安同一套思路：App 在前台/启动时先把今晚那句话生成好，
/// 用本地定时通知在 22:50 弹出来，不需要 App 一直开着。
/// 点通知进来会把这句话补写进聊天记录，通知里看到的和聊天里看到的是同一句。
class NightService {
  NightService._();
  static final NightService instance = NightService._();

  static const String _prefAtBase = 'night_pending_at';
  static const String _prefNameBase = 'night_pending_name';
  static const String _prefTextBase = 'night_pending_text';
  static const String _prefDateBase = 'night_pending_date';
  static const String _prefDeliveredBase = 'night_delivered_date';

  // 晚安待发送内容按账号隔离
  String get _prefAt => '${_prefAtBase}_$currentUserId';
  String get _prefName => '${_prefNameBase}_$currentUserId';
  String get _prefText => '${_prefTextBase}_$currentUserId';
  String get _prefDate => '${_prefDateBase}_$currentUserId';
  String get _prefDelivered => '${_prefDeliveredBase}_$currentUserId';

  /// 今晚谁来道晚安：按日期轮换，不让每个人都发
  static const List<String> _rotation = [
    '莉莉',
    '沈颜',
    '白昇',
    '谢意',
    '言伶',
    '司木楠',
    '陈斯年',
  ];

  /// 生成失败时的兜底
  static const Map<String, List<String>> _fallback = {
    '莉莉': ['早点睡，别熬夜了。', '晚安，梦里也要有我。', '睡啦，明天还想见你。', '盖好被子，晚安。'],
    '沈颜': ['该睡了。', '晚安，别看手机了。', '睡吧，明天再说。', '灯关了，晚安。'],
    '白昇': ['晚安，今天辛苦了。', '早点休息，明天见。', '睡吧，我在。', '别熬夜，晚安。'],
    '谢意': ['晚安，我陪你到睡着。', '该关机了，晚安。', '今晚也谢谢你。', '好好睡，晚安。'],
    '言伶': ['晚安，明天几点起？', '睡吧，别想太多。', '晚安，明天聊。', '早点睡。'],
    '司木楠': ['晚安，梦里见。', '睡了，明早叫你。', '该睡了，晚安。', '别熬了。'],
    '陈斯年': ['睡了。', '晚安，明天别迟到。', '关灯，睡。', '早点休息。'],
  };

  bool _running = false;
  bool _delivering = false;

  /// 点通知进来时先把昨晚那句补写进聊天
  Future<void> deliverPendingNow() async {
    if (_delivering) return;
    _delivering = true;
    try {
      await _deliverPending();
    } catch (e) {
      debugPrint('晚安补写失败: $e');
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
      debugPrint('晚安任务失败: $e');
    } finally {
      _running = false;
    }
  }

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
      await prefs.setString(_prefDelivered, date);
      notifyDataChanged('system');
      onCharacterReplied(name);
      debugPrint('晚安已补写进聊天: $name -> $text');
    } catch (e) {
      debugPrint('晚安补写失败: $e');
    }
  }

  /// 用户重新打开「晚安提醒」时调用：清掉当天「已安排」标记，立刻重新排一次。
  /// 关掉时 [NotificationService.cancelNight] 已经把通知撤了，
  /// 不重置标记的话，再次打开会以为今晚已经排过，今晚就不会再弹。
  Future<void> reschedule() async {
    await deliverPendingNow();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_prefDate);
    await prefs.remove(_prefAt);
    await tick();
  }

  /// 安排今晚的 22:50
  Future<void> _scheduleNext() async {
    if (!PreferencesService.instance.globalBool(PrefKeys.notifyNight)) return;

    final now = DateTime.now();
    var target = DateTime(now.year, now.month, now.day, 22, 50);
    if (!target.isAfter(now)) {
      target = target.add(const Duration(days: 1));
    }
    final dateKey = todayLocalKey(target);

    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_prefDate) == dateKey &&
        (prefs.getString(_prefAt) ?? '').isNotEmpty) {
      return;
    }

    final name = _pickName(target);
    final cfg = characterConfigs[name];
    if (cfg == null) return;
    final text = await _generate(name, target);
    if (text.isEmpty) return;

    await prefs.setString(_prefAt, target.toIso8601String());
    await prefs.setString(_prefName, name);
    await prefs.setString(_prefText, text);
    await prefs.setString(_prefDate, dateKey);

    await NotificationService.instance.scheduleNight(
      charName: name,
      chatTable: cfg.chatTable,
      text: text,
      at: target,
    );
    debugPrint('晚安已安排: $dateKey $name -> $text');
  }

  String _pickName(DateTime target) {
    final names = _rotation.where(characterConfigs.containsKey).toList();
    if (names.isEmpty) return '';
    final seed = target.year * 400 + target.month * 31 + target.day;
    // 和早安的轮换错开，同一天不会是同一个人在早晚各说一句
    return names[(seed + 3) % names.length];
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
现在是${target.month}月${target.day}日晚上 22:50，对方该睡了。
发一句晚安，像真的发给喜欢的人那样：可以催她睡觉、可以说一句今天、可以只是很短的一句。
不要问问题（她该睡了，不要让她回），不要用表情符号，不超过 16 个字，只输出这句话。''';

      final res = await callOpenRouter(
        messages: [
          {"role": "system", "content": prompt},
          {"role": "user", "content": "就按这个情境说一句。"},
        ],
        maxRetries: 1,
      );
      if (res.statusCode == 200) {
        final reply = extractReply(jsonDecode(res.body)).trim();
        if (reply.isNotEmpty && reply.length <= 28) return reply;
      }
    } catch (e) {
      debugPrint('晚安生成失败($name): $e');
    }

    final pool = _fallback[name] ?? ['晚安。'];
    return pool[DateTime.now().day % pool.length];
  }
}
