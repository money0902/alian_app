import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 吹牛骰：2~4 人，各 5 颗骰子，轮着喊「几个几」，不信就开。
/// 支持单局定胜负和淘汰赛两种玩法。
class DiceBluffPage extends StatefulWidget {
  const DiceBluffPage({
    super.key,
    required this.opponents,
    this.elimination = false,
  });

  final List<String> opponents;
  final bool elimination;

  @override
  State<DiceBluffPage> createState() => _DiceBluffPageState();
}

class _Seat {
  _Seat(this.name, {required this.isUser});

  final String name;
  final bool isUser;
  List<int> dice = [];
  bool out = false;
}

class _DiceBluffPageState extends State<DiceBluffPage> {
  final Random _rnd = Random();

  late List<_Seat> _seats;
  final List<int> _outOrder = [];

  int _round = 1;
  int _turn = 0;
  int _bidCount = 0;
  int _bidFace = 0;
  int _lastBidder = -1;

  // 玩家正在调的喊价
  int _count = 2;
  int _face = 1;

  final List<String> _log = [];

  bool _thinking = false;
  bool _waitingUser = true;
  bool _revealed = false;
  bool _over = false;

  int _lastActual = 0;

  bool get _elimination => widget.elimination;

  int get _aliveCount => _seats.where((s) => !s.out).length;

  int get _totalDice => _aliveCount * 5;

  bool get _isMyTurn =>
      !_over && !_thinking && _waitingUser && _turn == 0 && !_seats[0].out;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _restart();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  // ==================== 开局 ====================

  void _restart() {
    _seats = [
      _Seat('你', isUser: true),
      ...widget.opponents.map((name) => _Seat(name, isUser: false)),
    ];
    _outOrder.clear();
    _round = 1;
    _log.clear();
    _over = false;
    _revealed = false;
    _beginRound(0);
  }

  void _beginRound(int startAt) {
    for (final seat in _seats) {
      seat.dice = seat.out
          ? []
          : List<int>.generate(5, (_) => 1 + _rnd.nextInt(6));
    }
    setState(() {
      _bidCount = 0;
      _bidFace = 0;
      _lastBidder = -1;
      _lastActual = 0;
      _count = 2;
      _face = 1;
      _revealed = false;
      _thinking = false;
      _waitingUser = false;
      _turn = startAt;
    });
    _advanceTurn();
  }

  int _nextActive(int from) {
    for (var i = 1; i <= _seats.length; i++) {
      final index = (from + i) % _seats.length;
      if (!_seats[index].out) return index;
    }
    return from;
  }

  // ==================== 回合推进 ====================

  void _advanceTurn() {
    if (_over) return;
    if (_seats[_turn].out) {
      _turn = _nextActive(_turn);
    }
    if (_turn == 0 && !_seats[0].out) {
      setState(() {
        _waitingUser = true;
        _thinking = false;
      });
      return;
    }
    setState(() {
      _waitingUser = false;
      _thinking = true;
    });
    Future.delayed(const Duration(milliseconds: 680), () {
      if (!mounted || _over || !_thinking) return;
      _aiAct();
    });
  }

  bool _higher(int count, int face) {
    if (_bidCount == 0) return true;
    if (count > _bidCount) return true;
    return count == _bidCount && face > _bidFace;
  }

  void _commitBid(int seatIndex, int count, int face) {
    setState(() {
      _bidCount = count;
      _bidFace = face;
      _lastBidder = seatIndex;
      _count = count;
      _face = face;
      _thinking = false;
      _waitingUser = false;
      _log.insert(0, '${_seats[seatIndex].name} 喊 $count 个 $face');
    });
    _turn = _nextActive(_turn);
    _advanceTurn();
  }

  void _myBid() {
    if (!_isMyTurn) return;
    if (!_higher(_count, _face)) {
      gameToast(context, '要比 $_bidCount 个 $_bidFace 大');
      return;
    }
    if (_count > _totalDice) {
      gameToast(context, '全场只有 $_totalDice 颗骰子');
      return;
    }
    _commitBid(0, _count, _face);
  }

  void _myChallenge() {
    if (!_isMyTurn || _bidCount == 0) return;
    _resolve(0);
  }

  // ==================== AI ====================

  void _aiAct() {
    if (_over) return;
    final seat = _seats[_turn];

    final ownCount = seat.dice.where((d) => d == _bidFace).length;
    final expected = ownCount + (_totalDice - 5) / 6;
    final pressure = _bidCount - expected;

    final mustChallenge =
        _bidCount >= _totalDice && _bidFace >= 6 || _bidCount > _totalDice;

    if (_bidCount > 0 &&
        (mustChallenge || (pressure > 1.1 && _rnd.nextDouble() < 0.7))) {
      _resolve(_turn);
      return;
    }

    var count = _bidCount;
    var face = _bidFace;

    if (count == 0) {
      final counts = List<int>.filled(7, 0);
      for (final d in seat.dice) {
        counts[d]++;
      }
      face = 1;
      for (var f = 2; f <= 6; f++) {
        if (counts[f] > counts[face]) face = f;
      }
      count = 2;
    } else if (_rnd.nextBool()) {
      count++;
      if (count > _totalDice) {
        _resolve(_turn);
        return;
      }
      if (_rnd.nextBool()) {
        face = 1 + _rnd.nextInt(6);
      }
    } else {
      face++;
      if (face > 6) {
        face = 1;
        count++;
      }
    }

    if (!_higher(count, face)) {
      count = _bidCount + 1;
      face = _bidFace;
    }
    if (count > _totalDice) {
      _resolve(_turn);
      return;
    }
    _commitBid(_turn, count, face);
  }

  // ==================== 开盅与结算 ====================

  void _resolve(int challenger) {
    if (_over || _bidCount == 0 || _lastBidder < 0) return;

    final bidder = _lastBidder;
    final all = <int>[];
    for (final seat in _seats) {
      if (!seat.out) all.addAll(seat.dice);
    }
    final actual = all.where((d) => d == _bidFace).length;
    final bidderWins = actual >= _bidCount;
    final loser = bidderWins ? challenger : bidder;

    setState(() {
      _lastActual = actual;
      _revealed = true;
      _thinking = false;
      _waitingUser = false;
      _log.insert(0, '${_seats[challenger].name} 开盅：实有 $actual 个 $_bidFace');
    });

    if (!_elimination) {
      _finishSingle(loser, actual);
    } else {
      _eliminate(loser);
    }
  }

  void _finishSingle(int loser, int actual) {
    setState(() => _over = true);
    final total = _seats.length;
    final myWin = loser != 0;

    GameService.instance.recordResult(GameService.gameDice, myWin);
    for (var i = 1; i < total; i++) {
      // 单局只有一个输家，只要输的不是我，这一局对我就是赢
      GameService.instance.onGameFinished(
        game: GameService.gameDice,
        opponents: [_seats[i].name],
        win: myWin,
        detail: '$total 人单局，${_seats[loser].name} 开盅输',
      );
    }

    final lines = <String>[
      '${_seats[_lastBidder].name} 喊 $_bidCount 个 $_bidFace，实有 $actual 个。',
      '${_seats[loser].name} 输了这一局。',
      '',
      for (final seat in _seats) '${seat.name}：${seat.dice.join(' ')}',
    ];

    showGameResultDialog(
      context,
      title: myWin ? '你赢了' : '你输了',
      content: lines.join('\n'),
      onRestart: _restart,
    );
  }

  void _eliminate(int loser) {
    _seats[loser].out = true;
    _outOrder.add(loser);

    final total = _seats.length;
    // 玩家出局或者只剩一个人，就直接结算，不再看 AI 互相喊
    if (loser == 0 || _aliveCount <= 1) {
      setState(() {
        _log.insert(0, '${_seats[loser].name} 出局');
      });
      _finishElimination(total);
      return;
    }

    setState(() {
      _log.insert(0, '${_seats[loser].name} 出局');
    });

    // 先让玩家看清这一轮的点数，再开下一轮
    Future.delayed(const Duration(milliseconds: 1300), () {
      if (!mounted || _over) return;
      setState(() => _round++);
      _beginRound(_nextActive(loser));
    });
  }

  void _finishElimination(int total) {
    setState(() => _over = true);

    final myOutIndex = _outOrder.indexOf(0);
    final myPlace = myOutIndex >= 0 ? total - myOutIndex : 1;
    final myWin = myPlace == 1;

    GameService.instance.recordResult(GameService.gameDice, myWin);

    for (var i = 1; i < total; i++) {
      final oppOutIndex = _outOrder.indexOf(i);
      final oppPlace = oppOutIndex >= 0 ? total - oppOutIndex : 1;
      GameService.instance.onGameFinished(
        game: GameService.gameDice,
        opponents: [_seats[i].name],
        win: myPlace < oppPlace,
        tie: myPlace == oppPlace,
        detail: '$total 人淘汰赛，第 $myPlace 名',
      );
    }

    final lines = <String>[
      '${_seats[_lastBidder].name} 喊 $_bidCount 个 $_bidFace，实有 $_lastActual 个。',
      '',
      for (var i = 0; i < total; i++)
        if (!_seats[i].out) '还在桌上 · ${_seats[i].name}',
      for (var i = _outOrder.length - 1; i >= 0; i--)
        '第 ${total - i} 名 · ${_seats[_outOrder[i]].name}',
    ];

    showGameResultDialog(
      context,
      title: myWin ? '你活到了最后' : '你出局了',
      content: lines.join('\n'),
      onRestart: _restart,
    );
  }

  // ==================== UI ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        centerTitle: true,
        foregroundColor: AppColors.ink,
        title: Text(
          '吹牛骰 · 第 $_round 轮',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          IconButton(
            tooltip: '重开',
            onPressed: _restart,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _modeBar(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                children: [
                  _bidCard(),
                  const SizedBox(height: 12),
                  _seatsCard(),
                  const SizedBox(height: 12),
                  _controller(),
                  if (_log.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    const Text(
                      '牌桌记录',
                      style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 6),
                    for (final line in _log.take(6))
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          line,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modeBar() {
    final mode = _elimination ? '淘汰赛' : '单局定胜负';
    final turnText = _over
        ? '本局结束'
        : _turn == 0
        ? (_waitingUser ? '轮到你了' : '等 TA 们喊')
        : '${_seats[_turn].name} 在想';
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: Row(
        children: [
          const Icon(Icons.grain_rounded, size: 18, color: Color(0xFFB54A5A)),
          const SizedBox(width: 8),
          Text(
            '${_seats.length} 人 · $mode',
            style: const TextStyle(fontSize: 12, color: AppColors.ink),
          ),
          const Spacer(),
          Text(
            turnText,
            style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _bidCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF1F6), Color(0xFFFFE1EC)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        children: [
          Text(
            _lastBidder < 0 ? '还没有人喊' : '${_seats[_lastBidder].name} 喊',
            style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
          const SizedBox(height: 4),
          Text(
            _bidCount == 0 ? '—' : '$_bidCount 个 $_bidFace',
            style: const TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              color: AppColors.pinkDeep,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '开盅后数全场 $_totalDice 颗骰子，够数喊的人赢',
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _seatsCard() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        children: [
          for (var i = 0; i < _seats.length; i++) ...[
            if (i > 0) const Divider(height: 16),
            _seatRow(_seats[i], i),
          ],
        ],
      ),
    );
  }

  Widget _seatRow(_Seat seat, int index) {
    final isTurn = !_over && _turn == index && !seat.out;
    return Row(
      children: [
        Opacity(
          opacity: seat.out ? 0.45 : 1,
          child: seat.isUser
              ? const CircleAvatar(
                  radius: 16,
                  backgroundColor: AppColors.pinkSoft,
                  child: Icon(
                    Icons.person,
                    size: 18,
                    color: AppColors.pinkDeep,
                  ),
                )
              : GameAvatar(name: seat.name, size: 32),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    seat.name,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: seat.out ? AppColors.inkSoft : AppColors.ink,
                    ),
                  ),
                  if (isTurn) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 1,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.pinkSoft,
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: const Text(
                        '行动中',
                        style: TextStyle(
                          fontSize: 10,
                          color: AppColors.pinkDeep,
                        ),
                      ),
                    ),
                  ],
                  if (seat.out) ...[
                    const SizedBox(width: 6),
                    const Text(
                      '出局',
                      style: TextStyle(fontSize: 10, color: AppColors.inkSoft),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              if (seat.out)
                const Text(
                  '骰子已收走',
                  style: TextStyle(fontSize: 11, color: AppColors.inkSoft),
                )
              else if (seat.isUser || _revealed || _over)
                Wrap(
                  spacing: 5,
                  children: [for (final d in seat.dice) _miniDie(d)],
                )
              else
                Text(
                  '${seat.dice.length} 颗骰子 · 未开',
                  style: const TextStyle(
                    fontSize: 11,
                    color: AppColors.inkSoft,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _miniDie(int value) {
    return Container(
      width: 24,
      height: 24,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: const Color(0xFFFFF8FA),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFFEBC8D6)),
      ),
      child: Text(
        '$value',
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: AppColors.ink,
        ),
      ),
    );
  }

  Widget _controller() {
    final active = _isMyTurn;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        children: [
          _stepper(
            label: '个数',
            value: _count,
            min: 1,
            max: max(1, _totalDice),
            onChanged: active ? (v) => setState(() => _count = v) : null,
          ),
          const SizedBox(height: 4),
          _stepper(
            label: '点数',
            value: _face,
            min: 1,
            max: 6,
            onChanged: active ? (v) => setState(() => _face = v) : null,
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: ElevatedButton(
                  onPressed: active ? _myBid : null,
                  child: const Text('喊'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton(
                  onPressed: active && _bidCount > 0 ? _myChallenge : null,
                  child: const Text('开盅'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _stepper({
    required String label,
    required int value,
    required int min,
    required int max,
    ValueChanged<int>? onChanged,
  }) {
    return Row(
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
        const Spacer(),
        IconButton(
          onPressed: onChanged == null || value <= min
              ? null
              : () => onChanged(value - 1),
          icon: const Icon(Icons.remove_circle_outline, size: 22),
        ),
        SizedBox(
          width: 40,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              color: AppColors.ink,
            ),
          ),
        ),
        IconButton(
          onPressed: onChanged == null || value >= max
              ? null
              : () => onChanged(value + 1),
          icon: const Icon(Icons.add_circle_outline, size: 22),
        ),
      ],
    );
  }
}
