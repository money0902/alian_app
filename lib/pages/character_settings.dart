import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'edit_setting_page.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/user_sync_service.dart';
import '../services/intimacy_service.dart';

class CharacterSettingsPage extends StatefulWidget {
  final int characterId;
  const CharacterSettingsPage({super.key, required this.characterId});

  @override
  State<CharacterSettingsPage> createState() => _CharacterSettingsPageState();
}

class _CharacterSettingsPageState extends State<CharacterSettingsPage> {
  final _supabase = Supabase.instance.client;
  Map<String, dynamic> settings = {};
  bool isLoading = true;

  int _fateValue = 0;
  List<Map<String, dynamic>> _experiences = [];

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _loadExperiences();
  }

  Future<void> _loadExperiences() async {
    try {
      final uid = currentUserId;
      List<dynamic> data;
      try {
        data = await Supabase.instance.client
            .from(characterExperiences)
            .select('scene_note,text,create_time')
            .eq('character_id', widget.characterId)
            .eq('user_id', uid)
            .order('id', ascending: false);
      } catch (_) {
        // 线上表还没有 user_id 列时回退旧格式
        data = await Supabase.instance.client
            .from(characterExperiences)
            .select('scene_note,text,create_time')
            .eq('character_id', widget.characterId)
            .order('id', ascending: false);
      }
      if (!mounted) return;
      setState(() => _experiences = List<Map<String, dynamic>>.from(data));
    } catch (_) {}
  }

  Future<void> _loadSettings() async {
    setState(() {
      isLoading = true;
    });
    try {
      final data = await _supabase
          .from(settingTable)
          .select()
          .eq('character_id', widget.characterId)
          .limit(1)
          .maybeSingle();
      final fate = await IntimacyService.instance.load(widget.characterId);
      if (!mounted) return;
      setState(() {
        settings = data ?? {};
        _fateValue = fate;
        isLoading = false;
      });
    } catch (e) {
      setState(() {
        settings = {
          'character_name':
              globalAlianDefaultNames[widget.characterId] ?? '未知角色',
          'base_setting': '',
          'dialogue_setting': '',
          'event_setting': '',
          'self_setting': '',
        };
        // ---------------- 只新增这一行 ----------------
        _fateValue = 0;
        isLoading = false;
      });
    }
  }

  Future<void> _openEditPage(String title, String key) async {
    final result = await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) =>
            EditSettingPage(title: title, initialText: settings[key] ?? ''),
      ),
    );

    if (result != null && mounted) {
      try {
        final updated = await _supabase
            .from(settingTable)
            .update({
              key: result,
              'last_updated': DateTime.now().toIso8601String(),
            })
            .eq('character_id', widget.characterId)
            .select('id');

        // PostgREST 对「0 行更新」不会报错，必须看返回行数决定要不要插入
        if (updated.isEmpty) {
          await _supabase.from(settingTable).insert({
            'character_id': widget.characterId,
            'character_name':
                globalAlianDefaultNames[widget.characterId] ?? '未知角色',
            key: result,
            'last_updated': DateTime.now().toIso8601String(),
          });
        }

        await _loadSettings();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('保存成功！'),
              backgroundColor: Colors.green,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('保存失败：$e'), backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  String _safeSubstring(String text) {
    if (text.isEmpty) return '';
    if (text.length > 10) {
      return text.substring(0, 10) + '...';
    } else {
      return text;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text(
          '角色设定',
          style: TextStyle(color: AppColors.ink, fontSize: 20),
        ),
      ),
      body: isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pinkDeep),
            )
          : SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    padding: const EdgeInsets.all(20),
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
                        ClipOval(
                          child: Image.asset(
                            getAlianImagePath[widget.characterId] ??
                                'assets/image/lili.png',
                            width: 80,
                            height: 80,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) {
                              return Image.asset(
                                'assets/image/lili.png',
                                width: 80,
                                height: 80,
                                fit: BoxFit.cover,
                              );
                            },
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            settings['character_name'] ??
                                globalAlianDefaultNames[widget.characterId] ??
                                '未知角色',
                            style: const TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),

                        Column(
                          children: [
                            const Icon(
                              Icons.favorite,
                              color: Colors.red,
                              size: 40,
                            ),
                            Text(
                              // 只把 0 → 改成 _fateValue
                              _fateValue.toString(),
                              style: const TextStyle(
                                color: Colors.red,
                                fontSize: 18,
                              ),
                            ),
                            const Text(
                              '命定值',
                              style: TextStyle(color: Colors.red, fontSize: 14),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 30),

                  const Text(
                    '基础设定',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  _buildSettingTile(
                    title: '人物设定',
                    subtitle: _safeSubstring(settings['base_setting'] ?? ''),
                    onTap: () => _openEditPage('人物设定', 'base_setting'),
                  ),
                  _buildSettingTile(
                    title: '对话设定',
                    subtitle: _safeSubstring(
                      settings['dialogue_setting'] ?? '',
                    ),
                    onTap: () => _openEditPage('对话设定', 'dialogue_setting'),
                  ),
                  const SizedBox(height: 30),

                  const Text(
                    '进阶设定',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  _buildSettingTile(
                    title: '事件',
                    subtitle: _safeSubstring(settings['event_setting'] ?? ''),
                    onTap: () => _openEditPage('事件设定', 'event_setting'),
                  ),
                  _buildSettingTile(
                    title: '自设',
                    subtitle: _safeSubstring(settings['self_setting'] ?? ''),
                    onTap: () => _openEditPage('自设设定', 'self_setting'),
                  ),
                  const SizedBox(height: 30),

                  const Text(
                    '经历',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  _buildExperiences(),
                  const SizedBox(height: 30),

                  const Text(
                    '聊天背景',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 16),
                  _buildBackgroundPicker(),
                ],
              ),
            ),
    );
  }

  // ==================== 聊天背景选择 ====================

  static const List<Map<String, dynamic>> _bgOptions = [
    {'name': '默认', 'color': 0xFFFFF0F5},
    {'name': '樱花粉', 'color': 0xFFFFB6C1},
    {'name': '薄荷绿', 'color': 0xFFB2DFDB},
    {'name': '天空蓝', 'color': 0xFFBBDEFB},
    {'name': '薰衣草', 'color': 0xFFD1C4E9},
    {'name': '暖阳橙', 'color': 0xFFFFE0B2},
    {'name': '奶白色', 'color': 0xFFFFFDE7},
    {'name': '浅灰色', 'color': 0xFFF5F5F5},
    {'name': '淡紫色', 'color': 0xFFE8EAF6},
    {'name': '鹅黄色', 'color': 0xFFFFF9C4},
  ];

  String get _bgPrefKey => 'chat_bg_${widget.characterId}';

  Future<String> _loadBgName() async {
    await UserSyncService.instance.pullSetting(_bgPrefKey);
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_bgPrefKey) ?? '默认';
  }

  Future<void> _saveBgName(String name) async {
    await UserSyncService.instance.setString(_bgPrefKey, name);
  }

  Widget _buildBackgroundPicker() {
    return FutureBuilder<String>(
      future: _loadBgName(),
      builder: (context, snapshot) {
        final currentName = snapshot.data ?? '默认';
        return Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                color: AppColors.cream,
                blurRadius: 4,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.wallpaper,
                    color: AppColors.pinkDeep,
                    size: 20,
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '当前: $currentName',
                    style: TextStyle(fontSize: 16, color: AppColors.inkSoft),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: _bgOptions.map((opt) {
                  final isSelected = opt['name'] == currentName;
                  return GestureDetector(
                    onTap: () async {
                      await _saveBgName(opt['name'] as String);
                      if (mounted) setState(() {});
                    },
                    child: Container(
                      width: 50,
                      height: 50,
                      decoration: BoxDecoration(
                        color: Color(opt['color'] as int),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: isSelected
                              ? AppColors.pinkDeep
                              : AppColors.inkSoft,
                          width: isSelected ? 3 : 1,
                        ),
                      ),
                      child: isSelected
                          ? Icon(
                              Icons.check,
                              color: AppColors.pinkDeep,
                              size: 20,
                            )
                          : null,
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildExperiences() {
    if (_experiences.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: const Column(
          children: [
            Icon(
              Icons.auto_stories_outlined,
              size: 32,
              color: AppColors.pinkDeep,
            ),
            SizedBox(height: 10),
            Text(
              '暂无经历\n去「活动 → 主线剧情」游玩，通关后会解锁TA的专属经历',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.inkSoft,
                fontSize: 14,
                height: 1.6,
              ),
            ),
          ],
        ),
      );
    }

    final items = _experiences;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '左滑查看过往经历 · 共${items.length}条',
          textAlign: TextAlign.center,
          style: TextStyle(color: AppColors.inkSoft, fontSize: 13),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 190,
          child: PageView.builder(
            itemCount: items.length,
            onPageChanged: (_) {},
            itemBuilder: (context, index) =>
                _ExperienceCard(data: items[index]),
          ),
        ),
      ],
    );
  }

  Widget _buildSettingTile({
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 8),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: AppColors.cream,
              blurRadius: 4,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(
          children: [
            Text(title, style: const TextStyle(fontSize: 20)),
            const Spacer(),
            Text(
              subtitle.isEmpty ? _getDefaultHint(title) : subtitle,
              style: TextStyle(color: AppColors.inkSoft, fontSize: 18),
            ),
            const SizedBox(width: 8),
            const Icon(
              Icons.arrow_forward_ios,
              size: 16,
              color: AppColors.inkSoft,
            ),
          ],
        ),
      ),
    );
  }

  String _getDefaultHint(String title) {
    switch (title) {
      case '人物设定':
        return '基础设定';
      case '对话设定':
        return 'TA如何表达';
      case '事件':
        return '你们的共同经历';
      case '自设':
        return '你是谁';
      default:
        return '请输入';
    }
  }
}

class _ExperienceCard extends StatelessWidget {
  final Map<String, dynamic> data;
  const _ExperienceCard({required this.data});

  @override
  Widget build(BuildContext context) {
    final note = (data['scene_note'] ?? '').toString();
    final text = (data['text'] ?? '').toString();
    String timeStr = '';
    try {
      timeStr = formatTime(
        DateTime.parse((data['create_time'] ?? '').toString()),
      );
    } catch (_) {}

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          BoxShadow(
            color: AppColors.cream,
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            note.isEmpty ? '共同经历' : '「$note」',
            style: TextStyle(
              color: AppColors.pinkDeep,
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            timeStr,
            style: TextStyle(color: AppColors.inkSoft, fontSize: 12),
          ),
          const SizedBox(height: 10),
          Expanded(
            child: Center(
              child: Text(
                text.isEmpty ? '……' : text,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15,
                  height: 1.7,
                  color: AppColors.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
