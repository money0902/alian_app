import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 零依赖的本地崩溃日志。
///
/// 没有接 Sentry / Crashlytics 时，至少保证线上出错后能拿到一份可读的堆栈：
/// - 捕获 `FlutterError.onError`（build/layout/paint 等框架异常）
/// - 捕获 `PlatformDispatcher.onError`（未处理的异步异常）
/// - 写入 `<应用文档目录>/crash_logs/crash.log`，按大小轮转，最多保留 5 个文件
/// - 同一条异常 30 秒内只记一次，避免定时器错误刷爆磁盘
///
/// 以后要接 Sentry，只需在 [record] 里加一行上报，其余逻辑不用动。
class CrashLogService {
  CrashLogService._();

  static final CrashLogService instance = CrashLogService._();

  /// 单个日志文件的大小上限，超过就轮转。
  static const int _maxFileBytes = 256 * 1024;

  /// 最多保留的历史日志文件数（不含当前文件）。
  static const int _maxArchives = 5;

  /// 堆栈最多记录多少帧。
  static const int _maxStackFrames = 30;

  /// 同一条异常在这个时间窗口内只记一次。
  static const Duration _dedupeWindow = Duration(seconds: 30);

  bool _installed = false;
  Future<void> _writeChain = Future<void>.value();
  final Map<String, DateTime> _recentKeys = {};

  /// 在 `runApp` 之前调用一次。
  ///
  /// 放在 `WidgetsFlutterBinding.ensureInitialized()` 之后、其它初始化之前，
  /// 这样 Supabase / 资源预加载阶段的异常也能被记下来。
  Future<void> install() async {
    if (_installed) return;
    _installed = true;

    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) {
      // 先记盘，再走原有输出（debug 下控制台仍然能看到红字）
      unawaited(record(details.exception, details.stack, source: 'flutter'));
      if (previousOnError != null) {
        previousOnError(details);
      } else {
        FlutterError.presentError(details);
      }
    };

    PlatformDispatcher.instance.onError = (error, stack) {
      unawaited(record(error, stack, source: 'platform'));
      // 已经记录过了，不再让引擎重复处理
      return true;
    };
  }

  /// 主动记录一条异常。任何情况下都不会向外抛错。
  Future<void> record(
    Object error,
    StackTrace? stack, {
    String source = 'manual',
  }) {
    final entry = _format(error, stack, source);
    final key = _dedupeKey(error, stack);
    final now = DateTime.now();
    final last = _recentKeys[key];
    if (last != null && now.difference(last) < _dedupeWindow) {
      return Future<void>.value();
    }
    _recentKeys[key] = now;
    // 定期清理，避免 Map 无限增长
    if (_recentKeys.length > 64) {
      _recentKeys.removeWhere(
        (_, time) => now.difference(time) > _dedupeWindow,
      );
    }

    final task = _writeChain.then((_) => _append(entry));
    _writeChain = task.catchError((_) {});
    return task.catchError((_) {});
  }

  /// 读取最近的日志内容（默认最多 20000 字符），用于设置页展示/复制。
  Future<String> readRecent({int maxChars = 20000}) async {
    try {
      final file = await _logFile();
      if (!await file.exists()) return '';
      final content = await file.readAsString();
      if (content.length <= maxChars) return content;
      return content.substring(content.length - maxChars);
    } catch (_) {
      return '';
    }
  }

  /// 日志目录是否已有内容。
  Future<bool> hasLogs() async {
    try {
      final file = await _logFile();
      return await file.exists() && await file.length() > 0;
    } catch (_) {
      return false;
    }
  }

  /// 清空全部崩溃日志。
  Future<void> clear() async {
    try {
      final dir = await _logDir();
      if (!await dir.exists()) return;
      await for (final entity in dir.list()) {
        if (entity is File) {
          await entity.delete().catchError((_) => entity);
        }
      }
    } catch (_) {}
  }

  // ==================== 内部实现 ====================

  Future<Directory> _logDir() async {
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}crash_logs');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<File> _logFile() async {
    final dir = await _logDir();
    return File('${dir.path}${Platform.pathSeparator}crash.log');
  }

  Future<void> _append(String entry) async {
    try {
      final file = await _logFile();
      if (await file.exists() && await file.length() > _maxFileBytes) {
        await _rotate(file);
      }
      await file.writeAsString(entry, mode: FileMode.append, flush: true);
    } catch (_) {
      // 记日志本身失败就算了，绝不能再抛出去
    }
  }

  Future<void> _rotate(File file) async {
    try {
      final dir = file.parent;
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(':', '-')
          .replaceAll('.', '-');
      final archived = File(
        '${dir.path}${Platform.pathSeparator}crash_$stamp.log',
      );
      await file.rename(archived.path);

      final archives =
          (await dir
                  .list()
                  .where((e) => e is File && e.path.contains('crash_'))
                  .toList())
              .cast<File>()
            ..sort((a, b) => a.path.compareTo(b.path));
      while (archives.length > _maxArchives) {
        final oldest = archives.removeAt(0);
        await oldest.delete().catchError((_) => oldest);
      }
    } catch (_) {}
  }

  String _format(Object error, StackTrace? stack, String source) {
    final buffer = StringBuffer()
      ..writeln('===== ${DateTime.now().toIso8601String()} [$source] =====')
      ..writeln('platform: ${Platform.operatingSystem}')
      ..writeln(error.toString());

    if (stack != null) {
      final lines = stack.toString().trimRight().split('\n');
      final limited = lines.length > _maxStackFrames
          ? lines.sublist(0, _maxStackFrames)
          : lines;
      buffer.writeln(limited.join('\n'));
      if (lines.length > _maxStackFrames) {
        buffer.writeln('... (${lines.length - _maxStackFrames} more frames)');
      }
    }
    buffer.writeln('');
    return buffer.toString();
  }

  String _dedupeKey(Object error, StackTrace? stack) {
    final firstFrame = stack?.toString().split('\n').first ?? '';
    return '${error.runtimeType}|$error|$firstFrame';
  }
}
