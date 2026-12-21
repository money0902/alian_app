import 'dart:async';
import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'ddz_engine.dart';

enum _Phase { bidding, playing, over }

class DoudizhuPage extends StatefulWidget {
  const DoudizhuPage({super.key, required this.opponents});

  final List<String> opponents;

  @override
  State<DoudizhuPage> createState() => _DoudizhuPageState();
}

class _DoudizhuPageState extends State<DoudizhuPage> {
  final Random _rnd = Random();

  _Phase _phase = _Phase.bidding;

  List<DdzCard> _myHand = [];
  List<DdzCard> _ai1Hand = [];
  List<DdzCard> _ai2Hand = [];
  List<DdzCard> _bottom = [];

  int _landlord = 0; // 0 我 / 1 对手A / 2 对手B
  int _current = 0;
  DdzCombo? _lastCombo;
  int _lastPlayer = 0;
  int _passCount = 0;

  final List<DdzCard> _selected = [];
  int _hintIndex = 0;

  // 叫分
  int _bidTurn = 0;
  int _bidCount = 0;
  int _highestBid = 0;
  int _highestBidder = -1;
  final List<int> _bids = [-1, -1, -1];

  // 结算
  int _bidScore = 1;
  int _bombDoubles = 0;
  int _landlordPlayCount = 0;
  int _farmerPlayCount = 0;
  bool _finished = false;

  String _tip = '';

  /// 是否横屏（用户手动切换，不自动旋转）
  bool _landscape = false;

  String get _name1 =>
      widget.opponents.isNotEmpty ? widget.opponents[0] : '对手一';
  String get _name2 =>
      widget.opponents.length > 1 ? widget.opponents[1] : '对手二';

  int get _multiplier {
    var m = _bidScore * (1 << _bombDoubles);
    return m < 1 ? 1 : m;
  }

  @override
  void initState() {
    super.initState();
    // 进来默认竖屏，横屏由右上角按钮手动切换
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _deal();
  }

  @override
  void dispose() {
    // 退出后恢复竖屏
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  /// 手动切换横/竖屏，不做自动旋转
  Future<void> _toggleOrientation() async {
    final next = !_landscape;
    setState(() => _landscape = next);
    await SystemChrome.setPreferredOrientations(
      next
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [DeviceOrientation.portraitUp],
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 1),
        backgroundColor: const Color(0xFF22302A),
        content: Text(
          next ? '已切换横屏，旋转手机即可' : '已切换竖屏',
          style: const TextStyle(fontSize: 13),
        ),
      ),
    );
  }

  // ==================== 发牌 / 叫分 ====================

  void _deal() {
    final deck = shuffleDeck(_rnd);
    final me = deck.sublist(0, 17)..sort((a, b) => a.rank.compareTo(b.rank));
    final a1 = deck.sublist(17, 34)..sort((a, b) => a.rank.compareTo(b.rank));
    final a2 = deck.sublist(34, 51)..sort((a, b) => a.rank.compareTo(b.rank));
    final bottom = deck.sublist(51);

    setState(() {
      _myHand = me;
      _ai1Hand = a1;
      _ai2Hand = a2;
      _bottom = bottom;
      _phase = _Phase.bidding;
      _selected.clear();
      _lastCombo = null;
      _passCount = 0;
      _finished = false;
      _bids.fillRange(0, 3, -1);
      _highestBid = 0;
      _highestBidder = -1;
      _bidCount = 0;
      _bombDoubles = 0;
      _landlordPlayCount = 0;
      _farmerPlayCount = 0;
      _bidScore = 1;
      _tip = '';
      _landlord = 0;
      _bidTurn = _rnd.nextInt(3);
      _current = _bidTurn;
    });
    _maybeAiBid();
  }

  void _maybeAiBid() {
    if (!mounted || _phase != _Phase.bidding) return;
    if (_bidTurn <= 0) return; // 等我 / 重新发牌中
    Timer(const Duration(milliseconds: 800), () {
      if (!mounted || _phase != _Phase.bidding || _bidTurn <= 0) return;
      final hand = _bidTurn == 1 ? _ai1Hand : _ai2Hand;
      var value = _aiBidValue(hand);
      if (value <= _highestBid) value = 0;
      _applyBid(_bidTurn, value);
    });
  }

  int _aiBidValue(List<DdzCard> hand) {
    var score = 0;
    final counts = <int, int>{};
    for (final c in hand) {
      counts[c.rank] = (counts[c.rank] ?? 0) + 1;
      if (c.rank == 17) score += 2;
      if (c.rank == 16) score += 1;
      if (c.rank == 15) score += 1;
    }
    if (counts.values.any((v) => v == 4)) score += 2;
    if (score >= 4) return 3;
    if (score >= 2) return 2;
    if (score >= 1) return 1;
    return 0;
  }

  void _applyBid(int player, int value) {
    setState(() {
      _bids[player] = value;
      _bidCount++;
      if (value > _highestBid) {
        _highestBid = value;
        _highestBidder = player;
      }
    });

    if (_highestBid == 3 || _bidCount >= 3) {
      _finishBidding();
      return;
    }
    setState(() => _bidTurn = (_bidTurn + 1) % 3);
    _maybeAiBid();
  }

  void _finishBidding() {
    if (_highestBid == 0) {
      // 三家都不叫，重新发牌
      setState(() {
        _tip = '三家都没叫，重新发牌';
        _bidTurn = -1; // 重新发牌期间不响应叫分
      });
      Future.delayed(const Duration(milliseconds: 900), () {
        if (mounted) _deal();
      });
      return;
    }
    final landlord = _highestBidder;
    final bottom = List<DdzCard>.from(_bottom);
    setState(() {
      _landlord = landlord;
      _bidScore = _highestBid;
      _phase = _Phase.playing;
      _current = landlord;
      _lastCombo = null;
      _lastPlayer = landlord;
      _passCount = 0;
      _tip = '${_nameOf(landlord)} 叫了 $_highestBid 分，当地主';
    });
    _addToHand(landlord, bottom);
    _sortAll();
    if (landlord != 0) _maybeAiPlay();
  }

  String _nameOf(int player) {
    if (player == 0) return '你';
    if (player == 1) return _name1;
    return _name2;
  }

  List<DdzCard> _handOf(int player) {
    if (player == 0) return _myHand;
    if (player == 1) return _ai1Hand;
    return _ai2Hand;
  }

  void _addToHand(int player, List<DdzCard> cards) {
    if (player == 0) {
      _myHand.addAll(cards);
    } else if (player == 1) {
      _ai1Hand.addAll(cards);
    } else {
      _ai2Hand.addAll(cards);
    }
  }

  void _sortAll() {
    _myHand.sort((a, b) => a.rank.compareTo(b.rank));
    _ai1Hand.sort((a, b) => a.rank.compareTo(b.rank));
    _ai2Hand.sort((a, b) => a.rank.compareTo(b.rank));
  }

  // ==================== 出牌 ====================

  bool get _myTurn => _phase == _Phase.playing && _current == 0 && !_finished;

  void _toggleSelect(DdzCard card) {
    if (!_myTurn) return;
    setState(() {
      final idx = _selected.indexWhere((c) => c.id == card.id);
      if (idx >= 0) {
        _selected.removeAt(idx);
      } else {
        _selected.add(card);
      }
      _hintIndex = 0;
    });
  }

  void _playMine() {
    if (!_myTurn) return;
    if (_selected.isEmpty) {
      _toast('先选牌');
      return;
    }
    final combo = parseCombo(_selected);
    if (combo == null) {
      _toast('这个牌型出不了');
      return;
    }
    if (_lastCombo != null && !comboBeats(combo, _lastCombo!)) {
      _toast('压不过上家');
      return;
    }
    _applyPlay(0, combo);
  }

  void _passMine() {
    if (!_myTurn) return;
    if (_lastCombo == null) {
      _toast('你是先手，必须出牌');
      return;
    }
    _applyPass(0);
  }

  void _applyPlay(int player, DdzCombo combo) {
    setState(() {
      final hand = _handOf(player);
      for (final c in combo.cards) {
        hand.removeWhere((x) => x.id == c.id);
      }
      _lastCombo = combo;
      _lastPlayer = player;
      _passCount = 0;
      _selected.clear();
      _hintIndex = 0;
      if (combo.isBomb) _bombDoubles++;
      if (player == _landlord) {
        _landlordPlayCount++;
      } else {
        _farmerPlayCount++;
      }
      _tip = '${_nameOf(player)} 出了 ${_comboLabel(combo)}';
    });

    if (_handOf(player).isEmpty) {
      _finishGame(player);
      return;
    }
    _nextTurn();
  }

  void _applyPass(int player) {
    setState(() {
      _passCount++;
      _tip = '${_nameOf(player)} 不出';
    });
    if (_passCount >= 2) {
      setState(() {
        _lastCombo = null;
        _passCount = 0;
        _current = _lastPlayer;
        _tip = '${_nameOf(_lastPlayer)} 重新出牌';
      });
      if (_current != 0) _maybeAiPlay();
      return;
    }
    _nextTurn();
  }

  void _nextTurn() {
    setState(() => _current = (_current + 1) % 3);
    if (_current != 0) _maybeAiPlay();
  }

  void _maybeAiPlay() {
    if (!mounted || _phase != _Phase.playing || _current == 0 || _finished) {
      return;
    }
    final player = _current;
    Timer(const Duration(milliseconds: 900), () {
      if (!mounted ||
          _phase != _Phase.playing ||
          _current != player ||
          _finished) {
        return;
      }
      final hand = _handOf(player);
      final isLandlord = player == _landlord;
      final last = _lastCombo;
      // 农民之间是队友：队友刚出的牌，一般不抢
      final teammatePlayed =
          !isLandlord && last != null && _lastPlayer != _landlord;

      final minOpp = _minOpponentCards(player);
      final move = aiChoose(
        hand: hand,
        last: last,
        teammatePlayed: teammatePlayed,
        minOpponentCards: minOpp,
        isLandlord: isLandlord,
      );
      if (move == null || move.isEmpty) {
        if (last == null) {
          // 先手不能不出，退化成出最小单张
          final sorted = List<DdzCard>.from(hand)
            ..sort((a, b) => a.rank.compareTo(b.rank));
          final combo = parseCombo([sorted.first]);
          if (combo != null) _applyPlay(player, combo);
          return;
        }
        _applyPass(player);
        return;
      }
      final combo = parseCombo(move);
      if (combo == null) {
        _applyPass(player);
        return;
      }
      if (last != null && !comboBeats(combo, last)) {
        _applyPass(player);
        return;
      }
      _applyPlay(player, combo);
    });
  }

  int _minOpponentCards(int player) {
    final enemies = <int>[];
    final isLandlord = player == _landlord;
    for (var i = 0; i < 3; i++) {
      if (i == player) continue;
      final sameSide = isLandlord ? i == _landlord : i != _landlord;
      if (!sameSide) enemies.add(_handOf(i).length);
    }
    return enemies.isEmpty ? 17 : enemies.reduce(min);
  }

  void _hint() {
    if (!_myTurn) return;
    final combos = allCombos(_myHand);
    final candidates = _lastCombo == null
        ? combos
        : combos.where((c) => comboBeats(c, _lastCombo!)).toList();
    if (candidates.isEmpty) {
      _toast('这手压不过，试试不出');
      return;
    }
    candidates.sort((a, b) {
      if (a.isBomb != b.isBomb) return a.isBomb ? 1 : -1;
      return a.mainRank.compareTo(b.mainRank);
    });
    final pick = candidates[_hintIndex % candidates.length];
    _hintIndex++;
    setState(() {
      _selected
        ..clear()
        ..addAll(pick.cards);
    });
  }

  void _finishGame(int winner) {
    if (_finished) return;
    _finished = true;
    final landlordWins = winner == _landlord;
    final iWin =
        (landlordWins && _landlord == 0) || (!landlordWins && _landlord != 0);

    // 春天（地主一路走完）/ 反春（农民赢，地主只出过一手）
    var spring = false;
    var antiSpring = false;
    if (landlordWins && _farmerPlayCount == 0) spring = true;
    if (!landlordWins && _landlordPlayCount <= 1) antiSpring = true;
    if (spring || antiSpring) _bombDoubles++;

    final multiplier = _multiplier;
    setState(() {
      _phase = _Phase.over;
      _tip = iWin ? '你赢了！' : '你输了';
    });

    final opponents = <String>[];
    if (_landlord == 0) {
      opponents.addAll([_name1, _name2]);
    } else {
      opponents.add(_landlord == 1 ? _name1 : _name2);
    }

    GameService.instance.recordResult(GameService.gameDdz, iWin);
    GameService.instance.onGameFinished(
      game: GameService.gameDdz,
      opponents: opponents,
      win: iWin,
      detail: '${_bidScore}分 × 倍数$multiplier',
    );

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        title: Text(
          iWin ? '这局你赢了' : '这局输了',
          style: TextStyle(color: iWin ? AppColors.pinkDeep : AppColors.ink),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('地主：${_nameOf(_landlord)}'),
            const SizedBox(height: 6),
            Text('叫分 ${_bidScore} 分 · 倍数 ×$multiplier'),
            if (spring) const SizedBox(height: 6),
            if (spring) const Text('春天，倍数翻倍', style: TextStyle(fontSize: 12)),
            if (antiSpring) const SizedBox(height: 6),
            if (antiSpring)
              const Text('反春，倍数翻倍', style: TextStyle(fontSize: 12)),
            const SizedBox(height: 12),
            Text(
              '${_name1} 剩 ${_ai1Hand.length} 张 · ${_name2} 剩 ${_ai2Hand.length} 张',
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.of(context).pop();
              Navigator.of(this.context).pop();
            },
            child: const Text('返回'),
          ),
          ElevatedButton(
            onPressed: () {
              Navigator.of(context).pop();
              _restart();
            },
            child: const Text('再来一局'),
          ),
        ],
      ),
    );
  }

  void _restart() {
    setState(() {
      _finished = false;
      _phase = _Phase.bidding;
      _selected.clear();
      _lastCombo = null;
    });
    _deal();
  }

  void _toast(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(text),
          duration: const Duration(milliseconds: 1200),
          behavior: SnackBarBehavior.floating,
        ),
      );
  }

  String _comboLabel(DdzCombo combo) {
    switch (combo.type) {
      case ComboType.single:
        return '单张';
      case ComboType.pair:
        return '对子';
      case ComboType.trio:
        return '三张';
      case ComboType.trioSingle:
        return '三带一';
      case ComboType.trioPair:
        return '三带二';
      case ComboType.straight:
        return '顺子';
      case ComboType.straightPair:
        return '连对';
      case ComboType.plane:
        return '飞机';
      case ComboType.planeSingle:
        return '飞机带单';
      case ComboType.planePair:
        return '飞机带对';
      case ComboType.fourTwoSingle:
        return '四带二';
      case ComboType.fourTwoPair:
        return '四带两对';
      case ComboType.bomb:
        return '炸弹';
      case ComboType.rocket:
        return '王炸';
    }
  }

  // ==================== UI ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1E2A24),
      appBar: AppBar(
        backgroundColor: const Color(0xFF22302A),
        elevation: 0,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        centerTitle: true,
        title: Text(
          _phase == _Phase.bidding ? '斗地主 · 叫分' : '斗地主  ×$_multiplier',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        actions: [
          IconButton(
            tooltip: _landscape ? '切换竖屏' : '切换横屏',
            onPressed: _toggleOrientation,
            icon: Icon(
              _landscape
                  ? Icons.stay_current_portrait
                  : Icons.screen_rotation_alt,
            ),
          ),
          IconButton(
            tooltip: '重开',
            onPressed: _restart,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final landscape = constraints.maxWidth > constraints.maxHeight;
            if (!landscape) {
              return Column(
                children: [
                  _opponentsRow(),
                  Expanded(child: _tableArea()),
                  _tipBar(),
                  _myHandArea(),
                  _actionBar(),
                ],
              );
            }
            // 横屏：对手收进左侧窄栏，中间留给牌桌，手牌和按钮占底部
            return Column(
              children: [
                Expanded(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 104, child: _opponentsRail()),
                      Expanded(
                        child: Column(
                          children: [
                            Expanded(child: _tableArea()),
                            _tipBar(),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                _myHandArea(),
                _actionBar(),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _opponentsRow() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: _opponentTile(1, _name1)),
          const SizedBox(width: 12),
          Expanded(child: _opponentTile(2, _name2)),
        ],
      ),
    );
  }

  Widget _opponentsRail() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 10, 4, 0),
      child: Column(
        children: [
          _opponentTile(1, _name1, compact: true),
          const SizedBox(height: 14),
          _opponentTile(2, _name2, compact: true),
        ],
      ),
    );
  }

  Widget _opponentTile(int player, String name, {bool compact = false}) {
    final count = _handOf(player).length;
    final isLandlord = _landlord == player && _phase != _Phase.bidding;
    final lastPlay = _lastCombo != null && _lastPlayer == player
        ? _lastCombo!
        : null;
    final avatar = compact ? 42.0 : 54.0;
    return Column(
      children: [
        Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              width: avatar,
              height: avatar,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white10,
                border: Border.all(
                  color: isLandlord ? const Color(0xFFE0B450) : Colors.white24,
                  width: 2,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: Image.asset(
                AlianImage[name] ?? 'assets/image/people.png',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.person, color: Colors.white54),
              ),
            ),
            if (isLandlord)
              Positioned(
                bottom: -6,
                left: 0,
                right: 0,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 1,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE0B450),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Text(
                      '地主',
                      style: TextStyle(
                        fontSize: 9,
                        color: Colors.black87,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        SizedBox(height: compact ? 6 : 8),
        Text(name, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        Text(
          '剩 $count 张',
          style: const TextStyle(color: Colors.white38, fontSize: 11),
        ),
        // 横屏时对手出的牌统一显示在牌桌中央，左栏不再重复
        if (!compact)
          SizedBox(
            height: 40,
            child: lastPlay == null
                ? const SizedBox.shrink()
                : FittedBox(
                    child: Row(
                      children: [
                        for (final card in lastPlay.cards)
                          _cardFace(card, width: 30, height: 42),
                      ],
                    ),
                  ),
          ),
      ],
    );
  }

  Widget _tableArea() {
    if (_phase == _Phase.bidding) {
      // 横屏时牌桌高度有限，叫分面板整体等比缩小，避免溢出
      return Center(
        child: FittedBox(fit: BoxFit.scaleDown, child: _bidPanel()),
      );
    }
    // 桌面中央显示上家出的牌
    final show = _lastCombo;
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (show == null)
              const Text(
                '新的一轮',
                style: TextStyle(color: Colors.white38, fontSize: 12),
              )
            else
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final card in show.cards)
                    _cardFace(card, width: 46, height: 64),
                ],
              ),
            const SizedBox(height: 10),
            if (show != null)
              Text(
                '${_nameOf(_lastPlayer)} · ${_comboLabel(show)}',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
          ],
        ),
      ),
    );
  }

  Widget _bidPanel() {
    final myTurn = _phase == _Phase.bidding && _bidTurn == 0;
    final canBid = _highestBid + 1;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.25),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Text(
            '叫分',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            myTurn
                ? '轮到你叫分'
                : (_bidTurn < 0 ? '重新发牌…' : '${_nameOf(_bidTurn)} 正在想…'),
            style: const TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var v = 0; v <= 3; v++)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ElevatedButton(
                    onPressed: !myTurn || (v != 0 && v <= _highestBid)
                        ? null
                        : () => _applyBid(0, v),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: v == 3
                          ? const Color(0xFFE0B450)
                          : Colors.white24,
                      foregroundColor: v == 3 ? Colors.black87 : Colors.white,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                    ),
                    child: Text(v == 0 ? '不叫' : '$v分'),
                  ),
                ),
            ],
          ),
          if (canBid <= 3)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(
                '当前最高 ${_highestBid == 0 ? "还没人叫" : "$_highestBid 分"}',
                style: const TextStyle(color: Colors.white38, fontSize: 11),
              ),
            ),
        ],
      ),
    );
  }

  Widget _tipBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        _tip,
        style: const TextStyle(color: Colors.white54, fontSize: 12),
        textAlign: TextAlign.center,
      ),
    );
  }

  Widget _myHandArea() {
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final cardW = landscape ? 46.0 : 52.0;
    final cardH = landscape ? 66.0 : 74.0;
    final areaH = landscape ? 96.0 : 108.0;
    return SizedBox(
      height: areaH,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = _myHand.length;
          // 手牌多时自动收紧间距，保证整副牌都能点得到
          final maxWidth = constraints.maxWidth - 24 - cardW;
          final step = count <= 1
              ? 0.0
              : (maxWidth / (count - 1)).clamp(15.0, 34.0);
          final width = count == 0 ? 0.0 : cardW + step * (count - 1);
          return SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: SizedBox(
              width: width,
              height: areaH,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (var i = 0; i < count; i++)
                    Positioned(
                      left: i * step,
                      bottom: _selected.any((c) => c.id == _myHand[i].id)
                          ? 24
                          : 8,
                      child: GestureDetector(
                        onTap: () => _toggleSelect(_myHand[i]),
                        child: _cardFace(
                          _myHand[i],
                          width: cardW,
                          height: cardH,
                          highlight: _selected.any(
                            (c) => c.id == _myHand[i].id,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _actionBar() {
    final myTurn = _myTurn;
    final landscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final btnPad = landscape ? 8.0 : 12.0;
    return Padding(
      padding: EdgeInsets.fromLTRB(16, 4, 16, landscape ? 8 : 14),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: myTurn ? _hint : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white24),
                padding: EdgeInsets.symmetric(vertical: btnPad),
              ),
              child: const Text('提示'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: OutlinedButton(
              onPressed: myTurn && _lastCombo != null ? _passMine : null,
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white24),
                padding: EdgeInsets.symmetric(vertical: btnPad),
              ),
              child: const Text('不出'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: ElevatedButton(
              onPressed: myTurn ? _playMine : null,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.pinkDeep,
                foregroundColor: Colors.white,
                disabledBackgroundColor: Colors.white12,
                padding: EdgeInsets.symmetric(vertical: btnPad),
              ),
              child: Text(
                _phase == _Phase.bidding ? '等待叫分' : (myTurn ? '出牌' : '等待…'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardFace(
    DdzCard card, {
    required double width,
    required double height,
    bool highlight = false,
  }) {
    final color = card.isRed
        ? const Color(0xFFD24B4B)
        : const Color(0xFF2B2B2B);
    return Container(
      width: width,
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 1),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlight ? AppColors.pinkDeep : Colors.black12,
          width: highlight ? 2 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.25),
            blurRadius: 4,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: card.isJoker
          ? Center(
              child: Text(
                card.rank == 17 ? '大王' : '小王',
                style: TextStyle(
                  color: card.rank == 17
                      ? const Color(0xFFD24B4B)
                      : Colors.black87,
                  fontSize: width * 0.26,
                  fontWeight: FontWeight.w700,
                ),
              ),
            )
          : Padding(
              padding: EdgeInsets.only(top: height * 0.03, left: width * 0.08),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    card.rankLabel,
                    style: TextStyle(
                      color: color,
                      fontSize: height * 0.22,
                      fontWeight: FontWeight.w700,
                      height: 1,
                    ),
                  ),
                  Text(
                    card.suitLabel,
                    style: TextStyle(
                      color: color,
                      fontSize: height * 0.17,
                      height: 1.1,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
