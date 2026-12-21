import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:image_picker/image_picker.dart';
import 'custom_character.dart';
import 'custom_character_service.dart';
import 'image_crop_page.dart';
import 'dart:io';
import 'package:alian_app_2_0/global.dart';

class CharAlianEditingPage extends StatefulWidget {
  final int charId;
  const CharAlianEditingPage({super.key, required this.charId});

  @override
  State<CharAlianEditingPage> createState() => _CharAlianEditingPageState();
}

class _CharAlianEditingPageState extends State<CharAlianEditingPage> {
  final CustomCharacterService _service = CustomCharacterService();
  CustomCharacter? _character;
  bool _isLoading = true;

  // 编辑用控制器（全部补齐和创建页一致）
  late TextEditingController _nameController;
  late TextEditingController _personalityController;
  late TextEditingController _openingController;
  late TextEditingController _dialogController;
  late TextEditingController _eventsController;
  late TextEditingController _selfController;

  // 性别
  late String _gender;

  // 头像
  XFile? _newAvatarFile;
  String? _currentAvatarUrl;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _personalityController.dispose();
    _openingController.dispose();
    _dialogController.dispose();
    _eventsController.dispose();
    _selfController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      _character = await _service.getById(widget.charId);
      if (_character != null) {
        closeness = _character!.closeness;
        _currentAvatarUrl = _character!.avatarUrl;
        _gender = _character!.gender;

        // 初始化所有控制器（和创建页完全对应）
        _nameController = TextEditingController(text: _character!.name);
        _personalityController = TextEditingController(
          text: _character!.personality,
        );
        _openingController = TextEditingController(
          text: _character!.openingLine ?? "",
        );
        _dialogController = TextEditingController(
          text: _character!.dialogSetting ?? "",
        );
        _eventsController = TextEditingController(
          text: _character!.events ?? "",
        );
        _selfController = TextEditingController(
          text: _character!.userSelfSetting ?? "",
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("加载角色失败：$e")));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // 选头像
  Future<void> _pickAvatar() async {
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (file == null || !mounted) return;
    final cropped = await ImageCropPage.crop(
      context,
      sourcePath: file.path,
      aspectRatio: 1,
      circularPreview: true,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _newAvatarFile = XFile(cropped);
    });
  }

  // 保存修改（补齐所有字段）
  Future<void> _saveChanges() async {
    setState(() => _isLoading = true);
    try {
      String? newAvatarUrl = _currentAvatarUrl;
      if (_newAvatarFile != null) {
        newAvatarUrl = await _service.uploadAvatar(_newAvatarFile!);
      }

      await _service.updateCharacter(widget.charId, {
        'name': _nameController.text.trim(),
        'gender': _gender,
        'personality': _personalityController.text.trim(),
        'opening_line': _openingController.text.trim(),
        'dialog_setting': _dialogController.text.trim(),
        'events': _eventsController.text.trim(),
        'user_self_setting': _selfController.text.trim(),
        'avatar_url': newAvatarUrl,
        'closeness': closeness, // 保存亲密值
      });

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("保存成功")));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("保存失败：$e")));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  // 删除角色逻辑
  Future<void> _deleteCharacter() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("删除AI角色"),
        content: const Text("确定要删除这个角色吗？删除后聊天记录也会一起清除，无法恢复。"),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text("取消"),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text("删除", style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    setState(() => _isLoading = true);
    try {
      await _service.deleteCharacter(widget.charId);
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("删除成功")));
        Navigator.pop(context, true); // 返回列表页并刷新
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("删除失败：$e")));
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        title: const Text("角色设定", style: TextStyle(color: AppColors.ink)),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 顶部角色卡片
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      boxShadow: [
                        BoxShadow(
                          color: AppColors.pinkSoft,
                          blurRadius: 8,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        // 头像
                        GestureDetector(
                          onTap: _pickAvatar,
                          child: Container(
                            width: 80,
                            height: 80,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(40),
                              image: _newAvatarFile != null
                                  ? DecorationImage(
                                      image: FileImage(
                                        File(_newAvatarFile!.path),
                                      ),
                                      fit: BoxFit.cover,
                                      onError: (_, __) {},
                                    )
                                  : (_currentAvatarUrl != null
                                        ? DecorationImage(
                                            image: NetworkImage(
                                              _currentAvatarUrl!,
                                            ),
                                            fit: BoxFit.cover,
                                            onError: (_, __) {},
                                          )
                                        : null),
                            ),
                            child:
                                (_newAvatarFile == null &&
                                    _currentAvatarUrl == null)
                                ? const Icon(
                                    Icons.person,
                                    color: AppColors.inkSoft,
                                    size: 40,
                                  )
                                : null,
                          ),
                        ),
                        const SizedBox(width: 16),
                        // 角色名
                        Expanded(
                          child: Text(
                            _character?.name ?? "AI角色",
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        // 亲密值 + 关系状态
                        Column(
                          children: [
                            const Icon(
                              Icons.favorite,
                              color: Colors.red,
                              size: 32,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "$closeness",
                              style: const TextStyle(
                                color: Colors.red,
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const Text(
                              "亲密值",
                              style: TextStyle(color: Colors.red, fontSize: 14),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              getRelationshipStatus(_character!.closeness),
                              style: const TextStyle(
                                color: Colors.redAccent,
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 32),

                  // 基础设定
                  const Text(
                    "基础设定",
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),

                  _buildSettingItem(
                    title: "角色名字",
                    hint: "请输入角色名字",
                    controller: _nameController,
                  ),
                  const SizedBox(height: 12),

                  // 性别选择
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: DropdownButtonFormField(
                      value: _gender,
                      items: const [
                        DropdownMenuItem(value: "男", child: Text("男")),
                        DropdownMenuItem(value: "女", child: Text("女")),
                        DropdownMenuItem(value: "无", child: Text("无")),
                      ],
                      onChanged: (v) => setState(() => _gender = v!),
                      decoration: const InputDecoration(
                        border: InputBorder.none,
                        labelText: "性别",
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),

                  _buildSettingItem(
                    title: "人物设定",
                    hint: "请输入人物性格/设定",
                    controller: _personalityController,
                  ),
                  const SizedBox(height: 12),

                  _buildSettingItem(
                    title: "开场白",
                    hint: "请输入角色开场白",
                    controller: _openingController,
                  ),
                  const SizedBox(height: 12),

                  _buildSettingItem(
                    title: "对话设定",
                    hint: "请输入对话风格",
                    controller: _dialogController,
                  ),
                  const SizedBox(height: 32),

                  // 进阶设定
                  const Text(
                    "进阶设定",
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),

                  _buildSettingItem(
                    title: "事件",
                    hint: "请输入共同经历",
                    controller: _eventsController,
                  ),
                  const SizedBox(height: 12),

                  _buildSettingItem(
                    title: "自设",
                    hint: "请输入用户自我介绍",
                    controller: _selfController,
                  ),
                  const SizedBox(height: 32),

                  // 保存按钮
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.pink,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      onPressed: _isLoading ? null : _saveChanges,
                      child: const Text(
                        "保存修改",
                        style: TextStyle(color: Colors.white, fontSize: 18),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // 删除按钮
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.red,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                      onPressed: _isLoading ? null : _deleteCharacter,
                      child: const Text(
                        "删除AI角色",
                        style: TextStyle(color: Colors.white, fontSize: 18),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  // 封装设定项组件
  Widget _buildSettingItem({
    required String title,
    required String hint,
    required TextEditingController controller,
  }) {
    return GestureDetector(
      onTap: () async {
        await showDialog(
          context: context,
          builder: (context) => AlertDialog(
            title: Text("编辑$title"),
            content: TextField(
              controller: controller,
              maxLines: 5,
              decoration: InputDecoration(
                hintText: hint,
                border: const OutlineInputBorder(),
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("取消"),
              ),
              TextButton(
                onPressed: () {
                  Navigator.pop(context);
                  setState(() {});
                },
                child: const Text("确定"),
              ),
            ],
          ),
        );
      },
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: 18, color: AppColors.ink),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Text(
                controller.text.isNotEmpty ? controller.text : hint,
                style: TextStyle(
                  fontSize: 16,
                  color: controller.text.isNotEmpty
                      ? AppColors.inkSoft
                      : AppColors.inkSoft,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const Icon(
              Icons.arrow_forward_ios,
              color: AppColors.inkSoft,
              size: 16,
            ),
          ],
        ),
      ),
    );
  }
}
