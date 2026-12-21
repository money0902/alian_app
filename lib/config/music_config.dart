/// 与你同行 - 歌曲配置
/// 新增歌曲：在 allSongs 列表末尾追加 Song 对象，mp3/歌词放入 assets/music/
class Song {
  final int id;
  final String title;
  final String artist;
  final String audioAsset; // assets/music/xxx.mp3
  final String lyricAsset; // assets/music/xxx.txt

  const Song({
    required this.id,
    required this.title,
    required this.artist,
    required this.audioAsset,
    required this.lyricAsset,
  });
}

const List<Song> allSongs = [
  Song(
    id: 1,
    title: '小幸运',
    artist: '田馥甄',
    audioAsset: 'assets/music/小幸运.mp3',
    lyricAsset: 'assets/music/小幸运.txt',
  ),
];
