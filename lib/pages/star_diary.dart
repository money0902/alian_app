import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:image_picker/image_picker.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/services/character_life_engine.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'dart:async';

class StarDiaryPage extends StatefulWidget {
  final String date;

  const StarDiaryPage({super.key, required this.date});

  @override
  State<StarDiaryPage> createState() => _StarDiaryPageState();
}

class _StarDiaryPageState extends State<StarDiaryPage> {
  final _contentController = TextEditingController();
  final _goalController = TextEditingController();

  String _selectedMood = 'happy';
  String _selectedWeather = '晴天';
  String _selectedCompanion = '莉莉';

  String? _imageUrl; // 已保存的配图链接
  Uint8List? _newImageBytes; // 新选择的配图
  bool _imageRemoved = false;

  String? todayFestival;
  String? aiGreeting;

  final Map<String, String> _moodMap = {
    'happy': '开心😊',
    'sad': '难过😢',
    'calm': '平静😐',
    'excited': '兴奋🥳',
    'angry': '生气😠',
  };

  final Map<String, String> _weatherMap = {
    '晴天': '晴天☀️',
    '阴天': '阴天☁️',
    '雨天': '雨天🌧️',
    '雪天': '雪天❄️',
    '雾天': '雾天🌫️',
  };

  final List<String> _companionList = [
    '莉莉',
    '言伶',
    '沈颜',
    '陈斯年',
    '谢意',
    '白昇',
    '司木楠',
  ];

  @override
  void initState() {
    super.initState();
    _getFestival(widget.date);
    _loadDiaryData();
  }

  @override
  void dispose() {
    _contentController.dispose();
    _goalController.dispose();
    super.dispose();
  }

  Future<void> _loadDiaryData() async {
    try {
      final list = await Supabase.instance.client
          .from(stardiary)
          .select()
          .eq('created_at', widget.date)
          .eq('user_id', currentUserId)
          .order('updated_at', ascending: false);

      if (list.isNotEmpty) {
        final data = list.first; // 取最新的一条
        setState(() {
          _selectedMood = data['mood'] ?? 'happy';
          _selectedWeather = data['weather'] ?? '晴天';
          _selectedCompanion = data['companion'] ?? '莉莉';
          _goalController.text = data['title'] ?? '';
          _contentController.text = data['content'] ?? '';
          _imageUrl = (data['image_path'] ?? '') as String?;
          if ((_imageUrl ?? '').isEmpty) _imageUrl = null;
          _newImageBytes = null;
          _imageRemoved = false;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('加载失败: $e')));
      }
    }
  }

  void _getFestival(String date) {
    final monthDay = date.substring(5, 10);
    setState(() {
      todayFestival = festivals[monthDay];
    });
  }

  // 🔥 关键 1：禁止写未来日期的日记
  bool get isFutureDate {
    final selected = DateTime.parse(widget.date);
    final today = DateTime.now();
    // 把今天的时间也清掉，只比较年月日
    final todayOnly = DateTime(today.year, today.month, today.day);
    return selected.isAfter(todayOnly);
  }

  // 🔥 关键 2：保存日记 + 自动让角色发消息
  Future<void> _saveDiary() async {
    // 🔴 拒绝未来日期
    if (isFutureDate) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('❌ 不能写还没到的日期哦！')));
      return;
    }

    final content = _contentController.text.trim();
    final title = _goalController.text.trim();

    if (content.isEmpty) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('日记内容不能为空哦~')));
      return;
    }

    // 第一步：先保存日记（独立try-catch，确保保存成功）
    try {
      // 上传配图（如果有新选择）
      String? savedImageUrl = _newImageBytes != null
          ? await _uploadImage(_newImageBytes!)
          : (_imageRemoved ? '' : (_imageUrl ?? ''));

      // 先查是否已有当天日记
      final existing = await Supabase.instance.client
          .from(stardiary)
          .select('id')
          .eq('user_id', currentUserId)
          .eq('created_at', widget.date)
          .maybeSingle();

      final diaryData = {
        'user_id': currentUserId,
        'title': title,
        'content': content,
        'mood': _selectedMood,
        'weather': _selectedWeather,
        'companion': _selectedCompanion,
        'image_path': savedImageUrl ?? '',
        'created_at': widget.date,
        'updated_at': DateTime.now().toIso8601String(),
      };

      if (existing != null) {
        // 已有日记 → 更新
        await Supabase.instance.client
            .from(stardiary)
            .update(diaryData)
            .eq('id', existing['id']);
      } else {
        // 没有日记 → 插入
        await Supabase.instance.client.from(stardiary).insert(diaryData);
      }
    } catch (e) {
      debugPrint("日记保存失败: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('保存失败: $e')));
      }
      return;
    }

    // 第二步：日记已保存成功，发送提示并返回
    // 通知数据总线：星历图标、连续天数立刻刷新（不等页面 pop 回调）
    notifyDataChanged('diary');
    ActivitySnapshotService.instance.invalidate();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('✅ 日记保存成功！')));
      Navigator.pop(context);
    }

    // 第三步：后台异步发送角色回复（不阻塞用户操作，失败不影响保存）
    _sendDiaryReplyToChat(_selectedCompanion, content);
    unawaited(_maybeDiaryMilestone());
  }

  // 🔥 核心：日记保存后 → 角色自动发消息到聊天界面（后台异步，不阻塞）
  Future<void> _sendDiaryReplyToChat(String companion, String content) async {
    try {
      final response = await callOpenRouter(
        messages: [
          {
            "role": "system",
            "content":
                "你是$companion，用户刚刚写了日记，你要温柔安慰、鼓励、回应他，自然亲切，像真人聊天，字数在100字左右",
          },
          {"role": "user", "content": "我刚刚写了日记：$content"},
        ],
      );

      final data = json.decode(response.body);
      final reply = extractFullReply(data);

      if (reply.isEmpty) return;

      // 匹配角色 → 插入对应聊天表
      String table = getChatTableByName(companion);

      if (table.isNotEmpty) {
        await Supabase.instance.client.from(table).insert({
          'sender': 'ai',
          'message': reply,
          'image_path': null,
          'create_time': DateTime.now().toIso8601String(),
          'user_id': currentUserId,
        });
        // 后台写入聊天表 → 聊天列表实时刷新
        notifyDataChanged('system');
      }

      onCharacterReplied(companion);
    } catch (e) {
      debugPrint("日记角色回复失败: $e");
    }
  }

  Future<void> _maybeDiaryMilestone() async {
    try {
      final rows = await Supabase.instance.client
          .from(stardiary)
          .select('id')
          .eq('user_id', currentUserId);
      final count = rows.length;
      if ([7, 30, 100].contains(count)) {
        await onDiaryMilestone(characterName: _selectedCompanion, count: count);
      }
    } catch (e) {
      debugPrint('日记里程碑检查失败: $e');
    }
  }

  // 选择配图
  Future<void> _pickImage() async {
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (picked == null) return;
      final bytes = await picked.readAsBytes();
      if (mounted) {
        setState(() {
          _newImageBytes = bytes;
          _imageRemoved = false;
        });
      }
    } catch (e) {
      debugPrint("选择配图失败: $e");
    }
  }

  // 上传配图到 Supabase Storage
  Future<String?> _uploadImage(Uint8List bytes) async {
    try {
      final supabase = Supabase.instance.client;
      final fileName =
          'diary/${currentUserId}_${DateTime.now().millisecondsSinceEpoch}.jpg';
      final tmpFile = File(
        '${Directory.systemTemp.path}\\${currentUserId}_${DateTime.now().millisecondsSinceEpoch}.jpg',
      )..writeAsBytesSync(bytes);
      await supabase.storage
          .from(alianimage)
          .upload(
            fileName,
            tmpFile,
            fileOptions: const FileOptions(contentType: 'image/jpeg'),
          );
      try {
        await tmpFile.delete();
      } catch (_) {}
      return supabase.storage.from(alianimage).getPublicUrl(fileName);
    } catch (e) {
      debugPrint("上传配图失败: $e");
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('配图上传失败，但日记仍会保存~')));
      }
      return null;
    }
  }

  Widget _buildImageSection() {
    if (_newImageBytes != null) {
      return Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(
              _newImageBytes!,
              height: 160,
              width: double.infinity,
              fit: BoxFit.cover,
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: GestureDetector(
              onTap: () => setState(() {
                _newImageBytes = null;
                _imageRemoved = true;
              }),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.5),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, color: Colors.white, size: 18),
              ),
            ),
          ),
        ],
      );
    }
    if (_imageUrl != null && _imageUrl!.isNotEmpty) {
      return Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(
              _imageUrl!,
              height: 160,
              width: double.infinity,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Container(
                height: 160,
                width: double.infinity,
                color: AppColors.pinkSoft,
                alignment: Alignment.center,
                child: const Icon(
                  Icons.broken_image_outlined,
                  color: AppColors.inkSoft,
                  size: 32,
                ),
              ),
            ),
          ),
          Positioned(
            top: 8,
            right: 8,
            child: GestureDetector(
              onTap: () => setState(() {
                _imageUrl = null;
                _imageRemoved = true;
              }),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.5),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.close, color: Colors.white, size: 18),
              ),
            ),
          ),
        ],
      );
    }
    // 无配图 → 选择按钮
    return GestureDetector(
      onTap: _pickImage,
      child: Container(
        width: double.infinity,
        height: 90,
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(8),
          border: Border(
            left: const BorderSide(color: AppColors.pinkDeep, width: 1),
            right: BorderSide(color: Color(0x14B07A8C), width: 1),
            top: BorderSide(color: Color(0x14B07A8C), width: 1),
            bottom: BorderSide(color: Color(0x14B07A8C), width: 1),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(
              Icons.add_a_photo_outlined,
              color: AppColors.pinkDeep,
              size: 26,
            ),
            const SizedBox(height: 4),
            Text(
              '添加照片',
              style: TextStyle(color: AppColors.inkSoft, fontSize: 13),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink, size: 24),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          '我的日记',
          style: TextStyle(color: AppColors.ink, fontSize: 24),
        ),
        centerTitle: true,
        elevation: 0,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.date,
              style: const TextStyle(
                fontSize: 20,
                color: AppColors.ink,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (todayFestival != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Text(
                  '🎊 $todayFestival',
                  style: TextStyle(
                    color: AppColors.pinkDeep,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            const SizedBox(height: 10),

            _buildLabel('今日心情'),
            _buildDropdown(
              value: _selectedMood,
              items: _moodMap.entries
                  .map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedMood = val);
              },
            ),
            const SizedBox(height: 15),

            _buildLabel('今日天气'),
            _buildDropdown(
              value: _selectedWeather,
              items: _weatherMap.entries
                  .map(
                    (e) => DropdownMenuItem(value: e.key, child: Text(e.value)),
                  )
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedWeather = val);
              },
            ),
            const SizedBox(height: 15),

            _buildLabel('陪伴角色'),
            _buildDropdown(
              value: _selectedCompanion,
              items: _companionList
                  .map((e) => DropdownMenuItem(value: e, child: Text(e)))
                  .toList(),
              onChanged: (val) {
                if (val != null) setState(() => _selectedCompanion = val!);
              },
            ),
            const SizedBox(height: 15),

            _buildLabel('日记配图'),
            _buildImageSection(),
            const SizedBox(height: 15),

            _buildLabel('今日小目标'),
            _buildInput(controller: _goalController, hint: '写下今天想完成的小事~'),
            const SizedBox(height: 15),

            _buildLabel('日记内容'),
            _buildTextArea(
              controller: _contentController,
              hint: '记录今天的心情、故事、感悟...',
            ),
            const SizedBox(height: 20),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: _saveDiary,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.pink,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  elevation: 0,
                ),
                child: const Text(
                  '保存日记',
                  style: TextStyle(color: Colors.white, fontSize: 16),
                ),
              ),
            ),

            const SizedBox(height: 70),
          ],
        ),
      ),
    );
  }

  Widget _buildLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        text,
        style: const TextStyle(fontSize: 16, color: AppColors.inkSoft),
      ),
    );
  }

  Widget _buildDropdown({
    required String value,
    required List<DropdownMenuItem> items,
    required void Function(dynamic) onChanged,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: AppColors.pinkLine),
        borderRadius: BorderRadius.circular(8),
        color: Colors.white,
        boxShadow: [
          BoxShadow(
            color: Color(0x12B07A8C),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton(
          value: value,
          isExpanded: true,
          items: items,
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildInput({
    required TextEditingController controller,
    required String hint,
  }) {
    return TextField(
      controller: controller,
      decoration: InputDecoration(
        hintText: hint,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.pinkLine),
        ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 12,
        ),
      ),
    );
  }

  Widget _buildTextArea({
    required TextEditingController controller,
    required String hint,
  }) {
    return TextField(
      controller: controller,
      maxLines: 6,
      decoration: InputDecoration(
        hintText: hint,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: AppColors.pinkLine),
        ),
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.all(10),
      ),
    );
  }
}
