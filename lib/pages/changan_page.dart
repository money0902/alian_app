import 'dart:async';
import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';
import 'changan_service.dart';
import 'changan_calendar_page.dart';
import 'changan_logs_page.dart';
import 'changan_stats_page.dart';
import '../services/user_sync_service.dart';

const Color _kPink = AppColors.pinkDeep;
const Color _kDanger = Color(0xFFE53935);
const Color _kWarn = Color(0xFFF9A825);

const List<String> _kEmojis = [
  '💪',
  '🔥',
  '⚡',
  '🍀',
  '☀️',
  '🌙',
  '💧',
  '🍰',
  '📚',
  '🏃',
  '😊',
  '❤️',
  '💰',
  '🎮',
  '🎯',
  '🌿',
  '😴',
  '⏰',
];

const List<Color> _kColors = [
  AppColors.pinkDeep,
  Color(0xFF66BB6A),
  Color(0xFF42A5F5),
  Color(0xFFFFA726),
  Color(0xFFAB47BC),
  Color(0xFF26A69A),
  Color(0xFFEF5350),
  Color(0xFFFFCA28),
];

class ChanganPage extends StatefulWidget {
  const ChanganPage({super.key});

  @override
  State<ChanganPage> createState() => _ChanganPageState();
}

class _ChanganPageState extends State<ChanganPage> {
  List<ChanganTracker> _trackers = [];
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;

  String _companion = '言伶';
  String? _bubble;
  Timer? _bubbleTimer;
  DateTime? _lastCompanionSay;

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    _bubbleTimer?.cancel();
    super.dispose();
  }

  Future<void> _init() async {
    await UserSyncService.instance.pullSetting(changanCompanionKey);
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(changanCompanionKey);
    if (saved != null && saved.isNotEmpty) {
      _companion = saved;
    }
    await _loadAll();
    if (mounted) setState(() => _loading = false);
    unawaited(_checkLowValues());
  }

  // ============ 低值预警 ============

  /// 进入页面时检查有没有数值条跌破低值线 → 角色提醒（每天一次）
  Future<void> _checkLowValues() async {
    final lows = _trackers.where((t) => t.currentValue <= t.lowLine).toList();
    if (lows.isEmpty) return;
    if (!mounted) return;

    final now = DateTime.now();
    final today =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';

    try {
      final prefs = await SharedPreferences.getInstance();
      final key = 'changan_low_alert_${currentUserId}_$today';
      if (prefs.getBool(key) ?? false) return;
      await prefs.setBool(key, true);
    } catch (_) {
      return;
    }

    final list = lows
        .map((t) => '${t.icon} ${t.name}：${t.currentValue}（低值线 ${t.lowLine}）')
        .join('\n');
    _companionSay('${lows.length} 项状态跌破了低值线，$_companion 很惦记你，记得照顾自己呀。');

    // 角色主动在聊天里发消息
    try {
      final table = getChatTableByName(_companion);
      if (table.isNotEmpty) {
        await Supabase.instance.client.from(table).insert({
          'sender': 'ai',
          'message': '我看到你的长安状态有几项跌破了低值线，别勉强自己，先照顾好自己的身体最重要。',
          'image_path': null,
          'create_time': DateTime.now().toIso8601String(),
          'user_id': currentUserId,
        });
        onCharacterReplied(_companion);
      }
    } catch (e) {
      debugPrint('长安低值预警消息发送失败: $e');
    }

    if (!mounted) return;
    showDialog(
      context: context,
      builder: (c) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        title: Center(
          child: Text(
            '$_companion 的提醒',
            style: const TextStyle(fontWeight: FontWeight.w700, color: _kPink),
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '以下状态跌破低值线了：\n\n$list\n\n$_companion 记得随时回来看看你。',
              textAlign: TextAlign.center,
              style: const TextStyle(height: 1.5),
            ),
            const SizedBox(height: 12),
            const Text(
              '😔 低值状态需要被好好照顾',
              style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
          ],
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('我知道了，去照顾它', style: TextStyle(color: _kPink)),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _loadAll() async {
    final trackers = await loadChanganTrackers();
    final logs = await loadChanganLogs();
    if (!mounted) return;
    setState(() {
      _trackers = trackers;
      _logs = logs;
    });
  }

  // ============ 角色反馈 ============

  void _companionSay(String text) {
    final now = DateTime.now();
    if (_lastCompanionSay != null &&
        now.difference(_lastCompanionSay!) < const Duration(seconds: 30)) {
      return;
    }
    _lastCompanionSay = now;
    _bubbleTimer?.cancel();
    setState(() => _bubble = text);
    _bubbleTimer = Timer(const Duration(seconds: 8), () {
      if (mounted) setState(() => _bubble = null);
    });
  }

  String _companionLine(ChanganTracker t, String kind) {
    switch (kind) {
      case 'up':
        return '${t.name}涨到 ${t.currentValue} 啦，状态不错，继续保持～';
      case 'down':
        return '${t.name}降到 ${t.currentValue} 了，记得照顾好自己哦。';
      case 'edge_down':
        return '${t.name}见底了，先缓缓，比死磕更重要。';
      case 'edge_up':
        return '哇，${t.name}冲到上限 ${t.currentValue} 了，超棒！';
      case 'recover':
        return '${t.name}恢复到了 ${t.currentValue}，重新充满电 ⚡';
      case 'special':
        return '特殊情况已记下，${t.name}按你的目标恢复到了 ${t.currentValue}。';
      case 'sleep':
        return '休息记录好啦，睡饱才能元气满满 😴';
      case 'checkin':
        return '今天的${t.name}（${t.currentValue}）已记录在案，打卡成功 ✅';
      default:
        return '继续加油呀！';
    }
  }

  // ============ 数值操作 ============

  void _pushLogLocal(
    ChanganTracker t,
    String type,
    int delta,
    int after,
    String note,
  ) {
    _logs.insert(0, {
      'tracker_id': t.dbId,
      'log_type': type,
      'delta': delta,
      'value_after': after,
      'note': note,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<void> _adjust(ChanganTracker t, int delta) async {
    final old = t.currentValue;
    final newV = (old + delta).clamp(t.minValue, t.maxValue).toInt();
    final String kind;
    if (delta > 0) {
      kind = newV >= t.maxValue ? 'edge_up' : 'up';
    } else {
      kind = newV <= t.minValue ? 'edge_down' : 'down';
    }
    if (newV == old) {
      _companionSay(_companionLine(t, kind));
      _showToast('已在边界，无法再${delta > 0 ? '加' : '减'}了');
      return;
    }

    // 弹出备注对话框
    final noteCtrl = TextEditingController();
    final note =
        await showDialog<String>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('${delta > 0 ? '加' : '减'}1 备注（可选）'),
            content: TextField(
              controller: noteCtrl,
              decoration: const InputDecoration(
                hintText: '为什么加/减？记一下原因~',
                border: OutlineInputBorder(),
              ),
              autofocus: true,
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, ''),
                child: const Text('跳过'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, noteCtrl.text.trim()),
                child: const Text(
                  '确定',
                  style: TextStyle(color: AppColors.pinkDeep),
                ),
              ),
            ],
          ),
        ) ??
        '';

    t.currentValue = newV;
    await updateChanganTracker(t);
    await addChanganLog(
      trackerId: t.dbId!,
      logType: 'adjust',
      delta: delta,
      valueAfter: newV,
      note: note,
    );
    _pushLogLocal(t, 'adjust', delta, newV, note);
    _companionSay(_companionLine(t, kind));
    if (mounted) setState(() {});
  }

  Future<void> _todayRecover(ChanganTracker t) async {
    final target = t.recoveryTarget.clamp(t.minValue, t.maxValue).toInt();
    if (t.currentValue == target) {
      _showToast('已在恢复目标值 $target');
      return;
    }
    final old = t.currentValue;
    t.currentValue = target;
    await updateChanganTracker(t);
    await addChanganLog(
      trackerId: t.dbId!,
      logType: 'today_recover',
      delta: target - old,
      valueAfter: target,
      note: '今日恢复至 $target',
    );
    _pushLogLocal(t, 'today_recover', target - old, target, '今日恢复至 $target');
    _companionSay(_companionLine(t, 'recover'));
    if (mounted) setState(() {});
  }

  Future<void> _specialRecover(ChanganTracker t) async {
    final targetCtrl = TextEditingController(
      text: '${t.recoveryTarget.clamp(t.minValue, t.maxValue)}',
    );
    final noteCtrl = TextEditingController();
    final result = await showDialog<(int, String)>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('特殊情况恢复 · ${t.icon} ${t.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: targetCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: '今天恢复到多少',
                helperText: '范围 ${t.minValue} ~ ${t.maxValue}',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: '备注（例如：昨晚没睡好）',
                hintText: '选填',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              final v = int.tryParse(targetCtrl.text.trim());
              if (v == null) return;
              Navigator.pop(c, (v, noteCtrl.text.trim()));
            },
            child: const Text(
              '确认',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    final target = result.$1.clamp(t.minValue, t.maxValue).toInt();
    final old = t.currentValue;
    t.currentValue = target;
    await updateChanganTracker(t);
    await addChanganLog(
      trackerId: t.dbId!,
      logType: 'special_recover',
      delta: target - old,
      valueAfter: target,
      note: result.$2,
    );
    _pushLogLocal(t, 'special_recover', target - old, target, result.$2);
    _companionSay(_companionLine(t, 'special'));
    if (mounted) setState(() {});
  }

  Future<void> _sleepLog(ChanganTracker t) async {
    final hourCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    final result = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('记录睡眠 · ${t.icon} ${t.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: hourCtrl,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: '睡了多久（小时）',
                hintText: '例如：2 / 8',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: '备注（选填）',
                hintText: '例如：午睡 / 昨晚熬夜3点',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(
              c,
              '${hourCtrl.text.trim()}|${noteCtrl.text.trim()}',
            ),
            child: const Text(
              '保存',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (result == null || !mounted) return;
    final parts = result.split('|');
    final hours = parts.isNotEmpty ? parts[0] : '';
    final note = parts.length > 1 ? parts[1] : '';
    final detail =
        '睡眠记录 ${hours.isEmpty ? '未知时长' : '$hours 小时'}'
        '${note.isEmpty ? '' : ' · $note'}';
    await addChanganLog(
      trackerId: t.dbId!,
      logType: 'sleep_log',
      delta: 0,
      valueAfter: t.currentValue,
      note: detail,
    );
    _pushLogLocal(t, 'sleep_log', 0, t.currentValue, detail);
    _companionSay(_companionLine(t, 'sleep'));
    if (mounted) setState(() {});
  }

  Future<void> _shareToMoments(ChanganTracker t) async {
    final change = t.currentValue - t.startValue;
    final defaultText =
        '我的${t.name}${t.icon}：${t.currentValue}/${t.maxValue}'
        '（较起始值 ${change >= 0 ? '+' : ''}$change）\n'
        '#长安常忆 记下今天的状态';
    final ctrl = TextEditingController(text: defaultText);
    final content = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('分享到朋友圈'),
        content: TextField(
          controller: ctrl,
          maxLines: 4,
          decoration: InputDecoration(
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, ctrl.text.trim()),
            child: const Text(
              '分享',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (content == null || content.isEmpty || !mounted) return;
    try {
      await Supabase.instance.client.from(tableMoments).insert({
        'user_id': currentIntUserId,
        'user_name': '我',
        'content': content,
        'created_at': DateTime.now().toIso8601String(),
      });
      _companionSay('已分享到朋友圈，$_companion 等着去给你点赞~');
      _showToast('分享成功');
    } catch (e) {
      print('分享到朋友圈失败: $e');
      _showToast('分享失败');
    }
  }

  Future<void> _checkin(ChanganTracker t) async {
    final noteCtrl = TextEditingController();
    final now = DateTime.now();
    final date =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-'
        '${now.day.toString().padLeft(2, '0')}';
    final done = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('签到 · ${t.icon} ${t.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('今天将记录当前值 ${t.currentValue}'),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: '备注（选填）',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text(
              '签到',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (done != true || !mounted) return;
    await addChanganCheckin(
      trackerId: t.dbId!,
      date: date,
      value: t.currentValue,
    );
    await addChanganLog(
      trackerId: t.dbId!,
      logType: 'checkin',
      delta: 0,
      valueAfter: t.currentValue,
      note: noteCtrl.text.trim(),
    );
    _pushLogLocal(t, 'checkin', 0, t.currentValue, noteCtrl.text.trim());
    _companionSay(_companionLine(t, 'checkin'));
    _showToast('签到成功');
    if (mounted) setState(() {});
  }

  void _showToast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  // ============ 增删改排 ============

  Future<void> _openEditor([ChanganTracker? existing]) async {
    final result = await showModalBottomSheet<ChanganTracker>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (_) => _TrackerEditorSheet(existing: existing),
    );
    if (result == null || !mounted) return;
    if (existing == null) {
      await createChanganTracker(result);
    } else {
      result.dbId = existing.dbId;
      result.sortOrder = existing.sortOrder;
      result.currentValue = result.currentValue
          .clamp(result.minValue, result.maxValue)
          .toInt();
      await updateChanganTracker(result);
    }
    await _loadAll();
  }

  Future<void> _moveTracker(int index, bool up) async {
    if (_trackers.isEmpty) return;
    final target = up ? index - 1 : index + 1;
    if (target < 0 || target >= _trackers.length) return;
    final a = _trackers[index];
    final b = _trackers[target];
    await swapChanganOrder(a.dbId!, a.sortOrder, b.dbId!, b.sortOrder);
    await _loadAll();
  }

  Future<void> _confirmDelete(ChanganTracker t) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('删除数值条'),
        content: Text('确定删除「${t.icon} ${t.name}」吗？相关流水账和打卡记录会一起删除。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('删除', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await deleteChanganTracker(t.dbId!);
    _showToast('已删除');
    await _loadAll();
  }

  Future<void> _pickCompanion() async {
    final names = getAllCharacterNames().where((n) => n != '莉莉').toList();
    final picked = await showDialog<String>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('选择陪伴角色'),
        children: [
          for (final name in names)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, name),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    _avatar(name, 36),
                    const SizedBox(width: 12),
                    Text(name, style: const TextStyle(fontSize: 16)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
    if (picked == null || !mounted) return;
    await UserSyncService.instance.setString(changanCompanionKey, picked);
    setState(() => _companion = picked);
    _companionSay('$_companion 来了，陪你一起记下每天的变化。');
  }

  Widget _avatar(String name, double size) {
    final path = AlianImage[name];
    if (path == null) {
      return ClipOval(
        child: Container(
          width: size,
          height: size,
          color: _kPink,
          child: Icon(Icons.person, color: Colors.white, size: size * 0.6),
        ),
      );
    }
    return ClipOval(
      child: Image.asset(
        path,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          width: size,
          height: size,
          color: _kPink,
          child: Icon(Icons.person, color: Colors.white, size: size * 0.6),
        ),
      ),
    );
  }

  // ============ 构建 UI ============

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        title: const Text(
          '长安常忆',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w500,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '陪伴角色',
            icon: _avatar(_companion, 30),
            onPressed: _pickCompanion,
          ),
          IconButton(
            tooltip: '打卡日历',
            icon: const Icon(Icons.calendar_month, color: AppColors.ink),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ChanganCalendarPage()),
            ),
          ),
          IconButton(
            tooltip: '流水账',
            icon: const Icon(Icons.receipt_long, color: AppColors.ink),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ChanganLogsPage()),
            ),
          ),
          IconButton(
            tooltip: '统计总览',
            icon: const Icon(Icons.insert_chart_outlined, color: AppColors.ink),
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const ChanganStatsPage()),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        backgroundColor: AppColors.pink,
        elevation: 2,
        onPressed: _openEditor,
        child: const Icon(Icons.add, color: Colors.white),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Expanded(
                  child: _trackers.isEmpty
                      ? _buildEmpty()
                      : ListView.builder(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 80),
                          itemCount: _trackers.length,
                          itemBuilder: (c, i) => _buildCard(_trackers[i], i),
                        ),
                ),
                if (_bubble != null) _buildCompanionBar(),
              ],
            ),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text('🎯', style: TextStyle(fontSize: 56)),
          const SizedBox(height: 12),
          const Text(
            '还没有数值条',
            style: TextStyle(fontSize: 18, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 6),
          const Text(
            '点右下角 + 添加一条\n例如：精力、心情、幸福度',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.pink,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
            ),
            onPressed: _openEditor,
            child: const Text('添加第一条数值', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  Widget _buildCard(ChanganTracker t, int index) {
    final span = t.maxValue - t.minValue;
    final progress = span <= 0
        ? 0.0
        : ((t.currentValue - t.minValue) / span).clamp(0.0, 1.0);
    final barColor = t.currentValue <= t.minValue
        ? _kDanger
        : (t.currentValue <= t.lowLine ? _kWarn : t.color);
    final logs = _logs
        .where((l) => l['tracker_id'].toString() == t.dbId.toString())
        .toList();
    final week = changanPeriodDays(logs, changanStartOfWeek());
    final month = changanPeriodDays(logs, changanStartOfMonth());
    final change = t.currentValue - t.startValue;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          BoxShadow(
            color: Color(0x12B07A8C),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: t.color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text(t.icon, style: const TextStyle(fontSize: 22)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      t.name,
                      style: const TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '当前 ${t.currentValue} / 上限 ${t.maxValue}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                onSelected: (v) {
                  switch (v) {
                    case 'edit':
                      _openEditor(t);
                    case 'up':
                      _moveTracker(index, true);
                    case 'down':
                      _moveTracker(index, false);
                    case 'delete':
                      _confirmDelete(t);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'edit', child: Text('编辑')),
                  PopupMenuItem(value: 'up', child: Text('上移')),
                  PopupMenuItem(value: 'down', child: Text('下移')),
                  PopupMenuItem(
                    value: 'delete',
                    child: Text('删除', style: TextStyle(color: Colors.red)),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 10,
              backgroundColor: Colors.grey.shade200,
              valueColor: AlwaysStoppedAnimation<Color>(barColor),
            ),
          ),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                '低值线 ${t.lowLine}',
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
              ),
              Text(
                '恢复目标 ${t.recoveryTarget}',
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              _miniAction(
                '今日恢复',
                Icons.refresh,
                () => _todayRecover(t),
                color: t.color,
              ),
              _miniAction('特殊情况', Icons.edit_note, () => _specialRecover(t)),
              _miniAction('睡眠', Icons.bedtime, () => _sleepLog(t)),
              _miniAction('签到', Icons.event_available, () => _checkin(t)),
              _miniAction('分享', Icons.share, () => _shareToMoments(t)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.trending_up, size: 14, color: Colors.green),
              Text(
                ' ${week.$1} ',
                style: const TextStyle(fontSize: 12, color: Colors.green),
              ),
              const Icon(Icons.trending_down, size: 14, color: Colors.red),
              Text(
                ' ${week.$2} ',
                style: const TextStyle(fontSize: 12, color: Colors.red),
              ),
              const Text(
                '本周   ',
                style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
              const Icon(Icons.trending_up, size: 14, color: Colors.green),
              Text(
                ' ${month.$1} ',
                style: const TextStyle(fontSize: 12, color: Colors.green),
              ),
              const Icon(Icons.trending_down, size: 14, color: Colors.red),
              Text(
                ' ${month.$2} ',
                style: const TextStyle(fontSize: 12, color: Colors.red),
              ),
              const Text(
                '本月  ',
                style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
              const Spacer(),
              Text(
                '自起始 ${change >= 0 ? '+' : ''}$change',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: change >= 0 ? Colors.green : Colors.red,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: _stepButton('-1', () => _adjust(t, -1))),
              const SizedBox(width: 8),
              Expanded(child: _stepButton('+1', () => _adjust(t, 1))),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepButton(String label, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: _kPink.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _kPink.withOpacity(0.4)),
        ),
        child: Center(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.bold,
              color: _kPink,
            ),
          ),
        ),
      ),
    );
  }

  Widget _miniAction(
    String label,
    IconData icon,
    VoidCallback onTap, {
    Color? color,
  }) {
    final c = color ?? _kPink;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: c.withOpacity(0.12),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: c),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: c,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCompanionBar() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 4, 12, 12),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: _kPink.withOpacity(0.2)),
        boxShadow: [BoxShadow(color: Color(0x12B07A8C), blurRadius: 10)],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _avatar(_companion, 34),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _companion,
                  style: const TextStyle(
                    fontSize: 12,
                    color: _kPink,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  _bubble ?? '',
                  style: const TextStyle(fontSize: 14, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 新建 / 编辑 弹层 ====================

class _TrackerEditorSheet extends StatefulWidget {
  final ChanganTracker? existing;

  const _TrackerEditorSheet({this.existing});

  @override
  State<_TrackerEditorSheet> createState() => _TrackerEditorSheetState();
}

class _TrackerEditorSheetState extends State<_TrackerEditorSheet> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _minCtrl;
  late final TextEditingController _maxCtrl;
  late final TextEditingController _startCtrl;
  late final TextEditingController _currentCtrl;
  late final TextEditingController _recoveryCtrl;
  late final TextEditingController _lowLineCtrl;
  late String _icon;
  late Color _color;

  @override
  void initState() {
    super.initState();
    final t = widget.existing;
    _nameCtrl = TextEditingController(text: t?.name ?? '');
    _minCtrl = TextEditingController(text: '${t?.minValue ?? 0}');
    _maxCtrl = TextEditingController(text: '${t?.maxValue ?? 10}');
    _startCtrl = TextEditingController(text: '${t?.startValue ?? 5}');
    _currentCtrl = TextEditingController(text: '${t?.currentValue ?? 5}');
    _recoveryCtrl = TextEditingController(text: '${t?.recoveryTarget ?? 8}');
    _lowLineCtrl = TextEditingController(text: '${t?.lowLine ?? 0}');
    _icon = t?.icon ?? _kEmojis.first;
    _color = t?.color ?? _kColors.first;
  }

  @override
  void dispose() {
    for (final c in [
      _nameCtrl,
      _minCtrl,
      _maxCtrl,
      _startCtrl,
      _currentCtrl,
      _recoveryCtrl,
      _lowLineCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  int _n(TextEditingController c, int fallback) =>
      int.tryParse(c.text.trim()) ?? fallback;

  void _save() {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      _toast('请填写名称');
      return;
    }
    final min = _n(_minCtrl, 0);
    final max = _n(_maxCtrl, 10);
    final start = _n(_startCtrl, 5);
    final current = _n(_currentCtrl, start);
    final recovery = _n(_recoveryCtrl, max);
    final lowLine = _n(_lowLineCtrl, min);
    if (min > max) {
      _toast('最小值不能大于最大值');
      return;
    }
    final safeCurrent = current.clamp(min, max).toInt();
    Navigator.pop(
      context,
      ChanganTracker(
        name: name,
        icon: _icon,
        colorValue: _color.toARGB32(),
        minValue: min,
        maxValue: max,
        startValue: start.clamp(min, max).toInt(),
        currentValue: safeCurrent,
        recoveryTarget: recovery.clamp(min, max).toInt(),
        lowLine: lowLine.clamp(min, max).toInt(),
      ),
    );
  }

  void _toast(String msg) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(msg),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Center(
                child: Text(
                  widget.existing == null ? '新建数值条' : '编辑数值条',
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: _kPink,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _nameCtrl,
                decoration: InputDecoration(
                  labelText: '名称',
                  hintText: '例如：精力、心情、幸福度',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '图标',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 46,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: _kEmojis.map((e) {
                    final sel = e == _icon;
                    return GestureDetector(
                      onTap: () => setState(() => _icon = e),
                      child: Container(
                        width: 44,
                        height: 44,
                        margin: const EdgeInsets.only(right: 6),
                        decoration: BoxDecoration(
                          color: sel
                              ? _kPink.withOpacity(0.15)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: sel ? _kPink : Colors.transparent,
                            width: 1.5,
                          ),
                        ),
                        child: Center(
                          child: Text(e, style: const TextStyle(fontSize: 22)),
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 14),
              const Text(
                '颜色',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
              ),
              const SizedBox(height: 8),
              Row(
                children: _kColors.map((c) {
                  final sel = c.toARGB32() == _color.toARGB32();
                  return GestureDetector(
                    onTap: () => setState(() => _color = c),
                    child: Container(
                      width: 30,
                      height: 30,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: c,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: sel ? Colors.black38 : Colors.transparent,
                          width: 2,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _minCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '最小值',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _maxCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '最大值',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _startCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '起始值',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _currentCtrl,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(
                        labelText: '当前值',
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _recoveryCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '默认恢复目标',
                  helperText: '点「今日恢复」时涨到的值',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _lowLineCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: '低值线',
                  helperText: '到这里变黄预警，触底（最小值）变红',
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              SizedBox(
                width: double.infinity,
                height: 48,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                  onPressed: _save,
                  child: const Text(
                    '保存',
                    style: TextStyle(color: Colors.white, fontSize: 16),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
