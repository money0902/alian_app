import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import '../config/story_config.dart';
import 'story_service.dart';
import 'story_viewer_page.dart';
import 'story_archive_page.dart';

class StoryListPage extends StatefulWidget {
  const StoryListPage({super.key});
  @override
  State<StoryListPage> createState() => _StoryListPageState();
}

class _StoryListPageState extends State<StoryListPage> {
  int _progress = 1;
  final Set<String> _completed = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    // 先与云端同步进度，再读取本地
    await syncStoryProgress();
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
        title: const Text('主线剧情', style: TextStyle(color: AppColors.ink)),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.menu_book, color: AppColors.ink),
            tooltip: '主线图鉴',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const StoryArchivePage()),
            ),
          ),
        ],
      ),
      body: _loading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pinkDeep),
            )
          : ListView.builder(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              itemCount: storyChapters.length,
              itemBuilder: (_, index) {
                final ch = storyChapters[index];
                final locked = ch.id > _progress;
                final done = _completed.contains(ch.id.toString());
                return _ChapterCard(
                  chapter: ch,
                  locked: locked,
                  done: done,
                  onTap: locked
                      ? null
                      : () async {
                          final refreshed = await Navigator.push<bool>(
                            context,
                            MaterialPageRoute(
                              builder: (_) => StoryViewerPage(chapter: ch),
                            ),
                          );
                          if (refreshed == true) _load();
                        },
                );
              },
            ),
    );
  }
}

class _ChapterCard extends StatelessWidget {
  final StoryChapter chapter;
  final bool locked;
  final bool done;
  final VoidCallback? onTap;

  const _ChapterCard({
    required this.chapter,
    required this.locked,
    required this.done,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        decoration: BoxDecoration(
          color: locked ? Colors.grey.shade100 : Colors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
          boxShadow: [
            BoxShadow(
              color: Color(0x12B07A8C),
              blurRadius: 5,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              // 章节序号
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: locked
                      ? Colors.grey.shade300
                      : done
                      ? const Color(0xFF4CAF50)
                      : AppColors.pinkDeep,
                  shape: BoxShape.circle,
                ),
                child: Center(
                  child: locked
                      ? const Icon(Icons.lock, color: Colors.white, size: 22)
                      : done
                      ? const Icon(Icons.check, color: Colors.white, size: 26)
                      : Text(
                          '${chapter.id}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              // 章节信息
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      chapter.title,
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.w600,
                        color: locked ? AppColors.inkSoft : AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      locked
                          ? '完成上一章解锁'
                          : chapter.sceneNote.isEmpty
                          ? '${chapter.lines.length} 页'
                          : '节点：${chapter.sceneNote}  ·  ${chapter.lines.length} 页',
                      style: TextStyle(
                        fontSize: 13,
                        color: locked
                            ? Colors.grey.shade400
                            : Colors.grey.shade600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
