import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:io';
import 'package:image_picker/image_picker.dart';
import 'package:alian_app_2_0/global.dart';
import '../services/user_sync_service.dart';
import 'image_crop_page.dart';

class EditProfilePage extends StatefulWidget {
  const EditProfilePage({super.key});

  @override
  State<EditProfilePage> createState() => _EditProfilePageState();
}

class _EditProfilePageState extends State<EditProfilePage> {
  final nicknameCtrl = TextEditingController();
  final genderCtrl = TextEditingController();
  final birthdayCtrl = TextEditingController();
  File? _avatarFile;
  bool isLoading = false;
  Map<String, dynamic>? user;
  // 新增：存储用户Love值
  int userLove = 0;

  @override
  void initState() {
    super.initState();
    _loadUserInfo();
    // 新增：初始化时同步拉取Love值
    _loadUserLove();
  }

  // 新增：从数据库拉取用户Love值（和宠物模块保持同步）
  Future<void> _loadUserLove() async {
    final prefs = await SharedPreferences.getInstance();
    final userStr = prefs.getString('currentUser');
    if (userStr == null) return;

    final userData = json.decode(userStr);
    final userId = userData['id'];

    try {
      final response = await Supabase.instance.client
          .from(tableusers)
          .select('love')
          .eq('id', userId)
          .limit(1)
          .maybeSingle();
      if (!mounted || response == null) return;

      setState(() {
        userLove = (response['love'] as num?)?.toInt() ?? 0;
      });
    } catch (e) {
      print('❌ 加载Love值失败：$e');
    }
  }

  Future<void> _loadUserInfo() async {
    final prefs = await SharedPreferences.getInstance();
    final userStr = prefs.getString('currentUser');
    if (userStr != null) {
      setState(() {
        user = json.decode(userStr);
        nicknameCtrl.text = user!['nickname'] ?? '';
        genderCtrl.text = user!['gender'] ?? '';
        birthdayCtrl.text = user!['birthday'] ?? '';
      });
    }
    // 云端资料覆盖，保证另一台设备改的头像 / 昵称也能看到
    final fresh = await UserSyncService.instance.refreshProfile();
    if (fresh != null && mounted) {
      setState(() {
        user = fresh;
        nicknameCtrl.text = fresh['nickname'] ?? nicknameCtrl.text;
        genderCtrl.text = fresh['gender'] ?? genderCtrl.text;
        birthdayCtrl.text = fresh['birthday'] ?? birthdayCtrl.text;
      });
    }
  }

  Future<void> _pickAvatar() async {
    final picker = ImagePicker();
    final pickedFile = await picker.pickImage(
      source: ImageSource.gallery,
      maxWidth: 1600,
      maxHeight: 1600,
      imageQuality: 90,
    );
    if (pickedFile == null || !mounted) return;

    final cropped = await ImageCropPage.crop(
      context,
      sourcePath: pickedFile.path,
      aspectRatio: 1,
      circularPreview: true,
    );
    if (cropped == null || !mounted) return;
    setState(() {
      _avatarFile = File(cropped);
    });
  }

  Future<void> _saveChanges() async {
    setState(() => isLoading = true);
    try {
      final prefs = await SharedPreferences.getInstance();
      final userStr = prefs.getString('currentUser');
      if (userStr == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('请先登录！')));
        return;
      }
      final userData = json.decode(userStr);
      final userId = userData['id'];

      // 选了新头像就上传云端，数据库只存公开 URL；
      // 没选就沿用云端已有的头像，不要把本机路径再写进去
      String? avatarUrl;
      final localAvatarPath = _avatarFile?.path ?? userData['avatar_path'];
      if (_avatarFile != null) {
        avatarUrl = await UserSyncService.instance.uploadAvatar(
          _avatarFile!.path,
        );
      }
      avatarUrl ??= userData['avatar_url']?.toString();
      if (avatarUrl != null && avatarUrl.isEmpty) avatarUrl = null;

      await Supabase.instance.client
          .from(tableusers)
          .update({
            'nickname': nicknameCtrl.text.trim(),
            'gender': genderCtrl.text.trim(),
            'birthday': birthdayCtrl.text.trim(),
            'avatar_url': avatarUrl,
          })
          .eq('id', userId);

      userData['nickname'] = nicknameCtrl.text.trim();
      userData['gender'] = genderCtrl.text.trim();
      userData['birthday'] = birthdayCtrl.text.trim();
      if (localAvatarPath != null) userData['avatar_path'] = localAvatarPath;
      if (avatarUrl != null) userData['avatar_url'] = avatarUrl;

      await prefs.setString('currentUser', json.encode(userData));

      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('修改成功！')));
      Navigator.pop(context, true);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('修改失败: $e')));
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('修改资料', style: TextStyle(color: AppColors.ink)),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Center(
              child: Column(
                children: [
                  GestureDetector(
                    onTap: _pickAvatar,
                    child: CircleAvatar(
                      radius: 40,
                      backgroundImage: _avatarFile != null
                          ? FileImage(_avatarFile!)
                          : UserSyncService.avatarProvider(user),
                      onBackgroundImageError: (_, __) {},
                      child:
                          _avatarFile == null &&
                              (user == null ||
                                  (user!['avatar_path'] == null &&
                                      user!['avatar_url'] == null))
                          ? const Icon(
                              Icons.person,
                              size: 40,
                              color: AppColors.inkSoft,
                            )
                          : null,
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextButton(
                    onPressed: _pickAvatar,
                    child: const Text(
                      '选择图片',
                      style: TextStyle(color: AppColors.pinkDeep),
                    ),
                  ),
                  // 新增：显示Love值，和你截图中的样式保持一致
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.pinkSoft,
                      borderRadius: BorderRadius.circular(15),
                    ),
                    child: Text(
                      '$userLove Love',
                      style: const TextStyle(
                        color: AppColors.pinkDeep,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),

            TextField(
              controller: nicknameCtrl,
              decoration: const InputDecoration(
                labelText: '昵称',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                ),
              ),
            ),
            const SizedBox(height: 15),

            TextField(
              controller: genderCtrl,
              decoration: const InputDecoration(
                labelText: '性别',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                ),
              ),
            ),
            const SizedBox(height: 15),

            TextField(
              controller: birthdayCtrl,
              decoration: const InputDecoration(
                labelText: '生日（YYYY-MM-DD）',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.all(Radius.circular(8)),
                ),
                suffixIcon: Icon(
                  Icons.calendar_today,
                  color: AppColors.inkSoft,
                ),
              ),
              readOnly: true,
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: DateTime.now(),
                  firstDate: DateTime(1900),
                  lastDate: DateTime.now(),
                );
                if (picked != null) {
                  setState(() {
                    birthdayCtrl.text = picked.toString().split(' ')[0];
                  });
                }
              },
            ),
            const SizedBox(height: 30),

            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: isLoading ? null : _saveChanges,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.pink,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ),
                child: isLoading
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text(
                        '保存修改',
                        style: TextStyle(color: Colors.white, fontSize: 16),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
