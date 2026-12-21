import 'dart:math';

/// 斗地主牌型引擎：发牌、牌型校验、大小比较、AI 出牌。
/// 只做本地计算，不依赖网络与数据库。

enum ComboType {
  single,
  pair,
  trio,
  trioSingle,
  trioPair,
  straight,
  straightPair,
  plane,
  planeSingle,
  planePair,
  fourTwoSingle,
  fourTwoPair,
  bomb,
  rocket,
}

class DdzCard {
  const DdzCard({required this.id, required this.rank, required this.suit});

  final int id;

  /// 3..15 (3..2)，16 小王，17 大王
  final int rank;

  /// 0 黑桃 / 1 红桃 / 2 梅花 / 3 方块 / 4 王
  final int suit;

  bool get isJoker => rank >= 16;

  bool get isRed => isJoker ? rank == 17 : (suit == 1 || suit == 3);

  String get rankLabel {
    switch (rank) {
      case 11:
        return 'J';
      case 12:
        return 'Q';
      case 13:
        return 'K';
      case 14:
        return 'A';
      case 15:
        return '2';
      case 16:
        return '小';
      case 17:
        return '大';
      default:
        return '$rank';
    }
  }

  String get suitLabel {
    if (isJoker) return '王';
    switch (suit) {
      case 0:
        return '♠';
      case 1:
        return '♥';
      case 2:
        return '♣';
      default:
        return '♦';
    }
  }

  @override
  String toString() => '$suitLabel$rankLabel';
}

class DdzCombo {
  const DdzCombo({
    required this.type,
    required this.mainRank,
    required this.length,
    required this.cards,
  });

  final ComboType type;
  final int mainRank;
  final int length;
  final List<DdzCard> cards;

  bool get isBomb => type == ComboType.bomb || type == ComboType.rocket;
}

/// 一副 54 张牌
List<DdzCard> buildDeck() {
  final deck = <DdzCard>[];
  var id = 0;
  for (var rank = 3; rank <= 15; rank++) {
    for (var suit = 0; suit < 4; suit++) {
      deck.add(DdzCard(id: id++, rank: rank, suit: suit));
    }
  }
  deck.add(DdzCard(id: id++, rank: 16, suit: 4));
  deck.add(DdzCard(id: id++, rank: 17, suit: 4));
  return deck;
}

List<DdzCard> shuffleDeck([Random? rnd]) {
  final deck = buildDeck();
  deck.shuffle(rnd ?? Random());
  return deck;
}

/// 解析一手牌，不合法返回 null
DdzCombo? parseCombo(List<DdzCard> cards) {
  if (cards.isEmpty) return null;
  final sorted = List<DdzCard>.from(cards)
    ..sort((a, b) => a.rank.compareTo(b.rank));
  final counts = <int, int>{};
  for (final c in sorted) {
    counts[c.rank] = (counts[c.rank] ?? 0) + 1;
  }
  final n = sorted.length;
  final ranks = counts.keys.toList()..sort();
  final values = counts.values.toList();

  DdzCombo make(ComboType type, int main) =>
      DdzCombo(type: type, mainRank: main, length: n, cards: sorted);

  // 王炸
  if (n == 2 && counts[16] == 1 && counts[17] == 1) {
    return make(ComboType.rocket, 17);
  }
  // 炸弹
  if (n == 4 && counts.length == 1) {
    return make(ComboType.bomb, ranks.first);
  }
  if (n == 1) return make(ComboType.single, ranks.first);
  if (n == 2 && counts.length == 1) return make(ComboType.pair, ranks.first);
  if (n == 3 && counts.length == 1) return make(ComboType.trio, ranks.first);

  // 三带一 / 三带二
  if (n == 4) {
    final trio = counts.entries.where((e) => e.value == 3).toList();
    final single = counts.entries.where((e) => e.value == 1).toList();
    if (trio.length == 1 && single.length == 1) {
      return make(ComboType.trioSingle, trio.first.key);
    }
  }
  if (n == 5) {
    final trio = counts.entries.where((e) => e.value == 3).toList();
    final pair = counts.entries.where((e) => e.value == 2).toList();
    if (trio.length == 1 && pair.length == 1) {
      return make(ComboType.trioPair, trio.first.key);
    }
  }

  bool consecutive(List<int> rs) {
    for (var i = 1; i < rs.length; i++) {
      if (rs[i] != rs[i - 1] + 1) return false;
    }
    return true;
  }

  bool noJoker() => !ranks.any((r) => r >= 16);

  // 顺子：5 张起，3~A
  if (n >= 5 &&
      values.every((v) => v == 1) &&
      noJoker() &&
      ranks.last <= 14 &&
      consecutive(ranks)) {
    return make(ComboType.straight, ranks.last);
  }

  // 连对：3 对起
  if (n >= 6 &&
      n % 2 == 0 &&
      values.every((v) => v == 2) &&
      noJoker() &&
      ranks.last <= 14 &&
      consecutive(ranks)) {
    return make(ComboType.straightPair, ranks.last);
  }

  // 飞机（连续三张）
  final trios = ranks.where((r) => counts[r]! >= 3).toList();
  if (trios.length >= 2 && noJoker()) {
    // 找最长连续三张
    for (var start = 0; start < trios.length; start++) {
      var end = start;
      while (end + 1 < trios.length && trios[end + 1] == trios[end] + 1) {
        end++;
      }
      final run = trios.sublist(start, end + 1);
      if (run.length < 2) continue;
      for (var k = 2; k <= run.length; k++) {
        final used = run.sublist(0, k);
        // 必须是连续且不含 2/王
        if (used.last > 14) continue;
        final usedSet = used.toSet();
        // 四张同点的牌可以拆成「三张 + 一张」当翅膀用
        final rest = <int, int>{};
        counts.forEach((r, v) {
          final left = v - (usedSet.contains(r) ? 3 : 0);
          if (left > 0) rest[r] = left;
        });
        final restCount = rest.values.fold<int>(0, (s, v) => s + v);
        if (restCount == 0 && n == k * 3) {
          return make(ComboType.plane, used.last);
        }
        // 飞机带单：翅膀是 k 张单牌，允许其中出现对子
        if (restCount == k && n == k * 4) {
          return make(ComboType.planeSingle, used.last);
        }
        // 飞机带对：翅膀必须是 k 个对子
        if (restCount == k * 2 &&
            n == k * 5 &&
            rest.values.every((v) => v == 2)) {
          return make(ComboType.planePair, used.last);
        }
      }
    }
  }

  // 四带二
  final four = counts.entries.where((e) => e.value == 4).toList();
  if (four.length == 1 && n == 6) {
    final rest = n - 4;
    if (rest == 2) return make(ComboType.fourTwoSingle, four.first.key);
  }
  if (four.length == 1 && n == 8) {
    final rest = <int, int>{};
    counts.forEach((r, v) {
      if (r != four.first.key) rest[r] = v;
    });
    if (rest.length == 2 && rest.values.every((v) => v == 2)) {
      return make(ComboType.fourTwoPair, four.first.key);
    }
  }

  return null;
}

/// a 能否压过 b
bool comboBeats(DdzCombo a, DdzCombo b) {
  if (a.type == ComboType.rocket) return true;
  if (b.type == ComboType.rocket) return false;
  if (a.type == ComboType.bomb && b.type != ComboType.bomb) return true;
  if (b.type == ComboType.bomb && a.type != ComboType.bomb) return false;
  if (a.type != b.type) return false;
  if (a.length != b.length) return false;
  return a.mainRank > b.mainRank;
}

/// 枚举手上所有能打出去的牌型（去重：同牌型同主牌只留一个组合）
List<DdzCombo> allCombos(List<DdzCard> hand) {
  final result = <DdzCombo>[];
  final seen = <String>{};
  void add(List<DdzCard> cards) {
    final combo = parseCombo(cards);
    if (combo == null) return;
    final key = '${combo.type}_${combo.mainRank}_${combo.length}';
    if (seen.add(key)) result.add(combo);
  }

  final byRank = <int, List<DdzCard>>{};
  for (final c in hand) {
    byRank.putIfAbsent(c.rank, () => []).add(c);
  }
  final ranks = byRank.keys.toList()..sort();

  // 单 / 对 / 三
  for (final r in ranks) {
    final list = byRank[r]!;
    add([list[0]]);
    if (list.length >= 2) add(list.sublist(0, 2));
    if (list.length >= 3) add(list.sublist(0, 3));
    if (list.length == 4) add(list.sublist(0, 4));
  }
  // 王炸
  if (byRank.containsKey(16) && byRank.containsKey(17)) {
    add([byRank[16]!.first, byRank[17]!.first]);
  }

  // 三带一 / 三带二
  for (final r in ranks) {
    final list = byRank[r]!;
    if (list.length < 3) continue;
    final trio = list.sublist(0, 3);
    for (final r2 in ranks) {
      if (r2 == r) continue;
      final other = byRank[r2]!;
      add([...trio, other[0]]);
      if (other.length >= 2) add([...trio, ...other.sublist(0, 2)]);
    }
  }

  // 顺子
  for (var start = 3; start <= 10; start++) {
    final cards = <DdzCard>[];
    var ok = true;
    for (var r = start; r < start + 5; r++) {
      final list = byRank[r];
      if (list == null || list.isEmpty) {
        ok = false;
        break;
      }
      cards.add(list.first);
    }
    if (ok) add(cards);
    // 更长的顺子
    if (ok) {
      var next = start + 5;
      final longer = List<DdzCard>.from(cards);
      while (next <= 14 && byRank[next] != null) {
        longer.add(byRank[next]!.first);
        add(List<DdzCard>.from(longer));
        next++;
      }
    }
  }

  // 连对
  for (var start = 3; start <= 12; start++) {
    final cards = <DdzCard>[];
    var ok = true;
    for (var r = start; r < start + 3; r++) {
      final list = byRank[r];
      if (list == null || list.length < 2) {
        ok = false;
        break;
      }
      cards.addAll(list.sublist(0, 2));
    }
    if (!ok) continue;
    add(List<DdzCard>.from(cards));
    var next = start + 3;
    final longer = List<DdzCard>.from(cards);
    while (next <= 14 && (byRank[next]?.length ?? 0) >= 2) {
      longer.addAll(byRank[next]!.sublist(0, 2));
      add(List<DdzCard>.from(longer));
      next++;
    }
  }

  // 飞机（连续三张，可带单/带对）
  for (var start = 3; start <= 13; start++) {
    for (var k = 2; k <= 6; k++) {
      final used = <DdzCard>[];
      var ok = true;
      for (var i = 0; i < k; i++) {
        final r = start + i;
        final list = byRank[r];
        if (list == null || list.length < 3) {
          ok = false;
          break;
        }
        used.addAll(list.sublist(0, 3));
      }
      if (!ok) continue;
      if (start + k - 1 > 14) continue;
      add(List<DdzCard>.from(used));
      // 带单
      final singles = hand.where((c) => !used.contains(c)).toList()
        ..sort((a, b) => a.rank.compareTo(b.rank));
      if (singles.length >= k) {
        add([...used, ...singles.take(k)]);
      }
      // 带对
      final pairPool = <DdzCard>[];
      final usedRanks = used.map((c) => c.rank).toSet();
      for (final r in ranks) {
        if (usedRanks.contains(r)) continue;
        final list = byRank[r]!;
        if (list.length >= 2) pairPool.addAll(list.sublist(0, 2));
      }
      if (pairPool.length >= k * 2) {
        add([...used, ...pairPool.take(k * 2)]);
      }
    }
  }

  // 四带二
  for (final r in ranks) {
    final list = byRank[r]!;
    if (list.length != 4) continue;
    final others = hand.where((c) => c.rank != r).toList()
      ..sort((a, b) => a.rank.compareTo(b.rank));
    if (others.length >= 2) add([...list, ...others.take(2)]);
    final pairs = <DdzCard>[];
    final counts = <int, int>{};
    for (final c in others) {
      counts[c.rank] = (counts[c.rank] ?? 0) + 1;
    }
    for (final e in counts.entries) {
      if (e.value >= 2) {
        pairs.addAll(others.where((c) => c.rank == e.key).take(2));
      }
    }
    if (pairs.length >= 4) add([...list, ...pairs.take(4)]);
  }

  return result;
}

/// AI 出牌：返回要出的牌，null = 不出
List<DdzCard>? aiChoose({
  required List<DdzCard> hand,
  DdzCombo? last,
  bool teammatePlayed = false,
  int minOpponentCards = 17,
  bool isLandlord = false,
}) {
  if (hand.isEmpty) return null;
  final combos = allCombos(hand);

  // 能一把走完直接走
  final finish = combos.where((c) => c.cards.length == hand.length).toList();
  if (finish.isNotEmpty) {
    finish.sort((a, b) => a.mainRank.compareTo(b.mainRank));
    return finish.first.cards;
  }

  bool usesBomb(DdzCombo c) {
    if (c.isBomb) return true;
    final counts = <int, int>{};
    for (final card in c.cards) {
      counts[card.rank] = (counts[card.rank] ?? 0) + 1;
    }
    // 拆了四张
    for (final e in counts.entries) {
      if (e.value < 4 && hand.where((h) => h.rank == e.key).length == 4) {
        return true;
      }
    }
    return false;
  }

  if (last == null) {
    // 先出牌：优先长牌型，尽量不拆炸弹
    const order = [
      ComboType.straight,
      ComboType.straightPair,
      ComboType.plane,
      ComboType.planeSingle,
      ComboType.planePair,
      ComboType.trioPair,
      ComboType.trioSingle,
      ComboType.trio,
      ComboType.pair,
      ComboType.single,
    ];
    final safe = combos.where((c) => !usesBomb(c) && !c.isBomb).toList();
    final pool = safe.isNotEmpty ? safe : combos;
    for (final type in order) {
      final group = pool.where((c) => c.type == type).toList()
        ..sort((a, b) => a.mainRank.compareTo(b.mainRank));
      if (group.isEmpty) continue;
      // 对手只剩一张时，别随手送单张
      if (type == ComboType.single && minOpponentCards <= 2) {
        final nonSingle = pool
            .where((c) => c.type != ComboType.single)
            .toList();
        if (nonSingle.isNotEmpty) continue;
      }
      return group.first.cards;
    }
    return pool.isEmpty ? null : pool.first.cards;
  }

  // 跟牌
  final beaters = combos.where((c) => comboBeats(c, last)).toList()
    ..sort((a, b) {
      if (a.isBomb != b.isBomb) return a.isBomb ? 1 : -1;
      if (a.length != b.length) return a.length.compareTo(b.length);
      return a.mainRank.compareTo(b.mainRank);
    });
  if (beaters.isEmpty) return null;

  // 队友出的牌，除非能走完/对手快没牌，不然让一让
  if (teammatePlayed && minOpponentCards > 4) return null;

  final normal = beaters.where((c) => !c.isBomb).toList();
  final pool = normal.isNotEmpty ? normal : beaters;
  final pick = pool.first;

  // 炸弹很珍贵：只有对手快走完、或自己手牌不多时才舍得用
  if (pick.isBomb && minOpponentCards > 2 && hand.length > 4) {
    return null;
  }
  return pick.cards;
}
