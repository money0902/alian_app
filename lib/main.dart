import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'pages/weather_service.dart';
import 'pages/weather_setting_page.dart';
import 'package:http/http.dart' as http;
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/config/secret_vault.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/pages/character_media_service.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'pages/char_group.dart';
import 'pages/chat_page.dart';
import 'pages/chat_search_page.dart';
import 'pages/momentsPage.dart';
import 'pages/activity.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'pages/login_page.dart';
import 'pages/profile_page.dart';
import 'pages/transfer_service.dart';
import 'pages/gift_service.dart';
import 'pages/voice_call_page.dart';
import 'services/voice_call_service.dart';
import 'pages/char_alian.dart';
import 'pages/weekly_report_page.dart';
import 'services/notification_service.dart';
import 'services/keep_alive_service.dart';
import 'services/character_life_engine.dart';
import 'services/period_service.dart';
import 'services/user_sync_service.dart';
import 'services/morning_service.dart';
import 'services/night_service.dart';
import 'services/system_integration_service.dart';
import 'services/system_actions_service.dart';
import 'services/awareness_service.dart';
import 'services/anniversary_service.dart';
import 'services/direct_reply_service.dart';
import 'services/weekly_report_service.dart';
import 'services/crash_log_service.dart';
import 'services/preferences_service.dart';
import 'services/appearance_service.dart';

import 'global.dart';

final GlobalKey<NavigatorState> appNavigatorKey = GlobalKey<NavigatorState>();

//启动
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 先从本机加密保险箱（Windows DPAPI）解密密钥到内存；未配置时静默降级为离线模式
  SecretVault.unlock();
  // 崩溃日志要最先装上，Supabase / 资源初始化阶段的异常也要能记下来
  await CrashLogService.instance.install();
  if (supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty) {
    try {
      await Supabase.initialize(url: supabaseUrl, anonKey: supabaseAnonKey);
    } catch (e) {
      debugPrint('Supabase 初始化失败，进入离线模式: $e');
    }
  } else {
    debugPrint('未配置加密密钥（dart tool/secrets_tool.dart set），以离线模式启动');
  }
  await preloadAllFixedCharacters();

  // 启动时恢复全局用户ID
  globalUserId = await getCurrentUserId();
  // 角色偏好开关先读进内存，后面定时器判断都是同步的
  await PreferencesService.instance.warmUp();
  // 字体大小等外观设置
  await AppearanceService.instance.load();

  // 头像 / 聊天背景 / 音色 / 已读等账号级数据先跟云端对齐
  unawaited(UserSyncService.instance.startupSync());

  // 经期数据先读一份，聊天提示词 / 生活引擎都要用
  unawaited(PeriodService.instance.refresh(force: true));

  // 延迟回复里「要照片」时用它补发（必须在恢复待发送消息之前注册）
  registerCharacterPhotoSender();

  // 恢复未发放的离线延迟回复（超时的立即发送）
  await initPendingDelayedReplies();
  // 对账兜底：聊天停在自己最后一句、又过了很久的，启动后补回一次
  unawaited(reconcileUnansweredReplies());
  // 恢复未发放的转账回复
  await initPendingTransferReplies();

  NotificationService.instance.onOpenChat = openChatFromNotification;
  await NotificationService.instance.init();
  // 之前开过签到提醒的，启动时补排一次：重装 / 清数据后系统里的定时通知会丢，
  // 只靠设置页那一次点击的话，之后每天都不会再响。
  if (PreferencesService.instance.globalBool(
    PrefKeys.notifyCheckin,
    fallback: false,
  )) {
    unawaited(NotificationService.instance.scheduleCheckinReminder(hour: 21));
  }
  KeepAliveService.instance.init();

  // 桌面快捷方式 / 小组件 / 其它 App 分享进来的内容
  SystemIntegrationService.instance.onAction = handleSystemAction;
  await SystemIntegrationService.instance.init();

  runApp(const MyApp());
  initGlobalReminder();
  _startBackgroundSupport();
  // 早安预生成 / 晚安预生成 / 周报自动生成：失败也不影响启动
  unawaited(MorningService.instance.tick());
  unawaited(NightService.instance.tick());
  unawaited(WeeklyReportService.instance.maybeAutoGenerate());
  // 通知栏回复（App 被杀时暂存的）补发一次
  unawaited(DirectReplyService.instance.flush());
  // 纪念日小组件 / 自动定位天气：开关都是一次性判断，失败不影响启动
  unawaited(AnniversaryService.instance.sync());
  unawaited(SystemActionsService.instance.refreshAutoWeatherIfEnabled());
}

Future<void> _startBackgroundSupport() async {
  if (!KeepAliveService.instance.supported) return;
  await KeepAliveService.instance.start();
  final prefs = await SharedPreferences.getInstance();
  if (!(prefs.getBool('keepalive_prompted') ?? false)) {
    await prefs.setBool('keepalive_prompted', true);
    await KeepAliveService.instance.requestPermissions();
  }
  NotificationService.instance.startRealtime();
}

void openChatFromNotification(String charName, String chatTable) async {
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) return;
  Widget page;
  if (charName == '周报') {
    page = const WeeklyReportPage();
  } else if (charName == NotificationService.groupChatName) {
    page = const CharGroupPage();
  } else if (characterConfigs.containsKey(charName)) {
    // 早安通知点进来时，先把这句话补写进聊天记录，再打开页面
    await MorningService.instance.deliverPendingNow();
    await NightService.instance.deliverPendingNow();
    await SystemIntegrationService.instance.setLastChat(charName);
    page = ChatPage(characterName: charName);
  } else {
    return;
  }
  navigator.push(MaterialPageRoute(builder: (_) => page));
}

/// 系统动作（长按快捷方式 / 桌面小组件 / 其它 App 分享）统一入口。
///
/// 冷启动时这个回调可能比 Navigator 还早，所以统一推迟到下一帧再跳转。
Future<void> handleSystemAction(Map<String, dynamic> action) async {
  final type = (action['type'] ?? '').toString();
  // 充电 / 耳机 / 亮屏：不需要跳页面，直接交给感知服务
  if (type == 'battery' || type == 'headset' || type == 'screen') {
    unawaited(AwarenessService.instance.handleAction(action));
    return;
  }
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(_openSystemAction(action));
  });
}

Future<void> _openSystemAction(Map<String, dynamic> action) async {
  final navigator = appNavigatorKey.currentState;
  if (navigator == null) return;
  final type = (action['type'] ?? '').toString();

  if (type == 'share') {
    await _openShareTarget(action);
    return;
  }

  final route = (action['route'] ?? '').toString();
  if (route == 'moments') {
    navigator.push(MaterialPageRoute(builder: (_) => const MomentsPage()));
    return;
  }
  if (route == 'checkin') {
    navigator.push(MaterialPageRoute(builder: (_) => const ProfilePage()));
    return;
  }

  final charName = (action['char'] ?? '').toString();
  final name = characterConfigs.containsKey(charName) ? charName : '莉莉';
  await SystemIntegrationService.instance.setLastChat(name);
  navigator.push(
    MaterialPageRoute(builder: (_) => ChatPage(characterName: name)),
  );
}

/// 别的 App 分享进来的图文：先选人，再带着内容打开聊天
Future<void> _openShareTarget(Map<String, dynamic> action) async {
  final context = appNavigatorKey.currentContext;
  final navigator = appNavigatorKey.currentState;
  if (context == null || navigator == null) return;

  final text = (action['text'] ?? '').toString().trim();
  final imagePath = (action['imagePath'] ?? '').toString().trim();
  if (text.isEmpty && imagePath.isEmpty) return;

  final names = characterConfigs.keys.toList();
  final maxHeight = MediaQuery.sizeOf(context).height * 0.5;
  final picked = await showModalBottomSheet<String>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => SafeArea(
      child: SizedBox(
        height: min(maxHeight, 88.0 * names.length + 56),
        child: Column(
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 16, 20, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(
                  '分享给谁？',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                itemCount: names.length,
                itemBuilder: (_, index) {
                  final name = names.elementAt(index);
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundImage: AssetImage(
                        AlianImage[name] ?? 'assets/image/alian.png',
                      ),
                    ),
                    title: Text(name),
                    onTap: () => Navigator.pop(ctx, name),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (picked == null) return;

  navigator.push(
    MaterialPageRoute(
      builder: (_) => ChatPage(
        characterName: picked,
        initialText: text.isEmpty ? null : text,
        initialImagePath: imagePath.isEmpty ? null : imagePath,
      ),
    ),
  );
}

/// 把「补发照片」的能力注册到全局（global.dart 不直接依赖页面层）
void registerCharacterPhotoSender() {
  globalCharacterPhotoSender =
      ({
        required String charName,
        required String chatTable,
        String? sceneHint,
      }) => CharacterMediaService.instance.sendPhotoMessage(
        charName: charName,
        chatTable: chatTable,
        sceneHint: sceneHint,
        category: 'system',
      );
}

void initGlobalReminder() {
  globalReminderTimer = Timer.periodic(const Duration(minutes: 1), (
    timer,
  ) async {
    await checkAllReminders();
  });
  // 启动全局主动聊天定时器
  initGlobalAutoTalk();
  // 启动全局朋友圈发圈定时器
  initGlobalMomentsAutoPost();
  // 启动随机转账定时器
  TransferService.instance.startRandomTransferTimer();
  // 启动角色状态唤醒器（离线角色偶尔想起你）
  startStatusWaker();
  // 启动角色生活引擎（偶发事件 / 行为触发 / 朋友圈补漏）
  unawaited(initCharacterLifeEngine());
  // 补做「昨天收到的礼物」：朋友圈晒礼物 / 偶尔回礼
  unawaited(GiftService.instance.processPendingGifts());
}

// ==================== 全局主动聊天 ====================
bool _autoTalkRunning = false;

// 本轮运行内每个角色的上次主动聊天时间（退出 App 后自动清零，重新计时）
final Map<int, DateTime> _autoTalkLastTime = {};

void initGlobalAutoTalk() {
  globalAutoTalkTimer = Timer.periodic(const Duration(seconds: 30), (
    timer,
  ) async {
    await checkAutoTalk();
  });
}

// ==================== 全局朋友圈发圈 ====================
final Map<String, DateTime> _momentsLastPostTime = {};

void initGlobalMomentsAutoPost() {
  // 每60秒检查一次是否有角色该发圈了
  Timer.periodic(const Duration(seconds: 60), (timer) async {
    await _checkMomentsAutoPost();
  });
}

Future<void> _checkMomentsAutoPost() async {
  if (currentUserId.isEmpty) return;

  final intervals = {
    '莉莉': 30,
    '言伶': 230,
    '沈颜': 240,
    '陈斯年': 300,
    '谢意': 180,
    '白昇': 360,
    '司木楠': 200,
  };

  final now = DateTime.now();

  for (final entry in intervals.entries) {
    final charName = entry.key;
    final intervalMinutes = entry.value;

    // 偏好设置：关掉「自动发朋友圈」的角色跳过
    final charId = characterConfigs[charName]?.dbCharId;
    if (charId != null &&
        !PreferencesService.instance.boolFor(
          charId,
          PrefKeys.momentsAutoPost,
        )) {
      continue;
    }

    final last = _momentsLastPostTime[charName];
    if (last == null) {
      _momentsLastPostTime[charName] = now;
      continue;
    }

    final diff = now.difference(last);
    if (diff.inMinutes >= intervalMinutes) {
      await _globalAiPostMoment(charName);
      _momentsLastPostTime[charName] = DateTime.now();
    }
  }
}

Future<void> _globalAiPostMoment(String charName) async {
  try {
    final chars = await Supabase.instance.client.from(settingTable).select();
    final char = chars.firstWhere(
      (c) => c['character_name'] == charName,
      orElse: () => {},
    );
    if (char.isEmpty) return;

    final baseSetting = char['base_setting'] ?? '';
    final prompt =
        """你是${char['character_name']}，$baseSetting。写一条20字以内的中文朋友圈，无英文、无表情、无乱码，自然真实。""";

    final response = await callOpenRouter(
      messages: [
        {'role': 'system', 'content': '你是一个朋友圈内容生成器'},
        {'role': 'user', 'content': prompt},
      ],
    );

    if (response.statusCode != 200) return;

    final data = json.decode(response.body);
    final choices = data['choices'] ?? [];
    if (choices.isEmpty) return;
    final reply = (choices[0]['message']?['content'] ?? '').toString().trim();
    if (reply.isEmpty) return;

    final content = reply.length > 40 ? reply.substring(0, 40) : reply;

    if (content.isNotEmpty) {
      // 真人感：内置角色有概率把这条朋友圈变成"随手拍图文"
      if (characterConfigs.containsKey(charName) &&
          Random().nextDouble() < momentPhotoChance) {
        final photo = await CharacterMediaService.instance.generateMomentPhoto(
          charName,
        );
        if (photo != null) {
          final scene = (photo['scene'] ?? '').toString();
          final caption = await CharacterMediaService.instance
              .generateMomentCaption(charName, scene);
          await Supabase.instance.client.from(tableMoments).insert({
            'user_id': char['id'],
            'user_name': charName,
            'content': caption,
            'image_url': photo['url'],
            'type': 'image',
            'created_at': DateTime.now().toIso8601String(),
          });
          notifyDataChanged('moment');
          debugPrint("图文朋友圈已发送: $charName -> $caption");
          return;
        }
      }

      await Supabase.instance.client.from(tableMoments).insert({
        'user_id': char['id'],
        'user_name': charName,
        'content': content,
        'created_at': DateTime.now().toIso8601String(),
      });
      // 后台角色发圈 → 朋友圈页实时刷新
      notifyDataChanged('moment');
    }
  } catch (e) {
    debugPrint("全局朋友圈发圈失败($charName): $e");
  }
}

Future<void> checkAutoTalk() async {
  if (_autoTalkRunning) return;
  if (currentUserId.isEmpty) return;
  _autoTalkRunning = true;

  try {
    final now = DateTime.now();

    // 找出所有到期的角色，逐个发送（不再只发一条）
    final prefs = PreferencesService.instance;
    for (final entry in characterConfigs.entries) {
      final config = entry.value;
      // 偏好设置：关掉主动消息的角色直接跳过
      if (!prefs.autoMessageEnabled(config.dbCharId)) continue;
      final last = _autoTalkLastTime[config.charId];
      if (last == null) {
        _autoTalkLastTime[config.charId] = now;
        continue;
      }
      final diff = now.difference(last);
      // 频率：低频拉长 3 倍，高频缩短到 0.4 倍
      final requiredSeconds =
          (config.inactiveSeconds * prefs.intervalFactor(config.dbCharId))
              .round();
      if (diff.inSeconds >= requiredSeconds) {
        await _sendAutoTalkMessage(config);
        _autoTalkLastTime[config.charId] = DateTime.now();
      }
    }
  } catch (e) {
    debugPrint("全局主动聊天失败: $e");
  } finally {
    _autoTalkRunning = false;
  }
}

Future<void> _sendAutoTalkMessage(CharacterConfig config) async {
  try {
    final setting = await Supabase.instance.client
        .from(settingTable)
        .select()
        .eq('character_id', config.dbCharId)
        .limit(1)
        .maybeSingle();
    if (setting == null) return;

    final baseSetting = setting['base_setting'] ?? '';
    final dialogueSetting = setting['dialogue_setting'] ?? '';
    final eventSetting = setting['event_setting'] ?? '';
    final selfSetting = setting['self_setting'] ?? '';
    final expCtx = await loadExperienceContext(config.name);
    final periodCtx = PeriodService.instance.getPeriodContext(config.name);

    final prompt =
        """你是${config.name}，${config.gender}。
【人物设定】：$baseSetting
【对话设定】：$dialogueSetting
【共同经历】：$eventSetting
【用户设定】：$selfSetting$expCtx$periodCtx
现在你和用户有一段时间没聊天了，你想主动给对方发一条消息。
要求：自然、简短，不超过20字。直接说内容，不要打招呼，要符合你的人设。""";

    final res = await callOpenRouter(
      messages: [
        {"role": "system", "content": prompt},
        {"role": "user", "content": "请发送一条简短的主动消息。"},
      ],
      maxRetries: 2,
    );

    if (res.statusCode != 200) return;

    final result = json.decode(res.body);
    final reply = extractReply(result);
    if (reply.isEmpty) return;

    await Supabase.instance.client.from(config.chatTable).insert({
      "sender": "ai",
      "message": reply,
      "create_time": DateTime.now().toIso8601String(),
      "user_id": currentUserId,
    });

    onCharacterReplied(config.name);
    NotificationService.instance.onCharacterMessage(
      charName: config.name,
      chatTable: config.chatTable,
      raw: reply,
    );
    // 后台主动聊天落库 → 聊天列表实时刷新
    notifyDataChanged('system');

    // 真人感：30% 概率随手拍，20% 概率语音条（都可在偏好设置里关闭）
    final rnd = Random();
    final prefs = PreferencesService.instance;
    final isBuiltin = characterConfigs.containsKey(config.name);
    if (isBuiltin) {
      if (prefs.boolFor(config.dbCharId, PrefKeys.sendPhoto) &&
          rnd.nextDouble() < photoChanceOnProactive) {
        await Future.delayed(Duration(seconds: 2 + rnd.nextInt(4)));
        await CharacterMediaService.instance.sendPhotoMessage(
          charName: config.name,
          chatTable: config.chatTable,
          category: 'system',
        );
        return;
      }
      if (prefs.boolFor(config.dbCharId, PrefKeys.sendVoice) &&
          rnd.nextDouble() < voiceChanceOnProactive) {
        await Future.delayed(Duration(seconds: 1 + rnd.nextInt(2)));
        await CharacterMediaService.instance.sendVoiceMessage(
          charName: config.name,
          chatTable: config.chatTable,
          text: reply.length > 80 ? reply.substring(0, 80) : reply,
          category: 'system',
        );
        return;
      }
    }

    debugPrint("主动消息已发送: ${config.name} -> $reply");
  } catch (e) {
    debugPrint("发送主动消息失败(${config.name}): $e");
  }
}

void disposeGlobalTimers() {
  resetGlobalRuntimeState();
  TransferService.instance.stopRandomTransferTimer();
}

bool _reminderRunning = false;

/// 同一分钟里 60 秒定时器可能被触发两次（前后台切换 / 系统调度抖动），
/// 这里按「习惯 id + 时间」记一笔，避免同一条提醒连发两遍。
String _habitReminderDay = '';
final Set<String> _habitReminderSentToday = <String>{};

Future<void> checkAllReminders() async {
  if (_reminderRunning) return;
  _reminderRunning = true;

  try {
    final uid = currentUserId;
    if (uid.isEmpty) return;

    // 偏好设置：关掉习惯提醒后不再发这类消息
    if (!PreferencesService.instance.globalBool(PrefKeys.notifyHabit)) return;

    final today = DateTime.now();
    final dayKey = '${today.year}-${today.month}-${today.day}';
    if (_habitReminderDay != dayKey) {
      _habitReminderDay = dayKey;
      _habitReminderSentToday.clear();
    }

    final now = TimeOfDay.now();
    final currentTimeStr =
        "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";

    final habits = await Supabase.instance.client
        .from(habitreminder)
        .select()
        .eq('user_id', uid)
        .timeout(const Duration(seconds: 15));

    for (final habit in habits) {
      if (habit['remind_time'] != currentTimeStr) continue;
      final mark = '${habit['id'] ?? habit['target_alian']}|$currentTimeStr';
      if (_habitReminderSentToday.contains(mark)) continue;
      _habitReminderSentToday.add(mark);
      await sendReminderMessage(habit['target_alian'], habit['habit']);
    }
  } catch (e) {
    debugPrint("全局提醒失败: $e");
  } finally {
    _reminderRunning = false;
  }
}

Future<void> sendReminderMessage(String name, String habit) async {
  final config = getConfigByName(name);
  if (config == null) return;
  final table = config.chatTable;
  final charId = config.dbCharId;

  try {
    final setting = await Supabase.instance.client
        .from(settingTable)
        .select()
        .eq('character_id', charId)
        .limit(1)
        .maybeSingle();
    if (setting == null) return;

    final prompt =
        "你是$name，${setting['base_setting']} ${setting['dialogue_setting']}，请温柔提醒用户：$habit，30字内。";

    final res = await callOpenRouter(
      messages: [
        {"role": "system", "content": prompt},
        {"role": "user", "content": habit},
      ],
      maxRetries: 2,
    );

    final result = json.decode(res.body);
    final reply = extractReply(result);
    if (reply.isEmpty) return;

    await Supabase.instance.client.from(table).insert({
      "sender": "ai",
      "message": reply,
      "create_time": DateTime.now().toIso8601String(),
      "user_id": currentUserId,
    });

    onCharacterReplied(name);
    // 习惯提醒落库 → 聊天列表实时刷新
    notifyDataChanged('system');
  } catch (e) {
    debugPrint("发送提醒失败：$e");
  }
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});

  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final pending = NotificationService.instance.takePendingPayload;
      if (pending != null && pending.isNotEmpty) {
        openChatFromNotification(
          pending.split('|').first,
          pending.split('|').length > 1 ? pending.split('|')[1] : '',
        );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    NotificationService.instance.appInForeground =
        state == AppLifecycleState.resumed;
    if (state == AppLifecycleState.detached) {
      // App 被杀掉时才清零计时（切后台/回前台都不要清）
      onAppBackgrounded();
    } else if (state == AppLifecycleState.resumed) {
      onAppResumed();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String>(
      valueListenable: AppearanceService.instance.fontLevel,
      builder: (context, _, __) {
        return MaterialApp(
          title: 'Alian',
          navigatorKey: appNavigatorKey,
          theme: buildAppTheme(),
          builder: (context, child) {
            final scale = AppearanceService.instance.textScale;
            final mq = MediaQuery.of(context);
            if (scale == 1.0) return child ?? const SizedBox.shrink();
            return MediaQuery(
              data: mq.copyWith(textScaler: TextScaler.linear(scale)),
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: const WithForegroundTask(child: AuthCheckPage()),
          debugShowCheckedModeBanner: false,
        );
      },
    );
  }
}

/// App 进入后台/被关闭：停止所有后台计时（自动聊天与延迟回复下次启动重新计算）
void onAppBackgrounded() {
  _autoTalkLastTime.clear();
  cancelPendingDelayedReplies();
}

/// App 回到前台：恢复未发放的延迟回复（超时的立即发送）
Future<void> onAppResumed() async {
  NotificationService.instance.startRealtime();
  await initPendingDelayedReplies();
  unawaited(reconcileUnansweredReplies());
  await initPendingTransferReplies();
  unawaited(MorningService.instance.tick());
  unawaited(NightService.instance.tick());
  unawaited(WeeklyReportService.instance.maybeAutoGenerate());
  unawaited(SystemIntegrationService.instance.syncWidget());
  unawaited(DirectReplyService.instance.flush());
  unawaited(AnniversaryService.instance.sync());
  unawaited(SystemActionsService.instance.refreshAutoWeatherIfEnabled());
}

class ChatListPage extends StatefulWidget {
  const ChatListPage({super.key});

  @override
  State<ChatListPage> createState() => _ChatListPageState();
}

class _PollResult {
  final String name;
  final Map<String, dynamic>? msg;
  final int unread;
  _PollResult(this.name, this.msg, this.unread);
}

class _ChatListPageState extends State<ChatListPage>
    with SingleTickerProviderStateMixin {
  int _selectedIndex = 1;
  late ScrollController _weatherController;
  late AnimationController _weatherScrollController;
  Map<String, Map<String, dynamic>> _lastMessages = {};
  Map<String, int> _unreadCounts = {};
  late Future<String> _weatherFuture;
  Timer? _refreshTimer;
  Map<String, DateTime> _lastReadTimes = {};
  bool _settingsPulled = false;
  int _momentBadge = 0;

  // 数据变更总线：聊天消息写库后立即刷新，不再干等 30 秒轮询
  late final DataRefreshWatcher _dataWatcher;

  final List<ChatItem> chatList = [
    ChatItem(
      avatarType: AvatarType.icon,
      icon: Icons.group,
      title: 'Alian家族群聊',
      subtitle: '系统: 来群聊打个招呼吧~',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 1,
      title: '莉莉',
      subtitle: '你的专属AI恋人 💖',
      time: '刚刚',
      bgColor: AppColors.pinkLine,
      isHighlight: true,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 2,
      title: '言伶',
      subtitle: '专属恋人在线 💖',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 3,
      title: '沈颜',
      subtitle: '专属恋人在线 💖',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 4,
      title: '陈斯年',
      subtitle: '专属恋人在线 💖',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 5,
      title: '谢意',
      subtitle: '专属恋人在线 💖',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 6,
      title: '白昇',
      subtitle: '专属恋人在线 💖',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
    ChatItem(
      avatarType: AvatarType.number,
      number: 7,
      title: '司木楠',
      subtitle: '专属恋人在线 💖',
      time: '刚刚',
      bgColor: AppColors.pinkSoft,
    ),
  ];

  @override
  void initState() {
    super.initState();
    _weatherController = ScrollController();
    _weatherScrollController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    )..repeat();

    _loadLastMessage();
    _loadMomentBadge();

    // 修复：改为30秒轮询，减少请求压力
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (timer) {
      if (mounted) _loadLastMessage();
      if (mounted) _loadMomentBadge();
      if (mounted) _maybeIncomingCall();
    });

    _weatherFuture = WeatherService().getWeather();

    globalStatusTick.addListener(_onStatusTick);

    // 聊天/群聊/朋友圈/后台任务写库后，防抖 400ms 立即刷新
    _dataWatcher = DataRefreshWatcher(
      categories: const {'chat', 'group', 'system', 'moment'},
      onRefresh: () async {
        await _loadLastMessage();
        await _loadMomentBadge();
      },
    )..attach();
  }

  /// 状态变化时刷新聊天列表的在线/离线显示
  void _onStatusTick() {
    if (!mounted) return;
    // 状态机可能在 build 期间被调用（列表里读状态），
    // 这时直接 setState 会报「build 期间 setState」，推迟到本帧结束后再刷。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  bool _incomingCallShowing = false;

  /// 聊天列表可见时，偶尔接到一通电话（每天最多一次）
  Future<void> _maybeIncomingCall() async {
    if (_incomingCallShowing || !mounted) return;
    final route = ModalRoute.of(context);
    if (route == null || !route.isCurrent) return;

    final name = await VoiceCallService.instance.pickIncomingCall();
    if (name == null || !mounted) return;

    _incomingCallShowing = true;
    await Navigator.push(
      context,
      PageRouteBuilder(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 260),
        pageBuilder: (_, __, ___) =>
            VoiceCallPage(characterName: name, outgoing: false),
        transitionsBuilder: (_, animation, __, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
    _incomingCallShowing = false;
    if (mounted) await _loadLastMessage();
  }

  // 缓存角色名到表名的映射（只构建一次）
  static final Map<String, String> _charTableMap = {
    'Alian家族群聊': chatTable,
    '莉莉': charalianseven,
    '言伶': charalianone,
    '沈颜': charaliantwo,
    '陈斯年': charalianthree,
    '谢意': charalianfour,
    '白昇': charalianfive,
    '司木楠': charaliansix,
  };

  Future<void> _loadLastMessage() async {
    final uid = currentUserId;
    if (uid.isEmpty) return;

    // 已读时间按账号同步：首次进列表时先拉一次云端
    if (!_settingsPulled) {
      _settingsPulled = true;
      await UserSyncService.instance.pullSettings();
    }

    final prefs = await SharedPreferences.getInstance();
    // 加载上次已读时间
    for (final key in _charTableMap.keys) {
      final ts = prefs.getString('last_read_${uid}_$key');
      if (ts != null) {
        try {
          _lastReadTimes[key] = DateTime.parse(ts);
        } catch (_) {}
      }
    }

    Future<Map<String, dynamic>?> loadLastFromTable(String tableName) async {
      try {
        final base = '$supabaseUrl/rest/v1/$tableName';
        final isGroup = tableName == chatTable;
        final uri = Uri.parse(
          isGroup
              ? '$base?user_id=eq.$currentIntUserId&order=create_time.desc&limit=1'
              : '$base?user_id=eq.$uid&order=create_time.desc&limit=1',
        );
        final res = await http.get(
          uri,
          headers: {
            'apikey': supabaseAnonKey,
            'Authorization': 'Bearer $supabaseAnonKey',
          },
        );
        if (res.statusCode == 200) {
          final list = json.decode(res.body);
          if (list is List && list.isNotEmpty) {
            return Map<String, dynamic>.from(list.first);
          }
        }
      } catch (_) {}
      return null;
    }

    // 加载未读消息数：查每张表里 create_time > last_read_time 且 sender != 'user' 的消息数量
    Future<int> countUnread(
      String tableName,
      String charName,
      String? lastCreateTime,
    ) async {
      // 从没打开过的会话也应有红点：以「很久以前」为基准
      final lastRead =
          _lastReadTimes[charName] ?? DateTime.fromMillisecondsSinceEpoch(0);
      // 如果最后一条消息不晚于已读时间，就没必要再查数量（省一次请求）
      if (lastCreateTime == null || lastCreateTime.isEmpty) return 0;
      try {
        final lastTime = DateTime.parse(lastCreateTime);
        if (!lastTime.isAfter(lastRead)) return 0;
      } catch (_) {
        return 0;
      }
      try {
        final isGroup = tableName == chatTable;
        final uri = Uri.parse(
          isGroup
              ? '$supabaseUrl/rest/v1/$tableName?user_id=eq.$currentIntUserId&sender=neq.user&create_time=gt.${lastRead.toIso8601String()}&select=id'
              : '$supabaseUrl/rest/v1/$tableName?user_id=eq.$uid&sender=neq.user&create_time=gt.${lastRead.toIso8601String()}&select=id',
        );
        final res = await http.get(
          uri,
          headers: {
            'apikey': supabaseAnonKey,
            'Authorization': 'Bearer $supabaseAnonKey',
          },
        );
        if (res.statusCode == 200) {
          final list = json.decode(res.body);
          if (list is List) return list.length;
        }
      } catch (_) {}
      return 0;
    }

    final oldTime = <String, String>{};
    for (final e in _lastMessages.entries) {
      oldTime[e.key] = (e.value['create_time'] ?? '').toString();
    }
    final oldUnread = Map<String, int>.from(_unreadCounts);

    // 并行请求所有角色表，减少等待时间
    final results = await Future.wait(
      _charTableMap.entries.map((entry) async {
        try {
          final msg = await loadLastFromTable(entry.value);
          final lastCreateTime = msg != null
              ? (msg['create_time'] ?? '').toString()
              : null;
          final unread = await countUnread(
            entry.value,
            entry.key,
            lastCreateTime,
          );
          return _PollResult(entry.key, msg, unread);
        } catch (_) {
          return _PollResult(entry.key, null, 0);
        }
      }),
    );

    for (final r in results) {
      if (r.msg != null) _lastMessages[r.name] = r.msg!;
      if (r.unread > 0) {
        _unreadCounts[r.name] = r.unread;
      } else {
        _unreadCounts.remove(r.name);
      }
    }

    bool changed = false;
    for (final entry in _lastMessages.entries) {
      if (oldTime[entry.key] != (entry.value['create_time'] ?? '').toString()) {
        changed = true;
        break;
      }
    }
    // 未读数（红点）变化也必须触发重建，否则会出现"看完了红点还在"
    if (!changed) {
      if (oldUnread.length != _unreadCounts.length) {
        changed = true;
      } else {
        for (final entry in _unreadCounts.entries) {
          if (oldUnread[entry.key] != entry.value) {
            changed = true;
            break;
          }
        }
      }
    }
    if (changed && mounted) setState(() {});
  }

  /// 标记某角色消息为已读
  Future<void> _markAsRead(String charName) async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    await UserSyncService.instance.setString(
      'last_read_${uid}_$charName',
      DateTime.now().toIso8601String(),
    );
    _lastReadTimes[charName] = DateTime.now();
    _unreadCounts.remove(charName);
    if (mounted) setState(() {});
  }

  /// 朋友圈红点：别人对我的动态的点赞/评论，最后一次查看之后新增的条数
  static const String _momentSeenBase = 'moment_badge_seen';
  bool _momentBadgeLoading = false;

  Future<void> _loadMomentBadge() async {
    final uid = currentUserId;
    if (uid.isEmpty || _momentBadgeLoading) return;
    _momentBadgeLoading = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = '${_momentSeenBase}_$uid';
      final seenRaw = prefs.getString(key);
      if (seenRaw == null) {
        // 第一次运行：以当前时间为基线，不把历史互动算成未读
        await prefs.setString(key, DateTime.now().toIso8601String());
        if (mounted && _momentBadge != 0) setState(() => _momentBadge = 0);
        return;
      }
      final seen = DateTime.tryParse(seenRaw);

      final mine = await Supabase.instance.client
          .from(tableMoments)
          .select('id')
          .eq('user_id', currentIntUserId)
          .order('created_at', ascending: false)
          .limit(30)
          .timeout(const Duration(seconds: 8));
      if (mine.isEmpty) {
        if (mounted && _momentBadge != 0) setState(() => _momentBadge = 0);
        return;
      }
      final ids = mine.map((e) => e['id']).toList();

      Future<int> countOf(String table) async {
        try {
          var query = Supabase.instance.client
              .from(table)
              .select('id')
              .inFilter('moment_id', ids)
              .neq('user_id', currentIntUserId);
          if (seen != null) {
            query = query.gt('created_at', seen.toIso8601String());
          }
          final res = await query
              .count(CountOption.exact)
              .timeout(const Duration(seconds: 8));
          return res.count;
        } catch (_) {
          return 0;
        }
      }

      final counts = await Future.wait([
        countOf(momentcomments),
        countOf(momentlikes),
      ]);
      final total = counts.fold<int>(0, (a, b) => a + b);
      if (mounted && total != _momentBadge)
        setState(() => _momentBadge = total);
    } catch (_) {
      // 网络不好就保持上一次的数字
    } finally {
      _momentBadgeLoading = false;
    }
  }

  Future<void> _markMomentsSeen() async {
    final uid = currentUserId;
    if (uid.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '${_momentSeenBase}_$uid',
        DateTime.now().toIso8601String(),
      );
    } catch (_) {}
    if (mounted && _momentBadge != 0) setState(() => _momentBadge = 0);
  }

  // ==================== 会话长按菜单 ====================

  Future<void> _showConversationMenu(ChatItem item) async {
    final prefs = PreferencesService.instance;
    final name = item.title;
    final isGroup = name == 'Alian家族群聊';
    final charId = prefs.charIdOf(name);
    if (!isGroup && charId == null) return;

    final pinned = charId != null && prefs.isPinned(charId);
    final muted = isGroup
        ? !prefs.globalBool(PrefKeys.notifyGroup)
        : (charId != null && prefs.isMuted(charId));

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (sheetContext) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  Text(
                    '长按菜单',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: AppColors.inkSoft.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
            if (!isGroup)
              ListTile(
                leading: Icon(
                  pinned ? Icons.push_pin : Icons.push_pin_outlined,
                  color: AppColors.inkSoft,
                ),
                title: Text(pinned ? '取消置顶' : '置顶会话'),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await prefs.setPinned(charId!, !pinned);
                  if (mounted) setState(() {});
                },
              ),
            ListTile(
              leading: Icon(
                muted
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
                color: AppColors.inkSoft,
              ),
              title: Text(muted ? '取消免打扰' : '免打扰'),
              subtitle: Text(
                muted ? '恢复这个会话的通知' : '只收消息，不弹通知',
                style: const TextStyle(fontSize: 11.5),
              ),
              onTap: () async {
                Navigator.pop(sheetContext);
                if (isGroup) {
                  await prefs.setGlobalBool(PrefKeys.notifyGroup, muted);
                } else {
                  await prefs.setBool(charId!, PrefKeys.notifyChar, muted);
                }
                if (mounted) setState(() {});
              },
            ),
            ListTile(
              leading: const Icon(
                Icons.mark_chat_read_outlined,
                color: AppColors.inkSoft,
              ),
              title: const Text('标为已读'),
              onTap: () async {
                Navigator.pop(sheetContext);
                await _markAsRead(name);
              },
            ),
            if (!isGroup)
              ListTile(
                leading: const Icon(
                  Icons.delete_sweep_outlined,
                  color: Colors.red,
                ),
                title: const Text(
                  '清空聊天记录',
                  style: TextStyle(color: Colors.red),
                ),
                onTap: () async {
                  Navigator.pop(sheetContext);
                  await _confirmClearChat(name);
                },
              ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
  }

  Future<void> _confirmClearChat(String name) async {
    final table = characterConfigs[name]?.chatTable;
    if (table == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('清空聊天记录'),
        content: Text('确定清空与$name的聊天记录吗？此操作不可撤销。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await Supabase.instance.client
          .from(table)
          .delete()
          .eq('user_id', currentUserId);
      await _markAsRead(name);
      await _loadLastMessage();
      notifyDataChanged('chat');
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('聊天记录已清空'),
            duration: Duration(seconds: 1),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('清空失败: $e')));
      }
    }
  }

  @override
  void dispose() {
    globalStatusTick.removeListener(_onStatusTick);
    _dataWatcher.detach();
    _weatherController.dispose();
    _weatherScrollController.dispose();
    _refreshTimer?.cancel();
    super.dispose();
  }

  List<ChatItem> get sortedChatList {
    List<ChatItem> sorted = List.from(chatList);
    final prefs = PreferencesService.instance;

    int pinnedRank(ChatItem item) {
      final id = prefs.charIdOf(item.title);
      return id != null && prefs.isPinned(id) ? 0 : 1;
    }

    DateTime timeOf(ChatItem item) {
      try {
        final raw = _lastMessages[item.title]?['create_time'];
        if (raw != null) return DateTime.parse(raw);
      } catch (_) {}
      return DateTime.fromMillisecondsSinceEpoch(0);
    }

    sorted.sort((a, b) {
      // 1) 置顶的排最前
      final ra = pinnedRank(a);
      final rb = pinnedRank(b);
      if (ra != rb) return ra.compareTo(rb);

      if (ra == 0) {
        // 都置顶时按最后消息时间，越新越前
        return timeOf(b).compareTo(timeOf(a));
      }

      // 2) 未置顶：群聊固定第一，莉莉固定第二
      if (a.title == 'Alian家族群聊') return -1;
      if (b.title == 'Alian家族群聊') return 1;
      if (a.title == '莉莉') return -1;
      if (b.title == '莉莉') return 1;

      return timeOf(b).compareTo(timeOf(a));
    });
    return sorted;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: _selectedIndex == 0
          ? const CharAlianPage()
          : _selectedIndex == 2
          ? const ActivityPage()
          : _selectedIndex == 3
          ? const MomentsPage()
          : Column(
              children: [
                Container(
                  color: AppColors.cream,
                  padding: EdgeInsets.only(
                    top: MediaQuery.of(context).padding.top + 10,
                    left: 20,
                    right: 20,
                    bottom: 8,
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: const [
                          Text(
                            '消息',
                            style: TextStyle(
                              color: AppColors.ink,
                              fontSize: 26,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 0.5,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            '和他们的日常',
                            style: TextStyle(
                              color: AppColors.inkSoft,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ChatSearchPage(),
                            ),
                          );
                        },
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            shape: BoxShape.circle,
                            boxShadow: AppShadow.chip,
                          ),
                          child: const Icon(
                            Icons.search,
                            color: AppColors.pinkDeep,
                            size: 19,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const WeeklyReportPage(),
                            ),
                          );
                        },
                        child: Container(
                          height: 38,
                          padding: const EdgeInsets.symmetric(horizontal: 13),
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                            boxShadow: AppShadow.chip,
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.insights_outlined,
                                color: AppColors.pinkDeep,
                                size: 16,
                              ),
                              SizedBox(width: 5),
                              Text(
                                '周报',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.pinkDeep,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => const ProfilePage(),
                            ),
                          );
                        },
                        child: Container(
                          width: 50,
                          height: 50,
                          decoration: BoxDecoration(
                            color: AppColors.white,
                            shape: BoxShape.circle,
                            boxShadow: AppShadow.chip,
                          ),
                          child: const Icon(
                            Icons.person_outline,
                            color: AppColors.pink,
                            size: 25,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                GestureDetector(
                  onTap: () async {
                    final bool? needRefresh = await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => const WeatherSettingPage(),
                      ),
                    );
                    if (needRefresh == true) {
                      setState(
                        () => _weatherFuture = WeatherService().getWeather(),
                      );
                    }
                  },
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.fromLTRB(14, 6, 14, 8),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      border: Border.all(color: AppColors.pinkLine),
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                      boxShadow: AppShadow.chip,
                    ),
                    child: ClipRect(
                      child: FutureBuilder<String>(
                        future: _weatherFuture,
                        builder: (context, snapshot) {
                          String text = snapshot.data ?? "获取天气失败...";
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            text = "正在获取天气...";
                          }
                          return AnimatedBuilder(
                            animation: _weatherScrollController,
                            builder: (context, _) {
                              double offset =
                                  (MediaQuery.of(context).size.width + 800) *
                                  (1 - _weatherScrollController.value * 2.2);
                              return Transform.translate(
                                offset: Offset(offset, 0),
                                child: Text(
                                  "  $text  ",
                                  style: const TextStyle(
                                    color: AppColors.pinkDeep,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.visible,
                                  softWrap: false,
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 2, 12, 14),
                    itemCount: sortedChatList.length,
                    separatorBuilder: (context, index) =>
                        const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final item = sortedChatList[index];
                      final prefs = PreferencesService.instance;
                      final charId = prefs.charIdOf(item.title);
                      return ChatListItem(
                        item: item,
                        lastMsg: _lastMessages[item.title],
                        onRefresh: _loadLastMessage,
                        unreadCount: _unreadCounts[item.title] ?? 0,
                        onRead: () => _markAsRead(item.title),
                        isPinned: charId != null && prefs.isPinned(charId),
                        isMuted: charId != null && prefs.isMuted(charId),
                        onLongPress: () => _showConversationMenu(item),
                      );
                    },
                  ),
                ),
              ],
            ),
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          boxShadow: [
            BoxShadow(
              color: Color(0x12B07A8C),
              blurRadius: 18,
              offset: Offset(0, -4),
            ),
          ],
        ),
        child: BottomNavigationBar(
          currentIndex: _selectedIndex,
          onTap: (index) {
            setState(() => _selectedIndex = index);
            // 进朋友圈就把红点清掉
            if (index == 3) _markMomentsSeen();
          },
          type: BottomNavigationBarType.fixed,
          items: [
            const BottomNavigationBarItem(
              icon: Icon(Icons.chat_bubble_outline),
              label: '聊天',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.group),
              label: 'Alian',
            ),
            const BottomNavigationBarItem(
              icon: Icon(Icons.card_giftcard_outlined),
              label: '活动',
            ),
            BottomNavigationBarItem(
              icon: Badge(
                isLabelVisible: _momentBadge > 0,
                label: Text(_momentBadge > 99 ? '99+' : '$_momentBadge'),
                child: const Icon(Icons.public_outlined),
              ),
              label: '朋友圈',
            ),
          ],
        ),
      ),
    );
  }
}

enum AvatarType { icon, text, number, image }

class ChatItem {
  final AvatarType avatarType;
  final IconData? icon;
  final String? text;
  final int? number;
  final String title;
  final String subtitle;
  final String time;
  final Color bgColor;
  final bool isHighlight;
  final String? avatarImage;

  ChatItem({
    required this.avatarType,
    this.icon,
    this.text,
    this.number,
    required this.title,
    required this.subtitle,
    required this.time,
    required this.bgColor,
    this.isHighlight = false,
    this.avatarImage,
  });
}

class ChatListItem extends StatelessWidget {
  final ChatItem item;
  final Map<String, dynamic>? lastMsg;
  final Future<void> Function() onRefresh;
  final int unreadCount;
  final Future<void> Function() onRead;
  final bool isPinned;
  final bool isMuted;
  final VoidCallback? onLongPress;

  const ChatListItem({
    super.key,
    required this.item,
    required this.onRefresh,
    required this.onRead,
    this.lastMsg,
    this.unreadCount = 0,
    this.isPinned = false,
    this.isMuted = false,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    String showSub = item.subtitle;
    String showTime = item.time;

    if (lastMsg != null) {
      String prefix = "";
      final sender = lastMsg!['sender'] ?? '';
      if (sender == 'user') {
        prefix = "我：";
      } else if (sender == 'ai') {
        prefix = "${item.title}：";
      } else if (sender.isNotEmpty) {
        prefix = "$sender：";
      }

      final imagePath = lastMsg!['image_path'];
      if (imagePath != null && imagePath.toString().isNotEmpty) {
        showSub = prefix + "[图片]";
      } else {
        final msgText = (lastMsg!['message'] ?? '').toString().trim();
        // 图片/语音消息预览
        if (RegExp(r'^\[图片:').hasMatch(msgText)) {
          showSub = prefix + "[图片]";
        } else if (RegExp(r'^\[语音:').hasMatch(msgText)) {
          showSub = prefix + "[语音]";
        } else if (RegExp(r'^\[转账:\d+').hasMatch(msgText)) {
          showSub = prefix + "[转账]";
        } else if (RegExp(r'^\[礼物:').hasMatch(msgText)) {
          showSub = prefix + "[礼物]";
        } else if (RegExp(r'^\[通话:').hasMatch(msgText)) {
          showSub = prefix + "[语音通话]";
        } else if (msgText.startsWith('[拍一拍]')) {
          showSub = msgText.replaceFirst('[拍一拍]', '');
        } else {
          String displayText = msgText;
          final quoteMatch = RegExp(
            r'【回复.+?的消息】.+?\n([\s\S]*)$',
          ).firstMatch(msgText);
          if (quoteMatch != null) {
            displayText = quoteMatch.group(1) ?? msgText;
          }
          showSub =
              prefix + (displayText.isNotEmpty ? displayText : item.subtitle);
        }
      }
      if (showSub.length > 30) {
        showSub = "${showSub.substring(0, 30)}...";
      }
      // 智能时间格式化
      try {
        final t = DateTime.parse(lastMsg!['create_time']);
        showTime = _formatChatListTime(t);
      } catch (_) {}
    }

    return GestureDetector(
      onLongPress: onLongPress,
      onTap: () async {
        Widget? page;
        switch (item.title) {
          case 'Alian家族群聊':
            page = const CharGroupPage();
            break;
          case '莉莉':
            page = const ChatPage(characterName: '莉莉');
            break;
          case '言伶':
            page = const ChatPage(characterName: '言伶');
            break;
          case '沈颜':
            page = const ChatPage(characterName: '沈颜');
            break;
          case '陈斯年':
            page = const ChatPage(characterName: '陈斯年');
            break;
          case '谢意':
            page = const ChatPage(characterName: '谢意');
            break;
          case '白昇':
            page = const ChatPage(characterName: '白昇');
            break;
          case '司木楠':
            page = const ChatPage(characterName: '司木楠');
            break;
          default:
            break;
        }

        if (page != null) {
          // 进入前先标记：把历史消息读掉
          await onRead();
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (c) => page!),
          );
          // 退出时再标记一次：停留在聊天期间到达、用户已经看到的消息
          // 也必须算已读，否则会出现"看完消息外面还有红点"
          await onRead();
          // 最后刷新列表（最后一条消息 + 未读红点）
          await onRefresh();
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: item.isHighlight ? AppColors.pinkSoft : AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(
            color: item.isHighlight ? AppColors.pinkLine : Colors.transparent,
          ),
          boxShadow: AppShadow.card,
        ),
        child: Row(
          children: [
            // 头像+在线状态
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Container(
                    width: 56,
                    height: 56,
                    color: item.bgColor,
                    child: _buildAvatar(),
                  ),
                ),
                // 在线状态小圆点
                if (item.title != 'Alian家族群聊')
                  Positioned(
                    right: 1,
                    bottom: 1,
                    child: Container(
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        color: _getOnlineStatusColor(item.title),
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.white, width: 2),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item.title,
                          style: const TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      // 置顶 / 免打扰的小标记
                      if (isPinned)
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(
                            Icons.push_pin,
                            size: 13,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      if (isMuted)
                        const Padding(
                          padding: EdgeInsets.only(left: 4),
                          child: Icon(
                            Icons.notifications_off_outlined,
                            size: 13,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      // 未读消息红点/数字
                      if (unreadCount > 0)
                        Container(
                          margin: const EdgeInsets.only(left: 4),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 20,
                            minHeight: 20,
                          ),
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [AppColors.pink, AppColors.pinkDeep],
                            ),
                            borderRadius: BorderRadius.circular(AppRadius.pill),
                          ),
                          child: Center(
                            child: Text(
                              unreadCount > 99 ? '99+' : '$unreadCount',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  Text(
                    showSub,
                    style: const TextStyle(
                      fontSize: 14,
                      color: AppColors.inkSoft,
                      height: 1.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
            Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  showTime,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: unreadCount > 0
                        ? AppColors.pinkDeep
                        : AppColors.inkSoft,
                    fontWeight: unreadCount > 0
                        ? FontWeight.w600
                        : FontWeight.normal,
                  ),
                ),
                const SizedBox(height: 4),
                // 在线状态文字
                if (item.title != 'Alian家族群聊')
                  Text(
                    _getOnlineStatusText(item.title),
                    style: TextStyle(
                      fontSize: 11,
                      color: _getOnlineStatusColor(
                        item.title,
                      ).withValues(alpha: 0.8),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// 智能时间格式化（微信风格）
  String _formatChatListTime(DateTime t) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final msgDay = DateTime(t.year, t.month, t.day);
    final diff = today.difference(msgDay).inDays;

    if (diff == 0) {
      return "${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}";
    } else if (diff == 1) {
      return "昨天";
    } else if (diff < 7) {
      const weekdayNames = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
      return weekdayNames[t.weekday % 7];
    } else if (t.year == now.year) {
      return "${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}";
    } else {
      return "${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}";
    }
  }

  /// 模拟角色在线状态：离线/忙碌/在线（由状态机驱动）
  Color _getOnlineStatusColor(String charName) {
    if (!characterConfigs.containsKey(charName)) return Colors.grey.shade400;
    final status = getCharacterStatus(charName);
    if (status == 'offline') return Colors.grey.shade400;
    if (status == 'busy') return Colors.orange.shade300;
    return Colors.green.shade400;
  }

  String _getOnlineStatusText(String charName) {
    if (!characterConfigs.containsKey(charName)) return '';
    return getCharacterStatusText(charName);
  }

  Widget _buildAvatar() {
    switch (item.avatarType) {
      case AvatarType.icon:
        return Icon(item.icon, color: Colors.white, size: 30);
      case AvatarType.text:
        return Center(
          child: Text(
            item.text!,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      case AvatarType.number:
        return Center(
          child: Text(
            item.number.toString(),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 24,
              fontWeight: FontWeight.bold,
            ),
          ),
        );
      case AvatarType.image:
        return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.asset(
            item.avatarImage!,
            width: 60,
            height: 60,
            fit: BoxFit.cover,
            errorBuilder: (context, error, stackTrace) =>
                Container(color: Colors.grey),
          ),
        );
    }
  }
}

class AuthCheckPage extends StatefulWidget {
  const AuthCheckPage({super.key});

  @override
  State<AuthCheckPage> createState() => _AuthCheckPageState();
}

class _AuthCheckPageState extends State<AuthCheckPage> {
  bool _isLoggedIn = false;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _checkLogin();
  }

  Future<void> _checkLogin() async {
    final prefs = await SharedPreferences.getInstance();
    final user = prefs.getString('currentUser');
    // 自动登录时 main() 里的全局 ID 可能还没恢复（或切换过账号），这里补一次
    if (user != null && currentUserId.isEmpty) {
      globalUserId = await getCurrentUserId();
    }
    if (!mounted) return;
    setState(() {
      _isLoggedIn = user != null;
      _loaded = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return _isLoggedIn ? const ChatListPage() : const LoginPage();
  }
}
