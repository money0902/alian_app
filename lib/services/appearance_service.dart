import 'package:flutter/foundation.dart';

import 'preferences_service.dart';

/// 外观设置：字体大小（深色模式留待主题 token 化之后再做）。
///
/// 用 [fontLevel] 这个 ValueNotifier 通知 MaterialApp 重建，
/// 这样改完字体不用重启 App。
class AppearanceService {
  AppearanceService._();

  static final AppearanceService instance = AppearanceService._();

  static const String small = 'small';
  static const String normal = 'normal';
  static const String large = 'large';

  /// 'small' / 'normal' / 'large'
  final ValueNotifier<String> fontLevel = ValueNotifier<String>(normal);

  /// 对应 Flutter 的 textScaler 倍数。
  double get textScale {
    switch (fontLevel.value) {
      case small:
        return 0.9;
      case large:
        return 1.15;
      default:
        return 1.0;
    }
  }

  /// 启动时读一次（PreferencesService.warmUp 之后调用）。
  Future<void> load() async {
    final saved = PreferencesService.instance.globalString(
      PrefKeys.fontLevel,
      normal,
    );
    fontLevel.value = _normalize(saved);
  }

  Future<void> setFontLevel(String level) async {
    final value = _normalize(level);
    fontLevel.value = value;
    await PreferencesService.instance.setGlobalString(
      PrefKeys.fontLevel,
      value,
    );
  }

  String _normalize(String value) {
    return value == small || value == large ? value : normal;
  }

  /// 退出登录时恢复默认（磁盘由 UserSyncService 清理）。
  void reset() {
    fontLevel.value = normal;
  }
}
