import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import '../config/story_config.dart';
import 'story_service.dart';

/// 主线图鉴：已解锁章节里出现过的角色们 = 值得收藏的回忆
class StoryArchivePage extends StatefulWidget {
  const StoryArchivePage({super.key});

  @override
  State<StoryArchivePage> createState() => _StoryArchivePageState();
}

class _StoryArchivePageState extends State<StoryArchivePage> {
  int _progress = 1;
  final Set<String> _completed = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final p = await loadStoryProgress();
    final c = await loadCompletedChapters();
    if (!mounted) return;
    setState(() {
      _progress = p;
      _completed.clear();
      _completed.addAll(c);
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        title: const Text('主线图鉴', style: TextStyle(color: AppColors.ink)),
        centerTitle: true,
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pinkDeep),
            )
          : _buildContent(),
    );
  }

  Widget _buildContent() {
    final unlockedChapters = storyChapters
        .where((c) => c.id <= _progress)
        .toList();
    final allChars = <String>[];
    for (final c in storyChapters) {
      for (final n in c.uniqueCharacters) {
        if (!allChars.contains(n)) allChars.add(n);
      }
    }

    final doneCount = storyChapters
        .where((c) => _completed.contains(c.id.toString()))
        .length;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // 收集进度
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.md),
            boxShadow: [
              BoxShadow(
                color: Color(0x12B07A8C),
                blurRadius: 5,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '收集进度',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: LinearProgressIndicator(
                        value: storyChapters.isEmpty
                            ? 0
                            : doneCount / storyChapters.length,
                        minHeight: 10,
                        backgroundColor: AppColors.cream,
                        valueColor: const AlwaysStoppedAnimation(
                          AppColors.pinkDeep,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '$doneCount/${storyChapters.length}',
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Text(
                '已通关 $doneCount 章 · 已解锁 ${unlockedChapters.length} 章 · 相遇角色 ${allChars.length} 位',
                style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        Text(
          '已相遇的角色（${allChars.length}）',
          style: const TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: AppColors.pinkDeep,
          ),
        ),
        const SizedBox(height: 12),
        // 角色卡片
        for (final name in allChars) ...[
          _CharArchiveCard(
            name: name,
            met: nameMetInChapter(name) <= _progress,
          ),
          const SizedBox(height: 12),
        ],
        const SizedBox(height: 8),
        const Text(
          '• 每通关一章，该章出场的角色都会送来一句属于自己的经历。',
          style: TextStyle(fontSize: 12, color: Colors.black45),
        ),
      ],
    );
  }

  int nameMetInChapter(String name) {
    for (final c in storyChapters) {
      if (c.uniqueCharacters.contains(name)) return c.id;
    }
    return 999;
  }

  List<int> chaptersOf(String name) => storyChapters
      .where((c) => c.uniqueCharacters.contains(name))
      .map((c) => c.id)
      .toList();
}

class _CharArchiveCard extends StatelessWidget {
  final String name;
  final bool met;
  const _CharArchiveCard({required this.name, required this.met});

  @override
  Widget build(BuildContext context) {
    final img = storyCharImages[name];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          BoxShadow(
            color: Color(0x12B07A8C),
            blurRadius: 5,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: img != null
                ? Image.asset(
                    img,
                    width: 56,
                    height: 56,
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      width: 56,
                      height: 56,
                      color: AppColors.cream,
                      child: const Icon(
                        Icons.person,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  )
                : Container(
                    width: 56,
                    height: 56,
                    color: AppColors.cream,
                    child: const Icon(Icons.person, color: AppColors.pinkDeep),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: met ? AppColors.ink : AppColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  met ? '已出现在剧情里，它的回忆由你点亮 ✨' : '还没有相遇，继续推进主线吧',
                  style: TextStyle(
                    fontSize: 12,
                    color: met ? AppColors.inkSoft : AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
