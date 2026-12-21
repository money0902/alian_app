import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/global.dart';
import '../services/anniversary_service.dart';
import '../services/notification_service.dart';
import '../services/night_service.dart';
import '../services/preferences_service.dart';
import '../services/system_actions_service.dart';
import '../services/system_integration_service.dart';
import '../services/user_sync_service.dart';
import '../services/account_reset_service.dart';
import '../services/crash_log_service.dart';
import '../services/appearance_service.dart';
import 'activity.dart';
import 'chat_page.dart';
import 'edit_profile_page.dart';
import 'focus_stats_page.dart';
import 'habit_page.dart';
import 'image_crop_page.dart';
import 'login_page.dart';
import 'relationship_page.dart';
import 'ringtone_settings_page.dart';
import 'star_calendar.dart';
import 'weekly_report_page.dart';

const String _appVersion = '阿凉 2.4 · 1.0.0+1';

/// 聊天背景色（和聊天页保持同一套名字）
const List<Map<String, dynamic>> _chatBgOptions = [
  {'name': '默认', 'color': 0xFFFFFBF7},
  {'name': '樱花粉', 'color': 0xFFFFB6C1},
  {'name': '薄荷绿', 'color': 0xFFB2DFDB},
  {'name': '天空蓝', 'color': 0xFFBBDEFB},
  {'name': '薰衣草', 'color': 0xFFD1C4E9},
  {'name': '暖阳橙', 'color': 0xFFFFE0B2},
  {'name': '奶白色', 'color': 0xFFFFFDE7},
  {'name': '浅灰色', 'color': 0xFFF5F5F5},
  {'name': '淡紫色', 'color': 0xFFE8EAF6},
  {'name': '鹅黄色', 'color': 0xFFFFF9C4},
];

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  final ImagePicker _picker = ImagePicker();
  Map<String, dynamic>? user;
  bool _isLoadingCheckin = false;
  bool _isMakingUp = false;

  // 陪伴数据（认识天数 / 本周消息 / 通话分钟 / 收到礼物）
  Map<String, int> _stats = {
    'days': 0,
    'messages': 0,
    'callMin': 0,
    'gifts': 0,
  };
  bool _statsLoading = true;

  // 设置区
  bool _notifyEnabled = true;
  TimeOfDay? _quietStart;
  TimeOfDay? _quietEnd;
  String _chatBgName = '默认';

  // 签到状态
  int _streak = 0;
  bool _checkedToday = false;
  bool _canMakeUpYesterday = false;
  bool _reminderOn = false;
  bool _nightOn = true;

  // 手机联动开关（默认值和服务层保持一致）
  bool _sysAlarm = true;
  bool _sysQuickReply = true;
  bool _sysAwareness = false;
  bool _sysShortcuts = true;
  bool _sysAnniversary = true;
  bool _sysAutoWeather = false;
  bool _sysDnd = false;

  @override
  void initState() {
    super.initState();
    _loadUser();
    _loadStats();
    _loadSettings();
    _loadCheckinState();
    globalLoveNotifier.addListener(_onLoveChanged);
  }

  @override
  void dispose() {
    globalLoveNotifier.removeListener(_onLoveChanged);
    super.dispose();
  }

  void _onLoveChanged() {
    if (mounted && user != null) {
      setState(() => user!['love'] = globalLoveNotifier.value);
    }
  }

  Future<void> _cacheUser() async {
    if (user == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('currentUser', json.encode(user));
  }

  Future<void> _loadUser() async {
    final prefs = await SharedPreferences.getInstance();
    final userStr = prefs.getString('currentUser');
    if (userStr != null) {
      setState(() {
        user = json.decode(userStr);
      });
      await _syncLove();
      await _loadCheckinState();
    }
    // 再从云端拉一次资料，保证另一台设备改的昵称 / 头像能同步过来
    final fresh = await UserSyncService.instance.refreshProfile();
    if (fresh != null && mounted) {
      setState(() {
        user = fresh;
      });
      await _syncLove();
      await _loadCheckinState();
    }
  }

  Future<void> _logout() async {
    // 统一清理：停后台任务 + 清服务缓存 + 清账号级本地设置 + 清账号 ID
    await AccountResetService.instance.resetForLogout();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const LoginPage()),
      (route) => false,
    );
  }

  Future<void> _confirmLogout() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('退出登录'),
        content: const Text('退出后这台设备需要重新登录，聊天记录不会丢失。确定要退出吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('退出', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok == true) await _logout();
  }

  int _calculateAge(DateTime? birthday) {
    if (birthday == null) return 0;
    final now = DateTime.now();
    int age = now.year - birthday.year;
    if (now.month < birthday.month ||
        (now.month == birthday.month && now.day < birthday.day)) {
      age--;
    }
    return age;
  }

  String get _todayStr {
    final d = DateTime.now();
    return '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
  }

  String _dateStr(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  // ==================== Love 余额 ====================

  /// 老版本 Love = 自定义角色亲密度 + 签到收入，会覆盖 users.love，
  /// 导致花出去的 Love 又自己回来。现在统一以 users.love 为准，
  /// 只有字段为空的老账号才用历史基线补一次。
  Future<void> _syncLove() async {
    if (user == null) return;
    try {
      final res = await Supabase.instance.client
          .from(tableusers)
          .select('love')
          .eq('id', user!['id'])
          .maybeSingle();
      int? love = res?['love'] as int?;
      if (love == null) {
        love = await _legacyLoveBaseline();
        await Supabase.instance.client
            .from(tableusers)
            .update({'love': love})
            .eq('id', user!['id']);
      }
      updateGlobalLove(love);
      if (!mounted) return;
      setState(() => user!['love'] = love);
      await _cacheUser();
    } catch (e) {
      debugPrint('同步 Love 余额失败: $e');
    }
  }

  /// 仅用于老账号补基线：自定义角色亲密度 + 签到收入
  Future<int> _legacyLoveBaseline() async {
    int total = 0;
    try {
      final charRes = await Supabase.instance.client
          .from(custom)
          .select('closeness')
          .eq('user_id', currentUserId);
      for (final item in charRes) {
        total += (item['closeness'] as int?) ?? 0;
      }
      final txRes = await Supabase.instance.client
          .from(lovetransactions)
          .select('amount')
          .eq('user_id', user!['id'])
          .eq('transaction_type', 'checkin');
      for (final tx in txRes) {
        total += (tx['amount'] as int?) ?? 0;
      }
    } catch (_) {}
    return total;
  }

  // ==================== 陪伴数据 ====================

  Future<void> _loadStats() async {
    final uid = currentUserId;
    if (uid.isEmpty) {
      if (mounted) setState(() => _statsLoading = false);
      return;
    }
    final now = DateTime.now();
    final monday = DateTime(
      now.year,
      now.month,
      now.day,
    ).subtract(Duration(days: now.weekday - 1));
    final mondayIso = monday.toIso8601String();
    final tables = characterConfigs.values.map((c) => c.chatTable).toSet();

    Future<Map<String, dynamic>> statOf(String table) async {
      DateTime? first;
      int week = 0;
      int callSec = 0;
      int gifts = 0;
      try {
        final firstRows = await Supabase.instance.client
            .from(table)
            .select('create_time')
            .eq('user_id', uid)
            .order('create_time', ascending: true)
            .limit(1);
        if (firstRows.isNotEmpty) {
          first = DateTime.tryParse(
            (firstRows.first['create_time'] ?? '').toString(),
          );
        }
      } catch (_) {}
      try {
        final counted = await Supabase.instance.client
            .from(table)
            .select('id')
            .eq('user_id', uid)
            .gte('create_time', mondayIso)
            .count(CountOption.exact);
        week = counted.count;
      } catch (_) {}
      try {
        final calls = await Supabase.instance.client
            .from(table)
            .select('message')
            .eq('user_id', uid)
            .like('message', '[通话:%');
        for (final row in calls) {
          final m = RegExp(
            r'^\[通话:(\d+)\|',
          ).firstMatch((row['message'] ?? '').toString());
          if (m != null) callSec += int.tryParse(m.group(1) ?? '') ?? 0;
        }
      } catch (_) {}
      try {
        final giftRows = await Supabase.instance.client
            .from(table)
            .select('id')
            .eq('user_id', uid)
            .like('message', '[礼物:%')
            .count(CountOption.exact);
        gifts = giftRows.count;
      } catch (_) {}
      return {'first': first, 'week': week, 'callSec': callSec, 'gifts': gifts};
    }

    try {
      final results = await Future.wait(tables.map(statOf));
      DateTime? earliest;
      int week = 0;
      int callSec = 0;
      int gifts = 0;
      for (final r in results) {
        final f = r['first'] as DateTime?;
        if (f != null && (earliest == null || f.isBefore(earliest))) {
          earliest = f;
        }
        week += (r['week'] as int?) ?? 0;
        callSec += (r['callSec'] as int?) ?? 0;
        gifts += (r['gifts'] as int?) ?? 0;
      }
      final days = earliest == null
          ? 0
          : DateTime(now.year, now.month, now.day)
                    .difference(
                      DateTime(earliest.year, earliest.month, earliest.day),
                    )
                    .inDays +
                1;
      if (!mounted) return;
      setState(() {
        _stats = {
          'days': days,
          'messages': week,
          'callMin': callSec ~/ 60,
          'gifts': gifts,
        };
        _statsLoading = false;
      });
    } catch (e) {
      debugPrint('加载陪伴数据失败: $e');
      if (mounted) setState(() => _statsLoading = false);
    }
  }

  // ==================== 签到 ====================

  Future<void> _loadCheckinState() async {
    if (user == null) return;
    final uid = user!['id'];
    try {
      final now = DateTime.now();
      final today = await Supabase.instance.client
          .from(checkin)
          .select('consecutive_days')
          .eq('user_id', uid)
          .eq('checkin_date', _todayStr)
          .limit(1)
          .maybeSingle();
      final yesterday = await Supabase.instance.client
          .from(checkin)
          .select('consecutive_days')
          .eq('user_id', uid)
          .eq('checkin_date', _dateStr(now.subtract(const Duration(days: 1))))
          .limit(1)
          .maybeSingle();
      final dayBefore = await Supabase.instance.client
          .from(checkin)
          .select('consecutive_days')
          .eq('user_id', uid)
          .eq('checkin_date', _dateStr(now.subtract(const Duration(days: 2))))
          .limit(1)
          .maybeSingle();

      int streak = 0;
      if (today != null) {
        streak = (today['consecutive_days'] as int?) ?? 1;
      } else if (yesterday != null) {
        streak = (yesterday['consecutive_days'] as int?) ?? 0;
      }
      if (!mounted) return;
      setState(() {
        _checkedToday = today != null;
        _streak = streak;
        _canMakeUpYesterday = today != null
            ? yesterday == null && dayBefore != null
            : yesterday == null && dayBefore != null;
      });
    } catch (e) {
      debugPrint('加载签到状态失败: $e');
    }
  }

  Future<void> _doCheckin() async {
    if (user == null) return;
    // 方法级防重：按钮禁用要等下一帧才生效，同一帧连点仍有可能进来两次
    if (_isLoadingCheckin) return;
    setState(() => _isLoadingCheckin = true);

    try {
      final userId = user!['id'];
      final todayStr = _todayStr;

      // 1. 检查今天是否已签到
      final existing = await Supabase.instance.client
          .from(checkin)
          .select()
          .eq('user_id', userId)
          .eq('checkin_date', todayStr)
          .limit(1)
          .maybeSingle();

      if (existing != null) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('今日已签到！')));
        }
        if (mounted) {
          setState(() => _isLoadingCheckin = false);
        }
        return;
      }

      // 2. 计算连续签到天数（断签则从1开始）
      final yesterday = DateTime.now().subtract(const Duration(days: 1));
      final yesterdayCheckin = await Supabase.instance.client
          .from(checkin)
          .select()
          .eq('user_id', userId)
          .eq('checkin_date', _dateStr(yesterday))
          .limit(1)
          .maybeSingle();

      int consecutiveDays = 1;
      if (yesterdayCheckin != null) {
        consecutiveDays =
            ((yesterdayCheckin['consecutive_days'] as int?) ?? 0) + 1;
        if (consecutiveDays > 7) consecutiveDays = 7;
      }

      final loveAmount = consecutiveDays * 10;

      // 3. 插入签到记录
      await Supabase.instance.client.from(checkin).insert({
        'user_id': userId,
        'checkin_date': todayStr,
        'consecutive_days': consecutiveDays,
      });

      try {
        // 4. Love 直接加到余额上（不再整体重算，避免花掉的 Love 复活）
        final newLove = await creditLove(loveAmount);
        if (newLove == null) {
          throw StateError('Love 更新失败');
        }
      } catch (e) {
        // 奖励没发成功：删掉签到记录，允许用户当天重试，不能白签
        try {
          await Supabase.instance.client
              .from(checkin)
              .delete()
              .eq('user_id', userId)
              .eq('checkin_date', todayStr);
        } catch (_) {}
        rethrow;
      }

      // 5. 记录收支明细（失败不阻塞，避免流水和余额重复记账）
      try {
        await Supabase.instance.client.from(lovetransactions).insert({
          'user_id': userId,
          'transaction_type': 'checkin',
          'amount': loveAmount,
          'description': '第$consecutiveDays天连续签到',
        });
      } catch (e) {
        debugPrint('签到明细写入失败(不阻塞奖励): $e');
      }
      await _syncLove();
      await _loadCheckinState();

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('签到成功！获得 $loveAmount Love')));
      }
    } catch (e) {
      // 撞唯一索引 = 这次其实已经签到了（并发/另一台设备），
      // 不能提示「签到失败」让用户以为没签上
      final text = e.toString();
      final duplicate =
          text.contains('23505') || text.contains('duplicate key');
      if (duplicate) {
        await _loadCheckinState();
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('今日已签到！')));
        }
      } else if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('签到失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _isLoadingCheckin = false);
    }
  }

  /// 花 30 Love 补签昨天（只补连续记录，不补发昨天的签到奖励）
  Future<void> _makeUpYesterday() async {
    if (user == null) return;
    if (_isMakingUp) return;
    final balance = (user!['love'] as int?) ?? 0;
    if (balance < 30) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Love 不够，补签需要 30 Love')));
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('补签昨天'),
        content: const Text('花 30 Love 把昨天补上，连续天数不会断。确定吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('补签'),
          ),
        ],
      ),
    );
    if (ok != true) return;

    _isMakingUp = true;
    try {
      final uid = user!['id'];
      final now = DateTime.now();
      final yesterdayStr = _dateStr(now.subtract(const Duration(days: 1)));
      final dayBeforeStr = _dateStr(now.subtract(const Duration(days: 2)));

      // 扣款前再确认一次「昨天还没签」：页面状态可能过期，或另一台设备刚补过
      final yesterdayRow = await Supabase.instance.client
          .from(checkin)
          .select('id')
          .eq('user_id', uid)
          .eq('checkin_date', yesterdayStr)
          .limit(1)
          .maybeSingle();
      if (yesterdayRow != null) {
        await _loadCheckinState();
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('昨天已经签到过了，不用补签')));
        }
        return;
      }

      final dayBefore = await Supabase.instance.client
          .from(checkin)
          .select('consecutive_days')
          .eq('user_id', uid)
          .eq('checkin_date', dayBeforeStr)
          .limit(1)
          .maybeSingle();
      if (dayBefore == null) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('前天没有签到记录，补签会断档，先不用补啦')));
        }
        return;
      }
      int days = ((dayBefore['consecutive_days'] as int?) ?? 0) + 1;
      if (days > 7) days = 7;

      // 先原子扣款，避免扣款失败却补签成功
      final newBalance = await spendLove(30);
      if (newBalance == null) {
        if (mounted) {
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(const SnackBar(content: Text('Love 不够，补签需要 30 Love')));
        }
        return;
      }

      try {
        await Supabase.instance.client.from(checkin).insert({
          'user_id': uid,
          'checkin_date': yesterdayStr,
          'consecutive_days': days,
        });
      } catch (e) {
        // 只有「补签记录本身没写进去」才退款，避免白拿补签又退钱
        await creditLove(30);
        final text = e.toString();
        if (text.contains('23505') || text.contains('duplicate key')) {
          await _loadCheckinState();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('昨天已经补签过了，30 Love 已退回')),
            );
          }
          return;
        }
        rethrow;
      }

      // 如果今天已经签了，把今天的连续天数也接上。
      // 这一步失败只是数字不连续，补签本身已经生效，不能退款。
      try {
        final todayRow = await Supabase.instance.client
            .from(checkin)
            .select('id')
            .eq('user_id', uid)
            .eq('checkin_date', _todayStr)
            .limit(1)
            .maybeSingle();
        if (todayRow != null) {
          await Supabase.instance.client
              .from(checkin)
              .update({'consecutive_days': (days + 1).clamp(1, 7)})
              .eq('id', todayRow['id']);
        }
      } catch (e) {
        debugPrint('补签后同步今天连续天数失败(不退款): $e');
      }

      // 记账放在成功之后，失败不回滚也不重复记
      try {
        await Supabase.instance.client.from(lovetransactions).insert({
          'user_id': uid,
          'transaction_type': 'expense',
          'amount': -30,
          'description': '补签昨天',
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('补签明细写入失败(不阻塞): $e');
      }
      await _syncLove();
      await _loadCheckinState();

      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('补签成功，连续天数接上啦')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('补签失败：$e')));
      }
    } finally {
      _isMakingUp = false;
    }
  }

  // ==================== 设置 ====================

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    final start = prefs.getInt(NotificationService.prefQuietStart);
    final end = prefs.getInt(NotificationService.prefQuietEnd);
    // 签到提醒有两个入口（这里 + 角色偏好），统一读同一个云端开关；
    // 老版本只在这里写过本地 key，所以本地 key 优先，读到时补一份到云端开关。
    final localReminder = prefs.getBool('checkin_reminder_on');
    final cloudReminder = PreferencesService.instance.globalBool(
      PrefKeys.notifyCheckin,
      fallback: false,
    );
    final reminderOn = localReminder ?? cloudReminder;
    if (localReminder == true && !cloudReminder) {
      await PreferencesService.instance.setGlobalBool(
        PrefKeys.notifyCheckin,
        true,
      );
    }
    if (!mounted) return;
    setState(() {
      _notifyEnabled =
          prefs.getBool(NotificationService.prefNotifyEnabled) ?? true;
      _quietStart = start == null
          ? null
          : TimeOfDay(hour: start ~/ 60, minute: start % 60);
      _quietEnd = end == null
          ? null
          : TimeOfDay(hour: end ~/ 60, minute: end % 60);
      _chatBgName = prefs.getString('chat_bg_default') ?? '默认';
      _reminderOn = reminderOn;
      _nightOn = PreferencesService.instance.globalBool(PrefKeys.notifyNight);
      _sysAlarm = PreferencesService.instance.globalBool(PrefKeys.sysAlarm);
      _sysQuickReply = PreferencesService.instance.globalBool(
        PrefKeys.sysQuickReply,
      );
      _sysAwareness = PreferencesService.instance.globalBool(
        PrefKeys.sysAwareness,
        fallback: false,
      );
      _sysShortcuts = PreferencesService.instance.globalBool(
        PrefKeys.sysShortcuts,
      );
      _sysAnniversary = PreferencesService.instance.globalBool(
        PrefKeys.sysAnniversary,
      );
      _sysAutoWeather = PreferencesService.instance.globalBool(
        PrefKeys.sysAutoWeather,
        fallback: false,
      );
      _sysDnd = PreferencesService.instance.globalBool(
        PrefKeys.sysDnd,
        fallback: false,
      );
    });
  }

  Future<void> _toggleNotify(bool value) async {
    setState(() => _notifyEnabled = value);
    await NotificationService.instance.setNotifyEnabled(value);
  }

  String _fmtTime(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  Future<void> _pickQuietHours() async {
    int? start = _quietStart == null
        ? null
        : _quietStart!.hour * 60 + _quietStart!.minute;
    int? end = _quietEnd == null
        ? null
        : _quietEnd!.hour * 60 + _quietEnd!.minute;

    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '免打扰时段',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            const Text(
              '这段时间里不弹系统通知，消息照样会收进聊天列表。',
              style: TextStyle(color: AppColors.inkSoft, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: _quietChip(
                    '开始',
                    start == null
                        ? '--:--'
                        : _fmtTime(
                            TimeOfDay(hour: start! ~/ 60, minute: start! % 60),
                          ),
                    () async {
                      final picked = await showTimePicker(
                        context: ctx,
                        initialTime:
                            _quietStart ?? const TimeOfDay(hour: 23, minute: 0),
                      );
                      if (picked != null) {
                        start = picked.hour * 60 + picked.minute;
                        Navigator.pop(ctx, '__repick__');
                      }
                    },
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: _quietChip(
                    '结束',
                    end == null
                        ? '--:--'
                        : _fmtTime(
                            TimeOfDay(hour: end! ~/ 60, minute: end! % 60),
                          ),
                    () async {
                      final picked = await showTimePicker(
                        context: ctx,
                        initialTime:
                            _quietEnd ?? const TimeOfDay(hour: 8, minute: 0),
                      );
                      if (picked != null) {
                        end = picked.hour * 60 + picked.minute;
                        Navigator.pop(ctx, '__repick__');
                      }
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, 'off'),
                  child: const Text('关闭免打扰'),
                ),
                const Spacer(),
                ElevatedButton(
                  onPressed: () => Navigator.pop(ctx, 'save'),
                  child: const Text('保存'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    if (action == '__repick__') {
      if (!mounted) return;
      await NotificationService.instance.setQuietHours(start, end);
      setState(() {
        _quietStart = start == null
            ? null
            : TimeOfDay(hour: start! ~/ 60, minute: start! % 60);
        _quietEnd = end == null
            ? null
            : TimeOfDay(hour: end! ~/ 60, minute: end! % 60);
      });
      await _pickQuietHours();
      return;
    }
    if (action == 'off') {
      await NotificationService.instance.setQuietHours(null, null);
      if (!mounted) return;
      setState(() {
        _quietStart = null;
        _quietEnd = null;
      });
    } else if (action == 'save') {
      if (start == null || end == null) {
        if (!mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('先把开始和结束时间都选上')));
        return;
      }
      await NotificationService.instance.setQuietHours(start, end);
      if (!mounted) return;
      setState(() {
        _quietStart = TimeOfDay(hour: start! ~/ 60, minute: start! % 60);
        _quietEnd = TimeOfDay(hour: end! ~/ 60, minute: end! % 60);
      });
    }
  }

  Widget _quietChip(String label, String value, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: AppColors.cream,
          borderRadius: BorderRadius.circular(AppRadius.sm),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: const TextStyle(color: AppColors.inkSoft, fontSize: 12),
            ),
            const SizedBox(height: 4),
            Text(
              value,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickChatBackground() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '默认聊天背景',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            const Text(
              '没有单独设置过背景的角色，都会用这里的颜色。',
              style: TextStyle(color: AppColors.inkSoft, fontSize: 13),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: _chatBgOptions.map((o) {
                final name = o['name'] as String;
                final color = Color(o['color'] as int);
                final selected = name == _chatBgName;
                return InkWell(
                  onTap: () => Navigator.pop(ctx, name),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                  child: Container(
                    width: 88,
                    height: 56,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      border: Border.all(
                        color: selected ? AppColors.pinkDeep : AppColors.line,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Text(
                      name,
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.ink,
                        fontWeight: selected
                            ? FontWeight.w700
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
    if (picked == null) return;
    await UserSyncService.instance.setString('chat_bg_default', picked);
    if (!mounted) return;
    setState(() => _chatBgName = picked);
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text('默认聊天背景已换成「$picked」')));
  }

  Future<void> _clearCache() async {
    try {
      final dir = await getTemporaryDirectory();
      int bytes = 0;
      if (await dir.exists()) {
        await for (final entity in dir.list(recursive: true)) {
          if (entity is File) {
            try {
              bytes += await entity.length();
              await entity.delete();
            } catch (_) {}
          }
        }
      }
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      final mb = (bytes / 1024 / 1024).toStringAsFixed(1);
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('已清理 $mb MB 图片与临时文件')));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('清理失败：$e')));
    }
  }

  Future<void> _openCrashLogs() async {
    final service = CrashLogService.instance;
    if (!await service.hasLogs()) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('暂无崩溃日志')));
      return;
    }
    final content = await service.readRecent();
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('崩溃日志'),
        content: SizedBox(
          width: double.maxFinite,
          height: 360,
          child: Scrollbar(
            child: SingleChildScrollView(
              child: SelectableText(
                content.isEmpty ? '日志为空' : content,
                style: const TextStyle(fontSize: 11, height: 1.4),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await service.clear();
              if (ctx.mounted) Navigator.pop(ctx);
              if (!mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('已清空崩溃日志')));
            },
            child: const Text('清空', style: TextStyle(color: Colors.redAccent)),
          ),
          TextButton(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: content));
              if (ctx.mounted) Navigator.pop(ctx);
              if (!mounted) return;
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(const SnackBar(content: Text('已复制，可直接粘贴反馈')));
            },
            child: const Text('复制'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  // ==================== 外观 ====================

  String get _fontLevelLabel {
    switch (AppearanceService.instance.fontLevel.value) {
      case AppearanceService.small:
        return '小';
      case AppearanceService.large:
        return '大';
      default:
        return '标准';
    }
  }

  Future<void> _pickFontLevel() async {
    final service = AppearanceService.instance;
    final current = service.fontLevel.value;
    final picked = await showDialog<String>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('字体大小'),
        children: [
          _fontOption(ctx, current, AppearanceService.small, '小', 0.88),
          _fontOption(ctx, current, AppearanceService.normal, '标准', 1.0),
          _fontOption(ctx, current, AppearanceService.large, '大', 1.16),
        ],
      ),
    );
    if (picked == null) return;
    await service.setFontLevel(picked);
    if (mounted) setState(() {});
  }

  Widget _fontOption(
    BuildContext ctx,
    String current,
    String value,
    String label,
    double previewScale,
  ) {
    final selected = current == value;
    return SimpleDialogOption(
      onPressed: () => Navigator.pop(ctx, value),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14 * previewScale,
                color: selected ? AppColors.pinkDeep : AppColors.ink,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
          if (selected)
            const Icon(Icons.check, size: 18, color: AppColors.pinkDeep),
        ],
      ),
    );
  }

  Future<void> _toggleCheckinReminder(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('checkin_reminder_on', value);
    // 和角色偏好页共用同一个开关，避免两个页面状态互相打架
    await PreferencesService.instance.setGlobalBool(
      PrefKeys.notifyCheckin,
      value,
    );
    if (value) {
      await NotificationService.instance.scheduleCheckinReminder(hour: 21);
    } else {
      await NotificationService.instance.cancelCheckinReminder();
    }
    if (!mounted) return;
    setState(() => _reminderOn = value);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value ? '每天 21:00 提醒你签到' : '已关闭签到提醒')),
    );
  }

  /// 晚安提醒：22:50 一句睡前的话，走独立的「晚安」通知渠道
  Future<void> _toggleNightReminder(bool value) async {
    await PreferencesService.instance.setGlobalBool(
      PrefKeys.notifyNight,
      value,
    );
    if (value) {
      // 关掉时通知已经被 cancel 了，重新打开要清掉「今晚已安排」标记，
      // 否则今晚不会再排，用户会以为开关没用。
      await NightService.instance.reschedule();
    } else {
      await NotificationService.instance.cancelNight();
    }
    if (!mounted) return;
    setState(() => _nightOn = value);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(value ? '今晚 22:50 会跟你说晚安' : '已关闭晚安提醒')),
    );
  }

  // ==================== 手机联动 ====================

  void _snack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _setSysFlag(String key, bool value) =>
      PreferencesService.instance.setGlobalBool(key, value);

  Future<void> _toggleSysAlarm(bool value) async {
    await _setSysFlag(PrefKeys.sysAlarm, value);
    if (!mounted) return;
    setState(() => _sysAlarm = value);
    _snack(value ? '可以在聊天里说「明天七点半叫我」' : '已关闭闹钟 / 倒计时 / 日程');
  }

  Future<void> _toggleQuickReply(bool value) async {
    await _setSysFlag(PrefKeys.sysQuickReply, value);
    if (!mounted) return;
    setState(() => _sysQuickReply = value);
    _snack(value ? '通知栏可以直接回一句' : '通知栏只保留「去看看 / 稍后」');
  }

  Future<void> _toggleAwareness(bool value) async {
    await _setSysFlag(PrefKeys.sysAwareness, value);
    if (!mounted) return;
    setState(() => _sysAwareness = value);
    _snack(value ? '充电、戴耳机、深夜亮屏时她会接一句话' : '已关闭系统感知');
  }

  Future<void> _toggleShortcuts(bool value) async {
    await _setSysFlag(PrefKeys.sysShortcuts, value);
    final services = SystemIntegrationService.instance;
    if (value) {
      await services.syncShortcuts();
    } else {
      await services.clearShortcuts();
    }
    if (!mounted) return;
    setState(() => _sysShortcuts = value);
    _snack(value ? '长按图标能直接找到最近聊的人' : '已清空长按快捷方式');
  }

  Future<void> _toggleAnniversary(bool value) async {
    await _setSysFlag(PrefKeys.sysAnniversary, value);
    await AnniversaryService.instance.sync();
    if (!mounted) return;
    setState(() => _sysAnniversary = value);
    _snack(value ? '桌面小组件会显示在一起第几天' : '桌面纪念日组件已变灰');
  }

  Future<void> _toggleAutoWeather(bool value) async {
    if (!value) {
      await _setSysFlag(PrefKeys.sysAutoWeather, false);
      if (!mounted) return;
      setState(() => _sysAutoWeather = false);
      _snack('已改回手动城市');
      return;
    }

    final ok = await SystemActionsService.instance.enableAutoWeather();
    if (!mounted) return;
    if (!ok) {
      // 没授权 / 定位不到就不打开开关，避免界面骗人
      await _setSysFlag(PrefKeys.sysAutoWeather, false);
      if (!mounted) return;
      setState(() => _sysAutoWeather = false);
      _snack('没拿到定位（确认已开定位服务），可以再点一次并允许定位');
      return;
    }
    await _setSysFlag(PrefKeys.sysAutoWeather, true);
    if (!mounted) return;
    setState(() => _sysAutoWeather = true);
    _snack('以后按当前位置取天气');
  }

  Future<void> _toggleDnd(bool value) async {
    if (!value) {
      await _setSysFlag(PrefKeys.sysDnd, false);
      // 今晚的晚安通知已经排好了，重新排一次才会去掉「开勿扰」
      await NightService.instance.reschedule();
      if (!mounted) return;
      setState(() => _sysDnd = false);
      _snack('晚安通知里不再显示「开勿扰」');
      return;
    }

    final actions = SystemActionsService.instance;
    final granted = await actions.isDndGranted();
    if (!mounted) return;
    if (!granted) {
      await _setSysFlag(PrefKeys.sysDnd, false);
      if (!mounted) return;
      setState(() => _sysDnd = false);
      _snack('需要先在系统设置里允许阿离访问勿扰');
      await actions.openDndSettings();
      return;
    }
    await _setSysFlag(PrefKeys.sysDnd, true);
    await NightService.instance.reschedule();
    if (!mounted) return;
    setState(() => _sysDnd = true);
    _snack('晚安通知里会多一个「开勿扰」');
  }

  String _anniversaryDateLabel() {
    final d = AnniversaryService.instance.startDate();
    return '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
  }

  Future<void> _pickAnniversaryDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: AnniversaryService.instance.startDate(),
      firstDate: DateTime(2000),
      lastDate: now,
      helpText: '选一个开始的日子',
      cancelText: '取消',
      confirmText: '就这天',
    );
    if (picked == null) return;
    await AnniversaryService.instance.setStartDate(picked);
    if (!mounted) return;
    setState(() {});
    _snack('已从 ${_anniversaryDateLabel()} 开始算');
  }

  // ==================== 签到面板 ====================

  void _openCheckinPanel() async {
    if (user == null) return;
    await _loadCheckinState();
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setSheet) {
            final nextDay = (_checkedToday ? _streak : _streak + 1).clamp(1, 7);
            final nextAmount = nextDay * 10;
            final balance = (user!['love'] as int?) ?? 0;
            return Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(
                  top: Radius.circular(AppRadius.lg),
                ),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Text(
                        '每日签到',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '已连续 $_streak 天',
                        style: const TextStyle(
                          color: AppColors.pinkDeep,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List.generate(7, (i) {
                      final day = i + 1;
                      final done = day <= _streak;
                      final isNext = !_checkedToday && day == nextDay;
                      return Column(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: done
                                  ? AppColors.pinkSoft
                                  : AppColors.cream,
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: isNext
                                    ? AppColors.pinkDeep
                                    : done
                                    ? AppColors.pinkLine
                                    : AppColors.line,
                                width: isNext ? 2 : 1,
                              ),
                            ),
                            child: done
                                ? const Icon(
                                    Icons.check,
                                    size: 17,
                                    color: AppColors.pinkDeep,
                                  )
                                : Text(
                                    '$day',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: isNext
                                          ? AppColors.pinkDeep
                                          : AppColors.inkSoft,
                                      fontWeight: isNext
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                    ),
                                  ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '+${day * 10}',
                            style: const TextStyle(
                              fontSize: 10,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      );
                    }),
                  ),
                  const SizedBox(height: 16),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: AppColors.cream,
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                    ),
                    child: Text(
                      _checkedToday
                          ? '今天已签到，明天签到可得 ${nextDay * 10} Love'
                          : '今天签到可得 $nextAmount Love，连续 7 天封顶',
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.ink,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: _checkedToday || _isLoadingCheckin
                          ? null
                          : () {
                              Navigator.pop(ctx);
                              _doCheckin();
                            },
                      child: Text(
                        _checkedToday ? '今天已签到' : '签到 +$nextAmount Love',
                      ),
                    ),
                  ),
                  if (_canMakeUpYesterday)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SizedBox(
                        width: double.infinity,
                        child: OutlinedButton(
                          onPressed: balance < 30 ? null : _makeUpYesterday,
                          child: Text(
                            balance < 30 ? '补签昨天（需要 30 Love）' : '补签昨天（30 Love）',
                          ),
                        ),
                      ),
                    ),
                  const Divider(height: 28),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _reminderOn,
                    onChanged: (v) async {
                      await _toggleCheckinReminder(v);
                      setSheet(() {});
                    },
                    title: const Text(
                      '每晚提醒我签到',
                      style: TextStyle(fontSize: 14),
                    ),
                    subtitle: const Text(
                      '21:00 提醒一次，App 关着也能收到',
                      style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
    if (mounted) setState(() {});
  }

  // ==================== UI ====================

  Widget _card({required Widget child, EdgeInsets? padding}) {
    return Container(
      width: double.infinity,
      padding: padding ?? const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: child,
    );
  }

  Widget _statTile(String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _quickEntry(
    IconData icon,
    String label,
    VoidCallback onTap, {
    Color? color,
  }) {
    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Column(
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(
                  color: (color ?? AppColors.pink).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Icon(icon, color: color ?? AppColors.pinkDeep, size: 21),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: const TextStyle(fontSize: 12, color: AppColors.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _settingRow({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
    VoidCallback? onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.sm),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: AppColors.inkSoft),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15)),
                  if (subtitle != null) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            trailing ??
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.inkSoft,
                ),
          ],
        ),
      ),
    );
  }

  DecorationImage? _buildAvatarDecoration() {
    final provider = UserSyncService.avatarProvider(user);
    if (provider == null) return null;
    return DecorationImage(
      image: provider,
      fit: BoxFit.cover,
      onError: (_, __) {},
    );
  }

  Future<void> _pickAvatar() async {
    final XFile? picked = await _picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (picked == null || !mounted) return;

    // 跟微信一样先裁剪：正方形 + 圆形预览
    final cropped = await ImageCropPage.crop(
      context,
      sourcePath: picked.path,
      aspectRatio: 1,
      circularPreview: true,
    );
    if (cropped == null || !mounted) return;

    final oldPath = user!['avatar_path'];
    // 本机先立刻显示
    setState(() {
      user!['avatar_path'] = cropped;
    });

    // 上传到云端并把公开 URL 写进 users.avatar_url，
    // 这样另一台设备也能看到同一个头像
    final url = await UserSyncService.instance.uploadAvatar(cropped);
    if (!mounted) return;
    if (url != null) {
      setState(() {
        user!['avatar_url'] = url;
      });
      await _cacheUser();
    } else {
      // 上传失败就恢复原头像，避免本机显示新图、另一台还是旧图
      setState(() {
        user!['avatar_path'] = oldPath;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('头像上传失败，请检查网络后重试')));
    }
  }

  Future<void> _openRelationship() async {
    final name = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(AppRadius.lg),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '看谁和你的关系',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            ...characterConfigs.keys.map(
              (n) => ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(n),
                trailing: const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: AppColors.inkSoft,
                ),
                onTap: () => Navigator.pop(ctx, n),
              ),
            ),
          ],
        ),
      ),
    );
    if (name == null || !mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => RelationshipPage(characterName: name)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (user == null) {
      return Scaffold(
        backgroundColor: AppColors.cream,
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    DateTime? birthday;
    try {
      final raw = user!['birthday'];
      if (raw != null && raw.toString().isNotEmpty) {
        birthday = DateTime.tryParse(raw.toString());
      }
    } catch (_) {}
    final age = _calculateAge(birthday);
    final stats = _stats;

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('个人中心', style: TextStyle(color: AppColors.ink)),
      ),
      body: RefreshIndicator(
        color: AppColors.pinkDeep,
        onRefresh: () async {
          await _loadUser();
          await _loadStats();
          await _loadSettings();
          await _loadCheckinState();
        },
        child: SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(15, 4, 15, 28),
          child: Column(
            children: [
              // 头像 + 昵称
              _card(
                padding: const EdgeInsets.all(18),
                child: Row(
                  children: [
                    GestureDetector(
                      onTap: _pickAvatar,
                      child: Stack(
                        children: [
                          Container(
                            width: 78,
                            height: 78,
                            decoration: BoxDecoration(
                              color: AppColors.line,
                              borderRadius: BorderRadius.circular(50),
                              border: Border.all(
                                color: AppColors.pinkDeep,
                                width: 2,
                              ),
                              image: _buildAvatarDecoration(),
                            ),
                            child: _buildAvatarDecoration() == null
                                ? const Icon(
                                    Icons.person,
                                    size: 40,
                                    color: AppColors.inkSoft,
                                  )
                                : null,
                          ),
                          Positioned(
                            right: 0,
                            bottom: 0,
                            child: Container(
                              padding: const EdgeInsets.all(4),
                              decoration: const BoxDecoration(
                                color: AppColors.pinkDeep,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(
                                Icons.camera_alt,
                                size: 11,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            user!['nickname'] ?? '用户',
                            style: const TextStyle(
                              fontSize: 21,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '账号：${user!['username'] ?? ''}',
                            style: const TextStyle(
                              color: AppColors.inkSoft,
                              fontSize: 13,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              _pill('Lv.${user!['level'] ?? 1}'),
                              GestureDetector(
                                onTap: _openTransactionPage,
                                child: _pill('${user!['love'] ?? 0} Love'),
                              ),
                              GestureDetector(
                                onTap: _openCheckinPanel,
                                child: _pill(
                                  _checkedToday ? '已签到' : '今日未签到',
                                  highlight: !_checkedToday,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 陪伴数据
              _card(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Text(
                          '我们的陪伴',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const Spacer(),
                        if (_statsLoading)
                          const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 1.6),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _statTile('${stats['days'] ?? 0}', '认识天数'),
                        _statTile('${stats['messages'] ?? 0}', '本周消息'),
                        _statTile('${stats['callMin'] ?? 0}', '通话分钟'),
                        _statTile('${stats['gifts'] ?? 0}', '收到礼物'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 快捷入口
              _card(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Row(
                  children: [
                    _quickEntry(Icons.insights, '关系周报', () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const WeeklyReportPage(),
                        ),
                      );
                    }),
                    _quickEntry(Icons.auto_awesome, '星历', () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const StarCalendarPage(),
                        ),
                      );
                    }),
                    _quickEntry(Icons.local_activity, '活动中心', () {
                      Navigator.push(
                        context,
                        MaterialPageRoute(builder: (_) => const ActivityPage()),
                      );
                    }, color: const Color(0xFFE9A23B)),
                    _quickEntry(
                      Icons.favorite_border,
                      '关系主页',
                      _openRelationship,
                      color: const Color(0xFFE06C9F),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 签到 / 成就 / 收支
              _card(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Column(
                  children: [
                    _settingRow(
                      icon: Icons.event_available,
                      title: '每日签到',
                      subtitle: _checkedToday
                          ? '已连续 $_streak 天 · 明天可得 ${(((_streak >= 7 ? 7 : _streak + 1)) * 10)} Love'
                          : '今天签到可得 ${((_streak >= 7 ? 7 : _streak + 1) * 10)} Love',
                      onTap: _openCheckinPanel,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.emoji_events_outlined,
                      title: '成就墙',
                      subtitle: '专注 · 习惯 · 记忆里程碑',
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (_) => const _AchievementWallPage(),
                          ),
                        );
                      },
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.receipt_long_outlined,
                      title: '收支明细',
                      subtitle: 'Love 每一笔来处和去处',
                      onTap: _openTransactionPage,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 资料
              _card(
                child: Row(
                  children: [
                    Expanded(child: _infoTile('性别', user!['gender'] ?? '未设置')),
                    Container(width: 1, height: 30, color: AppColors.line),
                    Expanded(
                      child: _infoTile('生日', user!['birthday'] ?? '未设置'),
                    ),
                    Container(width: 1, height: 30, color: AppColors.line),
                    Expanded(
                      child: _infoTile('年龄', age > 0 ? '$age 岁' : '未设置'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 设置
              _card(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Column(
                  children: [
                    _settingRow(
                      icon: Icons.notifications_none,
                      title: '消息通知',
                      subtitle: _notifyEnabled ? '新消息会弹通知' : '已关闭，只在 App 内提示',
                      trailing: Switch(
                        value: _notifyEnabled,
                        onChanged: _toggleNotify,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.bedtime_outlined,
                      title: '晚安提醒',
                      subtitle: _nightOn ? '每晚 22:50 说一句晚安，App 关着也能收到' : '已关闭',
                      trailing: Switch(
                        value: _nightOn,
                        onChanged: _toggleNightReminder,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.nightlight_round,
                      title: '免打扰时段',
                      subtitle: _quietStart == null || _quietEnd == null
                          ? '未开启'
                          : '${_fmtTime(_quietStart!)} - ${_fmtTime(_quietEnd!)} 不弹通知',
                      onTap: _pickQuietHours,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.palette_outlined,
                      title: '默认聊天背景',
                      subtitle: _chatBgName,
                      onTap: _pickChatBackground,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.ring_volume_outlined,
                      title: '铃声',
                      subtitle: '来电铃声 / 我的回铃音',
                      onTap: () => Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (_) => const RingtoneSettingsPage(),
                        ),
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.format_size,
                      title: '字体大小',
                      subtitle: '当前：$_fontLevelLabel',
                      onTap: _pickFontLevel,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.cleaning_services_outlined,
                      title: '清理缓存',
                      subtitle: '图片缓存与临时录音',
                      onTap: _clearCache,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.bug_report_outlined,
                      title: '崩溃日志',
                      subtitle: '最近异常记录，可复制反馈',
                      onTap: _openCrashLogs,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.info_outline,
                      title: '当前版本',
                      subtitle: _appVersion,
                      trailing: const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 手机联动：跟系统打交道的功能都在这里单独开关
              _card(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Column(
                  children: [
                    _settingRow(
                      icon: Icons.alarm,
                      title: '闹钟 / 倒计时 / 日程',
                      subtitle: _sysAlarm
                          ? '聊天里说时间，就能帮你设闹钟、开倒计时、记日历'
                          : '已关闭，聊天里不会出现时间卡片',
                      trailing: Switch(
                        value: _sysAlarm,
                        onChanged: _toggleSysAlarm,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.quickreply_outlined,
                      title: '通知栏直接回复',
                      subtitle: _sysQuickReply
                          ? '不用打开 App，在通知里回一句就能聊'
                          : '已关闭，通知只保留「去看看 / 稍后」',
                      trailing: Switch(
                        value: _sysQuickReply,
                        onChanged: _toggleQuickReply,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.sensors,
                      title: '充电 / 耳机 / 深夜亮屏',
                      subtitle: _sysAwareness
                          ? '插上充电器、戴上耳机、凌晨还亮屏时，她会接一句话'
                          : '已关闭，不读取这些状态',
                      trailing: Switch(
                        value: _sysAwareness,
                        onChanged: _toggleAwareness,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.bolt_outlined,
                      title: '长按快捷方式',
                      subtitle: _sysShortcuts
                          ? '长按图标可直接进最近聊的 3 个人'
                          : '已关闭，长按只有默认入口',
                      trailing: Switch(
                        value: _sysShortcuts,
                        onChanged: _toggleShortcuts,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.favorite_border,
                      title: '纪念日小组件',
                      subtitle: _sysAnniversary
                          ? '在一起第 ${AnniversaryService.instance.daysTogether()} 天 · 从 ${_anniversaryDateLabel()} 开始'
                          : '已关闭，桌面组件显示未开启',
                      trailing: Switch(
                        value: _sysAnniversary,
                        onChanged: _toggleAnniversary,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.cake_outlined,
                      title: '纪念日起始日期',
                      subtitle: '当前：${_anniversaryDateLabel()}',
                      onTap: _pickAnniversaryDate,
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.my_location,
                      title: '按定位自动取天气',
                      subtitle: _sysAutoWeather
                          ? '正在用「当前位置」取天气，不再用手动城市'
                          : '关闭时用手动填的城市',
                      trailing: Switch(
                        value: _sysAutoWeather,
                        onChanged: _toggleAutoWeather,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                    const Divider(height: 1),
                    _settingRow(
                      icon: Icons.do_not_disturb_on_outlined,
                      title: '晚安时帮她开勿扰',
                      subtitle: _sysDnd ? '晚安通知里会多一个「开勿扰」按钮' : '已关闭，不会碰系统勿扰',
                      trailing: Switch(
                        value: _sysDnd,
                        onChanged: _toggleDnd,
                        activeThumbColor: AppColors.pinkDeep,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              // 编辑资料
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () async {
                    final needRefresh = await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => const EditProfilePage(),
                      ),
                    );
                    if (needRefresh == true) _loadUser();
                  },
                  child: const Text('修改资料'),
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _confirmLogout,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.redAccent,
                    side: const BorderSide(color: Color(0x33FF5252)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                  child: const Text('退出登录'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _pill(String text, {bool highlight = false}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlight
            ? AppColors.pinkDeep
            : AppColors.pinkDeep.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: highlight ? Colors.white : AppColors.pinkDeep,
          fontSize: 12,
          fontWeight: highlight ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    );
  }

  Widget _infoTile(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  // --- 打开收支明细 ---
  void _openTransactionPage() {
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const LoveTransactionPage()),
    );
  }
}

// ==================== 成就墙 ====================

class _AchievementWallPage extends StatefulWidget {
  const _AchievementWallPage();

  @override
  State<_AchievementWallPage> createState() => _AchievementWallPageState();
}

class _AchievementWallPageState extends State<_AchievementWallPage> {
  bool _loading = true;
  int _tomatoCount = 0;
  int _focusMinutes = 0;
  Set<String> _habitBadges = {};
  int _milestoneCount = 0;
  Map<int, int> _milestones = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = currentUserId;
    if (uid.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    int tomatos = 0;
    int minutes = 0;
    Set<String> habits = {};
    Map<int, int> milestones = {};
    try {
      final rows = await Supabase.instance.client
          .from(tomatorecords)
          .select('duration')
          .eq('user_id', uid)
          .eq('completed', true);
      for (final r in rows) {
        tomatos++;
        minutes += (r['duration'] as int?) ?? 0;
      }
    } catch (_) {}
    try {
      final rows = await Supabase.instance.client
          .from(habitBadges)
          .select('badge_key')
          .eq('user_id', uid);
      for (final r in rows) {
        habits.add((r['badge_key'] ?? '').toString());
      }
    } catch (_) {}
    try {
      final rows = await Supabase.instance.client
          .from(memoryMilestones)
          .select('milestone')
          .eq('user_id', uid);
      for (final r in rows) {
        final days = (r['milestone'] as num?)?.toInt() ?? 0;
        if (days <= 0) continue;
        milestones[days] = (milestones[days] ?? 0) + 1;
      }
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _tomatoCount = tomatos;
      _focusMinutes = minutes;
      _habitBadges = habits;
      _milestones = milestones;
      _milestoneCount = milestones.values.fold<int>(0, (sum, v) => sum + v);
      _loading = false;
    });
  }

  bool _focusUnlocked(Map<String, dynamic> b) {
    final target = b['target'] as int;
    return b['type'] == 'count'
        ? _tomatoCount >= target
        : _focusMinutes >= target;
  }

  @override
  Widget build(BuildContext context) {
    final focusUnlocked = focusBadgeDefs.where(_focusUnlocked).length;
    final total = focusUnlocked + _habitBadges.length + _milestoneCount;

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('成就墙', style: TextStyle(color: AppColors.ink)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.all(15),
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [AppColors.pinkSoft, AppColors.creamDeep],
                    ),
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Row(
                    children: [
                      const Text('🏅', style: TextStyle(fontSize: 34)),
                      const SizedBox(width: 12),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '已解锁 $total 个成就',
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '专注 $focusUnlocked/${focusBadgeDefs.length} · 习惯 ${_habitBadges.length}/${habitBadgeDefs.length} · 里程碑 $_milestoneCount',
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '专注成就',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                GridView.count(
                  crossAxisCount: 3,
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 1.05,
                  children: focusBadgeDefs.map((b) {
                    final unlocked = _focusUnlocked(b);
                    return Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        border: Border.all(
                          color: unlocked ? AppColors.pinkLine : AppColors.line,
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            b['icon'] as String,
                            style: TextStyle(
                              fontSize: 24,
                              color: unlocked ? null : AppColors.inkSoft,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            b['title'] as String,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: unlocked
                                  ? AppColors.ink
                                  : AppColors.inkSoft,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            unlocked ? '已解锁' : (b['desc'] as String),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 9.5,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 16),
                const Text(
                  '习惯徽章',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                Container(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Column(
                    children: habitBadgeDefs.map((b) {
                      final unlocked = _habitBadges.contains(
                        b['key'] as String,
                      );
                      return ListTile(
                        leading: Text(
                          b['icon'] as String,
                          style: TextStyle(
                            fontSize: 22,
                            color: unlocked ? null : AppColors.inkSoft,
                          ),
                        ),
                        title: Text(b['title'] as String),
                        subtitle: Text(
                          b['desc'] as String,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.inkSoft,
                          ),
                        ),
                        trailing: Text(
                          unlocked ? '已解锁' : '未解锁',
                          style: TextStyle(
                            fontSize: 12,
                            color: unlocked
                                ? AppColors.pinkDeep
                                : AppColors.inkSoft,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  '记忆里程碑',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 8),
                if (_milestones.isEmpty)
                  Container(
                    padding: const EdgeInsets.all(18),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                    ),
                    child: const Text(
                      '还没有里程碑，去回忆里多记录几段吧',
                      style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
                    ),
                  )
                else
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children:
                        (_milestones.entries.toList()
                              ..sort((a, b) => a.key.compareTo(b.key)))
                            .map(
                              (e) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(
                                    AppRadius.sm,
                                  ),
                                  border: Border.all(color: AppColors.pinkLine),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      '${e.key} 天',
                                      style: const TextStyle(
                                        fontWeight: FontWeight.w700,
                                        color: AppColors.pinkDeep,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${e.value} 个',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.inkSoft,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                            .toList(),
                  ),
              ],
            ),
    );
  }
}

// ==================== Love 收支明细 ====================

class LoveTransactionPage extends StatefulWidget {
  const LoveTransactionPage({super.key});

  @override
  State<LoveTransactionPage> createState() => _LoveTransactionPageState();
}

class _LoveTransactionPageState extends State<LoveTransactionPage> {
  static const int _pageSize = 50;

  List<Map<String, dynamic>> transactions = [];
  bool isLoading = true;
  String _filter = '全部';

  int _offset = 0;
  bool _hasMore = true;
  bool _loadingMore = false;
  int _monthIn = 0;
  int _monthOut = 0;

  static const List<String> _filters = ['全部', '签到', '礼物', '转账', '其他'];

  @override
  void initState() {
    super.initState();
    _loadTransactions();
  }

  Future<String?> _currentAccountId() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('currentUser');
    if (raw == null) return null;
    try {
      final user = json.decode(raw);
      return user['id']?.toString();
    } catch (_) {
      return null;
    }
  }

  String _categoryOf(Map<String, dynamic> tx) {
    final type = (tx['transaction_type'] ?? '').toString();
    final desc = (tx['description'] ?? '').toString();
    if (type == 'checkin') return '签到';
    if (desc.contains('·') && desc.contains('送给')) return '礼物';
    if (desc.contains('转账') || desc.contains('退回')) return '转账';
    return '其他';
  }

  DateTime? _timeOf(Map<String, dynamic> tx) {
    final raw = tx['created_at'];
    if (raw == null) return null;
    return DateTime.tryParse(raw.toString());
  }

  String _fmtDate(Map<String, dynamic> tx) {
    final t = _timeOf(tx);
    if (t == null) return '';
    final a = t.month.toString().padLeft(2, '0');
    final b = t.day.toString().padLeft(2, '0');
    final h = t.hour.toString().padLeft(2, '0');
    final m = t.minute.toString().padLeft(2, '0');
    return '$a-$b $h:$m';
  }

  String? _charOf(Map<String, dynamic> tx) {
    final desc = (tx['description'] ?? '').toString();
    for (final name in characterConfigs.keys) {
      if (desc.contains(name)) return name;
    }
    return null;
  }

  Future<void> _loadTransactions() async {
    final uid = await _currentAccountId();
    if (uid == null) {
      if (mounted) setState(() => isLoading = false);
      return;
    }
    try {
      final res = await Supabase.instance.client
          .from(lovetransactions)
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .range(0, _pageSize - 1);

      if (!mounted) return;
      setState(() {
        transactions = List<Map<String, dynamic>>.from(res);
        _offset = res.length;
        _hasMore = res.length == _pageSize;
        isLoading = false;
      });
      await _loadMonthSummary();
    } catch (e) {
      debugPrint('加载收支明细失败: $e');
      if (mounted) setState(() => isLoading = false);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || !_hasMore) return;
    final uid = await _currentAccountId();
    if (uid == null) return;
    setState(() => _loadingMore = true);
    try {
      final res = await Supabase.instance.client
          .from(lovetransactions)
          .select()
          .eq('user_id', uid)
          .order('created_at', ascending: false)
          .range(_offset, _offset + _pageSize - 1);
      if (!mounted) return;
      setState(() {
        transactions.addAll(List<Map<String, dynamic>>.from(res));
        _offset += res.length;
        _hasMore = res.length == _pageSize;
        _loadingMore = false;
      });
    } catch (e) {
      debugPrint('加载更多收支失败: $e');
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  /// 本月汇总单独查一次：列表分页后只看已加载的部分会算错
  Future<void> _loadMonthSummary() async {
    final uid = await _currentAccountId();
    if (uid == null) return;
    final now = DateTime.now();
    final start = DateTime(now.year, now.month, 1);
    final end = DateTime(now.year, now.month + 1, 1);
    try {
      final res = await Supabase.instance.client
          .from(lovetransactions)
          .select('amount')
          .eq('user_id', uid)
          .gte('created_at', start.toIso8601String())
          .lt('created_at', end.toIso8601String());
      int income = 0;
      int outcome = 0;
      for (final row in res) {
        final amount = (row['amount'] as num?)?.toInt() ?? 0;
        if (amount >= 0) {
          income += amount;
        } else {
          outcome += -amount;
        }
      }
      if (!mounted) return;
      setState(() {
        _monthIn = income;
        _monthOut = outcome;
      });
    } catch (e) {
      debugPrint('加载本月汇总失败: $e');
    }
  }

  Future<void> _clearAll() async {
    final uid = await _currentAccountId();
    if (uid == null) return;
    try {
      await Supabase.instance.client
          .from(lovetransactions)
          .delete()
          .eq('user_id', uid);
      if (!mounted) return;
      setState(() {
        transactions.clear();
        _offset = 0;
        _hasMore = false;
        _monthIn = 0;
        _monthOut = 0;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已清空全部记录')));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('清空失败: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filter == '全部'
        ? transactions
        : transactions.where((t) => _categoryOf(t) == _filter).toList();

    final now = DateTime.now();

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        title: const Text('收支明细', style: TextStyle(color: AppColors.ink)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          if (transactions.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.delete_sweep, color: AppColors.ink),
              onPressed: () async {
                bool acknowledged = false;
                final confirm = await showDialog<bool>(
                  context: context,
                  builder: (ctx) => StatefulBuilder(
                    builder: (ctx, setLocal) => AlertDialog(
                      title: const Text('清空收支记录'),
                      content: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '只会删除收支明细，Love 余额不会变化。记录删除后无法恢复，需要留档请先截图。',
                            style: TextStyle(fontSize: 13.5, height: 1.5),
                          ),
                          const SizedBox(height: 10),
                          Row(
                            children: [
                              SizedBox(
                                width: 30,
                                height: 30,
                                child: Checkbox(
                                  value: acknowledged,
                                  onChanged: (v) =>
                                      setLocal(() => acknowledged = v ?? false),
                                  activeColor: AppColors.pinkDeep,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Expanded(
                                child: Text(
                                  '我已了解，余额不会变',
                                  style: TextStyle(fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      actions: [
                        TextButton(
                          onPressed: () => Navigator.pop(ctx, false),
                          child: const Text('取消'),
                        ),
                        TextButton(
                          onPressed: acknowledged
                              ? () => Navigator.pop(ctx, true)
                              : null,
                          child: const Text(
                            '清空',
                            style: TextStyle(color: Colors.red),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
                if (confirm == true) await _clearAll();
              },
            ),
        ],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(15, 4, 15, 24),
              children: [
                // 本月汇总
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    boxShadow: AppShadow.card,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${now.month} 月汇总',
                        style: const TextStyle(
                          fontSize: 13,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '+$_monthIn',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF3FA26A),
                                  ),
                                ),
                                const Text(
                                  '本月收入',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '-$_monthOut',
                                  style: const TextStyle(
                                    fontSize: 20,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFFE05B5B),
                                  ),
                                ),
                                const Text(
                                  '本月支出',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.inkSoft,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                // 筛选
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _filters.map((f) {
                      final selected = _filter == f;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(f),
                          selected: selected,
                          onSelected: (_) => setState(() => _filter = f),
                          selectedColor: AppColors.pinkDeep,
                          backgroundColor: Colors.white,
                          labelStyle: TextStyle(
                            fontSize: 13,
                            color: selected ? Colors.white : AppColors.inkSoft,
                          ),
                          side: BorderSide(
                            color: selected
                                ? AppColors.pinkDeep
                                : AppColors.line,
                          ),
                          showCheckmark: false,
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 8),
                if (filtered.isEmpty)
                  const Padding(
                    padding: EdgeInsets.only(top: 60),
                    child: Center(
                      child: Text(
                        '暂无收支记录',
                        style: TextStyle(color: AppColors.inkSoft),
                      ),
                    ),
                  )
                else
                  ...filtered.map((tx) {
                    final amount = (tx['amount'] as num?)?.toInt() ?? 0;
                    final isPositive = amount >= 0;
                    final charName = _charOf(tx);
                    final category = _categoryOf(tx);
                    return Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Material(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(AppRadius.sm),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          onTap: charName == null
                              ? null
                              : () {
                                  Navigator.push(
                                    context,
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          ChatPage(characterName: charName),
                                    ),
                                  );
                                },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 36,
                                  height: 36,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: AppColors.cream,
                                    borderRadius: BorderRadius.circular(
                                      AppRadius.xs,
                                    ),
                                  ),
                                  child: Text(switch (category) {
                                    '签到' => '📅',
                                    '礼物' => '🎁',
                                    '转账' => '💸',
                                    _ => '✨',
                                  }, style: const TextStyle(fontSize: 17)),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        tx['description'] ?? '未知交易',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(fontSize: 14),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        '${_fmtDate(tx)}${charName == null ? '' : ' · 点这里去聊天'}',
                                        style: const TextStyle(
                                          fontSize: 11,
                                          color: AppColors.inkSoft,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Text(
                                  '${isPositive ? '+' : ''}$amount',
                                  style: TextStyle(
                                    color: isPositive
                                        ? const Color(0xFF3FA26A)
                                        : const Color(0xFFE05B5B),
                                    fontWeight: FontWeight.w700,
                                    fontSize: 15,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                if (_hasMore)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Center(
                      child: TextButton(
                        onPressed: _loadingMore ? null : _loadMore,
                        child: Text(
                          _loadingMore ? '加载中…' : '加载更早的记录',
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.pinkDeep,
                          ),
                        ),
                      ),
                    ),
                  )
                else if (transactions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Center(
                      child: Text(
                        '已经到最早一条了',
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.inkSoft.withValues(alpha: 0.7),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }
}
