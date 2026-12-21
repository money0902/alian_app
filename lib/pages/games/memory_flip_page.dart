import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 记忆翻牌：4×4，轮流翻两张，配对成功继续翻，配对多的赢。
class MemoryFlipPage extends StatefulWidget {
  const MemoryFlipPage({super.key, required this.opponent});

  final String opponent;

  @override
  State<MemoryFlipPage> createState() => _MemoryFlipPageState();
}

class _MemoryFlipPageState extends State<MemoryFlipPage> {
  static const int pairCount = 8;
  static const int cardCount = pairCount * 2;

  static const List<_Face> _faces = [
    _Face(Icons.pets_rounded, Color(0xFFE08A6B)),
    _Face(Icons.cake_rounded, Color(0xFFD96C93)),
    _Face(Icons.star_rounded, Color(0xFFE0B450)),
    _Face(Icons.music_note_rounded, Color(0xFF6E9BD1)),
    _Face(Icons.local_florist_rounded, Color(0xFF9B7BC4)),
    _Face(Icons.icecream_rounded, Color(0xFFE08FA8)),
    _Face(Icons.cloud_rounded, Color(0xFF7FB3C8)),
    _Face(Icons.favorite_rounded, Color(0xFFD95D5D)),
  ];

  final Random _rnd = Random();

  List<_FlipCard> _cards = [];
  final Set<int> _seen = {};

  int? _first;
  int _myPairs = 0;
  int _aiPairs = 0;
  bool _busy = false;
  bool _myTurn = true;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _reset();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  void _reset() {
    final cards = <_FlipCard>[];
    for (var i = 0; i < pairCount; i++) {
      cards.add(_FlipCard(i, _faces[i]));
      cards.add(_FlipCard(i, _faces[i]));
    }
    cards.shuffle(_rnd);
    setState(() {
      _cards = cards;
      _seen.clear();
      _first = null;
      _myPairs = 0;
      _aiPairs = 0;
      _busy = false;
      _myTurn = true;
      _over = false;
    });
  }

  // ==================== 翻牌 ====================

  void _tap(int index) {
    if (_over || _busy || !_myTurn) return;
    final card = _cards[index];
    if (card.faceUp || card.matched) return;
    _reveal(index);
  }

  Future<void> _reveal(int index) async {
    setState(() => _cards[index].faceUp = true);
    _seen.add(index);

    if (_first == null) {
      _first = index;
      return;
    }

    final a = _first!;
    final b = index;
    _first = null;

    if (_cards[a].pairId == _cards[b].pairId) {
      _busy = true;
      await Future.delayed(const Duration(milliseconds: 380));
      if (!mounted) return;
      setState(() {
        _cards[a].matched = true;
        _cards[b].matched = true;
        _busy = false;
        if (_myTurn) {
          _myPairs++;
        } else {
          _aiPairs++;
        }
      });
      if (_myPairs + _aiPairs >= pairCount) {
        _finish();
        return;
      }
      // 配对成功可以继续翻
      if (!_myTurn) _aiTurn();
      return;
    }

    _busy = true;
    await Future.delayed(const Duration(milliseconds: 850));
    if (!mounted) return;
    setState(() {
      _cards[a].faceUp = false;
      _cards[b].faceUp = false;
      _busy = false;
      _myTurn = !_myTurn;
    });
    if (!_myTurn) _aiTurn();
  }

  // ==================== TA 的回合 ====================

  Future<void> _aiTurn() async {
    if (_over || _myTurn) return;
    await Future.delayed(const Duration(milliseconds: 650));
    if (!mounted || _over || _myTurn) return;

    final known = _knownPair();
    if (known != null) {
      await _reveal(known[0]);
      await Future.delayed(const Duration(milliseconds: 320));
      if (!mounted || _over) return;
      await _reveal(known[1]);
      return;
    }

    final hidden = <int>[
      for (var i = 0; i < cardCount; i++)
        if (!_cards[i].matched && !_cards[i].faceUp) i,
    ]..shuffle(_rnd);
    if (hidden.isEmpty) return;

    final first = hidden.first;
    await _reveal(first);
    await Future.delayed(const Duration(milliseconds: 480));
    if (!mounted || _over) return;

    final partner = _partnerOf(first);
    int? second;
    // 只有「之前真的看过」这张牌，TA 才能直接翻到它的配对；
    // 否则只能随机翻一张（有可能运气好碰对，但不是开挂）。
    if (partner != null &&
        _seen.contains(partner) &&
        !_cards[partner].faceUp &&
        !_cards[partner].matched) {
      second = partner;
    } else {
      final rest = <int>[
        for (var i = 0; i < cardCount; i++)
          if (i != first && !_cards[i].matched && !_cards[i].faceUp) i,
      ]..shuffle(_rnd);
      if (rest.isNotEmpty) second = rest.first;
    }
    if (second != null) await _reveal(second);
  }

  /// 已经看过、还没配对的两张
  List<int>? _knownPair() {
    final map = <int, int>{};
    for (var i = 0; i < cardCount; i++) {
      if (!_cards[i].matched && !_cards[i].faceUp && _seen.contains(i)) {
        final pid = _cards[i].pairId;
        if (map.containsKey(pid)) return [map[pid]!, i];
        map[pid] = i;
      }
    }
    return null;
  }

  int? _partnerOf(int index) {
    final pid = _cards[index].pairId;
    for (var i = 0; i < cardCount; i++) {
      if (i != index && !_cards[i].matched && _cards[i].pairId == pid) {
        return i;
      }
    }
    return null;
  }

  // ==================== 结算 ====================

  void _finish() {
    if (_over) return;
    setState(() => _over = true);
    final win = _myPairs > _aiPairs;
    final tie = _myPairs == _aiPairs;
    if (!tie) {
      GameService.instance.recordResult(GameService.gameFlip, win);
    }
    GameService.instance.onGameFinished(
      game: GameService.gameFlip,
      opponents: [widget.opponent],
      win: win,
      tie: tie,
      detail: '我 $_myPairs : $_aiPairs TA',
    );
    showGameResultDialog(
      context,
      title: tie ? '平局' : (win ? '你赢了' : '你输了'),
      content:
          '配对：我 $_myPairs : $_aiPairs ${widget.opponent}\n'
          '${tie
              ? '${widget.opponent}：记性差不多。'
              : win
              ? '${widget.opponent}：你记性真好。'
              : '${widget.opponent}：这张我记住了。'}',
      onRestart: _reset,
    );
  }

  // ==================== UI ====================

  @override
  Widget build(BuildContext context) {
    final done = _myPairs + _aiPairs;
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        centerTitle: true,
        foregroundColor: AppColors.ink,
        title: const Text(
          '记忆翻牌',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            tooltip: '重开',
            onPressed: _reset,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            GameHeader(
              name: widget.opponent,
              subtitle: _myTurn ? '轮到你翻牌' : 'TA 在翻牌…',
              trailing: Text(
                '我 $_myPairs : $_aiPairs TA',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.pinkDeep,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: done / pairCount,
                  minHeight: 5,
                  backgroundColor: AppColors.pinkSoft,
                  valueColor: const AlwaysStoppedAnimation(AppColors.pinkDeep),
                ),
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: AspectRatio(
                    aspectRatio: 1,
                    child: GridView.builder(
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: cardCount,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 4,
                            mainAxisSpacing: 10,
                            crossAxisSpacing: 10,
                          ),
                      itemBuilder: (context, index) => _card(index),
                    ),
                  ),
                ),
              ),
            ),
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: Text(
                '配对成功可以继续翻，配对多的赢',
                style: TextStyle(fontSize: 11, color: AppColors.inkSoft),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card(int index) {
    final card = _cards[index];
    final open = card.faceUp || card.matched;
    return GestureDetector(
      onTap: () => _tap(index),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        decoration: BoxDecoration(
          color: open ? AppColors.white : AppColors.pinkSoft,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: card.matched
                ? const Color(0xFF4C9E6E)
                : open
                ? AppColors.pinkDeep.withValues(alpha: 0.4)
                : Colors.transparent,
            width: card.matched ? 1.6 : 1,
          ),
          boxShadow: open ? AppShadow.card : null,
        ),
        child: Center(
          child: open
              ? Icon(card.face.icon, size: 30, color: card.face.color)
              : const Icon(
                  Icons.help_outline_rounded,
                  size: 24,
                  color: Color(0xFFE3B7C8),
                ),
        ),
      ),
    );
  }
}

class _Face {
  const _Face(this.icon, this.color);

  final IconData icon;
  final Color color;
}

class _FlipCard {
  _FlipCard(this.pairId, this.face);

  final int pairId;
  final _Face face;

  bool faceUp = false;
  bool matched = false;
}
