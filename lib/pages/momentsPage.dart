import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:async';
import 'dart:math';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/config/constants.dart';
import '../services/cloud_media_service.dart';
import '../services/user_sync_service.dart';
import 'image_crop_page.dart';

class MomentsPage extends StatefulWidget {
  const MomentsPage({super.key});

  @override
  State<MomentsPage> createState() => _MomentsPageState();
}

class _MomentsPageState extends State<MomentsPage> {
  Map<String, dynamic>? userData;
  final List<Map<String, dynamic>> _moments = [];
  bool _isLoading = true;
  final List<StreamSubscription> _subscriptions = [];
  final List<Timer> _timers = [];

  final Map<String, Set<String>> _processedComments = {};
  final Map<String, Set<String>> _processedLikes = {};
  // 已安排过的（momentId:角色名），避免同一会话内重复安排定时任务
  final Set<String> _scheduledActions = {};

  // 本机防重：点赞按动态 id 串行，评论全局串行
  final Set<int> _likingMoments = <int>{};
  bool _commentSubmitting = false;

  // 数据变更总线：后台角色自动发圈时实时刷新
  late final DataRefreshWatcher _dataWatcher;

  List<Map<String, dynamic>> _characters = [];

  // 评论/点赞随机延迟 1~10 分钟（活人感）
  Duration _randomActionDelay() {
    return Duration(seconds: 60 + Random().nextInt(540)); // 60s ~ 600s
  }

  @override
  void initState() {
    super.initState();
    _dataWatcher = DataRefreshWatcher(
      categories: const {'moment'},
      onRefresh: _loadMoments,
    )..attach();
    (() async {
      await _loadUserData();
      await _loadCharacters();
      await _loadMoments();
      if (mounted) {
        _startAutoTasks();
      }
    })();
  }

  @override
  void dispose() {
    _dataWatcher.detach();
    for (final s in _subscriptions) {
      s.cancel();
    }
    for (final t in _timers) {
      t.cancel();
    }
    _timers.clear();
    super.dispose();
  }

  Future<void> _loadCharacters() async {
    final data = await Supabase.instance.client.from(settingTable).select();
    if (!mounted) return;
    setState(() {
      _characters = List<Map<String, dynamic>>.from(data);
    });
  }

  Future<void> _loadUserData() async {
    final prefs = await SharedPreferences.getInstance();
    final userStr = prefs.getString('currentUser');
    if (userStr != null && mounted) {
      setState(() {
        userData = json.decode(userStr);
      });
    }
    // 云端头像 URL 优先，另一台设备换过头像也能显示
    final fresh = await UserSyncService.instance.refreshProfile();
    if (fresh != null && mounted) {
      setState(() => userData = fresh);
    }
  }

  Future<void> _loadMoments() async {
    setState(() => _isLoading = true);
    try {
      final momentsData = await Supabase.instance.client
          .from(tableMoments)
          .select()
          // 角色动态（1~7）+ 当前账号 + 历史无主的 0，其它账号的动态不显示
          .inFilter('user_id', [
            0,
            for (final c in characterConfigs.values) c.dbCharId,
            currentIntUserId,
          ])
          .order('created_at', ascending: false);

      List<Map<String, dynamic>> fullMoments = [];
      for (var moment in momentsData) {
        final comments = await Supabase.instance.client
            .from(momentcomments)
            .select()
            .eq('moment_id', moment['id']);
        final likes = await Supabase.instance.client
            .from(momentlikes)
            .select()
            .eq('moment_id', moment['id']);

        fullMoments.add({...moment, 'comments': comments, 'likes': likes});

        final momentId = moment['id'].toString();
        _processedComments.putIfAbsent(momentId, () => {});
        _processedLikes.putIfAbsent(momentId, () => {});

        for (var comment in comments) {
          _processedComments[momentId]!.add(comment['user_name']);
        }
        for (var like in likes) {
          _processedLikes[momentId]!.add(like['user_name']);
        }
      }

      // 对我的朋友圈补排 AI 评论/点赞（覆盖重进页面/重启后还没评论的时刻，已在线的由 set 去重）
      for (final moment in fullMoments) {
        if (!isCurrentIntUserId(moment['user_id'])) continue;
        _scheduleAIActionsForYourMoment(moment['id'].toString());
      }

      if (mounted) {
        setState(() {
          _moments.clear();
          _moments.addAll(fullMoments);
          _isLoading = false;
        });
      }
    } catch (e) {
      debugPrint('加载朋友圈失败: $e');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  void _refreshSingleMoment(String momentId) async {
    final index = _moments.indexWhere((m) => m['id'].toString() == momentId);
    if (index == -1) return;

    final updatedMoment = await Supabase.instance.client
        .from(tableMoments)
        .select()
        .eq('id', momentId)
        .limit(1)
        .maybeSingle();
    if (!mounted || updatedMoment == null) return;

    final comments = await Supabase.instance.client
        .from(momentcomments)
        .select()
        .eq('moment_id', momentId);
    final likes = await Supabase.instance.client
        .from(momentlikes)
        .select()
        .eq('moment_id', momentId);
    if (!mounted) return;

    setState(() {
      _moments[index] = {
        ...updatedMoment,
        'comments': comments,
        'likes': likes,
      };
    });
  }

  void _startAutoTasks() {
    // 自动发圈已移至全局定时器（main.dart initGlobalMomentsAutoPost）
    // 此处只保留评论/点赞监听

    _subscriptions.add(
      Supabase.instance.client
          .from(tableMoments)
          .stream(primaryKey: ['id'])
          .listen((data) {
            if (data.isNotEmpty && isCurrentIntUserId(data.last['user_id'])) {
              final momentId = data.last['id'].toString();
              _processedComments.putIfAbsent(momentId, () => {});
              _processedLikes.putIfAbsent(momentId, () => {});
              _scheduleAIActionsForYourMoment(momentId);
            }
          }),
    );

    _subscriptions.add(
      Supabase.instance.client
          .from(momentcomments)
          .stream(primaryKey: ['id', 'moment_id', 'user_id'])
          .listen((data) {
            if (data.isNotEmpty && isCurrentIntUserId(data.last['user_id'])) {
              _scheduleReplyToYourComment(data.last['moment_id'].toString());
            }
          }),
    );
  }

  Future<void> _aiPostMoment(String charName) async {
    final char = _characters.firstWhere(
      (c) => c['character_name'] == charName,
      orElse: () => {},
    );
    if (char.isEmpty) return;

    final baseSetting = char['base_setting'] ?? '';
    final prompt =
        """你是${char['character_name']}，$baseSetting。写一条20字以内的中文朋友圈，无英文、无表情、无乱码，自然真实。""";

    final res = await http
        .post(
          Uri.parse(urlsili),
          headers: {
            "Authorization": "Bearer $apiKeysili",
            "Content-Type": "application/json",
          },
          body: json.encode({
            "model": modelsili,
            "messages": [
              {"role": "system", "content": prompt},
            ],
            "max_tokens": 64,
            "temperature": 0.7,
          }),
        )
        .timeout(const Duration(seconds: 15));

    print("===== 发圈API详情 =====");
    print("状态码: ${res.statusCode}");
    print("返回内容: ${res.body}");

    if (res.statusCode != 200) {
      print("发圈API请求失败，状态码：${res.statusCode}");
      return;
    }

    final Map<String, dynamic> resData = json.decode(res.body);
    final List<dynamic> choices = resData['choices'] ?? [];
    if (choices.isEmpty) return;
    final String? content = choices[0]['message']?['content']?.trim();

    if (content != null && content.isNotEmpty) {
      await Supabase.instance.client.from(tableMoments).insert({
        'user_id': char['id'],
        'user_name': charName,
        'content': content,
        'created_at': DateTime.now().toIso8601String(),
      });
    }
  }

  void _scheduleAIActionsForYourMoment(String momentId) {
    // 避重：同一朋友圈同一角色同一会话只安排一次
    _processedComments.putIfAbsent(momentId, () => {});
    _processedLikes.putIfAbsent(momentId, () => {});

    const allNames = ['莉莉', '言伶', '沈颜', '陈斯年', '谢意', '白昇', '司木楠'];
    for (final name in allNames) {
      final key = '$momentId:$name';
      if (_scheduledActions.contains(key)) continue;
      if (_processedComments[momentId]?.contains(name) ?? false) continue;
      _scheduledActions.add(key);

      // 评论：随机 1~10 分钟内
      _timers.add(
        Timer(_randomActionDelay(), () => _aiComment(momentId, name)),
      );
      // 点赞：独立随机时间，通常比评论稍快一些
      final likeDelay = Duration(
        seconds: 30 + Random().nextInt(480), // 30s ~ 510s
      );
      _timers.add(Timer(likeDelay, () => _aiLike(momentId, name)));
    }
  }

  static const List<String> _builtinNames = [
    '莉莉',
    '言伶',
    '沈颜',
    '陈斯年',
    '谢意',
    '白昇',
    '司木楠',
  ];

  bool _isBuiltinName(String name) => _builtinNames.contains(name);

  void _scheduleReplyToYourComment(String momentId) {
    // 朋友圈评论：固定 1~3 分钟后回复（活人感），图片评论必回，纯文字按概率
    _timers.add(
      Timer(
        Duration(seconds: 60 + Random().nextInt(120)),
        () => _aiReplyToUserComment(momentId),
      ),
    );
  }

  Future<void> _aiReplyToUserComment(String momentId) async {
    try {
      final moment = await Supabase.instance.client
          .from(tableMoments)
          .select()
          .eq('id', momentId)
          .limit(1)
          .maybeSingle();
      if (moment == null) return;
      final ownerName = (moment['user_name'] ?? '').toString();
      if (!_isBuiltinName(ownerName)) return;

      final char = _characters.firstWhere(
        (c) => c['character_name'] == ownerName,
        orElse: () => {},
      );
      if (char.isEmpty) return;

      final comments = await Supabase.instance.client
          .from(momentcomments)
          .select()
          .eq('moment_id', momentId)
          .order('created_at', ascending: true);

      final userComments = comments
          .where((c) => isCurrentIntUserId(c['user_id']))
          .toList();
      if (userComments.isEmpty) return;

      final last = userComments.last;
      final lastId = last['id']?.toString() ?? '';
      final key = 'reply_$momentId:$lastId';
      if (_scheduledActions.contains(key)) return;
      _scheduledActions.add(key);

      final imageUrl = (last['type'] == 'image')
          ? last['image_url']?.toString()
          : null;
      final hasImage = imageUrl != null && imageUrl.isNotEmpty;
      // 图片评论必回；纯文字评论按概率，避免每条都机械回复
      if (!hasImage && Random().nextDouble() >= momentCommentReplyChance)
        return;

      final baseSetting = char['base_setting'] ?? '';
      final commentLines = comments
          .map((c) => '${c['user_name']}: ${(c['content'] ?? '').toString()}')
          .join('\n');

      // 单聊最近记录：让评论更像"认识的人随口接话"
      final chatHistory = <Map<String, String>>[];
      final cfg = characterConfigs[ownerName];
      if (cfg != null) {
        try {
          final rows = await Supabase.instance.client
              .from(cfg.chatTable)
              .select()
              .order('create_time', ascending: false)
              .limit(8);
          for (final r in List<Map<String, dynamic>>.from(rows).reversed) {
            final t = (r['message'] ?? '').toString();
            if (t.isEmpty ||
                t.startsWith('[图片:') ||
                t.startsWith('[语音:') ||
                t.startsWith('[转账:')) {
              continue;
            }
            chatHistory.add({
              'role': r['sender'] == 'user' ? 'user' : 'assistant',
              'content': t,
            });
          }
        } catch (_) {}
      }

      final systemPrompt =
          """你是$ownerName，$baseSetting。
你正在朋友圈评论区，回复用户"我"的评论。
朋友圈正文：${moment['content'] ?? ''}
这条动态下的评论：
$commentLines
要求：只写一句不超过20字的中文回复，自然真实，符合你的人设，不要表情符号，不要乱码，直接输出回复内容。""";

      String? base64Image;
      if (hasImage) {
        try {
          List<int> bytes;
          if (imageUrl.startsWith('http://') ||
              imageUrl.startsWith('https://')) {
            final r = await http.get(Uri.parse(imageUrl));
            bytes = r.bodyBytes;
          } else {
            bytes = await File(imageUrl).readAsBytes();
          }
          base64Image = base64Encode(bytes);
        } catch (e) {
          debugPrint('读取评论图片失败: $e');
        }
      }

      final messages = <Map<String, dynamic>>[
        {'role': 'system', 'content': systemPrompt},
        ...chatHistory,
      ];
      if (base64Image != null) {
        messages.add({
          'role': 'user',
          'content': [
            {'type': 'text', 'text': '（我在评论区发了一张图片）'},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/jpeg;base64,$base64Image'},
            },
          ],
        });
      } else {
        messages.add({
          'role': 'user',
          'content': (last['content'] ?? '').toString(),
        });
      }

      final response = await callOpenRouter(messages: messages);
      if (response.statusCode != 200) return;
      if (response.body.trim().isEmpty) return;

      final data = json.decode(response.body);
      final choices = data['choices'] ?? [];
      if (choices.isEmpty) return;
      final content = (choices[0]['message']?['content'] ?? '')
          .toString()
          .trim();
      if (content.isEmpty) return;

      await Supabase.instance.client.from(momentcomments).insert({
        'moment_id': momentId,
        'user_id': char['id'],
        'user_name': ownerName,
        'content': content,
        'created_at': DateTime.now().toIso8601String(),
      });

      _processedComments[momentId]?.add(ownerName);
      _refreshSingleMoment(momentId);
      notifyDataChanged('moment');
    } catch (e) {
      debugPrint('AI评论回复失败: $e');
    }
  }

  Future<void> _aiComment(String momentId, String charName) async {
    if (_processedComments[momentId]?.contains(charName) ?? false) return;
    if (_characters.isEmpty) return;
    if (momentId.isEmpty || charName.isEmpty) return;

    try {
      final char = _characters.firstWhere(
        (c) => c['character_name'] == charName,
        orElse: () => {},
      );
      if (char.isEmpty) return;

      final baseSetting = char['base_setting'] ?? '';
      final moment = await Supabase.instance.client
          .from(tableMoments)
          .select()
          .eq('id', momentId)
          .limit(1)
          .maybeSingle();
      if (moment == null) return;

      final isYourMoment = isCurrentIntUserId(moment['user_id']);
      final isOwnMoment = moment['user_name'] == charName;
      if (!isYourMoment && !isOwnMoment) return;

      String prompt;
      if (isYourMoment) {
        prompt =
            """
你是${char['character_name']}，性格$baseSetting。
你现在是在朋友圈评论区，必须只写一句简短的评论，不要分析，不要解释，不要写任何多余内容，直接对用户发的内容回应。
最多20个字，纯中文，自然真实，不要表情符号，不要乱码。
朋友圈内容：${moment['content']}
""";
      } else {
        prompt =
            """
你是${char['character_name']}，性格$baseSetting。
你现在是在朋友圈评论区，有人评论了你的朋友圈，你只需要回一句简短的回复，不要分析，不要解释，不要写任何多余内容。
最多20个字，纯中文，自然真实，不要表情符号，不要乱码。
""";
      }

      final response = await callOpenRouter(
        messages: [
          {'role': 'system', 'content': '你是一个朋友圈评论生成器'},
          {'role': 'user', 'content': prompt},
        ],
      );

      if (response.statusCode != 200) return;
      if (response.body.trim().isEmpty) return;

      final data = json.decode(response.body);
      final choices = data['choices'] ?? [];
      if (choices.isEmpty) return;
      final content = (choices[0]['message']?['content'] ?? '')
          .toString()
          .trim();

      if (content.isNotEmpty) {
        await Supabase.instance.client.from(momentcomments).insert({
          'moment_id': momentId,
          'user_id': char['id'],
          'user_name': charName,
          'content': content,
          'created_at': DateTime.now().toIso8601String(),
        });

        _processedComments[momentId]!.add(charName);
        _refreshSingleMoment(momentId);
      }
    } catch (e) {
      print("AI评论失败: $e");
    }
  }

  Future<void> _aiLike(String momentId, String charName) async {
    if (_processedLikes[momentId]?.contains(charName) ?? false) return;
    if (_characters.isEmpty) return;

    try {
      final char = _characters.firstWhere(
        (c) => c['character_name'] == charName,
        orElse: () => {},
      );
      if (char.isEmpty) return;

      final moment = await Supabase.instance.client
          .from(tableMoments)
          .select()
          .eq('id', momentId)
          .limit(1)
          .maybeSingle();
      if (moment == null) return;

      if (!isCurrentIntUserId(moment['user_id'])) return;

      final existingLike = await Supabase.instance.client
          .from(momentlikes)
          .select()
          .eq('moment_id', momentId)
          .eq('user_id', char['id'])
          .maybeSingle();

      if (existingLike == null) {
        await Supabase.instance.client.from(momentlikes).insert({
          'moment_id': momentId,
          'user_id': char['id'],
          'user_name': charName,
          'created_at': DateTime.now().toIso8601String(),
        });
        _processedLikes[momentId]!.add(charName);
        _refreshSingleMoment(momentId);
      }
    } catch (_) {}
  }

  Future<void> _postMyMoment(String content, String? imagePath) async {
    // 本机图片先上传成公开 URL，换设备才看得到
    final imageUrl = imagePath == null
        ? null
        : await CloudMediaService.instance.uploadImageOrLocal(
            imagePath,
            folder: 'moments',
          );
    final inserted = await Supabase.instance.client.from(tableMoments).insert({
      'user_id': currentIntUserId,
      'user_name': '我',
      'content': content,
      'image_url': imageUrl,
      'type': imagePath != null ? 'image' : 'text',
      'created_at': DateTime.now().toIso8601String(),
    }).select(); // 取整行，否则新动态没法直接渲染

    if (inserted.isNotEmpty) {
      final momentId = inserted.first['id'].toString();
      _processedComments.putIfAbsent(momentId, () => {});
      _processedLikes.putIfAbsent(momentId, () => {});
      _scheduleAIActionsForYourMoment(momentId);
      // 修复：_refreshSingleMoment 对"列表里还没有的新 id"会直接 return，
      // 导致发完圈列表不更新。这里把新动态直接插到列表顶部。
      if (mounted) {
        setState(() {
          _moments.insert(0, {
            ...Map<String, dynamic>.from(inserted.first),
            'comments': [],
            'likes': [],
          });
        });
      }
    }
  }

  Future<void> _toggleLike(int momentId, bool isLiked) async {
    // 同一张卡在请求返回前只允许一次操作，避免连点插入两条点赞
    if (!_likingMoments.add(momentId)) return;
    try {
      if (isLiked) {
        await Supabase.instance.client
            .from(momentlikes)
            .delete()
            .eq('moment_id', momentId)
            .eq('user_id', currentIntUserId);
      } else {
        // 已经点过就不再插第二条（并发/重复点击兜底）
        final existing = await Supabase.instance.client
            .from(momentlikes)
            .select('user_id')
            .eq('moment_id', momentId)
            .eq('user_id', currentIntUserId)
            .limit(1)
            .maybeSingle();
        if (existing == null) {
          await Supabase.instance.client.from(momentlikes).insert({
            'moment_id': momentId,
            'user_id': currentIntUserId,
            'user_name': '我',
            'created_at': DateTime.now().toIso8601String(),
          });
        }
      }
      _refreshSingleMoment(momentId.toString());
    } catch (e) {
      debugPrint('点赞失败: $e');
    } finally {
      _likingMoments.remove(momentId);
    }
  }

  /// 朋友圈 / 评论选图：先裁剪（可选比例），再返回本机路径
  static const List<double?> _momentCropRatios = <double?>[
    1.0,
    4.0 / 3.0,
    16.0 / 9.0,
    null,
  ];

  Future<String?> _pickMomentImage(ImageSource source) async {
    final img = await ImagePicker().pickImage(
      source: source,
      maxWidth: 2000,
      maxHeight: 2000,
      imageQuality: 90,
    );
    if (img == null || !mounted) return null;
    return ImageCropPage.crop(
      context,
      sourcePath: img.path,
      ratioOptions: _momentCropRatios,
    );
  }

  Future<void> _addComment(
    int momentId,
    String content, {
    String? imagePath,
  }) async {
    // 弹窗会立刻关闭，但上传/写库还在跑；重复点「发送」用这个锁挡住第二条
    if (_commentSubmitting) return;
    _commentSubmitting = true;
    try {
      final hasImage = imagePath != null && imagePath.isNotEmpty;
      final imageUrl = hasImage
          ? await CloudMediaService.instance.uploadImageOrLocal(
              imagePath,
              folder: 'moment_comments',
            )
          : null;
      await Supabase.instance.client.from(momentcomments).insert({
        'moment_id': momentId,
        'user_id': currentIntUserId,
        'user_name': '我',
        'content': hasImage ? '[图片]' : content,
        'type': hasImage ? 'image' : 'text',
        if (hasImage) 'image_url': imageUrl,
        'created_at': DateTime.now().toIso8601String(),
      });
      _refreshSingleMoment(momentId.toString());
      _scheduleReplyToYourComment(momentId.toString());
    } catch (e) {
      debugPrint('发送评论失败: $e');
    } finally {
      _commentSubmitting = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        title: const Text(
          '朋友圈',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 22,
            fontWeight: FontWeight.w700,
          ),
        ),
        automaticallyImplyLeading: false,
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.pinkDeep),
            onPressed: _loadMoments,
          ),
          IconButton(
            icon: const Icon(
              Icons.add_a_photo_outlined,
              color: AppColors.pinkDeep,
            ),
            onPressed: () => _showPostDialog(),
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pinkDeep),
            )
          : _moments.isEmpty
          ? const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.photo_library_outlined,
                    size: 64,
                    color: AppColors.inkSoft,
                  ),
                  SizedBox(height: 12),
                  Text(
                    '还没有动态，发一条吧~',
                    style: TextStyle(color: AppColors.inkSoft, fontSize: 16),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 18),
              itemCount: _moments.length,
              itemBuilder: (context, index) {
                final moment = _moments[index];
                final isLikedByMe = (moment['likes'] as List).any(
                  (l) => isCurrentIntUserId(l['user_id']),
                );
                return _buildMomentCard(moment, isLikedByMe);
              },
            ),
    );
  }

  Widget _buildMomentCard(Map<String, dynamic> moment, bool isLikedByMe) {
    String name = moment['user_name'];
    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      elevation: 2,
      shadowColor: const Color(0x22B07A8C),
      color: AppColors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundImage: isCurrentIntUserId(moment['user_id'])
                      ? (UserSyncService.avatarProvider(userData) ??
                            const AssetImage("assets/image/people.png"))
                      : AssetImage(
                          AlianImage[name] ?? "assets/image/people.png",
                        ),
                  radius: 20,
                  onBackgroundImageError: (_, __) {},
                ),
                const SizedBox(width: 10),
                Text(
                  name,
                  style: const TextStyle(
                    fontWeight: FontWeight.w600,
                    fontSize: 15,
                    color: AppColors.ink,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            if (moment['content'] != null)
              Text(
                moment['content'],
                style: const TextStyle(
                  fontSize: 14.5,
                  height: 1.5,
                  color: AppColors.ink,
                ),
              ),
            if (moment['image_url'] != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: _buildMomentImage(moment['image_url']),
              ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  formatTime(DateTime.parse(moment['created_at'])),
                  style: const TextStyle(
                    color: AppColors.inkSoft,
                    fontSize: 11.5,
                  ),
                ),
                Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        isLikedByMe ? Icons.favorite : Icons.favorite_border,
                        color: isLikedByMe
                            ? AppColors.pinkDeep
                            : AppColors.inkSoft,
                      ),
                      onPressed: () => _toggleLike(moment['id'], isLikedByMe),
                    ),
                    IconButton(
                      icon: const Icon(
                        Icons.comment_outlined,
                        color: AppColors.inkSoft,
                      ),
                      onPressed: () => _showCommentDialog(moment['id']),
                    ),
                  ],
                ),
              ],
            ),
            if ((moment['likes'] as List).isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  "❤️ ${(moment['likes'] as List).map((l) => l['user_name']).join('、')}",
                  style: const TextStyle(
                    color: AppColors.pinkDeep,
                    fontSize: 13,
                  ),
                ),
              ),
            if ((moment['comments'] as List).isNotEmpty)
              Container(
                margin: const EdgeInsets.only(top: 8),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: AppColors.cream,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: (moment['comments'] as List).map((comment) {
                    final img = comment['image_url']?.toString();
                    final hasImg = img != null && img.isNotEmpty;
                    return Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          RichText(
                            text: TextSpan(
                              children: [
                                TextSpan(
                                  text: "${comment['user_name']}: ",
                                  style: const TextStyle(
                                    color: AppColors.pinkDeep,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                TextSpan(
                                  text: (comment['content'] ?? '').toString(),
                                  style: const TextStyle(color: AppColors.ink),
                                ),
                              ],
                            ),
                          ),
                          if (hasImg)
                            Padding(
                              padding: const EdgeInsets.only(top: 4, left: 4),
                              child: GestureDetector(
                                onTap: () => _showFullImage(img),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(6),
                                  child: _buildMomentImage(img),
                                ),
                              ),
                            ),
                        ],
                      ),
                    );
                  }).toList(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _showPostDialog() {
    final contentCtrl = TextEditingController();
    String? selectedImagePath;
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => Padding(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 16,
            bottom: MediaQuery.of(context).viewInsets.bottom + 16,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: contentCtrl,
                decoration: const InputDecoration(hintText: '这一刻的想法...'),
                maxLines: 3,
              ),
              const SizedBox(height: 10),
              if (selectedImagePath != null)
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(selectedImagePath!),
                        height: 120,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    GestureDetector(
                      onTap: () =>
                          setSheetState(() => selectedImagePath = null),
                      child: Container(
                        margin: const EdgeInsets.all(4),
                        padding: const EdgeInsets.all(2),
                        decoration: const BoxDecoration(
                          color: AppColors.inkSoft,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pink,
                      ),
                      onPressed: () async {
                        final cropped = await _pickMomentImage(
                          ImageSource.camera,
                        );
                        if (cropped != null) {
                          setSheetState(() => selectedImagePath = cropped);
                        }
                      },
                      icon: const Icon(
                        Icons.camera_alt,
                        color: Colors.white,
                        size: 18,
                      ),
                      label: const Text(
                        '拍照',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pink,
                      ),
                      onPressed: () async {
                        final cropped = await _pickMomentImage(
                          ImageSource.gallery,
                        );
                        if (cropped != null) {
                          setSheetState(() => selectedImagePath = cropped);
                        }
                      },
                      icon: const Icon(
                        Icons.photo,
                        color: Colors.white,
                        size: 18,
                      ),
                      label: const Text(
                        '相册',
                        style: TextStyle(color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                  ),
                  onPressed: () {
                    if (contentCtrl.text.isNotEmpty ||
                        selectedImagePath != null) {
                      _postMyMoment(contentCtrl.text, selectedImagePath);
                      Navigator.pop(context);
                    }
                  },
                  child: const Text(
                    '发布',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showCommentDialog(int momentId) {
    final commentCtrl = TextEditingController();
    String? selectedImagePath;
    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('写评论'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: commentCtrl,
                decoration: const InputDecoration(hintText: '说点什么...'),
              ),
              const SizedBox(height: 10),
              if (selectedImagePath != null)
                Stack(
                  alignment: Alignment.topRight,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: Image.file(
                        File(selectedImagePath!),
                        height: 100,
                        width: double.infinity,
                        fit: BoxFit.cover,
                      ),
                    ),
                    GestureDetector(
                      onTap: () =>
                          setDialogState(() => selectedImagePath = null),
                      child: Container(
                        margin: const EdgeInsets.all(4),
                        padding: const EdgeInsets.all(2),
                        decoration: const BoxDecoration(
                          color: AppColors.inkSoft,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ],
                ),
              Row(
                children: [
                  IconButton(
                    icon: const Icon(
                      Icons.camera_alt,
                      color: AppColors.pinkDeep,
                    ),
                    onPressed: () async {
                      final cropped = await _pickMomentImage(
                        ImageSource.camera,
                      );
                      if (cropped != null) {
                        setDialogState(() => selectedImagePath = cropped);
                      }
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.photo, color: AppColors.pinkDeep),
                    onPressed: () async {
                      final cropped = await _pickMomentImage(
                        ImageSource.gallery,
                      );
                      if (cropped != null) {
                        setDialogState(() => selectedImagePath = cropped);
                      }
                    },
                  ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            TextButton(
              onPressed: () {
                if (commentCtrl.text.isNotEmpty || selectedImagePath != null) {
                  _addComment(
                    momentId,
                    commentCtrl.text,
                    imagePath: selectedImagePath,
                  );
                  Navigator.pop(context);
                }
              },
              child: const Text(
                '发送',
                style: TextStyle(color: AppColors.pinkDeep),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showFullImage(String imageUrl) {
    showDialog(
      context: context,
      builder: (context) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(8),
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            InteractiveViewer(
              child: imageUrl.startsWith('http')
                  ? Image.network(
                      imageUrl,
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Padding(
                        padding: EdgeInsets.all(40),
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 48,
                        ),
                      ),
                    )
                  : Image.file(
                      File(imageUrl),
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => const Padding(
                        padding: EdgeInsets.all(40),
                        child: Icon(
                          Icons.broken_image_outlined,
                          color: Colors.white54,
                          size: 48,
                        ),
                      ),
                    ),
            ),
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white),
              onPressed: () => Navigator.pop(context),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMomentImage(String imageUrl) {
    if (imageUrl.startsWith('http://') || imageUrl.startsWith('https://')) {
      return Image.network(
        imageUrl,
        height: 120,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            const Icon(Icons.broken_image, size: 40, color: AppColors.inkSoft),
      );
    }
    final file = File(imageUrl);
    if (file.existsSync()) {
      return Image.file(
        file,
        height: 120,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) =>
            const Icon(Icons.broken_image, size: 40, color: AppColors.inkSoft),
      );
    }
    return const Icon(Icons.broken_image, size: 40, color: AppColors.inkSoft);
  }
}
