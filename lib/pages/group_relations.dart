import 'dart:math';

/// ==================== 群聊 · 角色关系网 ====================
///
/// 群聊不刷屏的核心不是「少发」，而是「谁有资格发」。
/// 这里把 7 个角色在群里的身份、话题偏好、以及他们彼此的关系写死，
/// 让每个人说话时都带着「我跟谁熟、我看谁不顺眼」的底色。

/// 一段双向关系里，两个人各自的看法
class GroupBond {
  const GroupBond(this.level, this.note);

  /// 熟 · 一般 · 陌生
  final String level;

  /// 这个人对另一个人的一句态度
  final String note;

  bool get close => level == '熟';
  bool get distant => level == '陌生';
}

class GroupMember {
  const GroupMember({
    required this.name,
    required this.nickname,
    required this.tagline,
    required this.withUser,
    required this.topics,
    required this.fallback,
    required this.warmth,
  });

  /// 真名（和 characterConfigs / 数据库一致）
  final String name;

  /// 群昵称（聊天气泡上显示的名字）
  final String nickname;

  /// 一句话定位
  final String tagline;

  /// 和用户的关系
  final String withUser;

  /// 感兴趣的话题关键词，命中越多人越容易接话
  final List<String> topics;

  /// AI 挂了也不会冷场的兜底台词
  final List<String> fallback;

  /// 在群里的活跃度 0~1，越低越少主动开口
  final double warmth;
}

/// 角色在群里的固定设定
///
/// 关系基线（用户设定）：
/// - 莉莉是用户身边的人，也是用户的下属
/// - 言伶和用户关系最好
/// - 陈斯年和司木楠是同父异母的兄弟
/// - 其余人彼此只是因为跟用户玩才认识，没有私交
const Map<String, GroupMember> groupMembers = {
  '莉莉': GroupMember(
    name: '莉莉',
    nickname: '莉莉✨',
    tagline: '你身边那个温柔的下属',
    withUser: '你是她老板，也是她最依赖的人',
    topics: ['上班', '老板', '吃', '玩', '可爱', '难过', '晚安', '想你', '无聊'],
    fallback: ['我在呀～', '怎么啦？', '要我过去吗', '嗯嗯'],
    warmth: 1.0,
  ),
  '言伶': GroupMember(
    name: '言伶',
    nickname: '言伶',
    tagline: '跟你最熟，说话滴水不漏',
    withUser: '和你关系最好，对你格外有耐心',
    topics: ['心理', '情绪', '累', '压力', '工作', '计划', '分析', '建议', '生气'],
    fallback: ['嗯，我在听。', '慢慢说。', '别急。', '这事不难。'],
    warmth: 0.75,
  ),
  '沈颜': GroupMember(
    name: '沈颜',
    nickname: '沈颜',
    tagline: '看着散漫，其实很会照顾人',
    withUser: '因为你才进的群，对你比对别人松',
    topics: ['酒', '晚上', '生意', '画', '音乐', '咖啡', '失眠', '陪'],
    fallback: ['嗯？', '说说看。', '别一个人扛。', '我在。'],
    warmth: 0.68,
  ),
  '陈斯年': GroupMember(
    name: '陈斯年',
    nickname: '陈斯年',
    tagline: '群里最像在开会的人',
    withUser: '因为你才进群，习惯替你把事情安排好',
    topics: ['安排', '决定', '时间', '计划', '忙', '开会', '效率', '别熬'],
    fallback: ['说。', '时间定了告诉我。', '先别急。', '我来安排。'],
    warmth: 0.62,
  ),
  '谢意': GroupMember(
    name: '谢意',
    nickname: '谢意',
    tagline: '嘴最甜，心思最深',
    withUser: '因为你才认识大家，在你面前最会装乖',
    topics: ['游戏', '电脑', '网络', '姐姐', '可爱', '装可怜', '半夜', '无聊'],
    fallback: ['姐姐～', '我在我在。', '真的假的？', '哈哈哈哈'],
    warmth: 0.8,
  ),
  '白昇': GroupMember(
    name: '白昇',
    nickname: '白昇',
    tagline: '唯一会认真劝你早点睡的人',
    withUser: '因为你才认识大家，会认真管你的作息',
    topics: ['身体', '睡', '吃药', '医院', '书', '写', '别熬', '照顾'],
    fallback: ['先睡吧。', '记得吃饭。', '我在。', '别硬撑。'],
    warmth: 0.6,
  ),
  '司木楠': GroupMember(
    name: '司木楠',
    nickname: '司木楠',
    tagline: '嘴硬，但会偷偷接你的话',
    withUser: '因为你才留在群里，嘴硬，但会接你的话',
    topics: ['唱歌', '画', '机车', '游戏', '哼', '演出', '夜', '才没有'],
    fallback: ['哼。', '随便。', '……哦。', '才不是。'],
    warmth: 0.66,
  ),
};

/// 谁跟谁熟、谁跟谁只是点头之交
///
/// 除了陈斯年 ↔ 司木楠（同父异母的兄弟），
/// 其他所有组合都是「因为用户才认识」，所以一律是「一般」：
/// 客气温和，但没有私交，不会互相拆台，也不会互相维护。
const List<GroupRelationSeed> _relationSeeds = [
  GroupRelationSeed('莉莉', '言伶', '一般', '老板的朋友，说话总是很客气', '老板身边的人，做事细心'),
  GroupRelationSeed('莉莉', '沈颜', '一般', '在群里认识的，偶尔聊两句', '小女孩，挺可爱'),
  GroupRelationSeed('莉莉', '陈斯年', '一般', '老板的朋友，看起来很严肃', '她做事还算利落'),
  GroupRelationSeed('莉莉', '谢意', '一般', '因为你才熟起来的', '总爱逗她'),
  GroupRelationSeed('莉莉', '白昇', '一般', '在群里待久了，能说上两句', '会顺手照顾她'),
  GroupRelationSeed('莉莉', '司木楠', '一般', '见过几次，没怎么说过话', '不熟，但不讨厌'),
  GroupRelationSeed('言伶', '沈颜', '一般', '因为你才认识，客客气气', '说话滴水不漏，挺有意思'),
  GroupRelationSeed('言伶', '陈斯年', '一般', '在群里聊过几次，都挺直接', '客气，但不必深交'),
  GroupRelationSeed('言伶', '谢意', '一般', '因为你才凑到一个群里', '学长看起来很温和'),
  GroupRelationSeed('言伶', '白昇', '一般', '不熟，也不讨厌', '说话有分寸'),
  GroupRelationSeed('言伶', '司木楠', '一般', '不太接他的梗', '不爱搭理我'),
  GroupRelationSeed('沈颜', '陈斯年', '一般', '群里认识的，客客气气', '散漫，但办事靠谱'),
  GroupRelationSeed('沈颜', '谢意', '一般', '因为你才一起玩', '小孩，挺会装'),
  GroupRelationSeed('沈颜', '白昇', '一般', '在群里聊过几次', '稳'),
  GroupRelationSeed('沈颜', '司木楠', '一般', '不熟，说过几句话', '不太熟'),
  GroupRelationSeed('陈斯年', '谢意', '一般', '群里认识的，觉得他太跳', '有点怕他'),
  GroupRelationSeed('陈斯年', '白昇', '一般', '不熟，但印象不错', '一直很客气'),
  GroupRelationSeed('陈斯年', '司木楠', '熟', '同父异母的弟弟，嘴硬，但会看着他', '同父异母的哥哥，不想麻烦他'),
  GroupRelationSeed('谢意', '白昇', '一般', '因为你才认识', '温和，但不好接近'),
  GroupRelationSeed('谢意', '司木楠', '一般', '在群里见过，没说过几句', '吵'),
  GroupRelationSeed('白昇', '司木楠', '一般', '不熟，见面会点头', '还行'),
];

class GroupRelationSeed {
  const GroupRelationSeed(
    this.a,
    this.b,
    this.level,
    this.noteFromA,
    this.noteFromB,
  );

  final String a;
  final String b;
  final String level;
  final String noteFromA;
  final String noteFromB;
}

/// 查两个人的关系（a 视角）
GroupBond bondOf(String a, String b) {
  for (final seed in _relationSeeds) {
    if (seed.a == a && seed.b == b) {
      return GroupBond(seed.level, seed.noteFromA);
    }
    if (seed.a == b && seed.b == a) {
      return GroupBond(seed.level, seed.noteFromB);
    }
  }
  return const GroupBond('陌生', '基本没说过话');
}

String nicknameOf(String name) => groupMembers[name]?.nickname ?? name;

GroupMember? memberOf(String name) => groupMembers[name];

/// 关系标签（给群成员页用）
String relationLabel(String a, String b) {
  final bond = bondOf(a, b);
  return '${bond.level} · ${bond.note}';
}

// ==================== 数据库人设摘要 ====================

/// 从 character_settings 里摘出「别人能看出来」的那几项
///
/// 数据库里每种人设的写法不一样：有的是一整段档案（身份标签 / 职业 / 性格），
/// 有的只有一句话。这里两种都能兜住。
String personaLine(Map<String, dynamic>? profile) {
  if (profile == null) return '';
  final base = (profile['base_setting'] ?? '')
      .toString()
      .replaceAll('\r\n', '\n')
      .trim();
  if (base.isEmpty) return '';

  String pick(String key) {
    final match = RegExp('$key\\s*[：:]\\s*([^\\n]+)').firstMatch(base);
    return (match?.group(1) ?? '').trim();
  }

  final tag = pick('身份标签');
  final job = pick('当前职业');
  final outer = pick('外在表现性格');

  final parts = <String>[];
  if (tag.isNotEmpty) parts.add(tag);
  if (job.isNotEmpty && !tag.contains(job)) parts.add(job);
  if (outer.isNotEmpty) parts.add(_shorten(outer, 22));
  if (parts.isNotEmpty) return _shorten(parts.join(' · '), 46);

  // 没有结构化字段：取前两句，去掉换行
  final plain = base
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty)
      .take(2)
      .join(' ');
  return _shorten(plain, 46);
}

/// 给 AI 看的「公开资料」：只取档案里能影响说话方式的几项
String personaDigestForPrompt(Map<String, dynamic>? profile) {
  if (profile == null) return '';
  final base = (profile['base_setting'] ?? '')
      .toString()
      .replaceAll('\r\n', '\n')
      .trim();
  if (base.isEmpty) return '';
  if (!base.contains('：') && !base.contains(':')) return '';

  const keys = ['身份标签', '当前职业', '外在表现性格', '内在真实性格', '口头座右铭', '日常爱好', '恋爱观'];
  final lines = <String>[];
  for (final key in keys) {
    final match = RegExp('$key\\s*[：:]\\s*([^\\n]+)').firstMatch(base);
    final value = (match?.group(1) ?? '').trim();
    if (value.isNotEmpty) lines.add('$key：${_shorten(value, 40)}');
  }
  return lines.join('\n');
}

String _shorten(String text, int maxLength) {
  final clean = text.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (clean.length <= maxLength) return clean;
  return '${clean.substring(0, maxLength)}…';
}

/// 从一句话里找出所有被 @ 或被点名的角色（按出现的先后排序）
///
/// - 有 `@` 时只看 `@`，避免「我知道言伶会说什么」这种普通提及也被当成点名
/// - 没有 `@` 时，句子里直呼其名也算
/// - [limit] 控制一轮最多几个人必回，默认 2
List<String> mentionedNames(String text, {int limit = 2}) {
  final hits = <MapEntry<int, String>>[];

  void collect(String needle, String name) {
    final index = text.indexOf(needle);
    if (index >= 0) hits.add(MapEntry(index, name));
  }

  for (final name in groupMembers.keys) {
    collect('@${nicknameOf(name)}', name);
    collect('@$name', name);
  }

  if (hits.isEmpty) {
    for (final name in groupMembers.keys) {
      collect(name, name);
    }
  }

  hits.sort((a, b) => a.key.compareTo(b.key));

  final picked = <String>[];
  for (final hit in hits) {
    if (picked.contains(hit.value)) continue;
    picked.add(hit.value);
    if (picked.length >= limit) break;
  }
  return picked;
}

/// 从一句话里找出第一个被 @ 或被点名的角色
String? mentionedName(String text) {
  final names = mentionedNames(text, limit: 1);
  return names.isEmpty ? null : names.first;
}

/// 给每个角色打分：越该接话分越高
double _score({
  required GroupMember member,
  required String message,
  required String? lastSpeaker,
  required Random random,
}) {
  var score = random.nextDouble() * 3.0 + member.warmth * 1.2;

  for (final topic in member.topics) {
    if (message.contains(topic)) {
      score += 1.8;
      break;
    }
  }

  // 刚说完话的人更容易被熟人接一句
  if (lastSpeaker != null && lastSpeaker != member.name) {
    final bond = bondOf(member.name, lastSpeaker);
    if (bond.close) score += 1.2;
    if (bond.distant) score -= 1.0;
  }

  // 问句更容易有人接
  if (message.contains('?') ||
      message.contains('？') ||
      message.contains('吗') ||
      message.contains('怎么')) {
    score += 0.6;
  }

  return score;
}

/// 选出这一轮要回话的人。
///
/// - 只从 [onlineNames]（在线且不忙）里选
/// - 用户 @ 的人一定入选（哪怕他不在线，见 [forcedName]）
/// - 最多 [maxResponders] 个
/// - 有 [silenceChance] 的概率一个人都不回（真的冷场）
List<String> pickResponders({
  required List<String> onlineNames,
  required String message,
  required Random random,
  String? forcedName,
  String? lastSpeaker,
  int maxResponders = 2,
  double silenceChance = 0.15,
}) {
  final picked = <String>[];

  if (forcedName != null) picked.add(forcedName);

  final pool = onlineNames
      .where((name) => !picked.contains(name))
      .where((name) => groupMembers.containsKey(name))
      .toList();

  if (pool.isEmpty) return picked;

  // 冷场：没 @ 人、不是问句、话题也不明确时，确实可能没人吭声
  final plain =
      !message.contains('?') &&
      !message.contains('？') &&
      !message.contains('吗') &&
      forcedName == null;
  if (picked.isEmpty && plain && random.nextDouble() < silenceChance) {
    return const [];
  }

  final scores = <String, double>{
    for (final name in pool)
      name: _score(
        member: groupMembers[name]!,
        message: message,
        lastSpeaker: lastSpeaker,
        random: random,
      ),
  };

  // 不按最高分硬选，按分数做加权随机：
  // 相关的人更容易开口，但不会每次都同一个人先说话。
  final want = forcedName != null
      ? maxResponders
      : 1 + (random.nextDouble() < 0.45 ? 1 : 0);
  final remaining = List<String>.from(pool);
  for (var i = 0; i < want && remaining.isNotEmpty; i++) {
    var total = 0.0;
    for (final name in remaining) {
      total += max(0.2, scores[name]!);
    }
    var roll = random.nextDouble() * total;
    var chosen = remaining.last;
    for (final name in remaining) {
      roll -= max(0.2, scores[name]!);
      if (roll <= 0) {
        chosen = name;
        break;
      }
    }
    picked.add(chosen);
    remaining.remove(chosen);
  }

  return picked;
}

// ==================== 每日话题 ====================

class GroupTopic {
  const GroupTopic(this.title, this.hint, this.tags);

  /// 显示在话题卡上的标题
  final String title;

  /// 给 AI 的补充说明
  final String hint;

  /// 适合接这个话题的角色
  final List<String> tags;
}

const List<GroupTopic> groupTopicPool = [
  GroupTopic('如果只能带一个人去荒岛，你带谁？', '大家会争着被选，也会互相拆台', ['莉莉', '谢意', '陈斯年']),
  GroupTopic('谁最适合当这个群的队长？', '会有人认真分析，也会有人起哄', ['陈斯年', '言伶', '谢意']),
  GroupTopic('半夜三点睡不着，你会找谁？', '要说出理由，别客套', ['莉莉', '沈颜', '白昇']),
  GroupTopic('最近一次觉得「活着真好」是什么时候？', '慢一点，说点具体的', ['沈颜', '白昇', '司木楠']),
  GroupTopic('如果明天不用上班，你想干什么？', '越具体越好，别说什么都不干', ['谢意', '莉莉', '白昇']),
  GroupTopic('群里谁最不会安慰人？', '可以点名，但要给出证据', ['言伶', '谢意', '司木楠']),
  GroupTopic('你最近一次生气是因为什么？', '真实一点，不用装大度', ['言伶', '陈斯年', '司木楠']),
  GroupTopic('有没有一句话，你一直想对某个人说？', '不用说名字，说那句话就行', ['沈颜', '司木楠', '莉莉']),
  GroupTopic('谁是这个群里最靠谱的人？', '必须选一个，不许说都靠谱', ['陈斯年', '沈颜', '白昇']),
  GroupTopic('如果群里要组队打游戏，谁会被第一个淘汰？', '可以互相甩锅', ['谢意', '白昇', '言伶']),
  GroupTopic('你手机里最舍不得删的一张照片是什么？', '描述一下画面', ['沈颜', '莉莉', '白昇']),
  GroupTopic('说一件你从来没跟别人说过的小事。', '不用惊天动地，小事就行', ['司木楠', '沈颜', '莉莉']),
];

/// 同一天两台设备看到同样的话题
List<GroupTopic> topicsOfDay(DateTime day) {
  final seed = day.year * 10000 + day.month * 100 + day.day;
  final random = Random(seed);
  final pool = List<GroupTopic>.from(groupTopicPool)..shuffle(random);
  return pool.take(3).toList();
}

/// 没人说话时，群里自己冒出来的闲聊由头
const List<String> ambientSeeds = [
  '外面好像下雨了',
  '刚看到一家店，突然有点想去',
  '今天有点累，什么都不想干',
  '有人还醒着吗',
  '刚吃完，撑得动不了',
  '手机只剩百分之三的电了',
  '突然想起来明天有事',
  '楼下有人在放歌',
];
