import 'package:flutter/foundation.dart';

import '../global.dart';
import 'preferences_service.dart';
import 'system_integration_service.dart';

/// 纪念日：桌面小组件显示「在一起第 N 天」。
///
/// 起始日期存在账号级偏好里（会跟云端同步），没设过就默认从今天开始。
class AnniversaryService {
  AnniversaryService._();
  static final AnniversaryService instance = AnniversaryService._();

  static const String _avatar = 'assets/image/lili.png';

  bool get enabled =>
      PreferencesService.instance.globalBool(PrefKeys.sysAnniversary);

  DateTime startDate() {
    final raw = PreferencesService.instance.globalString(
      PrefKeys.anniversaryDate,
      '',
    );
    final parsed = DateTime.tryParse(raw);
    if (parsed != null) {
      return DateTime(parsed.year, parsed.month, parsed.day);
    }
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  /// 第 1 天 = 起始当天（不显示「第 0 天」）
  int daysTogether([DateTime? now]) {
    final today = now ?? DateTime.now();
    final start = startDate();
    final days = DateTime(
      today.year,
      today.month,
      today.day,
    ).difference(start).inDays;
    return days < 0 ? 1 : days + 1;
  }

  Future<void> setStartDate(DateTime date) async {
    final key = _dateKey(DateTime(date.year, date.month, date.day));
    await PreferencesService.instance.setGlobalString(
      PrefKeys.anniversaryDate,
      key,
    );
    await sync();
  }

  /// 没设过日期时，把今天写进去，这样明天就是「第 2 天」
  Future<void> ensureStartDate() async {
    final raw = PreferencesService.instance.globalString(
      PrefKeys.anniversaryDate,
      '',
    );
    if (DateTime.tryParse(raw) != null) return;
    await PreferencesService.instance.setGlobalString(
      PrefKeys.anniversaryDate,
      _dateKey(DateTime.now()),
    );
  }

  Future<void> sync() async {
    final services = SystemIntegrationService.instance;
    if (!services.supported) return;

    // 没登录时不要显示「第 N 天」，保持未开启；已登录才写真实数据
    if (currentUserId.isEmpty) {
      await services.updateDaysWidget(enabled: false, title: '陪着你', days: 0);
      return;
    }

    if (enabled) {
      await ensureStartDate();
    }
    final start = startDate();
    await services.updateDaysWidget(
      enabled: enabled,
      title: '陪着你',
      days: daysTogether(),
      subtitle: '从 ${_display(start)} 开始',
      avatar: _avatar,
    );
  }

  String _dateKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  String _display(DateTime d) =>
      '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';

  @visibleForTesting
  int daysBetweenForTest(DateTime start, DateTime today) {
    final s = DateTime(start.year, start.month, start.day);
    final t = DateTime(today.year, today.month, today.day);
    final days = t.difference(s).inDays;
    return days < 0 ? 1 : days + 1;
  }
}
