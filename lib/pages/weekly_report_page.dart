import 'package:flutter/material.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/services/weekly_report_service.dart';

/// 这周的关系周报
///
/// 不做数据面板，只回答几件事：
/// 这周和谁说得最多、谁还在等你、哪天群里最热闹、
/// 打了多久电话、以及一句写给下周的话。
class WeeklyReportPage extends StatefulWidget {
  const WeeklyReportPage({super.key});

  @override
  State<WeeklyReportPage> createState() => _WeeklyReportPageState();
}

class _WeeklyReportPageState extends State<WeeklyReportPage> {
  WeeklyReport? _report;
  bool _loading = true;
  bool _refreshing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load({bool force = false}) async {
    if (force) setState(() => _refreshing = true);
    try {
      final report = await WeeklyReportService.instance.loadOrBuild(
        force: force,
      );
      if (!mounted) return;
      setState(() {
        _report = report;
        _loading = false;
        _refreshing = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
      });
    }
  }

  String _duration(int seconds) {
    if (seconds <= 0) return '0 分钟';
    final m = seconds ~/ 60;
    if (m < 1) return '$seconds 秒';
    if (m < 60) return '$m 分钟';
    return '${m ~/ 60} 小时 ${m % 60} 分';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            size: 20,
            color: AppColors.ink,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          '这周',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
        actions: [
          IconButton(
            tooltip: '重新生成',
            onPressed: _refreshing ? null : () => _load(force: true),
            icon: _refreshing
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 1.8),
                  )
                : const Icon(Icons.refresh, size: 20, color: AppColors.inkSoft),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _buildBody(),
    );
  }

  Widget _buildBody() {
    final r = _report;
    if (r == null || r.isEmpty) return _buildEmpty();

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 32),
      children: [
        _buildHero(r),
        const SizedBox(height: 14),
        if (r.waitingName.isNotEmpty) ...[
          _buildWaiting(r),
          const SizedBox(height: 14),
        ],
        if (r.busiestNightCount > 0) ...[
          _buildNight(r),
          const SizedBox(height: 14),
        ],
        _buildNumbers(r),
        if (r.habitDays > 0 ||
            r.focusCount > 0 ||
            r.diaryCount > 0 ||
            r.musicCount > 0) ...[
          const SizedBox(height: 14),
          _buildActivity(r),
        ],
        const SizedBox(height: 14),
        _buildRank(r),
        if (r.line.isNotEmpty) ...[const SizedBox(height: 18), _buildLine(r)],
        const SizedBox(height: 22),
        Center(
          child: Text(
            '周报每周日 20:00 自动生成',
            style: TextStyle(
              fontSize: 11,
              color: AppColors.inkSoft.withValues(alpha: 0.8),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 46),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(
              Icons.calendar_today_outlined,
              size: 32,
              color: AppColors.pinkLine,
            ),
            const SizedBox(height: 14),
            const Text(
              '这周还没怎么说话',
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w500,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '去聊几句吧。周报会记住你们说过的每一句，\n哪怕只是「在干嘛」。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.7,
                color: AppColors.inkSoft,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child, EdgeInsets? padding}) {
    return Container(
      padding: padding ?? const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: AppShadow.card,
      ),
      child: child,
    );
  }

  Widget _label(String text) {
    return Text(
      text,
      style: const TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: AppColors.inkSoft,
        letterSpacing: 1.2,
      ),
    );
  }

  Widget _buildHero(WeeklyReport r) {
    final avatar = AlianImage[r.closestName];
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              _label(r.rangeText),
              const Spacer(),
              Text(
                '共 ${r.total} 句',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.inkSoft,
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (r.closestName.isEmpty)
            const Text(
              '这周你把话分给了很多人。',
              style: TextStyle(fontSize: 17, height: 1.5, color: AppColors.ink),
            )
          else
            Row(
              children: [
                ClipOval(
                  child: Container(
                    width: 52,
                    height: 52,
                    color: AppColors.pinkSoft,
                    child: avatar == null
                        ? const Icon(Icons.person, color: AppColors.pinkDeep)
                        : Image.asset(
                            avatar,
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.person,
                              color: AppColors.pinkDeep,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '这周和 ${r.closestName} 说得最多',
                        style: const TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${r.closestCount} 条消息',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.pinkDeep,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _buildWaiting(WeeklyReport r) {
    return _card(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(
              color: AppColors.pinkSoft,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.chat_bubble_outline,
              size: 16,
              color: AppColors.pinkDeep,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${r.waitingName} 还在等你',
                  style: const TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '这周最后一句话是 TA 说的。回一句，别让它停在周末。',
                  style: const TextStyle(
                    fontSize: 12.5,
                    height: 1.6,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNight(WeeklyReport r) {
    final at = r.busiestNight;
    final date = at == null ? '' : '${at.month}月${at.day}日';
    final who = r.busiestNightWho.isEmpty ? '' : '，${r.busiestNightWho} 最活跃';
    return _card(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: const BoxDecoration(
              color: AppColors.creamDeep,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.nightlight_round,
              size: 16,
              color: AppColors.inkSoft,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '群里最热闹的一晚是 $date',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  '${r.busiestNightCount} 条消息$who',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNumbers(WeeklyReport r) {
    return _card(
      padding: const EdgeInsets.symmetric(vertical: 18),
      child: Row(
        children: [
          _number(
            _duration(r.callSeconds),
            '通话',
            r.callCount > 0 ? '${r.callCount} 次' : '',
          ),
          _sep(),
          _number('${r.gifts}', '礼物', r.gifts > 0 ? '你送的' : ''),
          _sep(),
          _number('${r.transfers}', '转账', r.transfers > 0 ? '偷偷塞的' : ''),
        ],
      ),
    );
  }

  Widget _buildActivity(WeeklyReport r) {
    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('这周也在好好生活'),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              if (r.habitDays > 0)
                _chip('打卡 ${r.habitDays} 天（连续 ${r.habitStreak} 天）'),
              if (r.focusMinutes > 0)
                _chip('专注 ${r.focusMinutes} 分钟（${r.focusCount} 个番茄）'),
              if (r.diaryCount > 0) _chip('写了 ${r.diaryCount} 篇日记'),
              if (r.musicCount > 0) _chip('听歌 ${r.musicCount} 次'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _chip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: AppColors.creamDeep,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 12, color: AppColors.ink),
      ),
    );
  }

  Widget _sep() => Container(width: 0.6, height: 32, color: AppColors.line);

  Widget _number(String value, String label, String hint) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
          ),
          if (hint.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              hint,
              style: TextStyle(
                fontSize: 10,
                color: AppColors.inkSoft.withValues(alpha: 0.75),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildRank(WeeklyReport r) {
    final list = r.perCharacter.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    if (list.isEmpty) return const SizedBox.shrink();
    final max = list.first.value;

    return _card(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _label('这周的话，都分给了谁'),
          const SizedBox(height: 14),
          for (var i = 0; i < list.length; i++) ...[
            if (i > 0) const SizedBox(height: 11),
            Row(
              children: [
                SizedBox(
                  width: 46,
                  child: Text(
                    list[i].key,
                    style: const TextStyle(
                      fontSize: 12.5,
                      color: AppColors.ink,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                    child: LinearProgressIndicator(
                      value: max <= 0 ? 0 : list[i].value / max,
                      minHeight: 6,
                      backgroundColor: AppColors.creamDeep,
                      valueColor: AlwaysStoppedAnimation(
                        i == 0 ? AppColors.pinkDeep : AppColors.pinkLine,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                SizedBox(
                  width: 34,
                  child: Text(
                    '${list[i].value}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildLine(WeeklyReport r) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFF1F5), Color(0xFFFFFBF7)],
        ),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.pinkLine),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '下周一句',
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppColors.pinkDeep,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 9),
          Text(
            r.line,
            style: const TextStyle(
              fontSize: 15.5,
              height: 1.7,
              color: AppColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}
