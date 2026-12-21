import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/constants.dart';

/// 把本机图片转成云端可访问的 URL。
///
/// 之前头像 / 聊天图片 / 朋友圈图片都是直接把本机路径写进数据库，
/// 换设备就变成空白。现在统一走这里：压缩后的文件上传到 alian_image 桶，
/// 数据库只存公开 URL。
class CloudMediaService {
  CloudMediaService._();

  static final CloudMediaService instance = CloudMediaService._();

  static bool isRemote(String? pathOrUrl) =>
      pathOrUrl != null &&
      (pathOrUrl.startsWith('http://') || pathOrUrl.startsWith('https://'));

  /// 上传本机图片，返回公开 URL；失败或文件不存在返回 null。
  /// 已经是 http URL 时原样返回。
  Future<String?> uploadImage(
    String? localPath, {
    String folder = 'user',
  }) async {
    if (localPath == null || localPath.trim().isEmpty) return null;
    if (isRemote(localPath)) return localPath;

    final file = File(localPath);
    if (!await file.exists()) return null;

    try {
      final bytes = await file.readAsBytes();
      final ext = _extensionOf(localPath);
      final uid = currentUserId.isEmpty ? 'anon' : currentUserId;
      final name =
          '$folder/${uid}_${DateTime.now().millisecondsSinceEpoch}_${Random().nextInt(9999)}.$ext';
      final storage = Supabase.instance.client.storage.from(alianimage);
      await storage.uploadBinary(
        name,
        bytes,
        fileOptions: FileOptions(contentType: _mimeOf(ext), upsert: true),
      );
      return storage.getPublicUrl(name);
    } catch (e) {
      debugPrint('图片上传失败($localPath): $e');
      return null;
    }
  }

  /// 上传失败就退回原来的本机路径，保证本机仍然能看见
  Future<String> uploadImageOrLocal(
    String? localPath, {
    String folder = 'user',
  }) async {
    if (localPath == null) return '';
    final remote = await uploadImage(localPath, folder: folder);
    return remote ?? localPath;
  }

  static String _extensionOf(String path) {
    final slash = path.lastIndexOf(RegExp(r'[/\\]'));
    final dot = path.lastIndexOf('.');
    if (dot <= slash || dot == path.length - 1) return 'jpg';
    var ext = path.substring(dot + 1).toLowerCase();
    if (ext == 'jpeg' || ext == 'jfif') ext = 'jpg';
    if (ext.length > 5 || ext.contains('/')) return 'jpg';
    return ext;
  }

  static String _mimeOf(String ext) {
    switch (ext) {
      case 'png':
        return 'image/png';
      case 'webp':
        return 'image/webp';
      case 'gif':
        return 'image/gif';
      case 'heic':
        return 'image/heic';
      case 'heif':
        return 'image/heif';
      case 'bmp':
        return 'image/bmp';
      case 'jpg':
      default:
        return 'image/jpeg';
    }
  }
}
