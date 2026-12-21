import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/services/period_math.dart';
import 'package:alian_app_2_0/services/period_service.dart';

/// 经期记录：月历 / 每天记录 / 预测 / 统计 / 趋势 / 角色关心
class PeriodPage extends StatefulWidget {
  const PeriodPage({super.key});

  @override
  State<PeriodPage> createState() => _PeriodPageState();
}

class _PeriodPageState extends State<PeriodPage> {
  PeriodSnapshot? _snap;
  bool _loading = true;
  DateTime _month = DateTime(DateTime.now().year, DateTime.now().month, 1);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    final snap = await PeriodService.instance.refresh(force: force);
    if (!mounted) return;
    setState(() {
      _snap = snap;
      _loading = false;
    });
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  @override
  Widget build(BuildContext context) {
    final snap = _snap;
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        title: const Text('经期记录'),
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: () => _load(force: true),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading || snap == null
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pink),
            )
          : RefreshIndicator(
              color: AppColors.pink,
              onRefresh: () => _load(force: true),
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                children: [
                  if (snap.needsSetup)
                    _buildSetupCard()
                  else ...[
                    _buildStatusCard(snap),
                    const SizedBox(height: 14),
                    if (!snap.hasData) ...[
                      _buildOnboardingCard(),
                      const SizedBox(height: 14),
                    ],
                    _buildCalendarCard(snap),
                    const SizedBox(height: 14),
                    _buildStatsCard(snap),
                    const SizedBox(height: 14),
                    _buildTrendCard(snap),
                    const SizedBox(height: 14),
                    _buildHistoryCard(snap),
                    const SizedBox(height: 14),
                    _buildSettingsCard(snap),
                  ],
                ],
              ),
            ),
    );
  }

  // ==================== 顶部状态 ====================

  Widget _buildStatusCard(PeriodSnapshot snap) {
    final a = snap.analysis;
    String title;
    String subtitle;
    Color accent;

    if (a.inPeriod) {
      title = '经期第 ${a.periodDay} 天';
      subtitle = a.activeEnd == null
          ? '这次从 ${periodMonthDay(a.activeStart ?? a.today)} 开始'
          : '${periodMonthDay(a.activeStart!)} - ${periodMonthDay(a.activeEnd!)}';
      accent = AppColors.pinkDeep;
    } else if (a.needsEndDate) {
      title = '补个结束日？';
      subtitle = '${periodMonthDay(a.lastStart ?? a.today)} 开始的这次，已经超过 7 天';
      accent = const Color(0xFF8A7BC8);
    } else if (a.isLate) {
      title = '推迟 ${a.lateDays} 天';
      subtitle = a.lastStart == null
          ? '可以补记一下最近的经期'
          : '上次 ${periodMonthDay(a.lastStart!)} · 平均 ${a.averageCycle} 天';
      accent = const Color(0xFFD98A5F);
    } else if (a.daysUntilNext != null && a.daysUntilNext! >= 0) {
      if (a.phase == 'pms') {
        title = '经前 ${a.daysUntilNext} 天';
        subtitle = '这几天可能会有点累、情绪起伏';
        accent = const Color(0xFF8A7BC8);
      } else if (a.phase == 'ovulation' || a.phase == 'fertile') {
        title = a.phase == 'ovulation' ? '排卵日' : '易孕窗口';
        subtitle = '注意休息，别太累';
        accent = const Color(0xFF5FA98A);
      } else {
        title = '还有 ${a.daysUntilNext} 天';
        subtitle = a.nextStart == null
            ? '下次经期'
            : '预计 ${periodMonthDay(a.nextStart!)} 来';
        accent = AppColors.pinkDeep;
      }
    } else {
      title = '开始记录';
      subtitle = '记下经期后，角色会记得你的日子';
      accent = AppColors.inkSoft;
    }

    final companion = snap.settings.companionName;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFEFF5), AppColors.white],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.pinkLine.withOpacity(0.6)),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 24,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  border: Border.all(color: AppColors.pinkLine),
                ),
                child: Text(
                  companion == null ? '未选专属角色' : '关心你：$companion',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            subtitle,
            style: const TextStyle(fontSize: 13.5, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _PrimaryButton(
                  text: a.inPeriod ? '记录今天' : '记录 / 补记',
                  onTap: () =>
                      _openDaySheet(snap, periodDateOnly(DateTime.now())),
                ),
              ),
              if (a.inPeriod) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _GhostButton(
                    text: '经期结束',
                    onTap: () => _markEnd(periodDateOnly(DateTime.now())),
                  ),
                ),
              ] else if (a.needsEndDate) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _GhostButton(
                    text: '补结束日',
                    onTap: () => _pickEnd(snap),
                  ),
                ),
              ] else if (snap.hasData) ...[
                const SizedBox(width: 10),
                Expanded(
                  child: _GhostButton(
                    text: '来了',
                    onTap: () => _markStart(periodDateOnly(DateTime.now())),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }

  // ==================== 建表提示 ====================

  Widget _buildSetupCard() {
    return _Card(
      title: '还差一步：建表',
      subtitle: '经期数据需要先存进 Supabase，执行一次就好',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '打开 Supabase → SQL Editor → 新建查询，粘贴下面的语句并 Run。'
            '完成后点右上角刷新。\n'
            '建好后这里会有月历、流量/症状/情绪、周期预测、统计、体温体重趋势，'
            '以及角色在经期、推迟、不规律时的关心。',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.inkSoft,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _PrimaryButton(
                  text: '复制建表语句',
                  onTap: () async {
                    await Clipboard.setData(
                      const ClipboardData(text: periodSetupSql),
                    );
                    _toast('建表语句已复制');
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _GhostButton(
                  text: '我执行好了',
                  onTap: () => _load(force: true),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ==================== 首次引导 ====================

  Widget _buildOnboardingCard() {
    return _Card(
      title: '先记一次',
      subtitle: '最近一次经期大概是什么时候开始的？',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '记下开始日，之后的预测、经前提醒、角色关心都会跟着算。'
            '不记得具体日期也没关系，选个大概的，之后再改。',
            style: TextStyle(
              fontSize: 13,
              color: AppColors.inkSoft,
              height: 1.6,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _PrimaryButton(
                  text: '选择开始日',
                  onTap: () async {
                    final now = DateTime.now();
                    final picked = await showDatePicker(
                      context: context,
                      initialDate: now.subtract(const Duration(days: 2)),
                      firstDate: DateTime(now.year - 3),
                      lastDate: now,
                      helpText: '这次经期开始日',
                    );
                    if (picked == null) return;
                    await _markStart(picked);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _GhostButton(
                  text: '先看看',
                  onTap: () => _toast('可以先在下面设置平均周期'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _markStart(DateTime day) async {
    final err = await PeriodService.instance.startPeriod(day);
    if (err != null) {
      _toast(err);
      await _load(force: true);
      return;
    }
    _toast('已记录 ${periodMonthDay(day)} 开始');
    await _load(force: true);
  }

  Future<void> _markEnd(DateTime day) async {
    final err = await PeriodService.instance.endPeriod(day);
    if (err != null) {
      _toast(err);
      await _load(force: true);
      return;
    }
    _toast('已记录 ${periodMonthDay(day)} 结束');
    await _load(force: true);
  }

  Future<void> _pickEnd(PeriodSnapshot snap) async {
    final start = snap.analysis.lastStart ?? DateTime.now();
    final guess = start.add(Duration(days: snap.analysis.averagePeriod - 1));
    final today = periodDateOnly(DateTime.now());
    final last = today.isBefore(start) ? start : today;
    final initial = guess.isAfter(last) ? last : guess;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial.isBefore(start) ? start : initial,
      firstDate: start,
      lastDate: last,
      helpText: '这次经期结束日',
    );
    if (picked == null) return;
    await _markEnd(picked);
  }

  // ==================== 月历 ====================

  Widget _buildCalendarCard(PeriodSnapshot snap) {
    final a = snap.analysis;
    final first = DateTime(_month.year, _month.month, 1);
    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final offset = first.weekday - 1;

    return _Card(
      title: '${_month.year} 年 ${_month.month} 月',
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _MonthNav(
            icon: Icons.chevron_left_rounded,
            onTap: () => setState(() {
              _month = DateTime(_month.year, _month.month - 1, 1);
            }),
          ),
          const SizedBox(width: 4),
          _MonthNav(
            icon: Icons.chevron_right_rounded,
            onTap: () => setState(() {
              _month = DateTime(_month.year, _month.month + 1, 1);
            }),
          ),
        ],
      ),
      child: Column(
        children: [
          Row(
            children: const [
              _WeekLabel('一'),
              _WeekLabel('二'),
              _WeekLabel('三'),
              _WeekLabel('四'),
              _WeekLabel('五'),
              _WeekLabel('六'),
              _WeekLabel('日'),
            ],
          ),
          const SizedBox(height: 4),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 1,
            ),
            itemCount: offset + daysInMonth,
            itemBuilder: (context, index) {
              if (index < offset) return const SizedBox.shrink();
              final day = DateTime(
                _month.year,
                _month.month,
                index - offset + 1,
              );
              return _buildDayCell(snap, a, day);
            },
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: const [
              _LegendDot(color: Color(0xFFFFB3C9), label: '经期'),
              _LegendDot(color: Color(0xFFFFE0E9), label: '预测'),
              _LegendDot(color: Color(0xFFE6DEFF), label: '经前'),
              _LegendDot(color: Color(0xFFD8F0E5), label: '易孕'),
              _LegendDot(color: Color(0xFFFFE9B8), label: '排卵'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDayCell(PeriodSnapshot snap, PeriodAnalysis a, DateTime day) {
    final isToday = periodDateKey(day) == periodDateKey(DateTime.now());
    final actual = a.isActualPeriodDay(day);
    final predicted = a.isPredictedPeriodDay(day);

    Color bg = Colors.transparent;
    Color fg = AppColors.ink;
    Color? border;

    if (a.isPmsDay(day)) bg = const Color(0xFFF1ECFF);
    if (a.isFertileDay(day)) bg = const Color(0xFFEAF7F1);
    if (a.isOvulationDay(day)) bg = const Color(0xFFFFF4D6);
    if (predicted) {
      bg = const Color(0xFFFFEDF3);
      fg = AppColors.pinkDeep;
      border = const Color(0xFFFFD6E2);
    }
    if (actual) {
      bg = const Color(0xFFFFDCE7);
      fg = AppColors.pinkDeep;
      border = const Color(0xFFFFB3C9);
    }
    if (isToday) {
      border = AppColors.ink;
    }

    final hasLog = snap.logFor(day) != null;

    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.xs),
      onTap: () => _openDaySheet(snap, day),
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.xs),
          border: border == null ? null : Border.all(color: border, width: 1),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              '${day.day}',
              style: TextStyle(
                fontSize: 13,
                fontWeight: actual || isToday
                    ? FontWeight.w700
                    : FontWeight.w500,
                color: fg,
              ),
            ),
            const SizedBox(height: 2),
            Container(
              width: 4,
              height: 4,
              decoration: BoxDecoration(
                color: hasLog ? AppColors.pinkDeep : Colors.transparent,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ==================== 统计 ====================

  Widget _buildStatsCard(PeriodSnapshot snap) {
    final a = snap.analysis;
    if (!snap.hasData) {
      return _Card(
        title: '周期统计',
        child: const Text(
          '记录 2 次以上经期，就能看到平均周期、经期长度和规律性。',
          style: TextStyle(fontSize: 13, color: AppColors.inkSoft, height: 1.6),
        ),
      );
    }

    final range = a.shortestCycle == null || a.longestCycle == null
        ? '—'
        : '${a.shortestCycle} - ${a.longestCycle} 天';

    return _Card(
      title: '周期统计',
      subtitle: a.regularity == '数据不足' ? '再记录几次会更准' : '规律性：${a.regularity}',
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: _StatTile(
                  label: '平均周期',
                  value: '${a.averageCycle}',
                  unit: '天',
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatTile(
                  label: '平均经期',
                  value: '${a.averagePeriod}',
                  unit: '天',
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _StatTile(label: '最短 / 最长', value: range),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _StatTile(
                  label: '已记录',
                  value: '${a.cycles.length}',
                  unit: '次',
                ),
              ),
            ],
          ),
          if (a.irregular)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _HintBar(
                text:
                    '最近周期波动有点大。如果连续几个月都这样，'
                    '可以留意作息，必要时问问医生。',
              ),
            ),
        ],
      ),
    );
  }

  // ==================== 趋势 ====================

  Widget _buildTrendCard(PeriodSnapshot snap) {
    final temps = snap.logs.where((l) => l.temperature != null).toList()
      ..sort((a, b) => a.date.compareTo(b.date));
    final weights = snap.logs.where((l) => l.weight != null).toList()
      ..sort((a, b) => a.date.compareTo(b.date));

    if (temps.isEmpty && weights.isEmpty) {
      return _Card(
        title: '体温 / 体重',
        child: const Text(
          '在每天的记录里填基础体温和体重，这里会出现简单趋势。',
          style: TextStyle(fontSize: 13, color: AppColors.inkSoft, height: 1.6),
        ),
      );
    }

    return _Card(
      title: '体温 / 体重',
      subtitle: '最近记录',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (temps.isNotEmpty)
            _TrendBlock(
              label: '基础体温',
              unit: '°C',
              color: const Color(0xFFD98A8A),
              values: temps.map((e) => e.temperature!).toList(growable: false),
            ),
          if (temps.isNotEmpty && weights.isNotEmpty)
            const SizedBox(height: 14),
          if (weights.isNotEmpty)
            _TrendBlock(
              label: '体重',
              unit: 'kg',
              color: const Color(0xFF7FA8C9),
              values: weights.map((e) => e.weight!).toList(growable: false),
            ),
        ],
      ),
    );
  }

  // ==================== 历史 ====================

  Widget _buildHistoryCard(PeriodSnapshot snap) {
    final cycles = [...snap.cycles]..sort((a, b) => b.start.compareTo(a.start));
    return _Card(
      title: '历史记录',
      subtitle: cycles.isEmpty ? null : '共 ${cycles.length} 次',
      child: cycles.isEmpty
          ? const Text(
              '还没有记录。点上面的「选择开始日」或日历上的日期开始。',
              style: TextStyle(
                fontSize: 13,
                color: AppColors.inkSoft,
                height: 1.6,
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < cycles.length && i < 8; i++) ...[
                  if (i > 0) const Divider(height: 18),
                  _buildCycleRow(cycles[i]),
                ],
              ],
            ),
    );
  }

  Widget _buildCycleRow(PeriodCycleInfo c) {
    final length = c.end == null
        ? null
        : periodDaysBetween(c.start, c.end!) + 1;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: AppColors.pinkSoft,
            borderRadius: BorderRadius.circular(AppRadius.xs),
          ),
          child: const Icon(
            Icons.water_drop_rounded,
            size: 17,
            color: AppColors.pinkDeep,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                c.end == null
                    ? '${periodMonthDay(c.start)} 开始'
                    : '${periodMonthDay(c.start)} - ${periodMonthDay(c.end!)}',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.ink,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                length == null
                    ? '还没标结束'
                    : '$length 天${length > 10 ? ' · 偏长，建议留意' : ''}',
                style: TextStyle(
                  fontSize: 12,
                  color: c.end == null ? AppColors.pinkDeep : AppColors.inkSoft,
                ),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: '编辑',
          onPressed: () => _editCycle(c),
          icon: const Icon(
            Icons.edit_outlined,
            size: 18,
            color: AppColors.inkSoft,
          ),
        ),
        IconButton(
          tooltip: '删除',
          onPressed: () => _deleteCycle(c),
          icon: const Icon(
            Icons.delete_outline_rounded,
            size: 18,
            color: AppColors.inkSoft,
          ),
        ),
      ],
    );
  }

  Future<void> _editCycle(PeriodCycleInfo c) async {
    if (c.id == null) return;
    var start = c.start;
    var end = c.end;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 18,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Expanded(
                        child: Text(
                          '编辑这次经期',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                      IconButton(
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                  _DateField(
                    label: '开始日',
                    value: start,
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: start,
                        firstDate: DateTime(2000),
                        lastDate: DateTime.now().add(const Duration(days: 1)),
                      );
                      if (picked != null) setSheet(() => start = picked);
                    },
                  ),
                  const SizedBox(height: 10),
                  _DateField(
                    label: '结束日',
                    value: end,
                    hint: '还没结束',
                    onTap: () async {
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: end ?? start,
                        firstDate: start,
                        lastDate: DateTime.now().add(const Duration(days: 1)),
                      );
                      if (picked != null) setSheet(() => end = picked);
                    },
                  ),
                  if (end != null) ...[
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: () => setSheet(() => end = null),
                      child: const Text('清除结束日（表示还在经期）'),
                    ),
                  ],
                  const SizedBox(height: 14),
                  _PrimaryButton(
                    text: '保存',
                    onTap: () async {
                      if (end != null && end!.isBefore(start)) {
                        _toast('结束日不能早于开始日');
                        return;
                      }
                      final err = await PeriodService.instance.updateCycle(
                        c.id!,
                        start: start,
                        end: end,
                        clearEnd: end == null,
                      );
                      if (!mounted) return;
                      if (sheetContext.mounted) Navigator.pop(sheetContext);
                      if (err != null) _toast(err);
                      await _load(force: true);
                    },
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _deleteCycle(PeriodCycleInfo c) async {
    if (c.id == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这次记录？'),
        content: Text(
          '${periodMonthDay(c.start)} 开始的这次经期会被删除，'
          '对应的预测也会重新计算。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              '删除',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final err = await PeriodService.instance.deleteCycle(c.id!);
    if (!mounted) return;
    if (err != null) _toast(err);
    await _load(force: true);
  }

  // ==================== 设置 ====================

  Widget _buildSettingsCard(PeriodSnapshot snap) {
    final s = snap.settings;
    final names = characterConfigs.keys.toList();
    final companion = names.contains(s.companionName) ? s.companionName : null;

    return _Card(
      title: '设置',
      subtitle: '角色怎么记得你、怎么关心你',
      child: Column(
        children: [
          _SettingRow(
            label: '平均周期',
            child: _SmallDropdown<int>(
              value: s.cycleLength.clamp(21, 45).toInt(),
              items: [
                for (var i = 21; i <= 45; i++)
                  DropdownMenuItem(value: i, child: Text('$i 天')),
              ],
              onChanged: (v) {
                if (v == null) return;
                _saveSettings(s.copyWith(cycleLength: v));
              },
            ),
          ),
          const Divider(height: 20),
          _SettingRow(
            label: '经期长度',
            child: _SmallDropdown<int>(
              value: s.periodLength.clamp(3, 10).toInt(),
              items: [
                for (var i = 3; i <= 10; i++)
                  DropdownMenuItem(value: i, child: Text('$i 天')),
              ],
              onChanged: (v) {
                if (v == null) return;
                _saveSettings(s.copyWith(periodLength: v));
              },
            ),
          ),
          const Divider(height: 20),
          _SettingRow(
            label: '专属关心角色',
            child: _SmallDropdown<String?>(
              value: companion,
              hint: '选择角色',
              items: [
                for (final name in names)
                  DropdownMenuItem(value: name, child: Text(name)),
              ],
              onChanged: (v) {
                _saveSettings(
                  v == null
                      ? s.copyWith(clearCompanion: true)
                      : s.copyWith(companionName: v),
                );
              },
            ),
          ),
          const Divider(height: 20),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              '经期关心',
              style: TextStyle(fontSize: 14, color: AppColors.ink),
            ),
            subtitle: const Text(
              '经期、推迟、不规律时让角色来问问你',
              style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
            activeColor: AppColors.pink,
            value: s.careEnabled,
            onChanged: (v) => _saveSettings(s.copyWith(careEnabled: v)),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              '经期前 2 天提醒',
              style: TextStyle(fontSize: 14, color: AppColors.ink),
            ),
            activeColor: AppColors.pink,
            value: s.notifyBefore,
            onChanged: (v) => _saveSettings(s.copyWith(notifyBefore: v)),
          ),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: const Text(
              '排卵期说一句',
              style: TextStyle(fontSize: 14, color: AppColors.ink),
            ),
            subtitle: const Text(
              '只提身体状态，不提怀孕 / 避孕',
              style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
            activeColor: AppColors.pink,
            value: s.notifyOvulation,
            onChanged: (v) => _saveSettings(s.copyWith(notifyOvulation: v)),
          ),
        ],
      ),
    );
  }

  Future<void> _saveSettings(PeriodSettings next) async {
    final err = await PeriodService.instance.saveSettings(next);
    if (!mounted) return;
    if (err != null) _toast(err);
    await _load(force: true);
  }

  // ==================== 某一天 ====================

  Future<void> _openDaySheet(PeriodSnapshot snap, DateTime day) async {
    final existing = snap.logFor(day);
    final a = snap.analysis;

    String? flow = existing?.flow;
    final symptoms = <String>{...?existing?.symptoms};
    final moods = <String>{...?existing?.moods};
    final tempCtrl = TextEditingController(
      text: existing?.temperature?.toString() ?? '',
    );
    final weightCtrl = TextEditingController(
      text: existing?.weight?.toString() ?? '',
    );
    final noteCtrl = TextEditingController(text: existing?.note ?? '');

    final periodDayInfo = _periodDayLabel(a, day);

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.cream,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(AppRadius.lg)),
      ),
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (context, setSheet) {
            return Padding(
              padding: EdgeInsets.only(
                left: 20,
                right: 20,
                top: 18,
                bottom: MediaQuery.of(context).viewInsets.bottom + 24,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${periodMonthDay(day)} ${periodWeekday(day)}',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.ink,
                                ),
                              ),
                              if (periodDayInfo != null)
                                Text(
                                  periodDayInfo,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.pinkDeep,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        IconButton(
                          onPressed: () => Navigator.pop(sheetContext),
                          icon: const Icon(Icons.close_rounded),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    const _SheetLabel('流量'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: periodFlowOptions.map((f) {
                        final selected = flow == f;
                        return _SelectChip(
                          label: f,
                          selected: selected,
                          onTap: () => setSheet(() {
                            flow = selected ? null : f;
                          }),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    const _SheetLabel('症状'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: periodSymptomOptions.map((s) {
                        final selected = symptoms.contains(s);
                        return _SelectChip(
                          label: s,
                          selected: selected,
                          onTap: () => setSheet(() {
                            if (selected) {
                              symptoms.remove(s);
                            } else {
                              symptoms.add(s);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    const _SheetLabel('情绪'),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: periodMoodOptions.map((m) {
                        final selected = moods.contains(m);
                        return _SelectChip(
                          label: m,
                          selected: selected,
                          onTap: () => setSheet(() {
                            if (selected) {
                              moods.remove(m);
                            } else {
                              moods.add(m);
                            }
                          }),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: tempCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: '基础体温 °C',
                              hintText: '如 36.5',
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: TextField(
                            controller: weightCtrl,
                            keyboardType: const TextInputType.numberWithOptions(
                              decimal: true,
                            ),
                            decoration: const InputDecoration(
                              labelText: '体重 kg',
                              hintText: '如 50.2',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: noteCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        labelText: '备注',
                        hintText: '今天怎么样？',
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: _GhostButton(
                            text: '设为开始日',
                            onTap: () async {
                              Navigator.pop(sheetContext);
                              await _markStart(day);
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _GhostButton(
                            text: '设为结束日',
                            onTap: () async {
                              Navigator.pop(sheetContext);
                              await _markEnd(day);
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _PrimaryButton(
                      text: '保存这一天',
                      onTap: () async {
                        final log = PeriodDayLog(
                          date: day,
                          flow: flow,
                          symptoms: symptoms.toList(),
                          moods: moods.toList(),
                          temperature: _parseDouble(tempCtrl.text),
                          weight: _parseDouble(weightCtrl.text),
                          note: noteCtrl.text.trim().isEmpty
                              ? null
                              : noteCtrl.text.trim(),
                        );
                        Navigator.pop(sheetContext);
                        final err = await PeriodService.instance.saveDayLog(
                          log,
                        );
                        if (err != null) _toast(err);
                        await _load(force: true);
                      },
                    ),
                    if (existing != null) ...[
                      const SizedBox(height: 8),
                      TextButton(
                        onPressed: () async {
                          Navigator.pop(sheetContext);
                          final err = await PeriodService.instance.deleteDayLog(
                            day,
                          );
                          if (err != null) _toast(err);
                          await _load(force: true);
                        },
                        child: const Text(
                          '删除这一天的记录',
                          style: TextStyle(color: AppColors.inkSoft),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );

    tempCtrl.dispose();
    weightCtrl.dispose();
    noteCtrl.dispose();
  }

  String? _periodDayLabel(PeriodAnalysis a, DateTime day) {
    if (a.inPeriod && a.activeStart != null) {
      if (!day.isBefore(a.activeStart!) && !day.isAfter(a.today)) {
        final n = periodDaysBetween(a.activeStart!, day) + 1;
        return '经期第 $n 天';
      }
    }
    for (final c in a.cycles) {
      final end = c.end;
      if (end == null) continue;
      if (!day.isBefore(c.start) && !day.isAfter(end)) {
        final n = periodDaysBetween(c.start, day) + 1;
        return '经期第 $n 天';
      }
    }
    if (a.isPredictedPeriodDay(day)) return '预测经期';
    if (a.isOvulationDay(day)) return '预测排卵日';
    if (a.isFertileDay(day)) return '易孕窗口';
    if (a.isPmsDay(day)) return '经前';
    return null;
  }

  double? _parseDouble(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return null;
    return double.tryParse(text);
  }
}

// ==================== 通用组件 ====================

class _Card extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final Widget child;

  const _Card({
    required this.title,
    this.subtitle,
    this.trailing,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine.withOpacity(0.45)),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 12),
          child,
        ],
      ),
    );
  }
}

class _PrimaryButton extends StatelessWidget {
  final String text;
  final VoidCallback onTap;

  const _PrimaryButton({required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: ElevatedButton(
        onPressed: onTap,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppColors.pink,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
        ),
        child: Text(
          text,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
        ),
      ),
    );
  }
}

class _GhostButton extends StatelessWidget {
  final String text;
  final VoidCallback onTap;

  const _GhostButton({required this.text, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 42,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.pinkDeep,
          side: const BorderSide(color: AppColors.pinkLine),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
        ),
        child: Text(
          text,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}

class _WeekLabel extends StatelessWidget {
  final String text;
  const _WeekLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Center(
        child: Text(
          text,
          style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
        ),
      ),
    );
  }
}

class _MonthNav extends StatelessWidget {
  final IconData icon;
  final VoidCallback onTap;
  const _MonthNav({required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: AppColors.pinkSoft,
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Icon(icon, size: 18, color: AppColors.pinkDeep),
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;
  final String label;
  const _LegendDot({required this.color, required this.label});

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
        ),
      ],
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final String? unit;

  const _StatTile({required this.label, required this.value, this.unit});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
      decoration: BoxDecoration(
        color: AppColors.cream,
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 4),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Flexible(
                child: Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: AppColors.ink,
                  ),
                ),
              ),
              if (unit != null) ...[
                const SizedBox(width: 3),
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(
                    unit!,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class _HintBar extends StatelessWidget {
  final String text;
  const _HintBar({required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFF6EC),
        borderRadius: BorderRadius.circular(AppRadius.sm),
      ),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          color: Color(0xFFA5794F),
          height: 1.5,
        ),
      ),
    );
  }
}

class _TrendBlock extends StatelessWidget {
  final String label;
  final String unit;
  final Color color;
  final List<double> values;

  const _TrendBlock({
    required this.label,
    required this.unit,
    required this.color,
    required this.values,
  });

  @override
  Widget build(BuildContext context) {
    final last = values.isEmpty ? null : values.last;
    final minV = values.isEmpty ? null : values.reduce((a, b) => a < b ? a : b);
    final maxV = values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
            ),
            if (last != null)
              Text(
                '${last.toStringAsFixed(1)}$unit',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
          ],
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 72,
          width: double.infinity,
          child: values.length < 2
              ? Center(
                  child: Text(
                    '多记几天就能看到趋势（${values.length}/2）',
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.inkSoft,
                    ),
                  ),
                )
              : CustomPaint(
                  painter: _TrendPainter(values: values, color: color),
                ),
        ),
        if (values.length >= 2 && minV != null && maxV != null)
          Text(
            '最低 ${minV.toStringAsFixed(1)} · 最高 ${maxV.toStringAsFixed(1)}$unit',
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
          ),
      ],
    );
  }
}

class _TrendPainter extends CustomPainter {
  final List<double> values;
  final Color color;

  _TrendPainter({required this.values, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final range = (maxV - minV).abs() < 0.01 ? 1.0 : maxV - minV;

    final dx = size.width / (values.length - 1);
    final points = <Offset>[];
    for (var i = 0; i < values.length; i++) {
      final x = dx * i;
      final y =
          size.height - 6 - ((values[i] - minV) / range) * (size.height - 12);
      points.add(Offset(x, y));
    }

    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    final path = Path()..moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(path, line);

    final dot = Paint()..color = color;
    for (final p in points) {
      canvas.drawCircle(p, 2.6, dot);
    }

    final guide = Paint()
      ..color = color.withOpacity(0.15)
      ..strokeWidth = 1;
    canvas.drawLine(
      Offset(0, size.height - 4),
      Offset(size.width, size.height - 4),
      guide,
    );
  }

  @override
  bool shouldRepaint(covariant _TrendPainter oldDelegate) {
    if (oldDelegate.color != color) return true;
    if (oldDelegate.values.length != values.length) return true;
    for (var i = 0; i < values.length; i++) {
      if (oldDelegate.values[i] != values[i]) return true;
    }
    return false;
  }
}

class _DateField extends StatelessWidget {
  final String label;
  final DateTime? value;
  final String? hint;
  final VoidCallback onTap;

  const _DateField({
    required this.label,
    required this.value,
    required this.onTap,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.sm),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.sm),
          border: Border.all(color: AppColors.line),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
            const Spacer(),
            Text(
              value == null ? (hint ?? '选择日期') : periodMonthDay(value!),
              style: TextStyle(
                fontSize: 13.5,
                color: value == null ? AppColors.inkSoft : AppColors.ink,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 4),
            const Icon(
              Icons.calendar_today_outlined,
              size: 15,
              color: AppColors.inkSoft,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingRow extends StatelessWidget {
  final String label;
  final Widget child;

  const _SettingRow({required this.label, required this.child});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 14, color: AppColors.ink),
          ),
        ),
        child,
      ],
    );
  }
}

class _SmallDropdown<T> extends StatelessWidget {
  final T? value;
  final String? hint;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?> onChanged;

  const _SmallDropdown({
    required this.value,
    required this.items,
    required this.onChanged,
    this.hint,
  });

  @override
  Widget build(BuildContext context) {
    return DropdownButtonHideUnderline(
      child: DropdownButton<T>(
        value: value,
        hint: hint == null
            ? null
            : Text(
                hint!,
                style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
        items: items,
        onChanged: onChanged,
        isDense: true,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        dropdownColor: AppColors.white,
        style: const TextStyle(fontSize: 13, color: AppColors.ink),
      ),
    );
  }
}

class _SelectChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _SelectChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.pill),
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? AppColors.pink : AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.pill),
          border: Border.all(color: selected ? AppColors.pink : AppColors.line),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            color: selected ? Colors.white : AppColors.ink,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ),
    );
  }
}

class _SheetLabel extends StatelessWidget {
  final String text;
  const _SheetLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.ink,
        ),
      ),
    );
  }
}
