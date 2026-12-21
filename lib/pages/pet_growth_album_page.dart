import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/global.dart';

const Map<String, String> petStageEmojis = {
  '幼崽': '🐣',
  '少年': '🐾',
  '成年': '💝',
  '资深': '👑',
};

class PetGrowthAlbumPage extends StatefulWidget {
  final String userId;

  const PetGrowthAlbumPage({super.key, required this.userId});

  @override
  State<PetGrowthAlbumPage> createState() => _PetGrowthAlbumPageState();
}

class _PetGrowthAlbumPageState extends State<PetGrowthAlbumPage> {
  List<Map<String, dynamic>> _album = [];
  bool _loading = true;
  int _currentExp = 0;
  String _currentStage = '幼崽';
  String _currentPet = '';
  String _currentPartner = '';

  final Color primaryPink = AppColors.pinkDeep;
  final Color lightPink = AppColors.cream;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final supabase = Supabase.instance.client;
      final pet = await supabase
          .from(tablepets)
          .select()
          .eq('user_id', widget.userId)
          .maybeSingle();
      if (pet != null) {
        _currentExp = pet['growth_exp'] ?? 0;
        _currentStage = PetConfig.getGrowthStage(_currentExp);
        _currentPet = pet['pet_type'] ?? '';
        _currentPartner = pet['partner'] ?? '';
      }

      final data = await supabase
          .from(petGrowthAlbum)
          .select()
          .eq('user_id', widget.userId)
          .order('created_at', ascending: false);

      if (mounted) {
        setState(() {
          _album = List<Map<String, dynamic>>.from(data);
          _loading = false;
        });
      }
    } catch (e) {
      debugPrint("加载成长相册失败: $e");
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _recordNow() async {
    final noteController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text(
          '记录此刻',
          textAlign: TextAlign.center,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: AppColors.pinkDeep,
          ),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${petStageEmojis[_currentStage]} 当前阶段：$_currentStage\n成长进度 ${PetConfig.getGrowthProgress(_currentExp)}%',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 15, color: AppColors.ink),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteController,
              maxLength: 50,
              decoration: const InputDecoration(
                hintText: '写一句想记录的话（选填）',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消', style: TextStyle(color: AppColors.inkSoft)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              '保存',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true) {
      noteController.dispose();
      return;
    }

    try {
      await Supabase.instance.client.from(petGrowthAlbum).insert({
        'user_id': widget.userId,
        'pet_type': _currentPet,
        'partner': _currentPartner,
        'stage': _currentStage,
        'exp': _currentExp,
        'note': noteController.text.trim(),
        'created_at': DateTime.now().toIso8601String(),
      });
      noteController.dispose();
      await _load();
    } catch (e) {
      noteController.dispose();
      debugPrint("记录成长瞬间失败: $e");
    }
  }

  Future<void> _delete(dynamic id) async {
    try {
      await Supabase.instance.client
          .from(petGrowthAlbum)
          .delete()
          .eq('id', id)
          .eq('user_id', widget.userId);
      await _load();
    } catch (e) {
      debugPrint("删除成长记录失败: $e");
    }
  }

  String _fmtTime(String iso) {
    final d = DateTime.tryParse(iso)?.toLocal();
    if (d == null) return '';
    return '${d.year}年${d.month}月${d.day}日 ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: lightPink,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: const Text('成长相册', style: TextStyle(color: AppColors.ink)),
        centerTitle: true,
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.add_a_photo_outlined, color: AppColors.ink),
            onPressed: _recordNow,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _album.isEmpty
          ? Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Text('🐾', style: TextStyle(fontSize: 56)),
                  const SizedBox(height: 12),
                  Text(
                    '还没记录成长瞬间\n点击右上角 📸 记录这一刻吧',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: AppColors.inkSoft, height: 1.5),
                  ),
                ],
              ),
            )
          : ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: _album.length,
              itemBuilder: (context, index) {
                final item = _album[index];
                final stage = item['stage']?.toString() ?? '幼崽';
                final emoji = petStageEmojis[stage] ?? '🐾';
                final exp = (item['exp'] ?? 0) as int;
                final note = (item['note'] ?? '').toString();
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    boxShadow: [
                      BoxShadow(
                        color: Color(0x12B07A8C),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: AppColors.white,
                          borderRadius: BorderRadius.circular(AppRadius.md),
                        ),
                        child: Center(
                          child: Text(
                            emoji,
                            style: const TextStyle(fontSize: 26),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(
                                  stage,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '成长进度 ${PetConfig.getGrowthProgress(exp)}%',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.pinkDeep,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              _fmtTime((item['created_at'] ?? '').toString()),
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSoft,
                              ),
                            ),
                            if (note.isNotEmpty) ...[
                              const SizedBox(height: 6),
                              Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: lightPink,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  note,
                                  style: const TextStyle(fontSize: 13),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(
                          Icons.delete_outline,
                          color: AppColors.inkSoft,
                        ),
                        onPressed: () => _delete(item['id']),
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
