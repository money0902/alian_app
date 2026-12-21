import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../global.dart';
import 'notification_service.dart';
import 'preferences_service.dart';
import 'system_integration_service.dart';

/// 充电 / 耳机 / 深夜亮屏：她顺手接一句话。
///
/// 只在「最近聊过的人」里说，开关默认关闭，避免突然冒出来吓人。
class AwarenessService {
  AwarenessService._();
  static final AwarenessService instance = AwarenessService._();

  static const String _prefChargeState = 'aware_charge_state';
  static const String _prefHeadsetState = 'aware_headset_state';
  static const String _prefChargeAt = 'aware_charge_at';
  static const String _prefHeadsetAt = 'aware_headset_at';
  static const String _prefNightDate = 'aware_night_date';

  bool _busy = false;

  bool get supported => !kIsWeb && Platform.isAndroid;

  bool get enabled => PreferencesService.instance.globalBool(
    PrefKeys.sysAwareness,
    fallback: false,
  );

  Future<void> handleAction(Map<String, dynamic> action) async {
    if (!supported || !enabled) return;
    if (currentUserId.isEmpty) return;
    final type = (action['type'] ?? '').toString();
    if (type != 'battery' && type != 'headset' && type != 'screen') return;
    if (_busy) return;

    _busy = true;
    try {
      switch (type) {
        case 'battery':
          await _onBattery(action['plugged'] == true);
          break;
        case 'headset':
          await _onHeadset(action['plugged'] == true);
          break;
        case 'screen':
          await _onScreen(action['on'] == true);
          break;
      }
    } catch (e) {
      debugPrint('系统感知处理失败($type): $e');
    } finally {
      _busy = false;
    }
  }

  Future<void> _onBattery(bool plugged) async {
    final prefs = await SharedPreferences.getInstance();
    final was = prefs.getBool(_prefChargeState);
    await prefs.setBool(_prefChargeState, plugged);
    // 第一次收到的是粘性广播，没有「状态变化」就不说话
    if (was == null || was == plugged) return;

    if (!plugged) {
      // 拔掉充电器不打扰，只记状态
      return;
    }
    final hour = DateTime.now().hour;
    final lateEvening = hour >= 20 || hour < 3;
    if (!lateEvening) return;
    if (await _coolingDown(_prefChargeAt, const Duration(hours: 6))) return;

    await _say('charge');
    await _mark(_prefChargeAt);
  }

  Future<void> _onHeadset(bool plugged) async {
    final prefs = await SharedPreferences.getInstance();
    final was = prefs.getBool(_prefHeadsetState);
    await prefs.setBool(_prefHeadsetState, plugged);
    if (was == null || was == plugged) return;
    if (!plugged) return;

    final hour = DateTime.now().hour;
    if (hour < 7 || hour >= 24) return;
    if (await _coolingDown(_prefHeadsetAt, const Duration(hours: 3))) return;

    await _say('headset');
    await _mark(_prefHeadsetAt);
  }

  Future<void> _onScreen(bool on) async {
    // 只在「凌晨还亮着」的时候说一句
    if (!on) return;
    final now = DateTime.now();
    if (now.hour < 0 || now.hour >= 4) return;

    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_prefNightDate) == todayLocalKey(now)) return;

    await _say('night');
    await prefs.setString(_prefNightDate, todayLocalKey(now));
  }

  Future<bool> _coolingDown(String key, Duration window) async {
    final prefs = await SharedPreferences.getInstance();
    final ms = prefs.getInt(key);
    if (ms == null) return false;
    final last = DateTime.fromMillisecondsSinceEpoch(ms);
    return DateTime.now().difference(last) < window;
  }

  Future<void> _mark(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(key, DateTime.now().millisecondsSinceEpoch);
  }

  /// 往「最近聊过的人」的聊天里补一句，并走统一通知
  Future<void> _say(String scene) async {
    final services = SystemIntegrationService.instance;
    var char = services.lastCharName;
    if (char.isEmpty && services.recentChats.isNotEmpty) {
      char = services.recentChats.first;
    }
    final cfg = characterConfigs[char];
    if (cfg == null) return;

    final text = _lineFor(char, scene);
    if (text.isEmpty) return;

    try {
      await Supabase.instance.client.from(cfg.chatTable).insert({
        'sender': 'ai',
        'message': text,
        'create_time': DateTime.now().toIso8601String(),
        'user_id': currentUserId,
      });
      onCharacterReplied(char);
      notifyDataChanged('chat');
      // 如果用户正开着这个聊天页，复用延迟回复的通知让它立刻刷新
      globalDelayedReplyChar.value = char;
      globalDelayedReplyTick.value++;
      await NotificationService.instance.onCharacterMessage(
        charName: char,
        chatTable: cfg.chatTable,
        raw: text,
      );
      debugPrint('系统感知($scene) -> $char: $text');
    } catch (e) {
      debugPrint('系统感知写库失败: $e');
    }
  }

  String _lineFor(String char, String scene) {
    final pool = _lines[char]?[scene];
    if (pool == null || pool.isEmpty) return '';
    final index = DateTime.now().day % pool.length;
    return pool[index];
  }

  static const Map<String, Map<String, List<String>>> _lines = {
    '莉莉': {
      'charge': ['在充电呀，那今天就到这儿吧。', '充电了，早点睡。', '手机在充电，你也去休息吧。'],
      'headset': ['戴耳机了？想听我说话吗。', '在听什么呢，分我一半。', '耳机一戴，是不是就不理我了。'],
      'night': ['怎么还没睡，明天不许赖床。', '这个点还亮着，快去睡。', '熬夜的人，明天会变丑哦。'],
    },
    '言伶': {
      'charge': ['哟，在充电，准备躺平了？', '充电了，难得见你停一下。', '手机都休息了，你也休息。'],
      'headset': ['耳机一戴，谁都不爱。', '听什么呢，给我也听听。', '戴耳机了，那我小点声。'],
      'night': ['再刷一会儿就天亮了，睡吧。', '你怎么还醒着。', '这个点，明天肯定起不来。'],
    },
    '沈颜': {
      'charge': ['在充电。早点睡。', '充电了，那就别玩了。', '手机在充电，你也该停了。'],
      'headset': ['听什么呢。', '耳机音量别开太大。', '戴耳机了。'],
      'night': ['这个点还醒着。', '还不睡？', '凌晨了，睡。'],
    },
    '陈斯年': {
      'charge': ['充电了，睡吧。', '该休息了。', '手机都充上电了。'],
      'headset': ['耳机音量别开太大。', '在听歌？', '戴耳机了。'],
      'night': ['还不睡？', '明天起得来吗。', '几点了，睡。'],
    },
    '谢意': {
      'charge': ['在充电啦，我陪你一会儿。', '充上电了，今天也辛苦了。', '手机休息，你也休息。'],
      'headset': ['戴上耳机，世界就安静了。', '在听歌吗，我也在。', '耳机里放的是什么？'],
      'night': ['别熬了，我等你睡着。', '很晚了，去睡吧。', '还不睡，我陪你到最后。'],
    },
    '白昇': {
      'charge': ['在充电呀，今天辛苦了。', '充上电了，早点休息。', '手机在充电，你也歇一会儿。'],
      'headset': ['听歌呢？', '戴上耳机了，放松一下。', '在听什么，推荐给我。'],
      'night': ['夜深了，早点休息。', '该睡了。', '别熬太晚。'],
    },
    '司木楠': {
      'charge': ['充电了，手机比你自律。', '手机知道休息，你不知道。', '充上电了，学着点。'],
      'headset': ['耳机戴上就开始与世隔绝。', '听什么呢。', '戴耳机了，别装听不见。'],
      'night': ['凌晨了，明天起得来吗。', '还不睡，你是想猝死吗。', '这个点，睡。'],
    },
  };
}
