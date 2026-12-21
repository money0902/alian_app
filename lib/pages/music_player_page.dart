import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:alian_app_2_0/config/music_config.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'music_service.dart';
import 'package:alian_app_2_0/services/character_life_engine.dart';
import 'package:alian_app_2_0/services/activity_context.dart';

/// 与你同行 - 播放页
/// 酷狗风格：旋转唱片 + 进度条 + 播放模式 + 歌词面板 + 角色陪伴气泡
class MusicPlayerPage extends StatefulWidget {
  final List<Song> songList;
  final int initialIndex;

  const MusicPlayerPage({
    super.key,
    required this.songList,
    required this.initialIndex,
  });

  @override
  State<MusicPlayerPage> createState() => _MusicPlayerPageState();
}

enum PlayMode { order, single, random }

class _MusicPlayerPageState extends State<MusicPlayerPage>
    with SingleTickerProviderStateMixin {
  final AudioPlayer _player = AudioPlayer();
  late int _index;
  late PlayMode _mode;
  bool _isPlaying = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;

  late AnimationController _discController;
  bool _discSpinning = false;

  // 歌词
  List<String> _lyrics = [];
  bool _lyricsPanelOpen = false;

  // 陪伴角色：null=独享，'random'=随机一位，否则为角色名
  String? _companion;
  String _companionGeneratedName = '';
  int _companionGen = 0;
  final List<Timer> _bubbleTimers = [];

  // 当前显示的气泡
  String? _bubbleText;
  Timer? _bubbleHideTimer;

  // 收藏夹
  List<MusicCollection> _collections = [];

  // 睡眠定时
  Timer? _sleepTimer;
  Timer? _sleepTicker;
  int _sleepSecondsLeft = 0;

  List<Song> get _songs => widget.songList;
  Song get _current => _songs[_index];

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex.clamp(0, _songs.length - 1);
    _mode = PlayMode.order;
    _discController =
        AnimationController(vsync: this, duration: const Duration(seconds: 20))
          ..addListener(() {
            if (mounted) setState(() {});
          });

    _player.onPositionChanged.listen((p) {
      if (mounted) setState(() => _position = p);
    });
    _player.onDurationChanged.listen((d) {
      if (mounted) setState(() => _duration = d);
    });
    _player.onPlayerStateChanged.listen((state) {
      if (mounted) setState(() => _isPlaying = state == PlayerState.playing);
    });
    _player.onPlayerComplete.listen((_) {
      if (!mounted) return;
      _onTrackComplete();
    });

    _loadCollections();
    _startSong(_index, autostart: true);
  }

  @override
  void dispose() {
    for (final t in _bubbleTimers) {
      t.cancel();
    }
    _bubbleHideTimer?.cancel();
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _discController.dispose();
    _player.dispose();
    super.dispose();
  }

  // ==================== 睡眠定时 ====================
  Future<void> _pickSleepTimer() async {
    final choice = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.white,
      builder: (context) {
        final options = <int, String>{
          0: '关闭定时',
          15: '15分钟后',
          30: '30分钟后',
          45: '45分钟后',
          60: '60分钟后',
        };
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  '睡眠定时',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
              ...options.entries.map(
                (e) => ListTile(
                  leading: const Icon(
                    Icons.bedtime_outlined,
                    color: AppColors.pinkDeep,
                  ),
                  title: Text(e.value),
                  trailing: _sleepSecondsLeft > 0 && (_sleepMinutes == e.key)
                      ? const Icon(Icons.check, color: AppColors.pinkDeep)
                      : null,
                  onTap: () => Navigator.pop(context, e.key),
                ),
              ),
            ],
          ),
        );
      },
    );
    if (choice == null) return;
    _cancelSleepTimer();
    if (choice <= 0) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('睡眠定时已关闭')));
      }
      return;
    }
    setState(() => _sleepSecondsLeft = choice * 60);
    _sleepTimer = Timer(Duration(minutes: choice), _sleepTimerFired);
    _sleepTicker = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_sleepSecondsLeft > 0 && mounted) {
        setState(() => _sleepSecondsLeft = _sleepSecondsLeft - 1);
      } else {
        t.cancel();
      }
    });
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('$choice 分钟后自动暂停播放，晚安 🛌')));
    }
  }

  int get _sleepMinutes => (_sleepSecondsLeft / 60).ceil();

  void _cancelSleepTimer() {
    _sleepTimer?.cancel();
    _sleepTicker?.cancel();
    _sleepTimer = null;
    _sleepTicker = null;
    if (mounted) setState(() => _sleepSecondsLeft = 0);
  }

  Future<void> _sleepTimerFired() async {
    _sleepTicker?.cancel();
    _sleepTicker = null;
    _sleepTimer = null;
    if (mounted) setState(() => _sleepSecondsLeft = 0);
    _stopDisc();
    if (_isPlaying) {
      await _player.pause();
    }
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('睡眠定时到了，好好睡一觉 💤 晚安~')));
    }
  }

  // ==================== 收藏夹 ====================
  Future<void> _loadCollections() async {
    final cols = await loadCollections();
    if (mounted) setState(() => _collections = cols);
  }

  Future<void> _toggleFavorite() async {
    if (_collections.isEmpty) {
      final msg = '还没有收藏夹，请先到音乐库创建';
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(msg)));
      }
      return;
    }
    final pick = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      builder: (context) {
        final rows = <Widget>[];
        for (final c in _collections) {
          final fav = c.contains(_current.id);
          rows.add(
            ListTile(
              leading: Icon(
                fav ? Icons.favorite : Icons.favorite_border,
                color: AppColors.pinkDeep,
              ),
              title: Text(c.folderName),
              subtitle: Text('${c.songIds.length}首'),
              onTap: () => Navigator.pop(context, c.dbId.toString()),
            ),
          );
        }
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(12),
                child: Text(
                  '选择收藏夹',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
              ...rows,
            ],
          ),
        );
      },
    );
    if (pick == null) return;
    final dbId = int.tryParse(pick);
    if (dbId == null) return;
    final col = _collections.where((c) => c.dbId == dbId).firstOrNull;
    if (col == null) return;
    if (col.contains(_current.id)) {
      await removeSongFromCollection(dbId, _current.id);
    } else {
      await addSongToCollection(dbId, _current.id);
    }
    await _loadCollections();
  }

  // ==================== 播放控制 ====================
  Future<void> _startSong(int index, {bool autostart = true}) async {
    final i = index.clamp(0, _songs.length - 1);
    setState(() {
      _index = i;
      _position = Duration.zero;
      _duration = Duration.zero;
      _lyrics = [];
    });
    await _player.stop();

    // 解压 asset 到本地临时文件（桌面/移动端通吃）
    final tmpDir = await getTemporaryDirectory();
    final fileName = _current.audioAsset.split('/').last;
    final tmpFile = File('${tmpDir.path}/$fileName');
    try {
      final data = await rootBundle.load(_current.audioAsset);
      await tmpFile.writeAsBytes(data.buffer.asUint8List(), flush: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('加载歌曲失败：${_current.title}')));
      }
      return;
    }
    await _player.play(DeviceFileSource(tmpFile.path));
    if (!autostart) {
      await _player.pause();
    }
    // 记录一次播放（最近播放 / 听歌周月报数据）
    if (autostart) {
      unawaited(recordMusicPlay(_current.id));
      // 听歌记录写入后，活动快照立刻失效（聊天里能尽快提到在听什么）
      ActivitySnapshotService.instance.invalidate();
      // 你开始听歌 → 某个角色可能「碰巧也在听」
      unawaited(
        onMusicPlayed(
          title: _current.title,
          artist: _current.artist,
          songId: _current.id,
        ),
      );
    }
    _loadLyric();
    _startCompanion();
  }

  Future<void> _loadLyric() async {
    try {
      final data = await rootBundle.loadString(_current.lyricAsset);
      final lines = data
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (mounted) setState(() => _lyrics = lines);
    } catch (e) {
      if (mounted) setState(() => _lyrics = []);
    }
  }

  Future<void> _togglePlay() async {
    if (_isPlaying) {
      _stopDisc();
      await _player.pause();
    } else {
      _startDisc();
      await _player.resume();
    }
  }

  void _next() {
    _index = _nextIndex(1);
    _startSong(_index);
  }

  void _prev() {
    if (_position.inSeconds > 3) {
      _player.seek(Duration.zero);
      return;
    }
    _index = _nextIndex(-1);
    _startSong(_index);
  }

  int _nextIndex(int step) {
    if (_songs.length == 1) return 0;
    switch (_mode) {
      case PlayMode.random:
        var next = Random().nextInt(_songs.length);
        while (next == _index) {
          next = Random().nextInt(_songs.length);
        }
        return next;
      case PlayMode.single:
        return _index;
      case PlayMode.order:
        return (_index + step + _songs.length) % _songs.length;
    }
  }

  void _onTrackComplete() {
    switch (_mode) {
      case PlayMode.single:
        _startSong(_index);
        break;
      case PlayMode.order:
      case PlayMode.random:
        _next();
        break;
    }
  }

  Future<void> _seek(double value) async {
    final ms = (value * _duration.inMilliseconds).toInt().clamp(
      0,
      _duration.inMilliseconds,
    );
    await _player.seek(Duration(milliseconds: ms));
  }

  void _cycleMode() {
    setState(() {
      _mode = PlayMode.values[(_mode.index + 1) % PlayMode.values.length];
    });
  }

  // ==================== 唱片动画 ====================
  void _startDisc() {
    if (!_discSpinning) {
      _discSpinning = true;
      _discController.repeat();
    }
  }

  void _stopDisc() {
    _discSpinning = false;
    _discController.stop();
  }

  // ==================== 陪伴气泡 ====================
  Future<void> _pickCompanion() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.white,
      isScrollControlled: true,
      builder: (context) {
        final names = getAllCharacterNames().where((n) => n != '莉莉').toList();
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.6,
            ),
            child: ListView(
              shrinkWrap: true,
              children: [
                const Padding(
                  padding: EdgeInsets.all(12),
                  child: Center(
                    child: Text(
                      '听歌陪伴',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                ListTile(
                  leading: const Icon(Icons.shuffle, color: AppColors.pinkDeep),
                  title: const Text('随机一位'),
                  onTap: () => Navigator.pop(context, 'random'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.person_off_outlined,
                    color: AppColors.inkSoft,
                  ),
                  title: const Text('独自聆听'),
                  onTap: () => Navigator.pop(context, 'solo'),
                ),
                const Divider(height: 1),
                ...names.map(
                  (n) => ListTile(
                    leading: _charAvatar(n),
                    title: Text(n),
                    onTap: () => Navigator.pop(context, n),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (choice == null) return;
    if (choice == 'solo') {
      _clearCompanion();
      return;
    }
    setState(() {
      _companion = choice;
      _companionGeneratedName = choice == 'random' ? '' : choice;
    });
    _startCompanion();
    _showCompanionNotice();
  }

  void _showCompanionNotice() {
    final charName = _companionGeneratedName;
    if (charName.isEmpty) return;
    _bubbleHideTimer?.cancel();
    setState(() {
      _bubbleText = '$charName 来陪你听这首歌了';
    });
    _bubbleHideTimer = Timer(const Duration(seconds: 6), () {
      if (mounted && _bubbleText != null) {
        setState(() => _bubbleText = null);
      }
    });
  }

  Widget _charAvatar(String name) {
    final path = AlianImage[name];
    if (path == null) {
      return ClipOval(
        child: Container(
          width: 40,
          height: 40,
          color: AppColors.pinkDeep,
          child: const Icon(Icons.person, color: Colors.white),
        ),
      );
    }
    return ClipOval(
      child: Image.asset(
        path,
        width: 40,
        height: 40,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          width: 40,
          height: 40,
          color: AppColors.pinkDeep,
          child: const Icon(Icons.person, color: Colors.white),
        ),
      ),
    );
  }

  void _clearCompanion() {
    for (final t in _bubbleTimers) {
      t.cancel();
    }
    _bubbleTimers.clear();
    _bubbleHideTimer?.cancel();
    setState(() {
      _companion = null;
      _companionGeneratedName = '';
      _bubbleText = null;
    });
  }

  Future<void> _startCompanion() async {
    if (_companion == null) return;
    for (final t in _bubbleTimers) {
      t.cancel();
    }
    _bubbleTimers.clear();
    _bubbleHideTimer?.cancel();
    setState(() {
      _bubbleText = null;
    });

    if (_companion == 'random') {
      final names = getAllCharacterNames().where((n) => n != '莉莉').toList();
      final r = Random().nextInt(names.length);
      _companionGeneratedName = names[r];
    } else {
      _companionGeneratedName = _companion!;
    }
    final charName = _companionGeneratedName;
    if (charName.isEmpty) return;

    // 立刻排本地兜底感想，保证一定出现气泡（20~50s 第一条，85~115s 第二条）
    _scheduleBubbles(_defaultCompanionLines(charName), baseDelay: 20000);

    // 后台生成 AI 句子，成功后替换掉兜底气泡
    final genToken = ++_companionGen;
    final msgs = await _generateCompanionMessages(charName);
    if (!mounted) return;
    if (genToken != _companionGen) return;
    if (msgs.isEmpty) return;

    for (final t in _bubbleTimers) {
      t.cancel();
    }
    _bubbleTimers.clear();
    _scheduleBubbles(msgs);
  }

  /// 依次安排气泡：第 1 条在 baseDelay~baseDelay+30s 弹出，之后每条 +60~90s
  void _scheduleBubbles(List<String> lines, {int baseDelay = 60000}) {
    var delayMs = 0;
    for (final m in lines) {
      delayMs += Random().nextInt(30000) + baseDelay;
      _bubbleTimers.add(
        Timer(Duration(milliseconds: delayMs), () {
          if (!mounted) return;
          _bubbleHideTimer?.cancel();
          setState(() {
            _bubbleText = m;
          });
          _bubbleHideTimer = Timer(const Duration(seconds: 8), () {
            if (mounted) {
              setState(() {
                _bubbleText = null;
              });
            }
          });
        }),
      );
    }
  }

  Future<List<String>> _generateCompanionMessages(String charName) async {
    final lyrics = _lyrics.isEmpty ? '（暂无歌词）' : _lyrics.take(6).join('\n');
    final char = await getCharacter(charName);
    final baseSetting =
        char?.baseSetting ??
        defaultCharacters[charName]?.baseSetting ??
        '温柔体贴，会认真听歌';
    final bond = char?.events?.isNotEmpty == true
        ? '\n【共同经历】${char!.events}'
        : '';
    final prompt =
        """你是$charName。
【人设】：$baseSetting
你正陪用户一起听歌《${_current.title}》，歌手的感受如下：
「$lyrics」
请以$charName的口吻，在听歌时写下2~3句对用户说的话，要贴合这首歌的情绪和歌词意境。一句一行，每句不超过30字，不要序号，不要话题标签，不要任何解释。直接输出这些话。$bond""";

    try {
      final res = await callOpenRouter(
        messages: [
          {"role": "system", "content": prompt},
          {"role": "user", "content": "请写出2~3句听歌感受"},
        ],
      );
      final data = json.decode(res.body);
      final raw = extractFullReply(data);
      final lines = raw
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .map((l) => l.replaceAll(RegExp(r'^[1-3][.、]?\s*'), ''))
          .map((l) => l.replaceAll(RegExp(r'^[「「"」」*>\-\s]+'), ''))
          .toList();
      if (lines.isEmpty) return [];
      return lines.take(3).toList();
    } catch (e) {
      print('生成陪伴消息失败: $e');
      return [];
    }
  }

  /// AI 失败时的本地兜底文案
  List<String> _defaultCompanionLines(String charName) {
    final pool = <String, List<String>>{
      '言伶': ['这首歌好好听，我想到你了', '别想太多，我在你身边呢'],
      '沈颜': ['陪大小姐听歌，挺享受的', '这旋律不错，适合我们俩'],
      '陈斯年': ['听着歌，别离开我视线', '安静听会儿，我在'],
      '谢意': ['姐姐，这首歌像在说我们', '姐姐，我也只听着你心里的歌'],
      '白昇': ['别太累了，好好放松听会儿歌', '我陪着你，什么也不用想'],
      '司木楠': ['喂，这首歌不错吧！', '我、我才不是特意陪你听的！'],
    };
    return pool[charName] ?? ['静静听，别说话，我在陪你', '这首歌，送给你'];
  }

  void _toggleLyrics() {
    setState(() => _lyricsPanelOpen = !_lyricsPanelOpen);
  }

  // ==================== 界面 ====================
  String _fmt(Duration d) {
    final m = d.inMinutes.toString().padLeft(2, '0');
    final s = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String _mmss(int seconds) {
    final m = (seconds ~/ 60).toString().padLeft(2, '0');
    final s = (seconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  IconData get _modeIcon => switch (_mode) {
    PlayMode.order => Icons.repeat,
    PlayMode.single => Icons.repeat_one,
    PlayMode.random => Icons.shuffle,
  };

  bool _isInCollection(int songId) =>
      _collections.any((c) => c.contains(songId));

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      body: Stack(
        children: [
          // 奶白渐变背景
          Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0xFFFFF4F8), AppColors.cream],
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(
                          Icons.keyboard_arrow_down,
                          color: AppColors.ink,
                          size: 28,
                        ),
                        onPressed: () => Navigator.pop(context),
                      ),
                      Expanded(
                        child: Text(
                          '与你同行',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            color: AppColors.ink,
                            fontSize: 18,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _isInCollection(_current.id)
                              ? Icons.favorite
                              : Icons.favorite_border,
                          color: AppColors.pinkDeep,
                        ),
                        onPressed: _toggleFavorite,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Column(
                    children: [
                      const Spacer(flex: 1),
                      // 唱片
                      _disc(),
                      const SizedBox(height: 28),
                      Text(
                        _current.title,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _current.artist,
                        style: const TextStyle(
                          fontSize: 14,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      // AI 陪伴感想区（歌曲名下方的空白处）
                      _companionZone(),
                      // 进度条
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24),
                        child: Row(
                          children: [
                            Text(
                              _fmt(_position),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSoft,
                              ),
                            ),
                            Expanded(
                              child: Slider(
                                value: _duration.inMilliseconds > 0
                                    ? (_position.inMilliseconds /
                                              _duration.inMilliseconds)
                                          .clamp(0.0, 1.0)
                                    : 0,
                                onChanged: (_) {},
                                onChangeEnd: (v) => _seek(v),
                                activeColor: AppColors.pinkDeep,
                                inactiveColor: AppColors.pinkLine,
                              ),
                            ),
                            Text(
                              _fmt(_duration),
                              style: const TextStyle(
                                fontSize: 12,
                                color: AppColors.inkSoft,
                              ),
                            ),
                          ],
                        ),
                      ),
                      // 控制按钮
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8, top: 4),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                IconButton(
                                  icon: Icon(
                                    _modeIcon,
                                    color: _mode == PlayMode.order
                                        ? AppColors.inkSoft
                                        : AppColors.pinkDeep,
                                  ),
                                  onPressed: _cycleMode,
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  iconSize: 40,
                                  icon: const Icon(
                                    Icons.skip_previous,
                                    color: AppColors.ink,
                                  ),
                                  onPressed: _prev,
                                ),
                                const SizedBox(width: 12),
                                _playButton(),
                                const SizedBox(width: 12),
                                IconButton(
                                  iconSize: 40,
                                  icon: const Icon(
                                    Icons.skip_next,
                                    color: AppColors.ink,
                                  ),
                                  onPressed: _next,
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  icon: Icon(
                                    Icons.notes,
                                    color: _lyricsPanelOpen
                                        ? AppColors.inkSoft
                                        : AppColors.pinkDeep,
                                  ),
                                  onPressed: _toggleLyrics,
                                ),
                                const SizedBox(width: 4),
                                IconButton(
                                  icon: Icon(
                                    Icons.bedtime_outlined,
                                    color: _sleepSecondsLeft > 0
                                        ? AppColors.pinkDeep
                                        : AppColors.inkSoft,
                                  ),
                                  onPressed: _pickSleepTimer,
                                ),
                              ],
                            ),
                            if (_sleepSecondsLeft > 0)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 6),
                                child: Text(
                                  '🛌 ${_mmss(_sleepSecondsLeft)} 后自动暂停',
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: AppColors.pinkDeep,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          // 陪伴选择按钮（左下角）
          Positioned(
            left: 16,
            bottom: 24,
            child: GestureDetector(
              onTap: _pickCompanion,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  boxShadow: [
                    BoxShadow(color: Color(0x12B07A8C), blurRadius: 8),
                  ],
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_companionGeneratedName.isNotEmpty)
                      SizedBox(
                        width: 26,
                        height: 26,
                        child: ClipOval(
                          child: Image.asset(
                            AlianImage[_companionGeneratedName] ??
                                'assets/image/lili.png',
                            fit: BoxFit.cover,
                            errorBuilder: (_, __, ___) => const Icon(
                              Icons.person,
                              color: Colors.white,
                              size: 16,
                            ),
                          ),
                        ),
                      )
                    else
                      const Icon(
                        Icons.headphones,
                        color: AppColors.pinkDeep,
                        size: 22,
                      ),
                    const SizedBox(width: 6),
                    Text(
                      _companionGeneratedName.isEmpty
                          ? '选择陪伴'
                          : _companion == 'random'
                          ? '${_companionGeneratedName} ♪'
                          : _companionGeneratedName,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.ink,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          // 歌词面板（酷狗式半透明覆盖层）
          Positioned.fill(
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 300),
              opacity: _lyricsPanelOpen ? 1 : 0,
              child: IgnorePointer(
                ignoring: !_lyricsPanelOpen,
                child: _lyricsPanelOpen
                    ? _buildLyricsOverlay()
                    : const SizedBox(),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLyricsOverlay() {
    return GestureDetector(
      onTap: _toggleLyrics,
      child: Container(
        color: const Color(0xF2FFFBF7),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
            child: Column(
              children: [
                Row(
                  children: [
                    Text(
                      _current.title,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      _current.artist,
                      style: const TextStyle(
                        fontSize: 13,
                        color: AppColors.inkSoft,
                      ),
                    ),
                    const Spacer(),
                    Icon(Icons.close, color: AppColors.inkSoft),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: GestureDetector(
                    onTap: () {},
                    child: _lyrics.isEmpty
                        ? const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.music_off,
                                  color: Color(0xFFCBADB8),
                                  size: 40,
                                ),
                                SizedBox(height: 8),
                                Text(
                                  '暂无歌词',
                                  style: TextStyle(color: AppColors.inkSoft),
                                ),
                              ],
                            ),
                          )
                        : SingleChildScrollView(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: _lyrics
                                  .map(
                                    (l) => Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 5,
                                      ),
                                      child: Text(
                                        l,
                                        style: const TextStyle(
                                          fontSize: 16,
                                          height: 1.5,
                                          color: AppColors.ink,
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          ),
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  '点空白处或圆盘关闭',
                  style: TextStyle(fontSize: 12, color: Color(0xFFB39AA6)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _companionZone() {
    return Expanded(
      child: Center(
        child: SingleChildScrollView(
          physics: const NeverScrollableScrollPhysics(),
          child: AnimatedOpacity(
            opacity: _bubbleText != null ? 1 : 0.6,
            duration: const Duration(milliseconds: 400),
            child: _bubbleText == null
                ? const Text(
                    '♪ 点左下角选一位陪你听歌',
                    style: TextStyle(fontSize: 13, color: Color(0xFFB39AA6)),
                  )
                : Container(
                    constraints: const BoxConstraints(maxWidth: 320),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      boxShadow: AppShadow.chip,
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 34,
                          height: 34,
                          child: ClipOval(
                            child: Image.asset(
                              AlianImage[_companionGeneratedName] ??
                                  'assets/image/lili.png',
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) => Container(
                                color: AppColors.pinkDeep,
                                child: const Icon(
                                  Icons.person,
                                  color: Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _companionGeneratedName,
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: AppColors.pinkDeep,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _bubbleText!,
                                style: const TextStyle(
                                  fontSize: 14,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }

  Widget _playButton() {
    return GestureDetector(
      onTap: _togglePlay,
      child: Container(
        width: 64,
        height: 64,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          gradient: LinearGradient(
            colors: [AppColors.pink, AppColors.pinkDeep],
          ),
          boxShadow: [
            BoxShadow(
              color: Color(0x66FB5C86),
              blurRadius: 16,
              offset: Offset(0, 4),
            ),
          ],
        ),
        child: Icon(
          _isPlaying ? Icons.pause : Icons.play_arrow,
          color: Colors.white,
          size: 36,
        ),
      ),
    );
  }

  Widget _disc() {
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 300),
      opacity: _lyricsPanelOpen ? 0.3 : 1,
      child: RotationTransition(
        turns: _discController,
        child: GestureDetector(
          onTap: _toggleLyrics,
          child: Container(
            width: 240,
            height: 240,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFFF9DBB), Color(0xFFFFCAD9)],
              ),
              boxShadow: [
                BoxShadow(
                  color: const Color(0x33F2588A),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                // 唱片纹路
                for (var i = 0; i < 4; i++)
                  Container(
                    width: 240 - i * 48,
                    height: 240 - i * 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: Colors.white.withOpacity(0.25),
                        width: 1.5,
                      ),
                    ),
                  ),
                // 中心
                Container(
                  width: 60,
                  height: 60,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.pinkDeep,
                    border: Border.all(color: AppColors.pinkDeep, width: 4),
                  ),
                  child: const Icon(
                    Icons.music_note,
                    color: Colors.white,
                    size: 28,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
