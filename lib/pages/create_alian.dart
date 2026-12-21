import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:image_picker/image_picker.dart';
import 'custom_character_service.dart';
import 'image_crop_page.dart';
import 'dart:io';

class CreateAlianPage extends StatefulWidget {
  const CreateAlianPage({super.key});

  @override
  State<CreateAlianPage> createState() => _CreateAlianPageState();
}

class _CreateAlianPageState extends State<CreateAlianPage> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _personalityController = TextEditingController();
  final TextEditingController _openingController = TextEditingController();
  final TextEditingController _dialogController = TextEditingController();
  final TextEditingController _eventsController = TextEditingController();
  final TextEditingController _selfController = TextEditingController();

  String _gender = "女";
  XFile? _avatarFile;
  bool _isLoading = false;

  final CustomCharacterService _service = CustomCharacterService();
  final ImagePicker _picker = ImagePicker();

  Future<void> _pickAvatar() async {
    final file = await _picker.pickImage(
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
      _avatarFile = XFile(cropped);
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isLoading = true);

    try {
      // 先上传头像到 Supabase Storage
      String? avatarUrl;
      if (_avatarFile != null) {
        avatarUrl = await _service.uploadAvatar(_avatarFile!);
      }

      await _service.createCustomCharacter(
        name: _nameController.text.trim(),
        gender: _gender,
        avatarUrl: avatarUrl,
        personality: _personalityController.text.trim(),
        openingLine: _openingController.text.trim(),
        dialogSetting: _dialogController.text.trim(),
        events: _eventsController.text.trim(),
        userSelfSetting: _selfController.text.trim(),
      );

      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text("创建成功")));
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("创建失败：$e")));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        title: const Text(
          "创建AI角色",
          style: TextStyle(color: AppColors.ink, fontSize: 20),
        ),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              Center(
                child: GestureDetector(
                  onTap: _pickAvatar,
                  child: Container(
                    width: 90,
                    height: 90,
                    decoration: BoxDecoration(
                      color: AppColors.pinkDeep,
                      borderRadius: BorderRadius.circular(45),
                      image: _avatarFile != null
                          ? DecorationImage(
                              image: FileImage(File(_avatarFile!.path)),
                              fit: BoxFit.cover,
                            )
                          : null,
                    ),
                    child: _avatarFile == null
                        ? const Icon(
                            Icons.add_a_photo,
                            color: Colors.white,
                            size: 30,
                          )
                        : null,
                  ),
                ),
              ),
              const SizedBox(height: 20),

              TextFormField(
                controller: _nameController,
                decoration: const InputDecoration(
                  labelText: "角色名字",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v!.isEmpty ? "请输入名字" : null,
              ),
              const SizedBox(height: 12),

              DropdownButtonFormField(
                value: _gender,
                items: const [
                  DropdownMenuItem(value: "男", child: Text("男")),
                  DropdownMenuItem(value: "女", child: Text("女")),
                  DropdownMenuItem(value: "无", child: Text("无")),
                ],
                onChanged: (v) => setState(() => _gender = v!),
                decoration: const InputDecoration(
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                  labelText: "性别",
                ),
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _personalityController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "人物性格/设定",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
                validator: (v) => v!.isEmpty ? "请输入性格" : null,
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _openingController,
                decoration: const InputDecoration(
                  labelText: "开场白",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _dialogController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "对话风格",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _eventsController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "共同经历",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),

              TextFormField(
                controller: _selfController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: "用户自我介绍",
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 24),

              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.pink,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  onPressed: _isLoading ? null : _submit,
                  child: _isLoading
                      ? const CircularProgressIndicator(color: Colors.white)
                      : const Text(
                          "创建完成",
                          style: TextStyle(color: Colors.white, fontSize: 16),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
