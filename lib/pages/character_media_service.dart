import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/notification_service.dart';
import 'package:alian_app_2_0/services/user_sync_service.dart';
import 'weather_service.dart';

/// 角色"真人感"媒体服务：
/// - 随手拍照片生成（硅基流动 FLUX.1-schnell → 转存 Supabase Storage → 入库）
/// - 语音条生成（硅基流动 CosyVoice2 → 转存 → 入库）
/// - 每角色每日配额、每角色音色/语速/音量设置
class CharacterMediaService {
  static final CharacterMediaService instance = CharacterMediaService._();
  CharacterMediaService._();

  final Random _random = Random();

  // ==================== 音色设置 ====================

  String _voiceKey(String charName) => 'voice_${currentUserId}_$charName';
  String _speedKey(String charName) => 'voice_speed_${currentUserId}_$charName';
  String _gainKey(String charName) => 'voice_gain_${currentUserId}_$charName';

  Future<String> getVoice(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_voiceKey(charName)) ??
        defaultVoiceByCharacter[charName] ??
        'claire';
  }

  Future<double> getSpeed(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_speedKey(charName)) ?? 1.0;
  }

  Future<double> getGain(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getDouble(_gainKey(charName)) ?? 0.0;
  }

  Future<void> setVoice(String charName, String voiceId) async {
    await UserSyncService.instance.setString(_voiceKey(charName), voiceId);
  }

  Future<void> setSpeed(String charName, double speed) async {
    await UserSyncService.instance.setDouble(_speedKey(charName), speed);
  }

  Future<void> setGain(String charName, double gain) async {
    await UserSyncService.instance.setDouble(_gainKey(charName), gain);
  }

  Future<void> resetVoice(String charName) async {
    await UserSyncService.instance.remove(_voiceKey(charName));
    await UserSyncService.instance.remove(_speedKey(charName));
    await UserSyncService.instance.remove(_gainKey(charName));
  }

  // ==================== 每日配额 ====================

  String _today() {
    final now = DateTime.now();
    return '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
  }

  Future<int> photoCountToday(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(
          'photocount_${currentUserId}_${charName}_${_today()}',
        ) ??
        0;
  }

  Future<bool> canGeneratePhoto(String charName) async {
    return await photoCountToday(charName) < dailyPhotoLimit;
  }

  Future<void> _consumePhoto(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'photocount_${currentUserId}_${charName}_${_today()}';
    await prefs.setInt(key, (prefs.getInt(key) ?? 0) + 1);
  }

  /// 朋友圈图文配额（每角色每天 1 条，独立于单聊随手拍）
  Future<int> momentPhotoCountToday(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(
          'momentphoto_${currentUserId}_${charName}_${_today()}',
        ) ??
        0;
  }

  Future<bool> canPostMomentPhoto(String charName) async {
    return await momentPhotoCountToday(charName) < dailyMomentPhotoLimit;
  }

  Future<void> _consumeMomentPhoto(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'momentphoto_${currentUserId}_${charName}_${_today()}';
    await prefs.setInt(key, (prefs.getInt(key) ?? 0) + 1);
  }

  /// 生成一条朋友圈随手拍（不占单聊配额，独立每日 1 条）
  Future<Map<String, dynamic>?> generateMomentPhoto(
    String charName, {
    String? sceneHint,
  }) async {
    if (!await canPostMomentPhoto(charName)) {
      debugPrint('📷 $charName 今日朋友圈图文配额已用完');
      return null;
    }
    final photo = await generatePhoto(
      charName: charName,
      sceneHint: sceneHint,
      ignoreQuota: true,
    );
    if (photo == null) return null;
    await _consumeMomentPhoto(charName);
    return photo;
  }

  /// 按角色人设 + 照片场景生成朋友圈配文
  Future<String> generateMomentCaption(String charName, String scene) async {
    try {
      final res = await callOpenRouter(
        messages: [
          {'role': 'system', 'content': '你是一个朋友圈文案生成器'},
          {
            'role': 'user',
            'content':
                '你是$charName，刚拍了一张随手拍准备发朋友圈。'
                '照片里的场景是：$scene。'
                '请结合你的人设和当下心情写一句20字以内的中文配文，自然真实，'
                '不要表情符号，不要英文，不要乱码。直接输出配文。',
          },
        ],
      );
      if (res.statusCode == 200) {
        final data = json.decode(res.body);
        final caption = extractReply(data).trim();
        if (caption.isNotEmpty) {
          return caption.length > 40 ? caption.substring(0, 40) : caption;
        }
      }
    } catch (e) {
      debugPrint('朋友圈配文生成失败: $e');
    }
    return scene;
  }

  Future<int> voiceCountToday(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(
          'voicecount_${currentUserId}_${charName}_${_today()}',
        ) ??
        0;
  }

  Future<bool> canGenerateVoice(String charName) async {
    return await voiceCountToday(charName) < 20;
  }

  Future<void> _consumeVoice(String charName) async {
    final prefs = await SharedPreferences.getInstance();
    final key = 'voicecount_${currentUserId}_${charName}_${_today()}';
    await prefs.setInt(key, (prefs.getInt(key) ?? 0) + 1);
  }

  // ==================== 照片生成 ====================

  static const List<String> _scenes = [
    '在窗边喝着热咖啡，晨光洒在桌面上',
    '坐在书桌前，台灯下摊着笔记本',
    '厨房里刚做好的晚餐，热气还没散',
    '雨天趴在窗台看街上的雨',
    '刚洗完头，窝在沙发上抱着抱枕',
    '街角随手拍的一张黄昏',
    '阳台上的绿植和晾着的衣服',
    '便利店里买的一杯热饮',
    '被窝里只露出半张脸和手机屏幕',
    '公园长椅上，脚边放着刚买的书',
    '地铁上靠窗的位置，窗外是飞驰的灯',
    '夜里下楼散步，路灯把影子拉得很长',
    '桌上的宵夜和一罐汽水',
    '刚剪完头发，对着镜子拍的后脑勺',
  ];

  /// 组装生图提示词：角色气质 + 生活场景 + 手机随手拍质感
  Future<Map<String, String>> _buildPhotoPrompt(
    String charName, {
    String? sceneHint,
  }) async {
    final config = characterConfigs[charName];
    final gender = config?.gender ?? '男生';
    String setting = '';
    if (config != null) {
      try {
        final res = await Supabase.instance.client
            .from(settingTable)
            .select('base_setting')
            .eq('character_id', config.dbCharId)
            .maybeSingle();
        setting = (res?['base_setting'] ?? '').toString();
        if (setting.length > 120) setting = setting.substring(0, 120);
      } catch (_) {}
    }

    String scene = sceneHint ?? _scenes[_random.nextInt(_scenes.length)];
    // 天气联动：下雨/下雪时优先雨天场景
    try {
      final weather = await WeatherService().getWeather().timeout(
        const Duration(seconds: 8),
      );
      final rainy = weather.contains('雨') || weather.contains('雪');
      if (sceneHint == null && rainy) {
        scene = _random.nextBool()
            ? '雨天趴在窗台看街上的雨，玻璃上有水痕'
            : '撑着伞走在雨里的街角，路灯倒映在积水里';
      } else if (sceneHint == null && weather.contains('晴')) {
        scene = _scenes[_random.nextInt(6)]; // 晴天偏向室内外日常
      }
    } catch (_) {}

    final style = (gender.contains('女'))
        ? 'young woman, casual clothes, no makeup, real everyday life'
        : 'young man, casual clothes, real everyday life';

    final prompt =
        'candid smartphone snapshot, first person point of view, $style, $scene, '
        'natural lighting, film grain, slight motion blur, unposed, authentic, '
        'vertical composition, no text, no watermark, no face close-up, face partially hidden or from behind'
        '${setting.isNotEmpty ? ', $setting' : ''}';
    return {'prompt': prompt, 'scene': scene};
  }

  static String? _workingImageModel;

  /// 按回退链请求生图，返回临时 URL（硅基流动的模型会不定期被禁用）
  Future<String?> _requestImageUrl(String prompt) async {
    final models = <String>[
      if (_workingImageModel != null) _workingImageModel!,
      ...imageGenModels.where((m) => m != _workingImageModel),
    ];
    for (final model in models) {
      try {
        final res = await http
            .post(
              Uri.parse(imageGenUrl),
              headers: {
                "Authorization": "Bearer $siliconflowApiKey",
                "Content-Type": "application/json",
              },
              body: json.encode({
                "model": model,
                "prompt": prompt,
                "image_size": "768x1024",
                "batch_size": 1,
                "num_inference_steps": 4,
                "guidance_scale": 2.5,
                "seed": _random.nextInt(999999999),
              }),
            )
            .timeout(const Duration(seconds: 120));

        if (res.statusCode == 200) {
          final data = json.decode(utf8.decode(res.bodyBytes));
          final images = data['images'] ?? data['data'];
          if (images is List && images.isNotEmpty) {
            final url = (images.first['url'] ?? '').toString();
            if (url.isNotEmpty) {
              if (_workingImageModel != model) {
                debugPrint('📷 生图模型切换为: $model');
                _workingImageModel = model;
              }
              return url;
            }
          }
          debugPrint('📷 生图返回为空[$model]');
          continue;
        }

        debugPrint('📷 生图失败[$model](${res.statusCode}): ${res.body}');
        // 只有「Key 无效 / 余额不足」才没必再换模型；404、5xx 等都可能只是当前模型
        // 临时不可用，继续试下一个，否则一次抖动整张照片就没了。
        if (res.statusCode == 401 || res.statusCode == 402) {
          return null;
        }
      } catch (e) {
        debugPrint('📷 生图请求异常[$model]: $e');
      }
    }
    return null;
  }

  /// 生成一张角色随手拍并入库，返回 {url, scene}；失败返回 null
  Future<Map<String, dynamic>?> generatePhoto({
    required String charName,
    String? sceneHint,
    bool ignoreQuota = false,
  }) async {
    if (!ignoreQuota && !await canGeneratePhoto(charName)) {
      debugPrint('📷 $charName 今日照片配额已用完');
      return null;
    }

    try {
      final built = await _buildPhotoPrompt(charName, sceneHint: sceneHint);
      final prompt = built['prompt']!;
      final scene = built['scene']!;
      final tempUrl = await _requestImageUrl(prompt);
      if (tempUrl == null || tempUrl.isEmpty) return null;

      // 硅基流动返回的 URL 仅 1 小时有效：立刻下载并转存
      // 下载偶尔会抖一下，重试 3 次，别让整张照片白生成
      http.Response? imgRes;
      for (var attempt = 0; attempt < 3; attempt++) {
        try {
          final r = await http
              .get(Uri.parse(tempUrl))
              .timeout(const Duration(seconds: 60));
          if (r.statusCode == 200 && r.bodyBytes.isNotEmpty) {
            imgRes = r;
            break;
          }
          debugPrint('📷 下载生成图失败(${r.statusCode})，第 ${attempt + 1} 次');
        } catch (e) {
          debugPrint('📷 下载生成图异常，第 ${attempt + 1} 次: $e');
        }
        if (attempt < 2) {
          await Future.delayed(const Duration(milliseconds: 1200));
        }
      }
      if (imgRes == null) return null;

      final config = characterConfigs[charName];
      final path =
          'photos/${config?.dbCharId ?? 0}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final storage = Supabase.instance.client.storage.from(alianimage);
      await storage.uploadBinary(
        path,
        imgRes.bodyBytes,
        fileOptions: const FileOptions(contentType: 'image/jpeg', upsert: true),
      );
      final publicUrl = storage.getPublicUrl(path);

      try {
        await Supabase.instance.client.from('character_photos').insert({
          'user_id': currentUserId,
          'character_id': config?.dbCharId,
          'character_name': charName,
          'image_url': publicUrl,
          'scene': scene,
          'prompt': prompt,
          'created_at': DateTime.now().toIso8601String(),
        });
      } catch (e) {
        debugPrint('📷 character_photos 入库失败: $e');
      }

      if (!ignoreQuota) await _consumePhoto(charName);
      return {'url': publicUrl, 'scene': scene};
    } catch (e) {
      debugPrint('📷 生成照片异常: $e');
      return null;
    }
  }

  /// 生成照片并作为聊天消息发送（协议：[图片:url|描述]），返回 {url, scene}
  Future<Map<String, dynamic>?> sendPhotoMessage({
    required String charName,
    required String chatTable,
    String? sceneHint,
    String category = 'chat',
  }) async {
    final photo = await generatePhoto(charName: charName, sceneHint: sceneHint);
    if (photo == null) return null;
    final url = photo['url'] as String;
    final scene = (photo['scene'] ?? '').toString();
    try {
      await Supabase.instance.client.from(chatTable).insert({
        'sender': 'ai',
        'message': '[图片:$url|$scene]',
        'create_time': DateTime.now().toIso8601String(),
        'user_id': currentUserId,
      });
      NotificationService.instance.onCharacterMessage(
        charName: charName,
        chatTable: chatTable,
        raw: '[图片:$url|$scene]',
      );
      notifyDataChanged(category);
      return photo;
    } catch (e) {
      debugPrint('📷 图片消息写入失败: $e');
      return null;
    }
  }

  // ==================== 语音生成 ====================

  /// 文字转语音，上传 Storage 并返回 (url, 估算秒数)；失败返回 null
  Future<Map<String, dynamic>?> generateVoice({
    required String charName,
    required String text,
    String? voiceOverride,
    double? speedOverride,
    double? gainOverride,
    bool consumeQuota = true,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return null;
    if (consumeQuota && !await canGenerateVoice(charName)) {
      debugPrint('🎙 $charName 今日语音配额已用完');
      return null;
    }

    try {
      final voiceId = voiceOverride ?? await getVoice(charName);
      final speed = speedOverride ?? await getSpeed(charName);
      final gain = gainOverride ?? await getGain(charName);

      final res = await http
          .post(
            Uri.parse(ttsUrl),
            headers: {
              "Authorization": "Bearer $siliconflowApiKey",
              "Content-Type": "application/json",
            },
            body: json.encode({
              "model": ttsModel,
              "input": clean,
              "voice": "$ttsModel:$voiceId",
              "speed": speed,
              "gain": gain,
              "response_format": "mp3",
              "sample_rate": 32000,
              "stream": false,
            }),
          )
          .timeout(const Duration(seconds: 90));

      if (res.statusCode != 200 || res.bodyBytes.isEmpty) {
        debugPrint('🎙 语音合成失败(${res.statusCode}): ${res.body}');
        return null;
      }

      final config = characterConfigs[charName];
      final path =
          'voices/${config?.dbCharId ?? 0}_${DateTime.now().millisecondsSinceEpoch}.mp3';
      final storage = Supabase.instance.client.storage.from(alianimage);
      await storage.uploadBinary(
        path,
        res.bodyBytes,
        fileOptions: const FileOptions(contentType: 'audio/mpeg', upsert: true),
      );
      final url = storage.getPublicUrl(path);
      if (consumeQuota) await _consumeVoice(charName);

      // 中文语速约 4.5 字/秒（再按 speed 修正）
      final seconds = max(1, (clean.length / (4.5 * speed)).ceil());
      return {'url': url, 'seconds': seconds, 'text': clean};
    } catch (e) {
      debugPrint('🎙 语音合成异常: $e');
      return null;
    }
  }

  /// 合成语音并作为聊天消息发送（协议：[语音:url|秒数|文字]），返回 {url, seconds, text}
  Future<Map<String, dynamic>?> sendVoiceMessage({
    required String charName,
    required String chatTable,
    required String text,
    String category = 'chat',
  }) async {
    final voice = await generateVoice(charName: charName, text: text);
    if (voice == null) return null;
    try {
      await Supabase.instance.client.from(chatTable).insert({
        'sender': 'ai',
        'message': '[语音:${voice['url']}|${voice['seconds']}|${voice['text']}]',
        'create_time': DateTime.now().toIso8601String(),
        'user_id': currentUserId,
      });
      NotificationService.instance.onCharacterMessage(
        charName: charName,
        chatTable: chatTable,
        raw: '[语音:${voice['url']}|${voice['seconds']}|${voice['text']}]',
      );
      notifyDataChanged(category);
      return voice;
    } catch (e) {
      debugPrint('🎙 语音消息写入失败: $e');
      return null;
    }
  }

  // ==================== 相册 ====================

  /// 读取某角色的全部照片（时间倒序）
  Future<List<Map<String, dynamic>>> listPhotos(String charName) async {
    try {
      final res = await Supabase.instance.client
          .from('character_photos')
          .select()
          .eq('user_id', currentUserId)
          .eq('character_name', charName)
          .order('created_at', ascending: false);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('📷 相册读取失败: $e');
      return [];
    }
  }
}
