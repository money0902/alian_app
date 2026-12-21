import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'config/constants.dart';
import 'config/character_data.dart';
import 'services/notification_service.dart';

// ==================== 向后兼容：重新导出所有配置 ====================
export 'config/constants.dart';
export 'config/character_data.dart';

// ==================== 仅保留定时器状态（不适合放到配置文件） ====================
// 习惯提醒
Timer? globalReminderTimer;

// 与你一起-陪伴
Timer? globalCountdownTimer;
Timer? globalTalkTimer;

// 全局主动聊天定时器
Timer? globalAutoTalkTimer;

// ==================== Love 余额原子增减 ====================
/// PostgREST 没有 `love = love + x` 这种原子自增，
/// 这里用「条件更新 + 重试」避免并发读改写互相覆盖。
/// 返回更新后的余额；失败（账号为空 / 余额不足 / 多次冲突）返回 null。
Future<int?> creditLove(int amount) async {
  final uid = currentUserId;
  if (uid.isEmpty) return null;
  final client = Supabase.instance.client;
  for (var attempt = 0; attempt < 5; attempt++) {
    final row = await client
        .from(tableusers)
        .select('love')
        .eq('id', uid)
        .limit(1)
        .maybeSingle();
    if (row == null) return null;
    final current = (row['love'] as num?)?.toInt() ?? 0;
    final next = current + amount;
    if (next < 0) return null;
    var query = client.from(tableusers).update({'love': next}).eq('id', uid);
    query = row['love'] == null
        ? query.filter('love', 'is', null)
        : query.eq('love', current);
    final updated = await query.select('love');
    if (updated.isNotEmpty) {
      final value = (updated.first['love'] as num?)?.toInt() ?? next;
      updateGlobalLove(value);
      return value;
    }
  }
  return null;
}

/// 扣款：余额不足返回 null，调用方必须处理失败
Future<int?> spendLove(int amount) => creditLove(-amount.abs());

/// 退出登录 / 切换账号时清空所有全局运行时状态（定时器、状态机、未读标记）
void resetGlobalRuntimeState() {
  cancelPendingDelayedReplies();
  cancelPendingTransferReplyTimers();
  globalCountdownTimer?.cancel();
  globalTalkTimer?.cancel();
  globalReminderTimer?.cancel();
  globalAutoTalkTimer?.cancel();
  for (final t in globalReadTimers.values) {
    t.cancel();
  }
  globalReadTimers.clear();
  globalCharStatus.clear();
  globalLastUserMsg.clear();
  globalActiveUntil.clear();
  globalBusyUntil.clear();
  globalLastWokeAt.clear();
  globalWakeCountToday.clear();
  globalLifeEventLabel.clear();
  globalLastAiMsg.clear();
  globalLastUserMsgSent.clear();
  globalLastUserMsgRead.clear();
  globalDelayedReplyChar.value = null;
  globalStatusTick.value++;
  globalIsRunning = false;
  globalIsPaused = false;
  globalTotalSeconds = 0;
  globalPlannedMinutes = 0;
  globalTask = '';
  globalAiMessage = '等待开始计时～';
}

// ==================== 离线延迟回复 ====================

// 待发送的延迟回复（持久化，重启 App 后恢复）
const String pendingReplyPrefKey = 'pending_delayed_replies';

/// 待回复队列按账号隔离：不同账号各用一份 key，避免 A 的待回复落到 B 的聊天里
String get _pendingReplyPrefKey => '${pendingReplyPrefKey}_$currentUserId';

// 每个角色对应的延迟回复定时器（仅程序运行期间有效）
final Map<String, Timer> globalDelayedReplyTimers = {};

// 有延迟回复送达时自增，聊天页监听刷新
final ValueNotifier<int> globalDelayedReplyTick = ValueNotifier<int>(0);

// 最近送达延迟回复的角色名
final ValueNotifier<String?> globalDelayedReplyChar = ValueNotifier<String?>(
  null,
);

// 补发照片的回调：由 main.dart 注册，避免 global.dart 反向 import 页面层
// 返回 null 表示照片没生成/没发出去
typedef CharacterPhotoSender =
    Future<Object?> Function({
      required String charName,
      required String chatTable,
      String? sceneHint,
    });

CharacterPhotoSender? globalCharacterPhotoSender;

// ==================== 角色在线状态管理 ====================
// 状态：'online' 秒回倾向 / 'busy' 忙碌（分心，随机间隔） / 'offline' 离线
// 目标：更有生活感，离线角色回话后进入「活跃期」持续陪聊，有小概率中途切换状态

final Map<String, String> globalCharStatus = {};
final Map<String, DateTime> globalLastUserMsg = {};
final Map<String, DateTime> globalActiveUntil = {};
final Map<String, DateTime> globalBusyUntil = {};
final Map<String, DateTime> globalLastWokeAt = {};
final Map<String, int> globalWakeCountToday = {};

// 状态变化通知（聊天列表刷新用）
final ValueNotifier<int> globalStatusTick = ValueNotifier<int>(0);

// 角色正在经历的生活事件（生活引擎写入，用于把「忙碌」说成「在开会」）
final Map<String, String> globalLifeEventLabel = {};

// 角色最后一条消息（AI 发的）的时间，用于「你没回时的情绪梯度」
final Map<String, DateTime> globalLastAiMsg = {};

// 每个角色的作息档案
class _CharRoutine {
  final List<int> activeHours; // 偏好活跃时段（0-23）
  final double wakeChanceBase; // 离线时被唤醒基础概率（按分钟计）
  final double busyChance; // 平时容易进入忙碌的倾向
  final double clingy; // 粘人程度（影响活跃期时长）
  _CharRoutine({
    required this.activeHours,
    required this.wakeChanceBase,
    required this.busyChance,
    required this.clingy,
  });
}

final Map<String, _CharRoutine> _charRoutines = {
  '莉莉': _CharRoutine(
    activeHours: const [
      9,
      10,
      11,
      12,
      13,
      14,
      15,
      16,
      17,
      18,
      19,
      20,
      21,
      22,
      23,
    ],
    wakeChanceBase: 0.018,
    busyChance: 0.10,
    clingy: 0.95,
  ),
  '言伶': _CharRoutine(
    activeHours: const [16, 17, 18, 19, 20, 21, 22, 23, 0, 1, 2],
    wakeChanceBase: 0.014,
    busyChance: 0.12,
    clingy: 0.80,
  ),
  '沈颜': _CharRoutine(
    activeHours: const [9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20],
    wakeChanceBase: 0.010,
    busyChance: 0.18,
    clingy: 0.60,
  ),
  '陈斯年': _CharRoutine(
    activeHours: const [10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 21],
    wakeChanceBase: 0.009,
    busyChance: 0.22,
    clingy: 0.55,
  ),
  '谢意': _CharRoutine(
    activeHours: const [9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22],
    wakeChanceBase: 0.020,
    busyChance: 0.10,
    clingy: 0.98,
  ),
  '白昇': _CharRoutine(
    activeHours: const [8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20],
    wakeChanceBase: 0.011,
    busyChance: 0.16,
    clingy: 0.65,
  ),
  '司木楠': _CharRoutine(
    activeHours: const [12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 0, 1],
    wakeChanceBase: 0.016,
    busyChance: 0.14,
    clingy: 0.78,
  ),
};

_CharRoutine _getRoutine(String name) {
  return _charRoutines[name] ??
      _CharRoutine(
        activeHours: const [9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21],
        wakeChanceBase: 0.013,
        busyChance: 0.14,
        clingy: 0.7,
      );
}

bool _isInActiveHours(String name) {
  final hour = DateTime.now().hour;
  return _getRoutine(name).activeHours.contains(hour);
}

String _initialStatus(String name) {
  final r = _getRoutine(name);
  final h = DateTime.now().hour;
  if (r.activeHours.contains(h)) {
    final roll = Random().nextDouble();
    if (roll < 0.25) return 'offline';
    if (roll < 0.4) return 'busy';
    return 'online';
  } else {
    final roll = Random().nextDouble();
    if (roll < 0.7) return 'offline';
    if (roll < 0.85) return 'busy';
    return 'online';
  }
}

String _statusOf(String name) {
  return globalCharStatus.putIfAbsent(name, () => _initialStatus(name));
}

void enterActivePeriod(String name, {int minutes = 0}) {
  final r = _getRoutine(name);
  final base = minutes > 0 ? minutes : 10 + Random().nextInt(31); // 10-40
  final extra = (base * r.clingy).round();
  final total = (base + extra * 0.4).round().clamp(10, 48);
  globalActiveUntil[name] = DateTime.now().add(Duration(minutes: total));
  globalCharStatus[name] = 'online';
  globalBusyUntil.remove(name);
  globalStatusTick.value++;
}

void enterBusyPeriod(String name, {int minutes = 0}) {
  final base = minutes > 0 ? minutes : 5 + Random().nextInt(21); // 5-25
  globalBusyUntil[name] = DateTime.now().add(Duration(minutes: base));
  globalCharStatus[name] = 'busy';
  // 忙起来就不算「活跃期」，否则忙碌永远被活跃期盖住
  globalActiveUntil.remove(name);
  globalStatusTick.value++;
}

void _maybeWakeUp(String name) {
  if (!characterConfigs.containsKey(name)) return;
  final now = DateTime.now();
  final last = globalLastWokeAt[name];
  // 每 2 分钟最多掷一次骰子。列表/状态文案刷新会高频调用这里，
  // 不节流的话「离线」几秒就会被叫醒，离线等待就形同虚设。
  if (last != null && now.difference(last).inMinutes < 2) return;
  globalLastWokeAt[name] = now;

  final r = _getRoutine(name);
  double chance = r.wakeChanceBase;
  if (_isInActiveHours(name)) chance *= 1.6;
  if (Random().nextDouble() < chance * 0.4) {
    // 小概率"突然想起你了"
    enterActivePeriod(name, minutes: 8 + Random().nextInt(12));
    // 轻微通知刷新
    globalStatusTick.value++;
    notifyDataChanged('system');
  }
}

Timer? _statusWakerTimer;
void startStatusWaker() {
  _statusWakerTimer?.cancel();
  _statusWakerTimer = Timer.periodic(const Duration(minutes: 3), (_) {
    try {
      for (final name in characterConfigs.keys) {
        final st = globalCharStatus[name];
        if (st == 'offline') {
          _maybeWakeUp(name);
        }
      }
    } catch (_) {}
  });
}

/// 本地日期键（yyyy-MM-dd）：离线消息按「天」作废，每天 0 点开启新一天
String todayLocalKey([DateTime? at]) {
  final d = at ?? DateTime.now();
  return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// 角色当前状态（含活跃期、忙碌时长、空闲下线判定）
String getCharacterStatus(String name) {
  final now = DateTime.now();

  // 忙碌优先判：正在开会/加班时，就算本来在活跃期也算忙碌，
  // 否则「黄色状态」会被活跃期吞掉，发消息就秒回。
  final busyUntil = globalBusyUntil[name];
  if (busyUntil != null) {
    if (now.isBefore(busyUntil)) {
      if (globalCharStatus[name] != 'busy') {
        globalCharStatus[name] = 'busy';
        globalStatusTick.value++;
      }
      return 'busy';
    } else {
      globalBusyUntil.remove(name);
      // 忙碌结束后大概率回在线
      if (Random().nextDouble() < 0.8) {
        globalCharStatus[name] = 'online';
      } else {
        globalCharStatus[name] = 'offline';
      }
      globalStatusTick.value++;
    }
  }

  final activeUntil = globalActiveUntil[name];
  if (activeUntil != null) {
    if (now.isBefore(activeUntil)) {
      // 活跃期内强制在线，不因空闲下线
      if (globalCharStatus[name] != 'online') {
        globalCharStatus[name] = 'online';
        globalStatusTick.value++;
      }
      return 'online';
    } else {
      globalActiveUntil.remove(name);
    }
  }

  final st = _statusOf(name);
  if (st == 'offline') {
    _maybeWakeUp(name);
    return 'offline';
  }

  // 在线状态下，如果长时间没互动且不在活跃期且不在习惯活跃时段，才有较小概率转离线
  final last = globalLastUserMsg[name];
  if (last != null) {
    final idleMin = now.difference(last).inMinutes;
    if (idleMin >= 25 &&
        !_isInActiveHours(name) &&
        Random().nextDouble() < 0.12) {
      globalCharStatus[name] = 'offline';
      globalStatusTick.value++;
      return 'offline';
    }
    if (idleMin >= 40 && Random().nextDouble() < 0.08) {
      globalCharStatus[name] = 'offline';
      globalStatusTick.value++;
      return 'offline';
    }
  }

  return st;
}

/// 角色此刻的具体状态文案（把「忙碌/离线」说成人话）
String getCharacterStatusText(String name) {
  if (!characterConfigs.containsKey(name)) return '';
  final status = getCharacterStatus(name);
  final hour = DateTime.now().hour;

  if (status == 'offline') {
    if (hour >= 0 && hour < 7) return '可能在睡';
    if (hour >= 7 && hour < 9) return '还没起';
    return '没看手机';
  }

  if (status == 'busy') {
    // 有具体生活事件就用事件名（在开会 / 在加班 / 在逛街）
    final label = globalLifeEventLabel[name];
    if (label != null && label.isNotEmpty) return '正在$label';
    final pool = _busyStatusText[name];
    if (pool == null || pool.isEmpty) return '在忙';
    // 每 3 小时换一句，避免每次刷新都跳
    return pool[(hour ~/ 3) % pool.length];
  }

  // 在线
  if (hour >= 0 && hour < 5) return '还没睡';
  if (hour >= 5 && hour < 8) return '刚起';
  final pool = _onlineStatusText[name];
  if (pool == null || pool.isEmpty) return '在线';
  return pool[(hour ~/ 4) % pool.length];
}

const Map<String, List<String>> _onlineStatusText = {
  '莉莉': ['在线', '刚到家', '在刷手机'],
  '言伶': ['在线', '刚下排练', '在听歌'],
  '沈颜': ['在线', '刚开完会', '在喝咖啡'],
  '陈斯年': ['在线', '刚忙完', '在吃饭'],
  '谢意': ['在线', '刚下课', '在图书馆'],
  '白昇': ['在线', '刚下班', '在家'],
  '司木楠': ['在线', '刚交班', '在吃饭'],
};

const Map<String, List<String>> _busyStatusText = {
  '莉莉': ['在逛街', '在做美甲', '在跟闺蜜吃饭'],
  '言伶': ['在排练', '在录音棚', '在写歌'],
  '沈颜': ['在开会', '在改方案', '在见客户'],
  '陈斯年': ['在开会', '在应酬', '在路上'],
  '谢意': ['在上课', '在社团', '在食堂排队'],
  '白昇': ['在上班', '在加班', '在做饭'],
  '司木楠': ['在值班', '在开车', '在出任务'],
};

/// 是否「Ta 说了最后一句，你还没回」
bool characterRepliedLast(String name) {
  final ai = globalLastAiMsg[name];
  if (ai == null) return false;
  final user = globalLastUserMsg[name];
  return user == null || ai.isAfter(user);
}

/// 用户主动发消息时调用（聊天页）
void onUserSentMessage(String name) {
  globalLastUserMsg[name] = DateTime.now();

  // 先按「发消息那一刻」的状态算已读时机，再决定要不要刷新活跃期
  final status = getCharacterStatus(name);
  markUserMessageSent(name, status: status);

  // 离线：不把 Ta 拉上线。消息先挂着，等角色自己上线再回。
  if (status == 'offline') return;

  // 忙碌：保持忙碌，并且至少再忙 3~7 分钟。
  // 不能一说话就回，否则「在开会」只是换了行字。
  if (status == 'busy') {
    final now = DateTime.now();
    final busyUntil = globalBusyUntil[name];
    if (busyUntil == null || busyUntil.difference(now).inMinutes < 3) {
      globalBusyUntil[name] = now.add(
        Duration(minutes: 3 + Random().nextInt(5)),
      );
      globalStatusTick.value++;
    }
    return;
  }

  // 在线：你找他就刷新活跃期，表现得"专心陪你"
  enterActivePeriod(name, minutes: 12 + Random().nextInt(16));
}

/// 角色回复送达后调用 → 更新状态
void onCharacterReplied(String name) {
  // 回复后立刻进入活跃期，跟你聊下去的感觉
  enterActivePeriod(name, minutes: 14 + Random().nextInt(18));
  globalStatusTick.value++;
  globalLastAiMsg[name] = DateTime.now();
  markUserMessageRead(name);
}

// ==================== 已读回执 ====================
// 只记录「最后一条用户消息」的发送时刻与对方读到的时刻，不做已读列表。

final Map<String, DateTime> globalLastUserMsgSent = {};
final Map<String, DateTime> globalLastUserMsgRead = {};
final Map<String, Timer> globalReadTimers = {};

/// 已读状态变化时自增，聊天页监听刷新
final ValueNotifier<int> globalReadTick = ValueNotifier<int>(0);

/// 用户发出消息 → 按对方当前状态安排「什么时候看到」
/// 离线时不排定时器：Ta 没看手机就不可能已读，等上线回复时自然已读。
void markUserMessageSent(String name, {String? status}) {
  final now = DateTime.now();
  globalLastUserMsgSent[name] = now;
  globalLastUserMsgRead.remove(name);
  globalReadTimers.remove(name)?.cancel();
  globalReadTick.value++;

  final st = status ?? getCharacterStatus(name);
  if (st == 'offline') return;

  final int seconds;
  if (st == 'busy') {
    seconds = 6 + Random().nextInt(41); // 6 ~ 46s
  } else {
    seconds = 1 + Random().nextInt(5); // 1 ~ 5s
  }

  globalReadTimers[name] = Timer(Duration(seconds: seconds), () {
    // 期间对方已经回复（自然已读）就不重复标记
    if (globalLastUserMsgRead[name] == null) markUserMessageRead(name);
  });
}

/// 对方已读
void markUserMessageRead(String name) {
  if (!globalLastUserMsgSent.containsKey(name)) return;
  globalLastUserMsgRead[name] = DateTime.now();
  globalReadTimers.remove(name)?.cancel();
  globalReadTick.value++;
}

/// 最后一条用户消息是否已被读
bool isLastUserMessageRead(String name) {
  final sent = globalLastUserMsgSent[name];
  final read = globalLastUserMsgRead[name];
  if (sent == null || read == null) return false;
  return !read.isBefore(sent);
}

/// 聊天中途小概率状态切换（由 chat_page 调用）
void maybeMidChatStatusShift(String name) {
  if (!characterConfigs.containsKey(name)) return;
  final now = DateTime.now();
  final activeUntil = globalActiveUntil[name];
  if (activeUntil != null && now.isBefore(activeUntil)) {
    final r = _getRoutine(name);
    // 在线时小概率变忙碌（聊着聊着突然有事）
    if (globalCharStatus[name] == 'online' &&
        Random().nextDouble() < 0.09 + r.busyChance * 0.25) {
      enterBusyPeriod(name, minutes: 4 + Random().nextInt(10));
      return;
    }
  }
  // 忙碌时小概率抽空变在线
  final busyUntil = globalBusyUntil[name];
  if (busyUntil != null && now.isBefore(busyUntil)) {
    if (Random().nextDouble() < 0.07) {
      enterActivePeriod(name, minutes: 6 + Random().nextInt(10));
    }
  }
}

Future<List<Map<String, dynamic>>> _loadPendingReplies() async {
  final uid = currentUserId;
  if (uid.isEmpty) return [];
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_pendingReplyPrefKey);
  if (raw == null || raw.isEmpty) return [];
  try {
    final data = json.decode(raw);
    if (data is! List) return [];
    return data
        .cast<Map<String, dynamic>>()
        .where((p) => (p['uid']?.toString() ?? uid) == uid)
        .toList();
  } catch (_) {
    return [];
  }
}

Future<void> _savePendingReplies(List<Map<String, dynamic>> list) async {
  final uid = currentUserId;
  if (uid.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_pendingReplyPrefKey, json.encode(list));
}

/// 待回复最长保留时间：超过就当作「太久没回，不回了」。
/// 以前是「跨天作废」，导致昨天对方离线时发的消息，今天打开 App 也不会补回。
const Duration pendingReplyMaxAge = Duration(hours: 36);

/// 离线对账防抖前缀（每个角色本地存一个时间戳，6 小时内不重复补）
const String reconcileReplyPrefPrefix = 'reconcile_reply_';

/// 整轮对账的最小间隔（避免每次切回前台都扫 7 张表）
const String reconcileScanPrefKey = 'reconcile_scan_at';

/// 给离线/忙碌角色发消息时调用，把消息挂起，等 Ta 方便了再回。
/// - 忙碌：几分钟后回（由调用方传入 minutes）
/// - 离线：先挂起，等角色「上线」后再回；最长保留 36 小时
/// - wantPhoto：这条消息是在要照片，回复后自动补一张
/// - delay / sentAt：启动对账补回时用（按真实间隔决定延迟、用原消息时间生成说辞）
/// 若期间关闭了 App，下次启动时按同样规则继续处理。
Future<void> scheduleDelayedReply(
  String charName,
  String userText, {
  int minutes = 0,
  bool wantPhoto = false,
  Duration? delay,
  DateTime? sentAt,
}) async {
  final now = DateTime.now();
  final status = getCharacterStatus(charName);
  final actualDelay =
      delay ??
      Duration(
        minutes: minutes > 0
            ? minutes
            : (status == 'offline' ? 2 : 1 + Random().nextInt(10)),
      );
  final dueAt = now.add(actualDelay);
  final sent = sentAt ?? now;

  final pending = await _loadPendingReplies();

  // 同一角色还有没发出去的待回复 → 合成一条，只回一次，避免连发好几段
  final mergeable = pending
      .where(
        (p) =>
            p["char"] == charName &&
            ((p["due"] as int?) ?? 0) > now.millisecondsSinceEpoch,
      )
      .toList();
  if (mergeable.isNotEmpty) {
    final item = mergeable.first;
    final oldText = (item["text"] ?? '').toString();
    item["text"] = oldText.isEmpty || oldText.contains(userText)
        ? (oldText.isEmpty ? userText : oldText)
        : '$oldText\n$userText';
    final oldDue = (item["due"] as int?) ?? dueAt.millisecondsSinceEpoch;
    item["due"] = oldDue < dueAt.millisecondsSinceEpoch
        ? oldDue
        : dueAt.millisecondsSinceEpoch;
    item["wantPhoto"] = (item["wantPhoto"] == true) || wantPhoto;
    item["sentAt"] = (item["sentAt"] as int?) ?? sent.millisecondsSinceEpoch;
    item.remove("day");
    await _savePendingReplies(pending);
    await _armDelayedReplyTimer(charName);
    return;
  }

  pending.add({
    "char": charName,
    "uid": currentUserId,
    "text": userText,
    "due": dueAt.millisecondsSinceEpoch,
    // 用户发这条消息的真实时间（说辞按间隔区分「刚看到」/「昨晚没看到」）
    "sentAt": sent.millisecondsSinceEpoch,
    "wantPhoto": wantPhoto,
    "tries": 0,
    // 离线时预计什么时候「自己上线」：6~20 分钟后
    "wakeAfter": status == 'offline'
        ? now
              .add(Duration(minutes: 6 + Random().nextInt(15)))
              .millisecondsSinceEpoch
        : 0,
  });
  await _savePendingReplies(pending);
  await _armDelayedReplyTimer(charName);
}

/// 兼容旧版本队列：老数据没有 sentAt，用 due 往前推 2 分钟估算
int _pendingSentAt(Map<String, dynamic> item) {
  final sent = (item["sentAt"] as int?) ?? 0;
  if (sent > 0) return sent;
  final due = (item["due"] as int?) ?? DateTime.now().millisecondsSinceEpoch;
  return due - const Duration(minutes: 2).inMilliseconds;
}

Future<void> _armDelayedReplyTimer(String charName) async {
  globalDelayedReplyTimers[charName]?.cancel();
  final pending = await _loadPendingReplies();
  final items = pending.where((p) => p["char"] == charName).toList();
  if (items.isEmpty) return;
  items.sort(
    (a, b) => ((a["due"] as int?) ?? 0).compareTo((b["due"] as int?) ?? 0),
  );
  final due = (items.first["due"] as int?) ?? 0;
  final delay = due - DateTime.now().millisecondsSinceEpoch;
  globalDelayedReplyTimers[charName] = Timer(
    Duration(milliseconds: delay < 0 ? 0 : delay),
    () {
      _fireDelayedReply(charName);
    },
  );
}

/// 到点后真正生成回复并入库
Future<void> _fireDelayedReply(String charName) async {
  final pending = await _loadPendingReplies();
  final items = pending.where((p) => p["char"] == charName).toList();
  if (items.isEmpty) return;
  items.sort(
    (a, b) => ((a["due"] as int?) ?? 0).compareTo((b["due"] as int?) ?? 0),
  );

  final item = items.first;
  final userText = (item["text"] ?? "").toString();
  final now = DateTime.now();
  final sentAt = DateTime.fromMillisecondsSinceEpoch(_pendingSentAt(item));

  // 1) 太久没回（超过 36 小时）：不再补，避免突然翻旧账
  if (now.difference(sentAt) > pendingReplyMaxAge) {
    pending.remove(item);
    await _savePendingReplies(pending);
    globalDelayedReplyChar.value = charName;
    globalDelayedReplyTick.value++;
    await _armDelayedReplyTimer(charName);
    debugPrint("延迟回复超时作废: $charName（${now.difference(sentAt).inHours} 小时前）");
    return;
  }

  final status = getCharacterStatus(charName);

  // 2) 仍然离线：先不回，等 Ta 上线
  if (status == 'offline') {
    var wakeAfter = (item["wakeAfter"] as int?) ?? 0;
    if (wakeAfter <= 0) {
      wakeAfter = now
          .add(Duration(minutes: 6 + Random().nextInt(15)))
          .millisecondsSinceEpoch;
      item["wakeAfter"] = wakeAfter;
    }
    if (now.millisecondsSinceEpoch < wakeAfter) {
      // 还没到上线时间：2~4 分钟后再看一眼
      item["due"] = now
          .add(Duration(minutes: 2 + Random().nextInt(3)))
          .millisecondsSinceEpoch;
      await _savePendingReplies(pending);
      await _armDelayedReplyTimer(charName);
      return;
    }
    // 到点了 → Ta 上线，顺手进入活跃期，回复才像真的
    enterActivePeriod(charName, minutes: 12 + Random().nextInt(10));
  }

  final config = characterConfigs[charName];
  if (config == null) {
    pending.remove(item);
    await _savePendingReplies(pending);
    return;
  }

  // 2) 发送前校验：聊天表最后一条仍是用户发的才回，
  //    防止「已经回过/用户又删了/换设备后状态不一致」时重复补答
  if (!await _isLastMessageFromUser(config.chatTable)) {
    pending.remove(item);
    await _savePendingReplies(pending);
    await _armDelayedReplyTimer(charName);
    debugPrint("延迟回复跳过（最后一条已不是用户消息）: $charName");
    return;
  }

  final wantPhoto = item["wantPhoto"] == true;
  var delivered = false;

  // 按真实间隔决定「为什么现在才看到」，跨天不再说「刚才」
  final gap = now.difference(sentAt);
  final crossDay = todayLocalKey(sentAt) != todayLocalKey(now);
  final seenNote = gap >= const Duration(hours: 24)
      ? '你之前没看到这条消息，今天才翻到。'
      : crossDay
      ? '你昨晚没看到这条消息，今天才翻到。'
      : (gap >= const Duration(hours: 2)
            ? '你刚才在忙别的事，隔了一阵才看到。'
            : '你刚才在忙自己的事，现在才看到。');

  try {
    final setting = await Supabase.instance.client
        .from(settingTable)
        .select()
        .eq('character_id', config.dbCharId)
        .limit(1)
        .maybeSingle();
    if (setting == null) return;

    final expCtx = await loadExperienceContext(charName);

    final prompt =
        """你是${config.name}，${config.gender}。
【人物设定】：${setting['base_setting'] ?? ''}
【对话设定】：${setting['dialogue_setting'] ?? ''}
【共同经历】：${setting['event_setting'] ?? ''}
【用户设定】：${setting['self_setting'] ?? ''}$expCtx
用户给你发了消息："$userText"
$seenNote回复这条消息。要求：自然、简短，不超过30字。${crossDay ? '不要提"跨天""隔了一天"这种词，像刚发现一样自然带过。' : ''}
${wantPhoto ? '对方想要一张你的照片。你可以先回一句「等我一下／刚拍的」之类的话，照片马上会发过去。绝对不要说传不过去、发不了、隔着屏幕之类的话。' : ''}""";

    final res = await callOpenRouter(
      messages: [
        {"role": "system", "content": prompt},
        {"role": "user", "content": userText},
      ],
    );

    final result = json.decode(res.body);
    var reply = extractReply(result);
    if (reply.isEmpty) throw Exception('空回复');
    if (wantPhoto &&
        RegExp(r'(传不过去|传不到|发不了|做不到|隔着屏幕|看不到|没办法发)').hasMatch(reply)) {
      reply = '等我一下，我这就拍给你。';
    }

    await Supabase.instance.client.from(config.chatTable).insert({
      "sender": "ai",
      "message": reply,
      "create_time": DateTime.now().toIso8601String(),
      "user_id": globalUserId,
    });

    onCharacterReplied(charName);
    NotificationService.instance.onCharacterMessage(
      charName: charName,
      chatTable: config.chatTable,
      raw: reply,
    );

    pending.remove(item);
    await _savePendingReplies(pending);
    delivered = true;

    globalDelayedReplyChar.value = charName;
    globalDelayedReplyTick.value++;
    // 后台延迟回复落库 → 聊天列表实时刷新
    notifyDataChanged('system');
    debugPrint("延迟回复已发送: $charName -> $reply");

    // 3) 是在要照片：回复后补发一张；失败给一句轻量说明，不静默
    if (wantPhoto) {
      var sentPhoto = false;
      final sender = globalCharacterPhotoSender;
      if (sender != null) {
        try {
          final photo = await sender(
            charName: charName,
            chatTable: config.chatTable,
          );
          sentPhoto = photo != null;
        } catch (e) {
          debugPrint("延迟回复补发照片失败($charName): $e");
        }
      }
      if (!sentPhoto) {
        const sorry = "照片没发出去，等我一下再拍。";
        try {
          await Supabase.instance.client.from(config.chatTable).insert({
            "sender": "ai",
            "message": sorry,
            "create_time": DateTime.now().toIso8601String(),
            "user_id": globalUserId,
          });
          notifyDataChanged('system');
        } catch (_) {}
      } else {
        notifyDataChanged('system');
      }
      globalDelayedReplyTick.value++;
    }
  } catch (e) {
    debugPrint("延迟回复失败($charName): $e");
    if (delivered) {
      // 回复已经发出去了，后面的通知/补照片失败不该再重发一遍
      debugPrint("延迟回复已送达，后续步骤失败: $charName");
    } else {
      final tries = (item["tries"] as int?) ?? 0;
      if (tries < 2) {
        item["tries"] = tries + 1;
        item["due"] = DateTime.now()
            .add(const Duration(minutes: 3))
            .millisecondsSinceEpoch;
        if (!pending.contains(item)) pending.add(item);
        await _savePendingReplies(pending);
      } else {
        pending.remove(item);
        await _savePendingReplies(pending);
      }
    }
  } finally {
    await _armDelayedReplyTimer(charName);
  }
}

/// 聊天表最后一条是不是用户发的（用来判断「还需不需要补回」）
Future<bool> _isLastMessageFromUser(String chatTable) async {
  final uid = currentUserId;
  // 拿不到用户 ID 时不拦截，避免误吞待回复
  if (uid.isEmpty) return true;
  try {
    final rows = await Supabase.instance.client
        .from(chatTable)
        .select('sender, create_time')
        .eq('user_id', uid)
        .order('create_time', ascending: false)
        .limit(1);
    if (rows.isEmpty) return false;
    return (rows.first['sender'] ?? '').toString() == 'user';
  } catch (e) {
    debugPrint("校验聊天最后一条失败($chatTable): $e");
    return true;
  }
}

/// App 启动 / 回前台时调用：恢复未发放的延迟回复（超过 36 小时才作废）
Future<void> initPendingDelayedReplies() async {
  for (final t in globalDelayedReplyTimers.values) {
    t.cancel();
  }
  globalDelayedReplyTimers.clear();

  final now = DateTime.now();
  final pending = await _loadPendingReplies();
  final kept = <Map<String, dynamic>>[];
  for (final p in pending) {
    final sentAt = DateTime.fromMillisecondsSinceEpoch(_pendingSentAt(p));
    if (now.difference(sentAt) > pendingReplyMaxAge) continue;
    // 旧数据补齐 sentAt，并去掉已经没用的 day 字段
    p["sentAt"] = _pendingSentAt(p);
    p.remove("day");
    kept.add(p);
  }
  if (kept.length != pending.length) {
    await _savePendingReplies(kept);
  }

  final chars = kept
      .map((p) => p["char"]?.toString())
      .whereType<String>()
      .toSet();
  for (final c in chars) {
    await _armDelayedReplyTimer(c);
  }
}

/// 启动对账：聊天停在「用户最后一句」且已经过了很久，就补回一次。
///
/// 兜住这些队列救不回来的情况：进程被杀、换设备、写队列失败、旧版本跨天丢弃。
/// 规则：
/// - 只看 7 个内置角色，跳过群聊和当前正打开的聊天
/// - 已有待回复的直接跳过（交给原队列，避免重复）
/// - 最后一条是用户消息、且距今 ≥10 分钟、≤36 小时
/// - 连续未回的用户消息合并成一次回应（最多 5 条）
/// - 间隔越久回得越快：<2h 1~3 分钟；2~12h 30~90 秒；>12h 10~30 秒
/// - 每个角色 6 小时内最多补一次
Future<void> reconcileUnansweredReplies() async {
  final uid = currentUserId;
  if (uid.isEmpty) return;

  final prefs = await SharedPreferences.getInstance();
  final now = DateTime.now();
  final lastScan = prefs.getInt(reconcileScanPrefKey) ?? 0;
  if (now.millisecondsSinceEpoch - lastScan <
      const Duration(minutes: 10).inMilliseconds) {
    return;
  }

  final pending = await _loadPendingReplies();
  final pendingChars = pending
      .map((p) => p["char"]?.toString())
      .whereType<String>()
      .toSet();

  for (final entry in characterConfigs.entries) {
    final name = entry.key;
    final config = entry.value;
    if (pendingChars.contains(name)) continue;
    if (NotificationService.instance.activeChat == name) continue;

    final stampKey = '$reconcileReplyPrefPrefix$name';
    final lastStamp = prefs.getInt(stampKey) ?? 0;
    if (now.millisecondsSinceEpoch - lastStamp <
        const Duration(hours: 6).inMilliseconds) {
      continue;
    }

    try {
      final rows = await Supabase.instance.client
          .from(config.chatTable)
          .select('sender, message, create_time')
          .eq('user_id', uid)
          .order('create_time', ascending: false)
          .limit(8);
      if (rows.isEmpty) continue;

      // 从最新往前收集连续的「用户文本消息」
      final unread = <Map<String, dynamic>>[];
      for (final r in rows) {
        final sender = (r['sender'] ?? '').toString();
        if (sender != 'user') break;
        final text = (r['message'] ?? '').toString().trim();
        if (text.isEmpty) continue;
        // 拍一拍/通话/转账/图片/语音由各自组件处理，不当作需要回答的话
        if (text.startsWith('[拍一拍]') ||
            text.startsWith('[通话') ||
            text.startsWith('[转账') ||
            text.startsWith('[图片') ||
            text.startsWith('[语音')) {
          continue;
        }
        unread.add(r);
        if (unread.length >= 5) break;
      }
      if (unread.isEmpty) continue;

      final latestText = (unread.first['create_time'] ?? '').toString();
      final latest = DateTime.tryParse(latestText);
      if (latest == null) continue;
      final gap = now.difference(latest);
      if (gap < const Duration(minutes: 10)) continue;
      if (gap > pendingReplyMaxAge) continue;

      final delay = gap < const Duration(hours: 2)
          ? Duration(seconds: 60 + Random().nextInt(121))
          : gap < const Duration(hours: 12)
          ? Duration(seconds: 30 + Random().nextInt(61))
          : Duration(seconds: 10 + Random().nextInt(21));

      final texts = unread.reversed
          .map((r) => (r['message'] ?? '').toString().trim())
          .where((t) => t.isNotEmpty)
          .toList();
      if (texts.isEmpty) continue;

      await scheduleDelayedReply(
        name,
        texts.join('\n'),
        delay: delay,
        sentAt: latest,
      );
      await prefs.setInt(stampKey, now.millisecondsSinceEpoch);
      debugPrint("启动对账：$name 有 ${texts.length} 条未回，${delay.inSeconds} 秒后补回");
    } catch (e) {
      debugPrint("启动对账失败($name): $e");
    }
  }
  await prefs.setInt(reconcileScanPrefKey, now.millisecondsSinceEpoch);
}

/// 取消所有延迟回复定时器
void cancelPendingDelayedReplies() {
  for (final t in globalDelayedReplyTimers.values) {
    t.cancel();
  }
  globalDelayedReplyTimers.clear();
}

// ==================== 转账回复（全局，不依赖聊天页） ====================

const String pendingTransferReplyKey = 'pending_transfer_replies';

String get _pendingTransferReplyKey =>
    '${pendingTransferReplyKey}_$currentUserId';

Future<List<Map<String, dynamic>>> _loadTransferPending() async {
  final uid = currentUserId;
  if (uid.isEmpty) return [];
  final prefs = await SharedPreferences.getInstance();
  final raw = prefs.getString(_pendingTransferReplyKey);
  if (raw == null || raw.isEmpty) return [];
  try {
    final data = json.decode(raw);
    if (data is! List) return [];
    return data
        .cast<Map<String, dynamic>>()
        .where((p) => (p['uid']?.toString() ?? uid) == uid)
        .toList();
  } catch (_) {
    return [];
  }
}

Future<void> _saveTransferPending(List<Map<String, dynamic>> pending) async {
  if (currentUserId.isEmpty) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_pendingTransferReplyKey, json.encode(pending));
}

/// 转账状态变化通知（卡片监听用）
final ValueNotifier<int> globalTransferTick = ValueNotifier<int>(0);

/// 安排转账回复（根据角色状态自动延迟）
Future<void> scheduleTransferReply({
  required String charName,
  required int transferId,
  required int amount,
  required bool dbOk,
}) async {
  final status = getCharacterStatus(charName);
  int delaySeconds;
  if (status == 'online') {
    delaySeconds = 1 + Random().nextInt(3);
  } else if (status == 'busy') {
    delaySeconds = 30 + Random().nextInt(60);
  } else {
    delaySeconds = 60 + Random().nextInt(540);
  }

  final dueAt = DateTime.now().add(Duration(seconds: delaySeconds));
  final pending = await _loadTransferPending();
  pending.add({
    "char": charName,
    "uid": currentUserId,
    "transfer_id": transferId,
    "amount": amount,
    "db_ok": dbOk,
    "due": dueAt.millisecondsSinceEpoch,
  });
  await _saveTransferPending(pending);
  _armTransferReplyTimer(charName);
  debugPrint("💰 转账回复已安排: $charName, ${delaySeconds}秒后");
}

final Map<String, Timer> _transferReplyTimers = {};

Future<void> _armTransferReplyTimer(String charName) async {
  _transferReplyTimers.remove(charName)?.cancel();
  if (currentUserId.isEmpty) return;
  final pending = await _loadTransferPending();
  final items = pending.where((p) => p["char"] == charName).toList();
  if (items.isEmpty) return;
  items.sort(
    (a, b) => ((a["due"] as num?)?.toInt() ?? 0).compareTo(
      (b["due"] as num?)?.toInt() ?? 0,
    ),
  );
  final due = (items.first["due"] as num?)?.toInt() ?? 0;
  final delay = due - DateTime.now().millisecondsSinceEpoch;
  _transferReplyTimers[charName] = Timer(
    Duration(milliseconds: delay < 0 ? 0 : delay),
    () => _fireTransferReply(charName),
  );
}

/// 退出登录 / 切换账号时取消所有转账回复定时器
void cancelPendingTransferReplyTimers() {
  for (final t in _transferReplyTimers.values) {
    t.cancel();
  }
  _transferReplyTimers.clear();
}

/// 某个角色处理完后，重新安排队列里所有角色的定时器
Future<void> _rearmAllTransferReplyTimers() async {
  final pending = await _loadTransferPending();
  final chars = pending
      .map((p) => p["char"]?.toString())
      .whereType<String>()
      .toSet();
  final stale = _transferReplyTimers.keys
      .where((c) => !chars.contains(c))
      .toList();
  for (final c in stale) {
    _transferReplyTimers.remove(c)?.cancel();
  }
  for (final c in chars) {
    await _armTransferReplyTimer(c);
  }
}

/// 写入转账状态。
///
/// `love_transfers` 线上约束只允许 `pending` / `received`，
/// 而早期 SQL 脚本写的是 `accepted` / `returned`。
/// 这里按候选值依次尝试，返回真正写进去的值；全失败返回 null。
/// [receivedAt] 为 null 时不写这一列（保持原值）。
Future<String?> writeTransferStatus(
  String uid,
  int transferId, {
  required List<String> candidates,
  String? receivedAt,
  bool onlyPending = true,
}) async {
  if (uid.isEmpty || transferId <= 0) return null;
  for (final status in candidates) {
    try {
      var query = Supabase.instance.client
          .from(loveTransfers)
          .update({'status': status, 'received_at': ?receivedAt})
          .eq('id', transferId)
          .eq('user_id', uid);
      if (onlyPending) {
        query = query.eq('status', 'pending');
      }
      final updated = await query.select('id');
      if (updated.isNotEmpty) return status;
    } catch (e) {
      debugPrint('转账状态写入失败($status): $e');
    }
  }
  return null;
}

/// 转账回复失败时的重排：把这条放回待处理队列，10 分钟后再试，最多 3 次。
Future<void> _retryTransferReply(
  Map<String, dynamic> item,
  String charName,
) async {
  final attempts = (item["attempts"] as num?)?.toInt() ?? 0;
  if (attempts >= 3) {
    debugPrint("💰 转账回复放弃：$charName 连续 $attempts 次处理失败");
    return;
  }
  final pending = await _loadTransferPending();
  pending.add(
    Map<String, dynamic>.from(item)
      ..["attempts"] = attempts + 1
      ..["due"] = DateTime.now()
          .add(const Duration(minutes: 10))
          .millisecondsSinceEpoch,
  );
  await _saveTransferPending(pending);
  await _armTransferReplyTimer(charName);
}

Future<void> _fireTransferReply(String charName) async {
  _transferReplyTimers.remove(charName)?.cancel();
  final uid = currentUserId;
  if (uid.isEmpty) return;
  final pending = await _loadTransferPending();
  final items = pending.where((p) => p["char"] == charName).toList();
  if (items.isEmpty) return;

  final item = items.first;
  final transferId = (item["transfer_id"] as num?)?.toInt() ?? 0;
  final amount = (item["amount"] as num?)?.toInt() ?? 0;
  final dbOk = item["db_ok"] == true;
  pending.remove(item);
  await _saveTransferPending(pending);

  final config = characterConfigs[charName];
  if (config == null) return;

  try {
    final accepted = Random().nextInt(100) < 50;
    final chatTable = config.chatTable;
    String reply = '';

    // 获取角色设定
    final setting = await Supabase.instance.client
        .from(settingTable)
        .select()
        .eq('character_id', config.dbCharId)
        .limit(1)
        .maybeSingle();
    if (setting == null) {
      // 角色设定读不到（网络抖动 / 后台被清）时，之前这里直接 return，
      // 这笔转账就被从队列里删掉了：用户永远等不到「收下 / 退回」的回应。
      // 放回队列，10 分钟后再试，最多 3 次。
      await _retryTransferReply(item, charName);
      return;
    }

    final expCtx = await loadExperienceContext(charName);

    if (accepted) {
      if (dbOk) {
        await writeTransferStatus(
          uid,
          transferId,
          candidates: const ['received', 'accepted'],
          receivedAt: DateTime.now().toIso8601String(),
        );
      }
      // 收下 = 角色拿着，不退钱，不加记录

      // AI生成收下回复
      try {
        final res = await callOpenRouter(
          messages: [
            {
              "role": "system",
              "content":
                  """你是${config.name}，${config.gender}。
【人物设定】：${setting['base_setting'] ?? ''}
【对话设定】：${setting['dialogue_setting'] ?? ''}
【共同经历】：${setting['event_setting'] ?? ''}
【用户设定】：${setting['self_setting'] ?? ''}$expCtx
对方给你转了${amount}个Love，你决定收下。请用你的性格说一句简短的感谢或开心的话，不超过20字。自然一点，不要用"谢谢老板"之类的客套话。""",
            },
            {"role": "user", "content": "我给你转了${amount}个Love"},
          ],
        );
        if (res.statusCode == 200) {
          final data = json.decode(res.body);
          reply = extractReply(data, "");
        }
      } catch (_) {}
    } else {
      // 退回：用条件更新保证同一笔转账只退一次
      final returnedAt = DateTime.now().toIso8601String();
      // 线上约束不允许 returned 时，退而用「pending + received_at」当退回标记，
      // 卡片会把它显示成「已退回」，领取也不会再命中这一行。
      String? refundMark;
      if (dbOk) {
        refundMark = await writeTransferStatus(
          uid,
          transferId,
          candidates: const ['returned'],
          receivedAt: returnedAt,
        );
        if (refundMark == null) {
          try {
            final marked = await Supabase.instance.client
                .from(loveTransfers)
                .update({'received_at': returnedAt})
                .eq('id', transferId)
                .eq('user_id', uid)
                .eq('status', 'pending')
                .filter('received_at', 'is', null)
                .select('id');
            if (marked.isNotEmpty) refundMark = 'pending_marker';
          } catch (e) {
            debugPrint('转账退回标记写入失败: $e');
          }
        }
        if (refundMark == null) {
          // 已经被处理过，不再重复加钱
          await _rearmAllTransferReplyTimers();
          return;
        }
      }
      final newBalance = await creditLove(amount);
      if (newBalance == null) {
        // 加余额失败：把状态改回 pending，并把这笔重新排进队列稍后重试，
        // 否则状态已经标记退回、队列又被删了，这笔钱就永久消失了。
        debugPrint("💰 转账退回失败：余额更新失败($charName, $amount)");
        if (dbOk) {
          try {
            if (refundMark == 'pending_marker') {
              await Supabase.instance.client
                  .from(loveTransfers)
                  .update({'received_at': null})
                  .eq('id', transferId)
                  .eq('user_id', uid)
                  .eq('status', 'pending')
                  .eq('received_at', returnedAt);
            } else {
              await Supabase.instance.client
                  .from(loveTransfers)
                  .update({'status': 'pending', 'received_at': null})
                  .eq('id', transferId)
                  .eq('user_id', uid)
                  .eq('status', 'returned')
                  .eq('received_at', returnedAt);
            }
          } catch (_) {}
        }
        final retry = await _loadTransferPending();
        retry.add({
          "char": charName,
          "uid": uid,
          "transfer_id": transferId,
          "amount": amount,
          "db_ok": dbOk,
          "due": DateTime.now()
              .add(const Duration(seconds: 60))
              .millisecondsSinceEpoch,
        });
        await _saveTransferPending(retry);
        await _armTransferReplyTimer(charName);
        return;
      }

      await Supabase.instance.client.from(lovetransactions).insert({
        'user_id': uid,
        'transaction_type': 'income',
        'amount': amount,
        'description': '${charName}退回转账',
        'created_at': DateTime.now().toIso8601String(),
      });

      // AI生成退回回复
      try {
        final res = await callOpenRouter(
          messages: [
            {
              "role": "system",
              "content":
                  """你是${config.name}，${config.gender}。
【人物设定】：${setting['base_setting'] ?? ''}
【对话设定】：${setting['dialogue_setting'] ?? ''}
【共同经历】：${setting['event_setting'] ?? ''}
【用户设定】：${setting['self_setting'] ?? ''}$expCtx
对方给你转了${amount}个Love，但你不想收，决定退回。请用你的性格说一句简短的拒绝或退回的话，不超过20字。要温柔或俏皮，不要伤人。""",
            },
            {"role": "user", "content": "我给你转了${amount}个Love"},
          ],
        );
        if (res.statusCode == 200) {
          final data = json.decode(res.body);
          reply = extractReply(data, "");
        }
      } catch (_) {}
    }

    // AI失败时用兜底话术
    if (reply.isEmpty) {
      if (accepted) {
        final fallback = ['收下啦~', '嘿嘿，不客气', '收到！', '谢谢~'];
        reply = fallback[Random().nextInt(fallback.length)];
      } else {
        final fallback = ['不用啦，你留着吧', '我不要，退给你', '心意收到~', '你自己留着嘛'];
        reply = fallback[Random().nextInt(fallback.length)];
      }
    }

    await Supabase.instance.client.from(chatTable).insert({
      'sender': 'ai',
      'message': reply,
      'create_time': DateTime.now().toIso8601String(),
      'user_id': uid,
    });

    onCharacterReplied(charName);
    globalDelayedReplyChar.value = charName;
    globalDelayedReplyTick.value++;
    globalTransferTick.value++;
    // 转账回复写入聊天表 → 聊天列表实时刷新
    notifyDataChanged('system');
    debugPrint(
      "💰 $charName 转账回复: ${accepted ? "领取" : "退回"} $amount Love - $reply",
    );
  } catch (e) {
    debugPrint("💰 转账回复失败($charName): $e");
  } finally {
    await _rearmAllTransferReplyTimers();
  }
}

/// App 启动时恢复转账回复定时器
Future<void> initPendingTransferReplies() async {
  cancelPendingTransferReplyTimers();
  await _rearmAllTransferReplyTimers();
}

bool globalIsRunning = false;
bool globalIsPaused = false;
int globalTotalSeconds = 0;
int globalPlannedMinutes = 0;

String globalTask = "";
String globalSelectedRole = "言伶";
String globalAiMessage = "等待开始计时～";

// 亲密度
int closeness = 0;

// ==================== 合养小宠 ====================
class PetConfig {
  static const double decayRate = 1.5;
  static const Duration decayInterval = Duration(minutes: 1);

  // 宠物成长阶段
  static const List<Map<String, dynamic>> growthStages = [
    {'name': '幼崽', 'minExp': 0, 'emoji': '🐣', 'desc': '刚刚出生的小可爱~'},
    {'name': '少年', 'minExp': 100, 'emoji': '🐾', 'desc': '活泼好动的年纪！'},
    {'name': '成年', 'minExp': 300, 'emoji': '💝', 'desc': '长大啦，会撒娇了~'},
    {'name': '资深', 'minExp': 600, 'emoji': '👑', 'desc': '经验丰富的老宝贝！'},
  ];

  static String getGrowthStage(int exp) {
    String stage = growthStages[0]['name'];
    for (final s in growthStages) {
      if (exp >= s['minExp']) stage = s['name'];
    }
    return stage;
  }

  static String getGrowthEmoji(int exp) {
    String emoji = growthStages[0]['emoji'];
    for (final s in growthStages) {
      if (exp >= s['minExp']) emoji = s['emoji'];
    }
    return emoji;
  }

  static String getGrowthDesc(int exp) {
    String desc = growthStages[0]['desc'];
    for (final s in growthStages) {
      if (exp >= s['minExp']) desc = s['desc'];
    }
    return desc;
  }

  static int getGrowthProgress(int exp) {
    for (int i = growthStages.length - 1; i >= 0; i--) {
      if (exp >= growthStages[i]['minExp']) {
        if (i == growthStages.length - 1) return 100;
        final current = growthStages[i]['minExp'];
        final next = growthStages[i + 1]['minExp'];
        return ((exp - current) / (next - current) * 100).clamp(0, 99).toInt();
      }
    }
    return 0;
  }

  static const Map<String, String> petIcons = {
    '小狗': 'assets/image/icon3.png',
    '小猫': 'assets/image/icon3.png',
    '小鸡': 'assets/image/icon3.png',
  };

  static const Map<String, String> aiAvatars = {
    '言伶': 'assets/image/1.jpg',
    '沈颜': 'assets/image/2.jpg',
    '陈斯年': 'assets/image/3.jpg',
    '谢意': 'assets/image/4.jpg',
    '白昇': 'assets/image/5.jpg',
    '司木楠': 'assets/image/6.jpg',
    '莉莉': 'assets/image/lili.png',
  };

  static const Map<String, Map<String, dynamic>> shopItems = {
    '零食': {'price': 10, 'type': 'food', 'icon': '🍪'},
    '罐头': {'price': 20, 'type': 'food', 'icon': '🥫'},
    '狗粮': {'price': 15, 'type': 'food', 'icon': '🦴'},
    '猫粮': {'price': 15, 'type': 'food', 'icon': '🐟'},
    '肉干': {'price': 18, 'type': 'food', 'icon': '🍖'},
    '奶糕': {'price': 12, 'type': 'food', 'icon': '🧁'},
    '冻干': {'price': 25, 'type': 'food', 'icon': '🧊'},
    '香肠': {'price': 8, 'type': 'food', 'icon': '🌭'},
    '沐浴露': {'price': 20, 'type': 'clean', 'icon': '🧴'},
    '毛巾': {'price': 5, 'type': 'clean', 'icon': '🧣'},
    '梳子': {'price': 8, 'type': 'clean', 'icon': '🪮'},
    '指甲剪': {'price': 10, 'type': 'clean', 'icon': '✂️'},
    '湿巾': {'price': 12, 'type': 'clean', 'icon': '🧻'},
    '香波': {'price': 20, 'type': 'clean', 'icon': '🫧'},
    '干洗粉': {'price': 25, 'type': 'clean', 'icon': '✨'},
    '除臭剂': {'price': 10, 'type': 'clean', 'icon': '🌸'},
    '球球': {'price': 12, 'type': 'toy', 'icon': '⚽'},
    '逗猫棒': {'price': 10, 'type': 'toy', 'icon': '🪄'},
    '娃娃': {'price': 25, 'type': 'toy', 'icon': '🧸'},
    '飞盘': {'price': 15, 'type': 'toy', 'icon': '🥏'},
    '磨牙棒': {'price': 8, 'type': 'toy', 'icon': '🦯'},
    '铃铛': {'price': 18, 'type': 'toy', 'icon': '🔔'},
    '隧道': {'price': 20, 'type': 'toy', 'icon': '🚇'},
    '绳结': {'price': 5, 'type': 'toy', 'icon': '🪢'},
  };

  static const Map<String, List<String>> backupTalks = {
    '言伶': ["小乖，要记得喂它吃饭哦", "你看它好可爱，我们一起照顾它吧", "别让它饿肚子啦，我会心疼的", "今天也要好好陪它玩呀"],
    '沈颜': ["它好像有点饿了，大小姐", "照顾它的同时，也要照顾好自己", "我会一直陪着你和它的", "你和它都是我的宝贝"],
    '陈斯年': ["按时喂它，别让它饿着", "我会帮你盯着它的状态", "养宠需要耐心，我陪你一起", "它很可爱，别忽略它"],
    '谢意': ["姐姐，小宠物好像不开心了", "我们一起陪它玩好不好？", "别让它饿肚子，它会难过的", "姐姐，它好可爱，我好喜欢"],
    '白昇': ["定时喂它，保持它干净", "照顾它的同时，别累到自己", "它很依赖你，别忽略它", "我会陪着你一起照顾它"],
    '司木楠': ["喂喂，它好像饿了！", "队长，我们一起照顾它吧", "别让它脏脏的，会不开心", "它超可爱的，要好好对它"],
    '莉莉': ["小宠物要好好照顾哦", "我们一起让它开心起来吧", "别让它孤单，我陪着你呢", "它好乖，要多陪陪它呀"],
  };

  // 每日任务池
  static const List<Map<String, dynamic>> taskPool = [
    {'name': '喂食一次', 'type': 'feed', 'target': 1, 'reward': 5, 'icon': '🍖'},
    {'name': '陪玩一次', 'type': 'play', 'target': 1, 'reward': 5, 'icon': '⚽'},
    {'name': '洗澡一次', 'type': 'clean', 'target': 1, 'reward': 5, 'icon': '🧴'},
    {'name': '喂食三次', 'type': 'feed', 'target': 3, 'reward': 15, 'icon': '🍖'},
    {'name': '陪玩三次', 'type': 'play', 'target': 3, 'reward': 15, 'icon': '⚽'},
    {'name': '洗澡三次', 'type': 'clean', 'target': 3, 'reward': 15, 'icon': '🧴'},
    {'name': '购买一件商品', 'type': 'buy', 'target': 1, 'reward': 8, 'icon': '🛒'},
    {
      'name': '保持心情>80',
      'type': 'mood',
      'target': 80,
      'reward': 10,
      'icon': '💖',
    },
    {
      'name': '保持饥饿>80',
      'type': 'hunger',
      'target': 80,
      'reward': 10,
      'icon': '🍖',
    },
  ];

  // 宠物心情反应
  static const Map<String, Map<String, String>> moodReactions = {
    'happy': {'emoji': '😊', 'text': '好开心呀～', 'action': '开心地摇尾巴'},
    'hungry': {'emoji': '🥺', 'text': '肚子咕咕叫…', 'action': '眼巴巴地看着你'},
    'dirty': {'emoji': ('😰'), 'text': '身上痒痒的…', 'action': '不停蹭来蹭去'},
    'sad': {'emoji': '😢', 'text': '不开心…', 'action': '缩在角落里'},
    'love': {'emoji': '🥰', 'text': '好爱你呀！', 'action': '扑过来蹭你'},
    'sleepy': {'emoji': '😴', 'text': '好困…', 'action': '打了个哈欠'},
    'excited': {'emoji': '🤩', 'text': '太好玩了！', 'action': '蹦蹦跳跳'},
    'angry': {'emoji': '😤', 'text': '哼！不理你！', 'action': '扭头不看你'},
  };

  static String getMoodEmoji(double hunger, double clean, double mood) {
    if (hunger <= 20) return moodReactions['hungry']!['emoji']!;
    if (clean <= 20) return moodReactions['dirty']!['emoji']!;
    if (mood <= 20) return moodReactions['sad']!['emoji']!;
    if (mood >= 90) return moodReactions['excited']!['emoji']!;
    if (hunger >= 80 && clean >= 80 && mood >= 80)
      return moodReactions['love']!['emoji']!;
    if (mood >= 60) return moodReactions['happy']!['emoji']!;
    return moodReactions['sleepy']!['emoji']!;
  }

  static String getMoodText(double hunger, double clean, double mood) {
    if (hunger <= 20) return moodReactions['hungry']!['text']!;
    if (clean <= 20) return moodReactions['dirty']!['text']!;
    if (mood <= 20) return moodReactions['sad']!['text']!;
    if (mood >= 90) return moodReactions['excited']!['text']!;
    if (hunger >= 80 && clean >= 80 && mood >= 80)
      return moodReactions['love']!['text']!;
    if (mood >= 60) return moodReactions['happy']!['text']!;
    return moodReactions['sleepy']!['text']!;
  }

  static String getMoodAction(double hunger, double clean, double mood) {
    if (hunger <= 20) return moodReactions['hungry']!['action']!;
    if (clean <= 20) return moodReactions['dirty']!['action']!;
    if (mood <= 20) return moodReactions['sad']!['action']!;
    if (mood >= 90) return moodReactions['excited']!['action']!;
    if (hunger >= 80 && clean >= 80 && mood >= 80)
      return moodReactions['love']!['action']!;
    if (mood >= 60) return moodReactions['happy']!['action']!;
    return moodReactions['sleepy']!['action']!;
  }

  // 小屋家具
  static const Map<String, Map<String, dynamic>> furnitureItems = {
    '小桌子': {
      'price': 30,
      'emoji': '🪑',
      'category': 'furniture',
      'slot': 'center',
    },
    '小床': {
      'price': 50,
      'emoji': '🛏️',
      'category': 'furniture',
      'slot': 'right',
    },
    '书架': {'price': 40, 'emoji': '📚', 'category': 'furniture', 'slot': 'left'},
    '地毯': {'price': 25, 'emoji': '🟫', 'category': 'floor', 'slot': 'floor'},
    '花盆': {'price': 20, 'emoji': '🌸', 'category': 'deco', 'slot': 'left'},
    '台灯': {'price': 35, 'emoji': '💡', 'category': 'deco', 'slot': 'right'},
    '相框': {'price': 15, 'emoji': '🖼️', 'category': 'deco', 'slot': 'wall'},
    '窗帘': {'price': 30, 'emoji': '🪟', 'category': 'wall', 'slot': 'wall'},
    '挂钟': {'price': 25, 'emoji': '🕰️', 'category': 'deco', 'slot': 'wall'},
    '小猫窝': {
      'price': 45,
      'emoji': '🐱',
      'category': 'furniture',
      'slot': 'right',
    },
    '狗窝': {
      'price': 45,
      'emoji': '🐶',
      'category': 'furniture',
      'slot': 'right',
    },
    '玩具箱': {'price': 20, 'emoji': '📦', 'category': 'deco', 'slot': 'floor'},
  };

  static const List<Map<String, dynamic>> wallpaperOptions = [
    {'name': '粉色温馨', 'color': '0xFFFCE7F3', 'price': 20},
    {'name': '淡蓝清新', 'color': '0xFFE3F2FD', 'price': 20},
    {'name': '浅绿自然', 'color': '0xFFE8F5E9', 'price': 20},
    {'name': '米白简约', 'color': '0xFFFFF8E1', 'price': 15},
    {'name': '薰衣草', 'color': '0xFFF3E5F5', 'price': 25},
  ];

  // 宠物装扮
  static const Map<String, Map<String, dynamic>> costumeItems = {
    '小帽子': {'price': 25, 'emoji': '🎩', 'slot': 'head'},
    '蝴蝶结': {'price': 15, 'emoji': '🎀', 'slot': 'head'},
    '王冠': {'price': 50, 'emoji': '👑', 'slot': 'head'},
    '墨镜': {'price': 30, 'emoji': '🕶️', 'slot': 'face'},
    '腮红': {'price': 10, 'emoji': '🥰', 'slot': 'face'},
    '围巾': {'price': 20, 'emoji': '🧣', 'slot': 'neck'},
    '领结': {'price': 18, 'emoji': '🤵', 'slot': 'neck'},
    '小裙子': {'price': 35, 'emoji': '👗', 'slot': 'body'},
    'T恤': {'price': 20, 'emoji': '👕', 'slot': 'body'},
    '翅膀': {'price': 60, 'emoji': '🦋', 'slot': 'back'},
    '光环': {'price': 55, 'emoji': '😇', 'slot': 'back'},
    '小书包': {'price': 22, 'emoji': '🎒', 'slot': 'back'},
  };

  // 100件小事清单
  static const List<Map<String, dynamic>> loveChallenges = [
    {'title': '一起看日出', 'emoji': '🌅', 'category': '约会'},
    {'title': '一起看日落', 'emoji': '🌇', 'category': '约会'},
    {'title': '一起数星星', 'emoji': '⭐', 'category': '约会'},
    {'title': '一起淋雨', 'emoji': '🌧️', 'category': '约会'},
    {'title': '一起堆雪人', 'emoji': '⛄', 'category': '约会'},
    {'title': '一起放风筝', 'emoji': '🪁', 'category': '约会'},
    {'title': '一起野餐', 'emoji': '🧺', 'category': '约会'},
    {'title': '一起露营', 'emoji': '⛺', 'category': '约会'},
    {'title': '一起看烟花', 'emoji': '🎆', 'category': '约会'},
    {'title': '一起赏月', 'emoji': '🌕', 'category': '约会'},
    {'title': '一起做饭', 'emoji': '🍳', 'category': '生活'},
    {'title': '一起打扫房间', 'emoji': '🧹', 'category': '生活'},
    {'title': '一起逛超市', 'emoji': '🛒', 'category': '生活'},
    {'title': '一起养植物', 'emoji': '🌱', 'category': '生活'},
    {'title': '一起做手工', 'emoji': '🎨', 'category': '生活'},
    {'title': '一起写日记', 'emoji': '📝', 'category': '生活'},
    {'title': '一起整理照片', 'emoji': '📸', 'category': '生活'},
    {'title': '一起学做甜点', 'emoji': '🧁', 'category': '生活'},
    {'title': '一起大扫除', 'emoji': '🪣', 'category': '生活'},
    {'title': '一起规划旅行', 'emoji': '🗺️', 'category': '生活'},
    {'title': '一起看电影', 'emoji': '🎬', 'category': '娱乐'},
    {'title': '一起打游戏', 'emoji': '🎮', 'category': '娱乐'},
    {'title': '一起唱歌', 'emoji': '🎤', 'category': '娱乐'},
    {'title': '一起跳舞', 'emoji': '💃', 'category': '娱乐'},
    {'title': '一起画画', 'emoji': '🖌️', 'category': '娱乐'},
    {'title': '一起拍照', 'emoji': '📷', 'category': '娱乐'},
    {'title': '一起追剧', 'emoji': '📺', 'category': '娱乐'},
    {'title': '一起听音乐', 'emoji': '🎵', 'category': '娱乐'},
    {'title': '一起做运动', 'emoji': '🏃', 'category': '娱乐'},
    {'title': '一起散步', 'emoji': '🚶', 'category': '娱乐'},
    {'title': '说100次我爱你', 'emoji': '💕', 'category': '甜蜜'},
    {'title': '给对方起专属昵称', 'emoji': '💝', 'category': '甜蜜'},
    {'title': '写一封情书', 'emoji': '💌', 'category': '甜蜜'},
    {'title': '做一本恋爱相册', 'emoji': '📖', 'category': '甜蜜'},
    {'title': '录一段语音给对方', 'emoji': '🎙️', 'category': '甜蜜'},
    {'title': '画一幅对方的画像', 'emoji': '🖼️', 'category': '甜蜜'},
    {'title': '做一对情侣戒指', 'emoji': '💍', 'category': '甜蜜'},
    {'title': '种一棵属于我们的树', 'emoji': '🌳', 'category': '甜蜜'},
    {'title': '一起看流星雨', 'emoji': '☄️', 'category': '甜蜜'},
    {'title': '做一个时间胶囊', 'emoji': '⏰', 'category': '甜蜜'},
    {'title': '去一次游乐场', 'emoji': '🎡', 'category': '冒险'},
    {'title': '去一次动物园', 'emoji': '🦁', 'category': '冒险'},
    {'title': '去一次水族馆', 'emoji': '🐠', 'category': '冒险'},
    {'title': '去一次博物馆', 'emoji': '🏛️', 'category': '冒险'},
    {'title': '去一次图书馆', 'emoji': '📚', 'category': '冒险'},
    {'title': '去一次花店', 'emoji': '💐', 'category': '冒险'},
    {'title': '去一次宠物店', 'emoji': '🐾', 'category': '冒险'},
    {'title': '去一次手工坊', 'emoji': '🏺', 'category': '冒险'},
    {'title': '去一次咖啡厅', 'emoji': '☕', 'category': '冒险'},
    {'title': '去一次海边', 'emoji': '🏖️', 'category': '冒险'},
    {'title': '第一次说晚安', 'emoji': '🌙', 'category': '纪念'},
    {'title': '第一次说早安', 'emoji': '🌅', 'category': '纪念'},
    {'title': '第一次牵手', 'emoji': '🤝', 'category': '纪念'},
    {'title': '第一次拥抱', 'emoji': '🤗', 'category': '纪念'},
    {'title': '第一次亲吻', 'emoji': '💋', 'category': '纪念'},
    {'title': '第一次一起过生日', 'emoji': '🎂', 'category': '纪念'},
    {'title': '第一次一起过情人节', 'emoji': '💝', 'category': '纪念'},
    {'title': '第一次一起过圣诞节', 'emoji': '🎄', 'category': '纪念'},
    {'title': '第一次一起过跨年', 'emoji': '🎆', 'category': '纪念'},
    {'title': '第一次一起旅行', 'emoji': '✈️', 'category': '纪念'},
    {'title': '一起学做一道新菜', 'emoji': '👨‍🍳', 'category': '成长'},
    {'title': '一起学一门外语', 'emoji': '🗣️', 'category': '成长'},
    {'title': '一起读完一本书', 'emoji': '📖', 'category': '成长'},
    {'title': '一起健身一个月', 'emoji': '💪', 'category': '成长'},
    {'title': '一起存钱', 'emoji': '💰', 'category': '成长'},
    {'title': '一起做志愿者', 'emoji': '🤲', 'category': '成长'},
    {'title': '一起参加比赛', 'emoji': '🏆', 'category': '成长'},
    {'title': '一起学乐器', 'emoji': '🎸', 'category': '成长'},
    {'title': '一起学跳舞', 'emoji': '🩰', 'category': '成长'},
    {'title': '一起学画画', 'emoji': '🎨', 'category': '成长'},
    {'title': '一起看场演唱会', 'emoji': '🎤', 'category': '浪漫'},
    {'title': '一起看场话剧', 'emoji': '🎭', 'category': '浪漫'},
    {'title': '一起看场恐怖片', 'emoji': '👻', 'category': '浪漫'},
    {'title': '一起看场爱情片', 'emoji': '💑', 'category': '浪漫'},
    {'title': '一起吃火锅', 'emoji': '🍲', 'category': '浪漫'},
    {'title': '一起吃冰淇淋', 'emoji': '🍦', 'category': '浪漫'},
    {'title': '一起吃烧烤', 'emoji': '🥩', 'category': '浪漫'},
    {'title': '一起喝奶茶', 'emoji': '🧋', 'category': '浪漫'},
    {'title': '一起吃蛋糕', 'emoji': '🎂', 'category': '浪漫'},
    {'title': '一起吃寿司', 'emoji': '🍣', 'category': '浪漫'},
    {'title': '一起吃披萨', 'emoji': '🍕', 'category': '浪漫'},
    {'title': '一起吃面条', 'emoji': '🍜', 'category': '浪漫'},
    {'title': '一起看海', 'emoji': '🌊', 'category': '旅行'},
    {'title': '一起爬山', 'emoji': '⛰️', 'category': '旅行'},
    {'title': '一起坐摩天轮', 'emoji': '🎡', 'category': '旅行'},
    {'title': '一起坐船', 'emoji': '🚢', 'category': '旅行'},
    {'title': '一起坐热气球', 'emoji': '🎈', 'category': '旅行'},
    {'title': '一起坐火车旅行', 'emoji': '🚂', 'category': '旅行'},
    {'title': '一起住一次民宿', 'emoji': '🏡', 'category': '旅行'},
    {'title': '一起拍一组情侣照', 'emoji': '📸', 'category': '旅行'},
    {'title': '一起寄一张明信片', 'emoji': '✉️', 'category': '旅行'},
    {'title': '一起收集纪念品', 'emoji': '🎁', 'category': '旅行'},
    {'title': '一起养一只宠物', 'emoji': '🐶', 'category': '未来'},
    {'title': '一起布置我们的家', 'emoji': '🏠', 'category': '未来'},
    {'title': '一起规划未来', 'emoji': '🌟', 'category': '未来'},
    {'title': '一起变老', 'emoji': '👴', 'category': '未来'},
  ];
}
