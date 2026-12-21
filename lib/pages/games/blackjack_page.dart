import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 21 点：2~4 人同桌，同一个庄家，三局定胜负。
/// 每人起始 100 筹码，每局押 10，最后按筹码排名。
class BlackjackPage extends StatefulWidget {
  const BlackjackPage({super.key, required this.opponents});

  final List<String> opponents;

  @override
  State<BlackjackPage> createState() => _BlackjackPageState();
}

class _BjSeat {
  _BjSeat(this.name, {required this.isUser});

  final String name;
  final bool isUser;
  List<int> hand = [];
  int chips = _BlackjackPageState.startChips;
  int lastDelta = 0;
  String status = '';
}

class _BlackjackPageState extends State<BlackjackPage> {
  static const int totalRounds = 3;
  static const int bet = 10;
  static const int startChips = 100;

  final Random _rnd = Random();

  late List<_BjSeat> _seats;
  List<int> _deck = [];
  List<int> _dealer = [];

  int _round = 1;
  int _turn = 0;

  bool _dealerTurn = false;
  bool _settled = false;
  bool _finished = false;
  bool _userDone = false;

  String _message = '';

  bool get _canAct =>
      !_dealerTurn && !_settled && !_finished && !_userDone && _turn == 0;

  bool get _dealerRevealed => _dealerTurn || _settled || _finished;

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

  // ==================== 牌局 ====================

  void _restart() {
    _seats = [
      _BjSeat('你', isUser: true),
      ...widget.opponents.map((name) => _BjSeat(name, isUser: false)),
    ];
    _round = 1;
    _finished = false;
    _startRound();
  }

  void _startRound() {
    _deck = List<int>.generate(52, (i) => i)..shuffle(_rnd);
    for (final seat in _seats) {
      seat.hand = [_draw(), _draw()];
      seat.lastDelta = 0;
      seat.status = '';
    }
    _dealer = [_draw(), _draw()];
    _turn = 0;
    _dealerTurn = false;
    _settled = false;
    _userDone = false;
    _message = '';
    setState(() {});
  }

  int _draw() {
    if (_deck.isEmpty) {
      _deck = List<int>.generate(52, (i) => i)..shuffle(_rnd);
    }
    return _deck.removeLast();
  }

  int _value(List<int> hand) {
    var total = 0;
    var aces = 0;
    for (final card in hand) {
      final rank = card % 13 + 1;
      if (rank == 1) {
        aces++;
        total += 11;
      } else if (rank > 10) {
        total += 10;
      } else {
        total += rank;
      }
    }
    while (total > 21 && aces > 0) {
      total -= 10;
      aces--;
    }
    return total;
  }

  void _hit() {
    if (!_canAct) return;
    setState(() {
      _seats[0].hand.add(_draw());
      _message = '';
    });
    if (_value(_seats[0].hand) > 21) {
      setState(() {
        _message = '你爆牌了';
        _userDone = true;
      });
      Future.delayed(const Duration(milliseconds: 700), () {
        if (mounted && !_settled) _nextTurn();
      });
    }
  }

  void _stand() {
    if (!_canAct) return;
    setState(() => _userDone = true);
    _nextTurn();
  }

  void _nextTurn() {
    if (_settled || _finished) return;
    _turn++;
    if (_turn >= _seats.length) {
      _dealerPlay();
      return;
    }
    setState(() => _message = '${_seats[_turn].name} 正在行动…');
    Future.delayed(const Duration(milliseconds: 420), () {
      if (mounted && !_settled) _aiPlay(_turn);
    });
  }

  Future<void> _aiPlay(int index) async {
    final seat = _seats[index];
    var guard = 0;
    while (mounted && !_settled && _value(seat.hand) < 17 && guard < 10) {
      guard++;
      setState(() => seat.hand.add(_draw()));
      await Future.delayed(const Duration(milliseconds: 380));
    }
    if (!mounted || _settled) return;
    if (_value(seat.hand) > 21) {
      setState(() => seat.status = '爆牌');
    }
    _nextTurn();
  }

  Future<void> _dealerPlay() async {
    setState(() {
      _dealerTurn = true;
      _message = '庄家亮牌';
    });
    await Future.delayed(const Duration(milliseconds: 450));
    var guard = 0;
    while (mounted && _value(_dealer) < 17 && guard < 12) {
      guard++;
      setState(() => _dealer.add(_draw()));
      await Future.delayed(const Duration(milliseconds: 400));
    }
    if (!mounted) return;
    _settleRound();
  }

  void _settleRound() {
    if (_settled || _finished) return;

    final dealer = _value(_dealer);
    for (final seat in _seats) {
      final me = _value(seat.hand);
      int delta;
      if (me > 21) {
        delta = -bet;
      } else if (dealer > 21) {
        delta = bet;
      } else if (me > dealer) {
        delta = bet;
      } else if (me == dealer) {
        delta = 0;
      } else {
        delta = -bet;
      }
      seat.lastDelta = delta;
      seat.chips += delta;
      seat.status = delta > 0 ? '+$bet' : (delta < 0 ? '-$bet' : '平');
    }

    setState(() {
      _settled = true;
      _dealerTurn = false;
      _message = '第 $_round 局结算';
    });

    Future.delayed(const Duration(milliseconds: 1700), () {
      if (!mounted || _finished) return;
      if (_round >= totalRounds) {
        _finishSession();
      } else {
        setState(() => _round++);
        _startRound();
      }
    });
  }

  void _finishSession() {
    if (_finished) return;
    setState(() => _finished = true);

    final myChips = _seats[0].chips;
    final higher = _seats.where((s) => s.chips > myChips).length;
    final tied = _seats.where((s) => s.chips == myChips).length;
    final myPlace = higher + 1;
    final win = higher == 0 && tied == 1;
    final tie = higher == 0 && tied > 1;

    if (!tie) {
      GameService.instance.recordResult(GameService.gameBlackjack, win);
    }

    for (var i = 1; i < _seats.length; i++) {
      final other = _seats[i].chips;
      GameService.instance.onGameFinished(
        game: GameService.gameBlackjack,
        opponents: [_seats[i].name],
        win: myChips > other,
        tie: myChips == other,
        detail: '$totalRounds 局后筹码 $myChips，第 $myPlace/${_seats.length} 名',
      );
    }

    final ranking = [..._seats]..sort((a, b) => b.chips.compareTo(a.chips));
    final lines = <String>[
      '$totalRounds 局后筹码：$myChips（起始 $startChips）',
      '你排第 $myPlace/${_seats.length} 名',
      '',
      for (final seat in ranking) '${seat.name}：${seat.chips}',
    ];

    showGameResultDialog(
      context,
      title: tie ? '打平' : (win ? '你赢了' : '你输了'),
      content: lines.join('\n'),
      onRestart: _restart,
    );
  }

  /// 中途收手：按当前筹码直接结算
  void _giveUp() {
    if (_finished) return;
    _finishSession();
  }

  // ==================== UI ====================

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF1F3B2C),
      appBar: AppBar(
        backgroundColor: const Color(0xFF24422F),
        elevation: 0,
        centerTitle: true,
        foregroundColor: Colors.white,
        iconTheme: const IconThemeData(color: Colors.white),
        actionsIconTheme: const IconThemeData(color: Colors.white),
        title: Text(
          '21 点 · 第 $_round/$totalRounds 局',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: _finished ? null : _giveUp,
              child: Text(
                '收手',
                style: TextStyle(
                  fontSize: 13,
                  color: _finished ? Colors.white38 : Colors.white70,
                ),
              ),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Text(
                '筹码 ${_seats[0].chips}',
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFFE7C46A),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _dealerArea(),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
                itemCount: _seats.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) => _seatCard(index),
              ),
            ),
            _bottomBar(),
          ],
        ),
      ),
    );
  }

  Widget _dealerArea() {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          const CircleAvatar(
            radius: 16,
            backgroundColor: Color(0xFF3E6B4F),
            child: Icon(
              Icons.casino_rounded,
              size: 18,
              color: Color(0xFFE7C46A),
            ),
          ),
          const SizedBox(width: 8),
          const Text(
            '庄家',
            style: TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Wrap(
              spacing: 4,
              children: [
                for (var i = 0; i < _dealer.length; i++)
                  _cardWidget(
                    _dealer[i],
                    hidden: !_dealerRevealed && i == 1,
                    small: true,
                  ),
              ],
            ),
          ),
          Text(
            _dealerRevealed
                ? '${_value(_dealer)} 点'
                : '${_value([_dealer.first])} + ?',
            style: const TextStyle(fontSize: 12, color: Colors.white54),
          ),
        ],
      ),
    );
  }

  Widget _seatCard(int index) {
    final seat = _seats[index];
    final isTurn = !_settled && !_finished && _turn == index && !_dealerTurn;
    final value = _value(seat.hand);
    final status = seat.status.isNotEmpty
        ? seat.status
        : (value > 21 ? '爆牌' : (isTurn ? '行动中' : ''));

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: isTurn
            ? const Color(0xFF2E5A3E)
            : Colors.black.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(
          color: isTurn ? const Color(0xFFE7C46A) : Colors.transparent,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          seat.isUser
              ? const CircleAvatar(
                  radius: 17,
                  backgroundColor: Color(0xFF3E6B4F),
                  child: Icon(Icons.person, size: 19, color: Color(0xFFE7C46A)),
                )
              : GameAvatar(name: seat.name, size: 34),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      seat.name,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      '$value 点',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Colors.white54,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '筹码 ${seat.chips}',
                      style: const TextStyle(
                        fontSize: 11,
                        color: Color(0xFFE7C46A),
                      ),
                    ),
                    if (status.isNotEmpty) ...[
                      const SizedBox(width: 6),
                      Text(
                        status,
                        style: TextStyle(
                          fontSize: 11,
                          color: status.startsWith('+')
                              ? const Color(0xFF8FE0A8)
                              : (status.startsWith('-')
                                    ? const Color(0xFFF09A9A)
                                    : Colors.white60),
                        ),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 4,
                  runSpacing: 4,
                  children: [
                    for (final card in seat.hand)
                      _cardWidget(card, small: true),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _cardWidget(int card, {bool hidden = false, bool small = false}) {
    final rank = card % 13 + 1;
    final suit = card ~/ 13;
    const suits = ['♠', '♥', '♦', '♣'];
    final red = suit == 1 || suit == 2;
    final rankText = switch (rank) {
      1 => 'A',
      11 => 'J',
      12 => 'Q',
      13 => 'K',
      _ => '$rank',
    };

    final width = small ? 28.0 : 42.0;
    final height = small ? 40.0 : 60.0;

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: hidden ? const Color(0xFF3E6B4F) : Colors.white,
        borderRadius: BorderRadius.circular(5),
        border: Border.all(color: Colors.white24),
        boxShadow: const [
          BoxShadow(color: Colors.black26, blurRadius: 3, offset: Offset(0, 2)),
        ],
      ),
      child: hidden
          ? const Center(
              child: Icon(Icons.autorenew, size: 15, color: Colors.white38),
            )
          : Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  rankText,
                  style: TextStyle(
                    fontSize: small ? 12 : 16,
                    fontWeight: FontWeight.w700,
                    color: red ? const Color(0xFFC0392B) : Colors.black87,
                  ),
                ),
                Text(
                  suits[suit],
                  style: TextStyle(
                    fontSize: small ? 10 : 14,
                    color: red ? const Color(0xFFC0392B) : Colors.black87,
                  ),
                ),
              ],
            ),
    );
  }

  Widget _bottomBar() {
    final canAct = _canAct;
    final hint = _finished
        ? '本局结束'
        : _settled
        ? '$_message，马上开下一局'
        : _dealerTurn
        ? '庄家亮牌补牌…'
        : (_turn == 0
              ? (_value(_seats[0].hand) > 21
                    ? '已经爆牌'
                    : '你 ${_value(_seats[0].hand)} 点 · 要牌还是停牌？')
              : '${_seats[_turn].name} 正在要牌…');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            hint,
            style: const TextStyle(fontSize: 11, color: Colors.white38),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: canAct ? _hit : null,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    disabledForegroundColor: Colors.white24,
                    side: BorderSide(
                      color: canAct ? Colors.white54 : Colors.white12,
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('要牌'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: canAct ? _stand : null,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFE7C46A),
                    foregroundColor: const Color(0xFF1F3B2C),
                    disabledBackgroundColor: const Color(0xFF4A5B4E),
                    disabledForegroundColor: Colors.white38,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: const Text('停牌'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
