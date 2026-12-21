import 'package:alian_app_2_0/config/music_config.dart';
import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'music_player_page.dart';
import 'music_report_page.dart';
import 'music_service.dart';

/// 与你同行 - 音乐库页
class MusicLibraryPage extends StatefulWidget {
  const MusicLibraryPage({super.key});

  @override
  State<MusicLibraryPage> createState() => _MusicLibraryPageState();
}

class _MusicLibraryPageState extends State<MusicLibraryPage> {
  List<MusicCollection> _collections = [];
  List<Map<String, dynamic>> _recent = [];
  bool _loading = false;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    final cols = await loadCollections();
    final recent = await loadRecentMusicPlays();
    if (!mounted) return;
    setState(() {
      _collections = cols;
      _recent = recent;
      _loading = false;
    });
  }

  List<Song> get _filteredSongs {
    final q = _query.trim();
    if (q.isEmpty) return allSongs;
    return allSongs
        .where((s) => s.title.contains(q) || s.artist.contains(q))
        .toList();
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('新建收藏夹'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 12,
          decoration: const InputDecoration(hintText: '收藏夹名称'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    if (name == null || name.isEmpty) return;
    final ok = await createCollection(name);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('创建失败，请稍后重试')));
      return;
    }
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        title: const Text(
          '与你同行',
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w500,
          ),
        ),
        elevation: 0,
        actions: [
          IconButton(
            icon: const Icon(Icons.bar_chart, color: AppColors.ink),
            tooltip: '听歌周/月报',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => const MusicReportPage()),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: TextField(
              onChanged: (v) => setState(() => _query = v),
              decoration: InputDecoration(
                hintText: '搜索歌曲 / 歌手',
                prefixIcon: const Icon(Icons.search, color: AppColors.inkSoft),
                filled: true,
                fillColor: Colors.white,
                contentPadding: const EdgeInsets.symmetric(vertical: 0),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(24),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              color: AppColors.pinkDeep,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  if (_recent.isNotEmpty) ...[
                    _sectionTitle('最近播放'),
                    ..._recent.take(5).map((r) {
                      final song = r['song'] as Song?;
                      if (song == null) return const SizedBox.shrink();
                      return _songTile(
                        song,
                        subtitle:
                            '${r['play_count']} 次 · 伴你聆听 ${_recentTime(r['last_played_at'] as String?)}',
                      );
                    }),
                    const SizedBox(height: 4),
                  ],
                  _sectionTitle('全部歌曲', trailing: '${_filteredSongs.length}首'),
                  if (_filteredSongs.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(
                        child: Text(
                          '没有找到歌曲',
                          style: TextStyle(color: AppColors.inkSoft),
                        ),
                      ),
                    )
                  else
                    ..._filteredSongs.map((s) => _songTile(s)),
                  const SizedBox(height: 12),
                  _sectionTitle('收藏夹'),
                  if (_loading)
                    const Padding(
                      padding: EdgeInsets.all(16),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppColors.pinkDeep,
                        ),
                      ),
                    )
                  else if (_collections.isEmpty)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 24),
                      child: Center(
                        child: Text(
                          '还没有收藏夹，点右下角建一个吧',
                          style: TextStyle(color: AppColors.inkSoft),
                        ),
                      ),
                    )
                  else
                    ..._collections.map((c) => _collectionTile(c)),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _createFolder,
        backgroundColor: AppColors.pinkDeep,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.create_new_folder_outlined),
        label: const Text('新建收藏夹'),
      ),
    );
  }

  Widget _sectionTitle(String title, {String? trailing}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const Spacer(),
          if (trailing != null)
            Text(
              trailing,
              style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
        ],
      ),
    );
  }

  Widget _songTile(Song song, {String? subtitle}) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          BoxShadow(
            color: Color(0x12B07A8C),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: _discIcon(),
        title: Text(
          song.title,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        subtitle: Text(
          subtitle ?? song.artist,
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
        trailing: const Icon(
          Icons.play_circle_outline,
          color: AppColors.pinkDeep,
          size: 28,
        ),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) => MusicPlayerPage(
                songList: _filteredSongs,
                initialIndex: _filteredSongs.indexOf(song),
              ),
            ),
          ).then((_) => _refresh());
        },
      ),
    );
  }

  Widget _collectionTile(MusicCollection c) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: [
          BoxShadow(
            color: Color(0x12B07A8C),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: const Color(0x22FF5B81),
            borderRadius: BorderRadius.circular(10),
          ),
          child: const Icon(Icons.folder, color: AppColors.pinkDeep),
        ),
        title: Text(
          c.folderName,
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w500),
        ),
        subtitle: Text(
          '${c.songIds.length}首',
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
        trailing: const Icon(
          Icons.arrow_forward_ios,
          color: AppColors.inkSoft,
          size: 16,
        ),
        onTap: () {
          final songs = c.songIds
              .map((id) => allSongs.where((s) => s.id == id).toList())
              .expand((x) => x)
              .toList();
          if (songs.isEmpty) {
            ScaffoldMessenger.of(
              context,
            ).showSnackBar(const SnackBar(content: Text('这个收藏夹还没有歌曲')));
            return;
          }
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (context) =>
                  MusicPlayerPage(songList: songs, initialIndex: 0),
            ),
          ).then((_) => _refresh());
        },
        onLongPress: () => _confirmDeleteCollection(c),
      ),
    );
  }

  Future<void> _confirmDeleteCollection(MusicCollection c) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: Colors.white,
        title: const Text('删除收藏夹'),
        content: Text('确定删除「${c.folderName}」吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text(
              '删除',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await deleteCollection(c.dbId!);
    _refresh();
  }

  String _recentTime(String? iso) {
    if (iso == null || iso.isEmpty) return '最近';
    final t = DateTime.tryParse(iso);
    if (t == null) return '最近';
    final now = DateTime.now();
    final diff = now.difference(t);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inHours < 1) return '${diff.inMinutes}分钟前';
    if (diff.inDays < 1) return '${diff.inHours}小时前';
    if (diff.inDays < 7) return '${diff.inDays}天前';
    return '${t.month}月${t.day}日';
  }

  Widget _discIcon() {
    return ClipOval(
      child: Container(
        width: 44,
        height: 44,
        color: AppColors.pinkDeep,
        alignment: Alignment.center,
        child: const Icon(Icons.music_note, color: Colors.white, size: 22),
      ),
    );
  }
}
