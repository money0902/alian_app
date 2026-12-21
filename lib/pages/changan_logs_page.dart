import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'changan_service.dart';

const Map<String, String> _typeLabels = {
  'adjust': '调整',
  'today_recover': '今日恢复',
  'special_recover': '特殊情况',
  'sleep_log': '睡眠记录',
  'checkin': '签到',
};

class ChanganLogsPage extends StatefulWidget {
  const ChanganLogsPage({super.key});

  @override
  State<ChanganLogsPage> createState() => _ChanganLogsPageState();
}

class _ChanganLogsPageState extends State<ChanganLogsPage> {
  List<Map<String, dynamic>> _logs = [];
  Map<int, ChanganTracker> _trackerMap = {};
  bool _loading = true;
  String _filter = '全部';

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final trackers = await loadChanganTrackers();
    final logs = await loadChanganLogs();
    if (!mounted) return;
    setState(() {
      _trackerMap = {for (final t in trackers) t.dbId!: t};
      _logs = logs;
      _loading = false;
    });
  }

  String _fmtTime(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return '';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filter == '全部'
        ? _logs
        : _logs
              .where((l) => (l['log_type'] ?? '').toString() == _filter)
              .toList();
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        title: const Text(
          '流水账',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                _buildFilterChips(),
                Expanded(
                  child: filtered.isEmpty
                      ? const Center(
                          child: Text(
                            '暂无记录',
                            style: TextStyle(
                              color: AppColors.inkSoft,
                              fontSize: 15,
                            ),
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: filtered.length,
                          itemBuilder: (c, i) => _buildLogItem(filtered[i]),
                        ),
                ),
              ],
            ),
    );
  }

  Widget _buildFilterChips() {
    const types = ['全部', '调整', '今日恢复', '特殊情况', '睡眠记录', '签到'];
    return SizedBox(
      height: 48,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        itemCount: types.length,
        itemBuilder: (c, i) {
          final sel = _filter == types[i];
          return GestureDetector(
            onTap: () => setState(() => _filter = types[i]),
            child: Container(
              margin: const EdgeInsets.only(right: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: sel ? AppColors.pinkDeep : Colors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: AppColors.pinkDeep,
                  width: sel ? 0 : 1,
                ),
              ),
              child: Text(
                types[i],
                style: TextStyle(
                  fontSize: 13,
                  color: sel ? Colors.white : AppColors.ink,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLogItem(Map<String, dynamic> log) {
    final type = (log['log_type'] ?? '').toString();
    final tracker = _trackerMap[(log['tracker_id'] as num?)?.toInt()];
    final delta = ((log['delta'] as num?)?.toInt()) ?? 0;
    final after = ((log['value_after'] as num?)?.toInt()) ?? 0;
    final note = (log['note'] ?? '').toString();
    final trackerName = tracker != null
        ? '${tracker.icon} ${tracker.name}'
        : '未知';

    final String title;
    final Color titleColor;
    if (type == 'checkin' || type == 'sleep_log') {
      title = _typeLabels[type] ?? type;
      titleColor = tracker?.color ?? AppColors.pinkDeep;
    } else if (delta > 0) {
      title = '${_typeLabels[type] ?? type}  +$delta';
      titleColor = Colors.green;
    } else {
      title = '${_typeLabels[type] ?? type}  $delta';
      titleColor = const Color(0xFFE53935);
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(Icons.circle, size: 10, color: titleColor),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      trackerName,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.inkSoft,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _fmtTime((log['created_at'] ?? '').toString()),
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: titleColor,
                  ),
                ),
                Text(
                  '变化后：$after',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
                if (note.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '备注：$note',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
