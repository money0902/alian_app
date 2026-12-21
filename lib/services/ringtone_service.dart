import 'dart:io';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 铃声设置：来电铃声（TA 打给我）、去电回铃音（我打给 TA）。
///
/// 取值约定：
/// - `''`        静音（默认）
/// - `asset:...` 内置资源
/// - `file:...`  用户从本机选的文件（已复制到 App 目录，路径稳定）
///
/// 没有内置可用素材时保持静音即可，用户随时可以从本机补一个音频文件。
class RingtoneService {
  RingtoneService._();
  static final RingtoneService instance = RingtoneService._();

  static const String keyIncoming = 'ringtone_incoming';
  static const String keyOutgoing = 'ringtone_outgoing';

  /// 内置候选（assets/music 下真实存在的文件）
  static const List<Map<String, String>> builtin = [
    {'label': '小幸运', 'value': 'asset:assets/music/小幸运.mp3'},
  ];

  final AudioPlayer _player = AudioPlayer();
  String? _playingValue;
  int _seq = 0;

  Future<String> incoming() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyIncoming) ?? '';
  }

  Future<String> outgoing() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(keyOutgoing) ?? '';
  }

  Future<void> setIncoming(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyIncoming, value);
  }

  Future<void> setOutgoing(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(keyOutgoing, value);
  }

  /// 来电铃声（对方打来）
  Future<void> playIncoming() async {
    await _play(await incoming());
  }

  /// 去电回铃音（我打过去）
  Future<void> playOutgoing() async {
    await _play(await outgoing());
  }

  /// 设置页试听
  Future<void> preview(String value) async {
    await _play(value);
    // 试听 6 秒自动停，避免用户忘了关
    Future.delayed(const Duration(seconds: 6), () {
      if (_playingValue == value) stop();
    });
  }

  Future<void> stop() async {
    _seq++;
    _playingValue = null;
    try {
      await _player.stop();
    } catch (_) {}
  }

  Future<void> _play(String value) async {
    await stop();
    if (value.isEmpty) return;
    // stop() 会打断还没真正开始的播放，避免「已接听却还在响」
    final token = _seq;
    _playingValue = value;
    try {
      await _player.setReleaseMode(ReleaseMode.loop);
      if (token != _seq) return;
      if (value.startsWith('asset:')) {
        // AssetSource 会自己补 `assets/` 前缀，这里要去掉
        var path = value.substring(6);
        if (path.startsWith('assets/')) path = path.substring(7);
        await _player.play(AssetSource(path));
      } else if (value.startsWith('file:')) {
        final path = value.substring(5);
        if (!File(path).existsSync()) {
          debugPrint('铃声文件不存在: $path');
          return;
        }
        await _player.play(DeviceFileSource(path));
      }
    } catch (e) {
      debugPrint('铃声播放失败: $e');
    }
  }

  /// 把用户选的文件复制到 App 目录，返回可持久保存的 `file:` 值。
  Future<String?> importFile(String sourcePath) async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      final ringDir = Directory('${dir.path}/ringtones');
      if (!ringDir.existsSync()) ringDir.createSync(recursive: true);
      final name = sourcePath.split(Platform.pathSeparator).last;
      final target = File(
        '${ringDir.path}/${DateTime.now().millisecondsSinceEpoch}_$name',
      );
      await File(sourcePath).copy(target.path);
      return 'file:${target.path}';
    } catch (e) {
      debugPrint('铃声导入失败: $e');
      return null;
    }
  }

  /// 给设置页显示的名字
  static String labelOf(String value) {
    if (value.isEmpty) return '静音';
    if (value.startsWith('asset:')) {
      final path = value.substring(6);
      for (final item in builtin) {
        if (item['value'] == value) return item['label']!;
      }
      return path.split('/').last;
    }
    if (value.startsWith('file:')) {
      final path = value.substring(5);
      final name = path.split(Platform.pathSeparator).last;
      // 去掉导入时加的时间戳前缀
      final idx = name.indexOf('_');
      return idx > 0 && idx < name.length - 1 ? name.substring(idx + 1) : name;
    }
    return value;
  }

  void dispose() {
    _player.dispose();
  }
}
