import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';

/// 和手机系统打交道的统一入口。
///
/// 现在负责三件事：
/// 1. 桌面图标长按快捷方式 / 小组件点击带过来的跳转动作；
/// 2. 其它 App 分享进来的文字和图片；
/// 3. 把「她刚才说了什么 / 有几条没看」同步到桌面小组件。
///
/// 原生侧实现在 `MainActivity.kt` + `AlianWidgetProvider.kt`。
class SystemIntegrationService {
  SystemIntegrationService._();
  static final SystemIntegrationService instance = SystemIntegrationService._();

  static const MethodChannel _channel = MethodChannel('alian/native');
  static const EventChannel _eventChannel = EventChannel('alian/native/events');

  static const String _prefChar = 'widget_char';
  static const String _prefStatus = 'widget_status';
  static const String _prefUnread = 'widget_unread';
  static const String _prefRecent = 'widget_recent';

  bool get supported => !kIsWeb && Platform.isAndroid;

  bool _started = false;

  /// 由 main.dart 注入，负责真正打开页面
  Future<void> Function(Map<String, dynamic> action)? onAction;

  String _lastChar = '';
  String _lastStatus = '';
  final Map<String, int> _unread = {};

  /// 最近聊过的角色（最多 3 个），用来做长按图标的动态快捷方式
  final List<String> _recent = [];

  int get totalUnread => _unread.values.fold(0, (a, b) => a + b);

  int unreadOf(String charName) => _unread[charName] ?? 0;

  String get lastCharName => _lastChar;

  List<String> get recentChats => List<String>.unmodifiable(_recent);

  /// 启动时调用一次。冷启动带过来的动作会在这里分发出去。
  Future<void> init() async {
    if (!supported || _started) return;
    _started = true;
    await _restore();

    try {
      _eventChannel.receiveBroadcastStream().listen((event) {
        if (event is Map) {
          _dispatch(Map<String, dynamic>.from(event));
        }
      });
    } catch (e) {
      debugPrint('系统事件通道订阅失败: $e');
    }

    try {
      final initial = await _channel.invokeMethod<Map>('getLaunchAction');
      if (initial != null) {
        _dispatch(Map<String, dynamic>.from(initial));
      }
    } catch (e) {
      debugPrint('读取启动动作失败: $e');
    }

    unawaited(syncWidget());
    unawaited(syncShortcuts());
  }

  void _dispatch(Map<String, dynamic> action) {
    final handler = onAction;
    if (handler == null) return;
    unawaited(handler(action));
  }

  // ==================== 未读 / 小组件 ====================

  /// 角色发来一条消息时调用（不弹通知也更新小组件）。
  Future<void> noteMessage({
    required String charName,
    required String preview,
    required bool countUnread,
  }) async {
    if (!supported) return;
    _lastChar = charName;
    if (preview.isNotEmpty) _lastStatus = preview;
    if (countUnread) {
      _unread[charName] = (_unread[charName] ?? 0) + 1;
    }
    await _persist();
    unawaited(syncWidget());
  }

  /// 打开某个角色的聊天：记成「最近聊的人」并把他的未读清零。
  Future<void> setLastChat(String charName) async {
    if (!supported) return;
    _lastChar = charName;
    _unread[charName] = 0;
    _rememberRecent(charName);
    await _persist();
    try {
      await _channel.invokeMethod('setLastChat', charName);
    } catch (e) {
      debugPrint('记录最近聊天失败: $e');
    }
    unawaited(syncWidget());
    unawaited(syncShortcuts());
  }

  void _rememberRecent(String charName) {
    if (charName.isEmpty || charName == '群聊') return;
    _recent.remove(charName);
    _recent.insert(0, charName);
    while (_recent.length > 3) {
      _recent.removeLast();
    }
  }

  /// 打开聊天但不动「最近聊天」（群聊等场景用）
  Future<void> clearUnread(String charName) async {
    if (!supported) return;
    if ((_unread[charName] ?? 0) == 0) return;
    _unread[charName] = 0;
    await _persist();
    unawaited(syncWidget());
  }

  /// 把当前状态推给桌面小组件
  Future<void> syncWidget() async {
    if (!supported) return;
    final unread = totalUnread;
    final charName = _lastChar.isEmpty ? '阿凉' : _lastChar;
    final status = unread > 0
        ? '$unread 条新消息等你回'
        : (_lastStatus.isEmpty ? '在想你' : _lastStatus);
    final avatar = _avatarOf(_lastChar);
    try {
      await _channel.invokeMethod('updateWidget', {
        'title': charName,
        'status': status,
        'unread': unread,
        'avatar': avatar,
      });
    } catch (e) {
      debugPrint('更新桌面小组件失败: $e');
    }
  }

  String _avatarOf(String charName) {
    if (charName.isEmpty) return 'assets/image/alian.png';
    if (charName == '群聊') return 'assets/image/qunzhong.png';
    return AlianImage[charName] ?? 'assets/image/alian.png';
  }

  /// 退出登录时调用：清掉未读和「最近聊的人」，桌面小组件回到初始状态
  Future<void> reset() async {
    _lastChar = '';
    _lastStatus = '';
    _unread.clear();
    _recent.clear();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_prefChar);
      await prefs.remove(_prefStatus);
      await prefs.remove(_prefUnread);
      await prefs.remove(_prefRecent);
    } catch (e) {
      debugPrint('清理小组件本地状态失败: $e');
    }
    await syncWidget();
    await clearShortcuts();
    // 纪念日组件也回到「未开启」，不然换号还显示上一个人的天数
    await updateDaysWidget(enabled: false, title: '陪着你', days: 0);
  }

  // ==================== 闹钟 / 倒计时 / 日程 ====================

  /// 原生返回："ok" 目标页 / "app" 只打开 App / "none" 没有可用页面。
  /// 兼容旧原生代码的 bool 返回值。
  String _pageResult(Object? raw) {
    if (raw is String) return raw;
    if (raw == true) return 'ok';
    return 'none';
  }

  /// 跳到系统时钟的新建闹钟页（零权限）
  Future<String> setAlarm({
    required int hour,
    required int minute,
    String label = 'alian',
  }) async {
    if (!supported) return 'none';
    try {
      return _pageResult(
        await _channel.invokeMethod<Object?>('setAlarm', {
          'hour': hour,
          'minute': minute,
          'label': label,
        }),
      );
    } catch (e) {
      debugPrint('定闹钟失败: $e');
      return 'none';
    }
  }

  /// 跳到系统计时器页（零权限）
  Future<String> setTimer({
    required int seconds,
    String label = 'alian',
  }) async {
    if (!supported) return 'none';
    try {
      return _pageResult(
        await _channel.invokeMethod<Object?>('setTimer', {
          'seconds': seconds,
          'label': label,
        }),
      );
    } catch (e) {
      debugPrint('设倒计时失败: $e');
      return 'none';
    }
  }

  /// 跳到系统日历的新建日程页（零权限）
  Future<String> addCalendarEvent({
    required String title,
    required int beginMillis,
    required int endMillis,
  }) async {
    if (!supported) return 'none';
    try {
      return _pageResult(
        await _channel.invokeMethod<Object?>('addCalendarEvent', {
          'title': title,
          'begin': beginMillis,
          'end': endMillis,
        }),
      );
    } catch (e) {
      debugPrint('加日程失败: $e');
      return 'none';
    }
  }

  // ==================== 勿扰 / 定位 ====================

  Future<bool> isDndGranted() async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('isDndGranted') ?? false;
    } catch (e) {
      debugPrint('读取勿扰授权失败: $e');
      return false;
    }
  }

  Future<void> openDndSettings() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('openDndSettings');
    } catch (e) {
      debugPrint('打开勿扰设置失败: $e');
    }
  }

  Future<bool> setDnd(bool on) async {
    if (!supported) return false;
    try {
      return await _channel.invokeMethod<bool>('setDnd', {'on': on}) ?? false;
    } catch (e) {
      debugPrint('切换勿扰失败: $e');
      return false;
    }
  }

  /// 申请定位权限并拿一次最后已知坐标（省电，不常驻监听）
  Future<({double lat, double lon})?> requestLocation() async {
    if (!supported) return null;
    try {
      final data = await _channel.invokeMethod<Map>('requestLocation');
      if (data == null) return null;
      if (data['granted'] != true) return null;
      final lat = (data['lat'] as num?)?.toDouble();
      final lon = (data['lon'] as num?)?.toDouble();
      if (lat == null || lon == null) return null;
      return (lat: lat, lon: lon);
    } catch (e) {
      debugPrint('定位失败: $e');
      return null;
    }
  }

  // ==================== 动态快捷方式 / 纪念日小组件 ====================

  /// 把最近聊的 3 个人推到长按图标的快捷方式里；开关关掉就清空
  Future<void> syncShortcuts() async {
    if (!supported) return;
    final enabled = PreferencesService.instance.globalBool(
      PrefKeys.sysShortcuts,
    );
    if (!enabled || _recent.isEmpty) {
      await clearShortcuts();
      return;
    }
    final items = _recent
        .map(
          (name) => {
            // 用 dbCharId 做 id：字符串 hashCode 每次启动可能不同，
            // 会让系统把同一个快捷方式当成新的
            'id':
                'alian_chat_${characterConfigs[name]?.dbCharId ?? name.codeUnits.fold<int>(0, (a, b) => a + b)}',
            'name': name,
            'avatar': _avatarOf(name),
          },
        )
        .toList();
    try {
      await _channel.invokeMethod('updateShortcuts', {'items': items});
    } catch (e) {
      debugPrint('更新长按快捷方式失败: $e');
    }
  }

  Future<void> clearShortcuts() async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('clearShortcuts');
    } catch (e) {
      debugPrint('清空长按快捷方式失败: $e');
    }
  }

  /// 纪念日小组件：enabled=false 时显示「未开启」，不删桌面组件
  Future<void> updateDaysWidget({
    required bool enabled,
    required String title,
    required int days,
    String subtitle = '',
    String avatar = '',
  }) async {
    if (!supported) return;
    try {
      await _channel.invokeMethod('updateDaysWidget', {
        'enabled': enabled,
        'title': title,
        'days': days,
        'subtitle': subtitle,
        'avatar': avatar,
      });
    } catch (e) {
      debugPrint('更新纪念日小组件失败: $e');
    }
  }

  // ==================== 本地持久化 ====================

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _lastChar = prefs.getString(_prefChar) ?? '';
      _lastStatus = prefs.getString(_prefStatus) ?? '';
      final raw = prefs.getString(_prefUnread);
      if (raw != null && raw.isNotEmpty) {
        final data = json.decode(raw);
        if (data is Map) {
          _unread.clear();
          data.forEach((key, value) {
            final count = (value as num?)?.toInt() ?? 0;
            if (count > 0) _unread[key.toString()] = count;
          });
        }
      }

      final recentRaw = prefs.getString(_prefRecent);
      _recent.clear();
      if (recentRaw != null && recentRaw.isNotEmpty) {
        final data = json.decode(recentRaw);
        if (data is List) {
          for (final item in data) {
            final name = item.toString();
            if (name.isNotEmpty && !_recent.contains(name)) _recent.add(name);
          }
        }
      }
      while (_recent.length > 3) {
        _recent.removeLast();
      }
    } catch (e) {
      debugPrint('恢复小组件状态失败: $e');
    }
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefChar, _lastChar);
      await prefs.setString(_prefStatus, _lastStatus);
      await prefs.setString(_prefUnread, json.encode(_unread));
      await prefs.setString(_prefRecent, json.encode(_recent));
    } catch (e) {
      debugPrint('保存小组件状态失败: $e');
    }
  }
}
