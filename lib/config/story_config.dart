// ==================== 主线剧情 · 数据定义 ====================
//
// ⭐ 你想写新剧情时，不需要改其他任何文件，只需要：
//   1. 在下面「我的剧情」区域复制一个 StoryChapter 照着改
//   2. 把新的章节对象加进 storyChapters 列表
//
// 【一句台词 = 一页】观看页按顺序播放，谁说话就显示谁。
//
// 可用的"说话方法"：
//   b('旁白文字')               → 无人，只显示背景
//   YL('...') SY('...') SN('...')  → 言伶 / 沈颜 / 司木楠
//   CSN('...') XY('...') BS('...') LL('...')  → 陈斯年 / 谢意 / 白昇 / 莉莉
//   ME('...')                   → 小熳（你自己）用 manman.jpg
//   sp('路人甲', '台词')         → 路人（无图，显示剪影+名字）
//   sp('老板', '台词', image: 'assets/image/1.jpg')  → 路人可指定图片
//
// 【StoryChapter 字段说明】
//   id: 章节序号（从1开始，必须唯一）
//   title: 章节名（显示在列表和观看页顶部）
//   background: 该章背景图（整章不变）
//   characters: 出场角色名单 → 通关后这些角色各自更新一条经历
//   sceneNote: 节点名（会显示在角色的"经历"卡片上）
//   lines: 剧情对话，按顺序一页一页播放
//
// ⚠️ 每个角色每章最多一个节点（一条经历），名单里别重复写同一个人。

// ==================== 数据结构 ====================

/// 一句剧情：speaker 为 null 表示旁白（画面上没有人物）
class StoryLine {
  final String? speaker;
  final String text;
  final String? image; // 手动指定的立绘图（路人甲可选）
  final String? background; // 从这句开始切换场景背景图（不填则沿用上一张）

  const StoryLine(this.speaker, this.text, {this.image, this.background});
}

/// 一章剧情
class StoryChapter {
  final int id;
  final String title;
  final String background;
  final List<String> characters; // 通关后更新经历的角色
  final String sceneNote; // 节点名
  final List<StoryLine> lines;

  const StoryChapter({
    required this.id,
    required this.title,
    this.background = 'assets/image/1.jpg',
    this.characters = const [],
    this.sceneNote = '',
    required this.lines,
  });

  /// 出场角色去重后的名单（通关时逐个更新经历）
  List<String> get uniqueCharacters =>
      characters.toSet().toList(growable: false);
}

// ==================== 说话方法 ====================
// 所有方法的最后都可加 bg: '图片路径' 来切换背景，例如：
//   b('……', bg: 'assets/image/2.jpg')   这一句开始换背景
//   YL('台词', bg: 'assets/image/3.jpg')  这句说话时切到新场景
// 不填 bg 就一直沿用当前（上一句或章节默认）背景。

StoryLine say(String? speaker, String text, {String? image, String? bg}) =>
    StoryLine(speaker, text, image: image, background: bg);

StoryLine b(String text, {String? bg}) => say(null, text, bg: bg); // 旁白
StoryLine YL(String t, {String? bg}) => say('言伶', t, bg: bg); // 言伶
StoryLine SY(String t, {String? bg}) => say('沈颜', t, bg: bg); // 沈颜
StoryLine CSN(String t, {String? bg}) => say('陈斯年', t, bg: bg); // 陈斯年
StoryLine XY(String t, {String? bg}) => say('谢意', t, bg: bg); // 谢意
StoryLine BS(String t, {String? bg}) => say('白昇', t, bg: bg); // 白昇
StoryLine SN(String t, {String? bg}) => say('司木楠', t, bg: bg); // 司木楠
StoryLine LL(String t, {String? bg}) => say('莉莉', t, bg: bg); // 莉莉
StoryLine ME(String t, {String? bg}) => say('小熳', t, bg: bg); // 小熳
StoryLine sp(String name, String t, {String? image, String? bg}) =>
    say(name, t, image: image ?? 'assets/image/qunzhong.png', bg: bg); // 路人

// ==================== 角色 → 立绘图 ====================

const Map<String, String> storyCharImages = {
  '莉莉': 'assets/image/lilizx.png',
  '言伶': 'assets/image/yanling.png',
  '沈颜': 'assets/image/shenyan.png',
  '陈斯年': 'assets/image/chensinian.png',
  '谢意': 'assets/image/xieyi.png',
  '白昇': 'assets/image/baisheng.png',
  '司木楠': 'assets/image/simunan.png',
  '小熳': 'assets/image/manman.jpg',
};

/// 根据一句台词解析当前立绘图；旁白或找不到返回 null
String? resolveCharImage(StoryLine line) {
  if (line.speaker == null) return null;
  if (line.image != null) return line.image;
  return storyCharImages[line.speaker];
}

// ==================== 我的剧情 ====================
// 👇 在这里复制 StoryChapter 写你的剧情，然后加到 storyChapters 里

final List<StoryChapter> storyChapters = [
  StoryChapter(
    id: 1,
    title: '第一章:风暴来袭',
    background: 'assets/image/zx_1_1.png',
    characters: ['言伶'],
    sceneNote: '初识',
    lines: [
      b('临近夜晚的傍晚，奇怪的是这一天的日落十分昏暗'),
      b('听到暴雨下了一天后，终于停下，楼下却突然传来几声尖叫'),
      sp('宿舍同学', '什么东西？快看楼下那个东西！'),
      sp('宿舍同学', '好可怕，快！快把房门锁好！'),
      b('与此同时，舍友跑回来，她惊慌失措锁上宿舍门！'),
      sp('舍友1', '不好了！楼下有个灰色的人在路上乱咬人！'),
      ME('什么意思？'),
      sp('舍友1', '你过来看！'),
      b('我走到阳台上，看到了楼下的景色', bg: 'assets/image/zx_1_2.png'),
      b('楼下是丧尸，只有一个，它手里还拎着一个失去头部的人'),
      b('其他舍友也看到了，大家脸上都是害怕，抓紧锁上了门'),
      sp('舍友1', '好可怕！这下我们怎么办啊？'),
      sp('舍友2', '别慌，先锁好门吧，我们躲两天，等军队的人来了也许我们就安全了。'),
      b('我看向外面昏暗的景色，陷入了深思'),
      ME('怎么会出现丧尸呢，真是太奇怪了？', bg: 'assets/image/zx_1_1.png'),
      b('我拿出手机查看新闻，这次发现全国有其他地方都出现了此等案例'),
      b('只不过平时我全然没有注意这些新闻'),
      b('天色落幕，我们都在宿舍内，外面传来越来越多此起彼伏的尖叫'),
    ],
  ),

  StoryChapter(
    id: 2,
    title: '第二章 · 游乐园',
    background: 'assets/image/1.jpg',
    characters: ['言伶', '沈颜', '谢意'],
    sceneNote: '一起尽兴',
    lines: [
      b('周末的游乐园人山人海，阳光正好。'),
      sp('保安', '请出示门票。'),
      YL('票在我这，别急。'),
      ME('我们真的要去坐那个过山车吗……'),
      ME('我有点怕高。'),
      SY('怕高？大小姐，我陪你。'),
      XY('姐姐怕的话，握着我的手就好。'),
      b('尖叫和大笑混在一起，三颗心都靠得很近。'),
    ],
  ),

  StoryChapter(
    id: 3,
    title: '第三章 · 全家福',
    background: 'assets/image/1.jpg',
    characters: ['言伶', '沈颜', '陈斯年', '谢意', '白昇', '司木楠', '莉莉'],
    sceneNote: '齐聚一堂',
    lines: [
      b('很久以后，他们仍然记得第一次全部到齐的那一天。'),
      LL('小熳！今天大家都在，太热闹啦！'),
      YL('人齐了就好。'),
      SY('大小姐，站在我旁边吧。'),
      CSN('位置我已经留好了。'),
      XY('姐姐，别站太远。'),
      BS('都到齐了，没有什么比这更好的了。'),
      SN('队长，别走丢了啊！'),
      ME('嗯，都在呢。'),
      b('那一天阳光很好，你们都在。'),
    ],
  ),
];
