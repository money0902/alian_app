import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/services/direct_reply_service.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';
import 'package:alian_app_2_0/services/system_actions_service.dart';
import 'package:alian_app_2_0/services/system_integration_service.dart';

/// App 被杀掉时，通知栏「回复」会在后台 isolate 里回调到这里。
///
/// 后台拿不到 Activity、也不适合直接连数据库，
/// 所以只把「回给谁 + 回了什么」写进本地，等下次进 App 由 [DirectReplyService.flush] 补发。
@pragma('vm:entry-point')
void notificationTapBackground(NotificationResponse response) {
  if (response.actionId != 'reply') return;
  final text = response.input?.trim() ?? '';
  final payload = response.payload ?? '';
  if (text.isEmpty || payload.isEmpty) return;
  try {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
  } catch (_) {}
  unawaited(DirectReplyService.storePending(payload: payload, text: text));
}

/// 新消息系统通知（对话式横幅 + 头像 + 快捷按钮 + 点击进入聊天）
class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  /// 通知渠道。
  ///
  /// Android 8+ 一个渠道创建后声音/震动就改不了了，
  /// 所以以后要换铃声只要把这里的 `_v2` 改成 `_v3`，老用户不会被旧渠道卡住。
  static const String _channelMessages = 'alian_messages_v2';
  static const String _channelMorning = 'alian_morning_v2';
  static const String _channelNight = 'alian_night_v2';
  static const String _channelReminder = 'alian_reminder_v2';

  static const String groupChatName = '群聊';
  static const String groupChatTable = 'chat_logs_group';

  /// 通知里保留最近几条，做出「她在跟你连发」的对话感
  static const int _threadLimit = 3;

  final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  final Map<String, DateTime> _recent = {};

  /// 每个角色的最近几条消息（凑成 MessagingStyle 的对话）
  final Map<String, List<Message>> _threads = {};

  /// 头像字节缓存，避免每条通知都读一次 asset
  final Map<String, Uint8List> _avatarBytes = {};

  bool _initialized = false;
  bool _realtimeStarted = false;
  final List<RealtimeChannel> _channels = [];

  /// 通知开关 / 免打扰时段（本地保存，设置页可改）
  static const String prefNotifyEnabled = 'notify_enabled';
  static const String prefQuietStart = 'quiet_start_minutes';
  static const String prefQuietEnd = 'quiet_end_minutes';
  bool notifyEnabled = true;
  int? quietStartMinute;
  int? quietEndMinute;

  String? activeChat;
  bool appInForeground = true;

  /// 点通知后的跳转实现，由 main.dart 注入
  void Function(String charName, String chatTable)? onOpenChat;

  /// 冷启动时由通知拉起、待处理的 payload
  String? _pendingPayload;
  String? get takePendingPayload {
    final p = _pendingPayload;
    _pendingPayload = null;
    return p;
  }

  Future<void> init() async {
    if (_initialized || kIsWeb || !Platform.isAndroid) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    await _plugin.initialize(
      settings: const InitializationSettings(android: android),
      onDidReceiveNotificationResponse: (response) {
        final payload = response.payload ?? '';
        if (response.actionId == 'reply') {
          final input = response.input?.trim() ?? '';
          if (input.isNotEmpty && payload.isNotEmpty) {
            unawaited(
              DirectReplyService.instance.submit(payload: payload, text: input),
            );
          }
          return;
        }
        if (response.actionId == 'dnd') {
          unawaited(_handleDndAction());
          return;
        }
        if (response.actionId == 'snooze' && payload.isNotEmpty) {
          _snooze(payload);
          return;
        }
        if (payload.isEmpty) return;
        _dispatchPayload(payload);
      },
      onDidReceiveBackgroundNotificationResponse: notificationTapBackground,
    );

    final androidPlugin = _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();
    await _createChannels(androidPlugin);
    await androidPlugin?.requestNotificationsPermission();

    final launch = await _plugin.getNotificationAppLaunchDetails();
    if (launch?.didNotificationLaunchApp ?? false) {
      _pendingPayload = launch?.notificationResponse?.payload;
    }
    await _loadNotificationPrefs();
    _initialized = true;
  }

  Future<void> _createChannels(
    AndroidFlutterLocalNotificationsPlugin? android,
  ) async {
    if (android == null) return;
    try {
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          _channelMessages,
          '新消息',
          description: '角色发来的新消息',
          importance: Importance.max,
          playSound: true,
          enableVibration: true,
          vibrationPattern: Int64List.fromList(<int>[0, 400, 160, 400]),
          showBadge: true,
        ),
      );
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          _channelMorning,
          '早安',
          description: '每天早上的第一句话，可以单独关掉',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
          showBadge: false,
        ),
      );
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          _channelNight,
          '晚安',
          description: '睡前的一句晚安，可以单独关掉',
          importance: Importance.high,
          playSound: true,
          enableVibration: true,
          showBadge: false,
        ),
      );
      await android.createNotificationChannel(
        AndroidNotificationChannel(
          _channelReminder,
          '提醒',
          description: '签到、周报等提醒',
          importance: Importance.defaultImportance,
          playSound: true,
          enableVibration: false,
          showBadge: false,
        ),
      );
    } catch (e) {
      debugPrint('创建通知渠道失败: $e');
    }
  }

  Future<void> _loadNotificationPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      notifyEnabled = prefs.getBool(prefNotifyEnabled) ?? true;
      quietStartMinute = prefs.getInt(prefQuietStart);
      quietEndMinute = prefs.getInt(prefQuietEnd);
    } catch (_) {}
  }

  Future<void> setNotifyEnabled(bool enabled) async {
    notifyEnabled = enabled;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefNotifyEnabled, enabled);
  }

  /// 免打扰时段用「0~1439 分钟」存；传 null 表示关闭
  Future<void> setQuietHours(int? startMinute, int? endMinute) async {
    quietStartMinute = startMinute;
    quietEndMinute = endMinute;
    final prefs = await SharedPreferences.getInstance();
    if (startMinute == null || endMinute == null) {
      await prefs.remove(prefQuietStart);
      await prefs.remove(prefQuietEnd);
    } else {
      await prefs.setInt(prefQuietStart, startMinute);
      await prefs.setInt(prefQuietEnd, endMinute);
    }
  }

  bool _inQuietHours() {
    final start = quietStartMinute;
    final end = quietEndMinute;
    if (start == null || end == null || start == end) return false;
    final now = DateTime.now();
    final m = now.hour * 60 + now.minute;
    if (start < end) return m >= start && m < end;
    // 跨零点：23:00 ~ 08:00
    return m >= start || m < end;
  }

  void setActiveChat(String? name) {
    activeChat = name;
    if (name != null) {
      // 进了这个角色的聊天，未读清掉，桌面小组件的数字也跟着变
      unawaited(SystemIntegrationService.instance.clearUnread(name));
    }
  }

  bool _shouldNotify(String charName) {
    if (!_initialized) return false;
    if (!notifyEnabled) return false;
    if (_inQuietHours()) return false;
    if (appInForeground && activeChat == charName) return false;

    // 偏好设置：私聊 / 群聊分类开关 + 单角色静音
    final prefs = PreferencesService.instance;
    if (charName == groupChatName) {
      if (!prefs.globalBool(PrefKeys.notifyGroup)) return false;
    } else {
      if (!prefs.globalBool(PrefKeys.notifyPrivate)) return false;
      final charId = prefs.charIdOf(charName);
      if (charId != null && prefs.isMuted(charId)) return false;
    }
    return true;
  }

  /// 角色发来一条消息时调用（本地写入与 Realtime 两条链路都走这里，按内容去重）
  Future<void> onCharacterMessage({
    required String charName,
    required String chatTable,
    required String raw,
  }) async {
    final key = '$chatTable|$charName|$raw';
    final now = DateTime.now();
    final last = _recent[key];
    if (last != null && now.difference(last).inSeconds < 5) return;
    if (_recent.length > 200) _recent.clear();
    _recent[key] = now;

    final showContent = PreferencesService.instance.globalBool(
      PrefKeys.notifyShowContent,
    );
    final body = showContent ? previewOf(raw) : '你收到一条新消息';
    if (body.isEmpty) return;

    // 桌面小组件 / 未读角标：就算这次不弹通知（正在聊天、免打扰）也要更新
    final inThisChat = appInForeground && activeChat == charName;
    unawaited(
      SystemIntegrationService.instance.noteMessage(
        charName: charName,
        preview: body,
        countUnread: !inThisChat,
      ),
    );

    if (!_shouldNotify(charName)) return;

    // 同一角色的通知 id 固定：新消息覆盖旧的，看起来就是一个人在连发
    final id = charName.hashCode & 0x7fffffff;
    final thread = _appendThread(charName, body, now);
    final unread = SystemIntegrationService.instance.totalUnread;

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channelMessages,
        '新消息',
        channelDescription: '角色发来的新消息',
        importance: Importance.max,
        priority: Priority.max,
        category: AndroidNotificationCategory.message,
        playSound: true,
        enableVibration: true,
        vibrationPattern: Int64List.fromList(<int>[0, 400, 160, 400]),
        ticker: '新消息',
        groupKey: 'alian_$chatTable',
        onlyAlertOnce: false,
        autoCancel: true,
        // 角标数字（支持的启动器会显示在图标右上角）
        number: unread,
        largeIcon: await _avatarOf(charName),
        styleInformation: MessagingStyleInformation(
          _personOf(charName),
          conversationTitle: charName == groupChatName ? '群聊' : charName,
          groupConversation: charName == groupChatName,
          messages: thread,
        ),
        actions: <AndroidNotificationAction>[
          if (charName != groupChatName &&
              PreferencesService.instance.globalBool(PrefKeys.sysQuickReply))
            AndroidNotificationAction(
              'reply',
              '回复',
              showsUserInterface: false,
              cancelNotification: true,
              inputs: <AndroidNotificationActionInput>[
                AndroidNotificationActionInput(label: '回一句…'),
              ],
            ),
          const AndroidNotificationAction(
            'open',
            '去看看',
            showsUserInterface: true,
            cancelNotification: true,
          ),
          const AndroidNotificationAction('snooze', '稍后 10 分钟'),
        ],
      ),
    );

    try {
      await _plugin.show(
        id: id,
        title: charName == groupChatName ? 'Alian家族群聊' : charName,
        body: body,
        notificationDetails: details,
        payload: '$charName|$chatTable|$body',
      );
    } catch (e) {
      debugPrint('通知发送失败: $e');
    }
  }

  /// 「开勿扰」：没授权就跳系统设置，授权了就直接开
  Future<void> _handleDndAction() async {
    final actions = SystemActionsService.instance;
    if (!await actions.isDndGranted()) {
      await actions.openDndSettings();
      return;
    }
    final ok = await actions.setDnd(true);
    debugPrint(ok ? '已按通知按钮开启勿扰' : '开启勿扰失败');
  }

  /// 「稍后 10 分钟」：取消当前通知，10 分钟后再提醒一次
  Future<void> _snooze(String payload) async {
    if (!_initialized) return;
    final parts = payload.split('|');
    if (parts.isEmpty || parts.first.isEmpty) return;
    final charName = parts.first;
    final chatTable = parts.length > 1 ? parts[1] : '';
    final body = parts.length > 2 ? parts.sublist(2).join('|') : '你收到一条新消息';
    final title = charName == groupChatName ? 'Alian家族群聊' : charName;
    try {
      _ensureTimeZone();
      final at = DateTime.now().add(const Duration(minutes: 10));
      await _plugin.zonedSchedule(
        id: 9600 + (charName.hashCode & 0xff),
        title: title,
        body: body,
        scheduledDate: tz.TZDateTime.from(at, tz.local),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelMessages,
            '新消息',
            channelDescription: '角色发来的新消息',
            importance: Importance.max,
            priority: Priority.max,
            category: AndroidNotificationCategory.message,
            playSound: true,
            enableVibration: true,
            number: SystemIntegrationService.instance.totalUnread,
            largeIcon: await _avatarOf(charName),
            styleInformation: BigTextStyleInformation(body),
            actions: const <AndroidNotificationAction>[
              AndroidNotificationAction(
                'open',
                '去看看',
                showsUserInterface: true,
                cancelNotification: true,
              ),
            ],
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$charName|$chatTable|$body',
      );
    } catch (e) {
      debugPrint('稍后提醒失败: $e');
    }
  }

  List<Message> _appendThread(String charName, String text, DateTime at) {
    final list = _threads.putIfAbsent(charName, () => <Message>[]);
    list.add(Message(text, at, _personOf(charName)));
    while (list.length > _threadLimit) {
      list.removeAt(0);
    }
    return List<Message>.from(list);
  }

  /// 头像资源路径（群聊用群头像，找不到时退回 App 图标图）
  String _assetOf(String charName) {
    if (charName == groupChatName) return 'assets/image/qunzhong.png';
    return AlianImage[charName] ?? 'assets/image/alian.png';
  }

  Person _personOf(String charName) {
    return Person(
      name: charName == groupChatName ? '群聊' : charName,
      important: true,
      key: charName,
      icon: FlutterBitmapAssetAndroidIcon(_assetOf(charName)),
    );
  }

  Future<AndroidBitmap<Object>?> _avatarOf(String charName) async {
    final asset = _assetOf(charName);
    final cached = _avatarBytes[asset];
    if (cached != null) return ByteArrayAndroidBitmap(cached);
    try {
      final data = await rootBundle.load(asset);
      final raw = data.buffer.asUint8List();

      // 原图 500~900KB，直接走 MethodChannel 会撞 binder 1MB 上限，
      // 先缩到 192px 再发，一张只剩十几 KB。
      Uint8List? bytes;
      try {
        final decoded = img.decodeImage(raw);
        if (decoded != null) {
          final square = img.copyResizeCropSquare(
            decoded,
            size: 192,
            interpolation: img.Interpolation.linear,
          );
          bytes = img.encodeJpg(square, quality: 82);
        }
      } catch (e) {
        debugPrint('通知头像压缩失败($asset): $e');
      }
      bytes ??= raw.length <= 300 * 1024 ? raw : null;
      if (bytes == null) return null;

      _avatarBytes[asset] = bytes;
      return ByteArrayAndroidBitmap(bytes);
    } catch (e) {
      debugPrint('加载通知头像失败($asset): $e');
      return null;
    }
  }

  /// 定时早安：App 关着也能在第二天早上弹出
  Future<bool> scheduleMorning({
    required String charName,
    required String chatTable,
    required String text,
    required DateTime at,
  }) async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return false;
    if (!PreferencesService.instance.globalBool(PrefKeys.notifyMorning)) {
      return false;
    }
    try {
      _ensureTimeZone();
      final scheduled = tz.TZDateTime.from(at, tz.local);
      await _plugin.zonedSchedule(
        id: 9100,
        title: charName,
        body: text,
        scheduledDate: scheduled,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelMorning,
            '早安',
            channelDescription: '每天早上的第一句话',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            playSound: true,
            enableVibration: true,
            largeIcon: await _avatarOf(charName),
            styleInformation: BigTextStyleInformation(text),
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$charName|$chatTable|$text',
      );
      return true;
    } catch (e) {
      debugPrint('定时早安安排失败: $e');
      return false;
    }
  }

  /// 睡前晚安：22:50 左右安排好的那句，App 关着也能弹
  Future<bool> scheduleNight({
    required String charName,
    required String chatTable,
    required String text,
    required DateTime at,
  }) async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return false;
    if (!PreferencesService.instance.globalBool(PrefKeys.notifyNight)) {
      return false;
    }
    try {
      _ensureTimeZone();
      await _plugin.zonedSchedule(
        id: 9400,
        title: charName,
        body: text,
        scheduledDate: tz.TZDateTime.from(at, tz.local),
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channelNight,
            '晚安',
            channelDescription: '睡前的一句晚安',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.message,
            playSound: true,
            enableVibration: true,
            largeIcon: await _avatarOf(charName),
            styleInformation: BigTextStyleInformation(text),
            actions: <AndroidNotificationAction>[
              if (SystemActionsService.instance.dndEnabled)
                const AndroidNotificationAction(
                  'dnd',
                  '开勿扰',
                  // 需要拉起授权页，必须带界面；App 被杀时也能交给主 isolate 处理
                  showsUserInterface: true,
                ),
              const AndroidNotificationAction(
                'open',
                '去看看',
                showsUserInterface: true,
                cancelNotification: true,
              ),
            ],
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        payload: '$charName|$chatTable|$text',
      );
      return true;
    } catch (e) {
      debugPrint('晚安提醒安排失败: $e');
      return false;
    }
  }

  Future<void> cancelNight() async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return;
    try {
      await _plugin.cancel(id: 9400);
    } catch (_) {}
  }

  /// 关掉「早安通知」时取消已经排好的那条，避免关了还弹
  Future<void> cancelMorning() async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return;
    try {
      await _plugin.cancel(id: 9100);
    } catch (_) {}
  }

  /// 每日签到提醒（本地，App 关着也能弹；每天同一时间重复）
  Future<bool> scheduleCheckinReminder({int hour = 21, int minute = 0}) async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return false;
    // 签到提醒是「用户主动打开」的功能，默认关闭。
    // 两个设置页（个人中心 / 角色偏好）共用这个开关，读取时都用同一个 fallback。
    if (!PreferencesService.instance.globalBool(
      PrefKeys.notifyCheckin,
      fallback: false,
    )) {
      return false;
    }
    try {
      _ensureTimeZone();
      final now = tz.TZDateTime.now(tz.local);
      var scheduled = tz.TZDateTime(
        tz.local,
        now.year,
        now.month,
        now.day,
        hour,
        minute,
      );
      if (!scheduled.isAfter(now)) {
        scheduled = scheduled.add(const Duration(days: 1));
      }
      await _plugin.zonedSchedule(
        id: 9300,
        title: '今天还没签到哦',
        body: '来个人中心签到，把今天的 Love 收下吧~',
        scheduledDate: scheduled,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelReminder,
            '提醒',
            channelDescription: '签到、周报等提醒',
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
        matchDateTimeComponents: DateTimeComponents.time,
        payload: '签到|checkin',
      );
      return true;
    } catch (e) {
      debugPrint('签到提醒安排失败: $e');
      return false;
    }
  }

  Future<void> cancelCheckinReminder() async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return;
    try {
      await _plugin.cancel(id: 9300);
    } catch (_) {}
  }

  /// 周报好了：弹一条本地通知
  Future<void> showWeeklyReport(String body) async {
    if (!_initialized || kIsWeb || !Platform.isAndroid) return;
    if (!PreferencesService.instance.globalBool(PrefKeys.notifyWeekly)) return;
    try {
      await _plugin.show(
        id: 9200,
        title: '这周的关系周报',
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            _channelReminder,
            '提醒',
            channelDescription: '签到、周报等提醒',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.social,
            playSound: true,
            enableVibration: true,
            autoCancel: true,
          ),
        ),
        payload: '周报|weekly',
      );
    } catch (e) {
      debugPrint('周报通知失败: $e');
    }
  }

  /// 统一初始化时区数据，并把本机时区固定到东八区。
  /// 不做这一步时 tz.local 默认是 UTC，21:00 的提醒会在北京时间次日 05:00 才弹。
  void _ensureTimeZone() {
    tzdata.initializeTimeZones();
    try {
      tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));
    } catch (_) {}
  }

  /// 把消息协议转成通知里的预览文案
  String previewOf(String raw) {
    var text = raw.trim();
    if (text.startsWith('[图片:')) return '[图片]';
    if (text.startsWith('[语音:')) {
      final inner = text.substring(4);
      final body = inner.endsWith(']')
          ? inner.substring(0, inner.length - 1)
          : inner;
      final parts = body.split('|');
      final spoken = parts.length > 2 ? parts[2].trim() : '';
      return spoken.isEmpty ? '[语音]' : spoken;
    }
    if (text.startsWith('[转账:')) return '[转账]';
    final quote = RegExp(r'【回复.+?的消息】.+?\n([\s\S]*)$').firstMatch(text);
    if (quote != null) text = (quote.group(1) ?? text).trim();
    if (text.isEmpty) return '';
    return text.length > 60 ? '${text.substring(0, 60)}…' : text;
  }

  void _dispatchPayload(String payload) {
    final parts = payload.split('|');
    if (parts.isEmpty || parts.first.isEmpty) return;
    onOpenChat?.call(parts.first, parts.length > 1 ? parts[1] : '');
  }

  /// 订阅 Supabase 新消息（跨设备/他端写入也能提醒）
  Future<void> startRealtime() async {
    if (_realtimeStarted || kIsWeb) return;
    if (!_initialized) return;
    if (currentUserId.isEmpty) return;

    final tables = <String, String>{};
    for (final entry in characterConfigs.entries) {
      tables[entry.value.chatTable] = entry.key;
    }
    tables[groupChatTable] = groupChatName;

    _realtimeStarted = true;
    for (final entry in tables.entries) {
      final table = entry.key;
      final charName = entry.value;
      final channel = Supabase.instance.client
          .channel('alian_notify_$table')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: table,
            callback: (payload) {
              final row = payload.newRecord;
              if ((row['sender'] ?? '').toString() != 'ai') return;
              // 私聊 user_id 是 UUID，群聊是 INTEGER：两种都必须严格命中当前账号，
              // 无主消息（null / 空）一律不弹，避免旧账号消息串到新账号。
              if (table == groupChatTable) {
                final owner = row['user_id'];
                if (owner == null) return;
                if (int.tryParse(owner.toString()) != currentIntUserId) return;
              } else {
                final owner = (row['user_id'] ?? '').toString();
                if (owner.isEmpty || owner != currentUserId) return;
              }
              final raw = (row['message'] ?? '').toString();
              if (raw.isEmpty) return;
              onCharacterMessage(
                charName: charName,
                chatTable: table,
                raw: raw,
              );
            },
          )
          .subscribe();
      _channels.add(channel);
    }
  }

  /// 退出登录 / 切换账号时断开实时订阅，下次登录再重新订阅
  Future<void> stopRealtime() async {
    _realtimeStarted = false;
    final client = Supabase.instance.client;
    for (final channel in _channels) {
      try {
        await client.removeChannel(channel);
      } catch (_) {}
    }
    _channels.clear();
  }

  Future<void> cancelAll() async {
    if (!_initialized) return;
    try {
      await _plugin.cancelAll();
    } catch (_) {}
  }
}
