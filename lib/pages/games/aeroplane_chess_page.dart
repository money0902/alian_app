import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 飞行棋：2~4 人，经典 4 架飞机。
/// 掷 6 起飞，走到终点；撞到对手的飞机会把它送回基地，4 架先到终点的人赢。
class AeroplaneChessPage extends StatefulWidget {
  const AeroplaneChessPage({super.key, required this.opponents});

  final List<String> opponents;

  @override
  State<AeroplaneChessPage> createState() => _AeroplaneChessPageState();
}

class _LudoPlayer {
  _LudoPlayer({required this.name, required this.color});

  final String name;
  final int color;
  final List<int> planes = [-1, -1, -1, -1];

  int get homeCount => planes.where((p) => p == 56).length;
}

class _Move {
  const _Move(this.plane, this.to, {required this.fromBase});

  final int plane;
  final int to;
  final bool fromBase;
}

class _AeroplaneChessPageState extends State<AeroplaneChessPage> {
  static const int _cellCount = 15;
  static const int _finishPos = 56;

  final Random _rnd = Random();

  late List<_LudoPlayer> _players;
  int _turn = 0;
  int _dice = 0;
  int _sixStreak = 0;

  bool _rolling = false;
  bool _moving = false;
  bool _awaiting = false;
  bool _finished = false;

  String _event = '掷到 6 才能起飞';
  List<_Move> _movable = [];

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

  void _restart() {
    final count = widget.opponents.length + 1;
    final colors = switch (count) {
      2 => const [0, 2],
      3 => const [0, 1, 2],
      _ => const [0, 1, 2, 3],
    };
    _players = [
      _LudoPlayer(name: '你', color: colors[0]),
      for (var i = 0; i < widget.opponents.length; i++)
        _LudoPlayer(name: widget.opponents[i], color: colors[i + 1]),
    ];
    _turn = 0;
    _dice = 0;
    _sixStreak = 0;
    _rolling = false;
    _moving = false;
    _awaiting = false;
    _finished = false;
    _movable = [];
    _event = '掷到 6 才能起飞';
    setState(() {});
  }

  bool get _canRoll =>
      !_finished && !_rolling && !_awaiting && !_moving && _turn == 0;

  // ==================== 回合 ====================

  void _startTurn() {
    if (_finished) return;
    setState(() {
      _dice = 0;
      _awaiting = false;
      _movable = [];
    });
    if (_turn == 0) return;
    Future.delayed(const Duration(milliseconds: 620), () {
      if (mounted && !_finished && _turn != 0 && !_rolling) {
        _roll();
      }
    });
  }

  void _endTurn() {
    if (_finished) return;
    setState(() {
      _turn = (_turn + 1) % _players.length;
      _dice = 0;
      _sixStreak = 0;
      _awaiting = false;
      _movable = [];
      _event = '${_players[_turn].name} 的回合';
    });
    _startTurn();
  }

  Future<void> _roll() async {
    if (_finished || _rolling || _awaiting || _moving) return;

    setState(() {
      _rolling = true;
      _event = '';
    });

    for (var i = 0; i < 5; i++) {
      await Future.delayed(const Duration(milliseconds: 65));
      if (!mounted) return;
      setState(() => _dice = 1 + _rnd.nextInt(6));
    }

    if (_finished) return; // 掷骰过程中认输 / 重开，别再结算这一步

    final value = 1 + _rnd.nextInt(6);
    setState(() {
      _dice = value;
      _rolling = false;
      _sixStreak = value == 6 ? _sixStreak + 1 : 0;
    });

    if (_sixStreak >= 3) {
      gameToast(context, '连掷三个 6，本回合作废');
      await Future.delayed(const Duration(milliseconds: 600));
      if (mounted) _endTurn();
      return;
    }

    final moves = _legalMoves(_turn, value);
    if (moves.isEmpty) {
      setState(() => _event = '没有能走的飞机');
      await Future.delayed(const Duration(milliseconds: 700));
      if (mounted) _endTurn();
      return;
    }

    if (moves.length == 1) {
      setState(() => _movable = moves);
      await Future.delayed(const Duration(milliseconds: 320));
      if (mounted) _applyMove(moves.first);
      return;
    }

    if (_turn == 0) {
      setState(() {
        _awaiting = true;
        _movable = moves;
        _event = '点一下要走的飞机';
      });
    } else {
      await Future.delayed(const Duration(milliseconds: 520));
      if (mounted) _applyMove(_pickAiMove(moves));
    }
  }

  List<_Move> _legalMoves(int playerIndex, int dice) {
    final player = _players[playerIndex];
    final list = <_Move>[];
    for (var i = 0; i < 4; i++) {
      final pos = player.planes[i];
      if (pos == _finishPos) continue;
      if (pos == -1) {
        if (dice == 6) {
          list.add(_Move(i, 0, fromBase: true));
        }
      } else if (pos + dice <= _finishPos) {
        list.add(_Move(i, pos + dice, fromBase: false));
      }
    }
    return list;
  }

  _Move _pickAiMove(List<_Move> moves) {
    var best = moves.first;
    var bestScore = -99999;
    for (final move in moves) {
      var score = move.to;
      if (move.to == _finishPos) score += 1000;
      if (move.to >= 51) score += 180;
      if (move.fromBase) score += 120;
      score += _captureCount(_turn, move.to) * 420;
      if (score > bestScore) {
        bestScore = score;
        best = move;
      }
    }
    return best;
  }

  int _captureCount(int playerIndex, int pos) {
    if (pos > 50) return 0;
    final color = _players[playerIndex].color;
    if (_isSafe(color, pos)) return 0;
    final global = _globalIndex(color, pos);
    var count = 0;
    for (var i = 0; i < _players.length; i++) {
      if (i == playerIndex) continue;
      final other = _players[i];
      for (final p in other.planes) {
        if (p >= 0 && p <= 50 && _globalIndex(other.color, p) == global) {
          count++;
        }
      }
    }
    return count;
  }

  void _applyMove(_Move move) {
    if (_finished) return;
    final player = _players[_turn];
    setState(() {
      player.planes[move.plane] = move.to;
      _awaiting = false;
      _movable = [];
      _moving = true;
    });

    var captured = 0;
    if (move.to <= 50 && !_isSafe(player.color, move.to)) {
      final global = _globalIndex(player.color, move.to);
      for (var i = 0; i < _players.length; i++) {
        if (i == _turn) continue;
        final other = _players[i];
        for (var j = 0; j < 4; j++) {
          final p = other.planes[j];
          if (p >= 0 && p <= 50 && _globalIndex(other.color, p) == global) {
            other.planes[j] = -1;
            captured++;
          }
        }
      }
    }

    final home = player.planes.where((p) => p == _finishPos).length;
    setState(() {
      _moving = false;
      if (captured > 0) {
        _event = '${player.name} 撞回了 $captured 架飞机';
      } else if (move.fromBase) {
        _event = '${player.name} 起飞';
      } else if (move.to == _finishPos) {
        _event = '${player.name} 到达终点';
      } else {
        _event = '${player.name} 前进 $_dice 步';
      }
    });

    if (home == 4) {
      _finish(_players.indexOf(player));
      return;
    }

    if (_dice == 6) {
      setState(() => _event = '$_event，再掷一次');
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted && !_finished) _startTurn();
      });
    } else {
      Future.delayed(const Duration(milliseconds: 450), () {
        if (mounted && !_finished) _endTurn();
      });
    }
  }

  // ==================== 结算 ====================

  void _finish(int? winner) {
    if (_finished) return;
    setState(() => _finished = true);

    final order = _ranking(winner);
    final myRank = order.indexOf(0) + 1;
    final win = myRank == 1;

    GameService.instance.recordResult(GameService.gameAeroplane, win);

    for (var i = 1; i < _players.length; i++) {
      final oppRank = order.indexOf(i) + 1;
      GameService.instance.onGameFinished(
        game: GameService.gameAeroplane,
        opponents: [_players[i].name],
        win: myRank < oppRank,
        tie: myRank == oppRank,
        detail:
            '${_players.length} 人局，第 $myRank 名，'
            '${_players[0].homeCount} 架到达',
      );
    }

    final lines = <String>[
      winner == null ? '你认输了。' : '${_players[winner].name} 先把 4 架飞机送到了终点。',
      '',
      for (var i = 0; i < order.length; i++)
        '第 ${i + 1} 名 · ${_players[order[i]].name}'
            '（${_players[order[i]].homeCount} 架到达）',
    ];

    showGameResultDialog(
      context,
      title: win ? '你赢了' : '你输了',
      content: lines.join('\n'),
      onRestart: _restart,
    );
  }

  List<int> _ranking(int? winner) {
    final order = List<int>.generate(_players.length, (i) => i);
    int progress(int index) {
      var total = 0;
      for (final p in _players[index].planes) {
        total += p < 0 ? 0 : p;
      }
      return total;
    }

    order.sort((a, b) {
      if (a == winner) return -1;
      if (b == winner) return 1;
      if (a == 0 && winner == null) return 1;
      if (b == 0 && winner == null) return -1;
      return progress(b).compareTo(progress(a));
    });
    return order;
  }

  void _surrender() {
    if (_finished) return;
    _finish(null);
  }

  // ==================== 交互 ====================

  void _onBoardTap(TapUpDetails details, double size) {
    if (!_awaiting || _finished || _turn != 0) return;
    final cell = size / _cellCount;
    _Move? best;
    var bestDistance = cell * 0.8;
    for (final move in _movable) {
      final center = _planeCenter(0, move.plane, size);
      final distance = (details.localPosition - center).distance;
      if (distance < bestDistance) {
        bestDistance = distance;
        best = move;
      }
    }
    if (best != null) {
      _applyMove(best);
    } else {
      gameToast(context, '点一下要走的飞机');
    }
  }

  // ==================== 坐标 ====================

  int _globalIndex(int color, int pos) => (pos - 13 * color) % 52;

  bool _isSafe(int color, int pos) {
    if (pos < 0 || pos > 50) return false;
    final global = _globalIndex(color, pos);
    return global == 0 || global == 13 || global == 26 || global == 39;
  }

  Offset _planeCenter(int playerIndex, int planeIndex, double size) {
    final player = _players[playerIndex];
    final pos = player.planes[planeIndex];
    final cell = size / _cellCount;

    Offset base;
    if (pos == -1) {
      final slot = _baseSlots[player.color][planeIndex];
      base = Offset(slot.dx * cell, slot.dy * cell);
    } else if (pos >= 51) {
      final slot = _homeCells[player.color][pos - 51];
      base = Offset((slot.dx + 0.5) * cell, (slot.dy + 0.5) * cell);
    } else {
      final slot = _track[(39 * player.color + pos) % 52];
      base = Offset((slot.dx + 0.5) * cell, (slot.dy + 0.5) * cell);
    }

    final offsetX = ((planeIndex % 2) - 0.5) * cell * 0.2;
    final offsetY = ((planeIndex ~/ 2) - 0.5) * cell * 0.2;
    return base + Offset(offsetX, offsetY);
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
          '飞行棋 · ${_players.length} 人',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          TextButton(
            onPressed: _finished ? null : _surrender,
            child: Text(
              '认输',
              style: TextStyle(
                fontSize: 13,
                color: _finished ? AppColors.inkSoft : AppColors.ink,
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            _playersBar(),
            Expanded(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = min(
                    constraints.maxWidth - 20,
                    constraints.maxHeight - 6,
                  );
                  return Center(
                    child: GestureDetector(
                      onTapUp: (details) => _onBoardTap(details, size),
                      child: CustomPaint(
                        size: Size(size, size),
                        painter: _BoardPainter(
                          players: _players,
                          current: _turn,
                          movable: _awaiting && _turn == 0
                              ? _movable
                              : const [],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            _statusBar(),
            _diceBar(),
          ],
        ),
      ),
    );
  }

  Widget _playersBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        children: [
          for (var i = 0; i < _players.length; i++)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              decoration: BoxDecoration(
                color: i == _turn && !_finished
                    ? _colors[_players[i].color].withValues(alpha: 0.18)
                    : AppColors.white,
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: i == _turn && !_finished
                      ? _colors[_players[i].color]
                      : Colors.transparent,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: _colors[_players[i].color],
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Text(
                    _players[i].name,
                    style: const TextStyle(fontSize: 11, color: AppColors.ink),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${_players[i].homeCount}/4',
                    style: const TextStyle(
                      fontSize: 10,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _statusBar() {
    final turnText = _finished
        ? '本局结束'
        : _turn == 0
        ? '你的回合'
        : '${_players[_turn].name} 的回合';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _event.isEmpty ? turnText : _event,
              style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
            ),
          ),
          if (_awaiting)
            const Text(
              '点飞机',
              style: TextStyle(
                fontSize: 12,
                color: AppColors.pinkDeep,
                fontWeight: FontWeight.w600,
              ),
            ),
        ],
      ),
    );
  }

  Widget _diceBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
      child: Row(
        children: [
          _DiceFace(value: _dice, rolling: _rolling),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _finished
                      ? '本局结束'
                      : _awaiting
                      ? '点一下要走的飞机'
                      : _turn == 0
                      ? '掷骰子，掷到 6 可以起飞'
                      : '等 ${_players[_turn].name} 掷骰子…',
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.inkSoft,
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: _canRoll ? _roll : null,
                    child: Text(_rolling ? '掷骰子…' : '掷骰子'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

// ==================== 棋盘绘制 ====================

const List<Color> _colors = [
  Color(0xFFE05A5A),
  Color(0xFFE0A93B),
  Color(0xFF4FAE6A),
  Color(0xFF4C89B8),
];

const List<Offset> _track = [
  Offset(6, 13),
  Offset(6, 12),
  Offset(6, 11),
  Offset(6, 10),
  Offset(6, 9),
  Offset(5, 8),
  Offset(4, 8),
  Offset(3, 8),
  Offset(2, 8),
  Offset(1, 8),
  Offset(0, 8),
  Offset(0, 7),
  Offset(0, 6),
  Offset(1, 6),
  Offset(2, 6),
  Offset(3, 6),
  Offset(4, 6),
  Offset(5, 6),
  Offset(6, 5),
  Offset(6, 4),
  Offset(6, 3),
  Offset(6, 2),
  Offset(6, 1),
  Offset(6, 0),
  Offset(7, 0),
  Offset(8, 0),
  Offset(8, 1),
  Offset(8, 2),
  Offset(8, 3),
  Offset(8, 4),
  Offset(8, 5),
  Offset(9, 6),
  Offset(10, 6),
  Offset(11, 6),
  Offset(12, 6),
  Offset(13, 6),
  Offset(14, 6),
  Offset(14, 7),
  Offset(14, 8),
  Offset(13, 8),
  Offset(12, 8),
  Offset(11, 8),
  Offset(10, 8),
  Offset(9, 8),
  Offset(8, 9),
  Offset(8, 10),
  Offset(8, 11),
  Offset(8, 12),
  Offset(8, 13),
  Offset(8, 14),
  Offset(7, 14),
  Offset(6, 14),
];

const List<List<Offset>> _homeCells = [
  [
    Offset(7, 13),
    Offset(7, 12),
    Offset(7, 11),
    Offset(7, 10),
    Offset(7, 9),
    Offset(7, 8),
  ],
  [
    Offset(13, 7),
    Offset(12, 7),
    Offset(11, 7),
    Offset(10, 7),
    Offset(9, 7),
    Offset(8, 7),
  ],
  [
    Offset(7, 1),
    Offset(7, 2),
    Offset(7, 3),
    Offset(7, 4),
    Offset(7, 5),
    Offset(7, 6),
  ],
  [
    Offset(1, 7),
    Offset(2, 7),
    Offset(3, 7),
    Offset(4, 7),
    Offset(5, 7),
    Offset(6, 7),
  ],
];

const List<List<Offset>> _baseSlots = [
  [Offset(1.5, 10.5), Offset(4.5, 10.5), Offset(1.5, 13.5), Offset(4.5, 13.5)],
  [
    Offset(10.5, 10.5),
    Offset(13.5, 10.5),
    Offset(10.5, 13.5),
    Offset(13.5, 13.5),
  ],
  [Offset(10.5, 1.5), Offset(13.5, 1.5), Offset(10.5, 4.5), Offset(13.5, 4.5)],
  [Offset(1.5, 1.5), Offset(4.5, 1.5), Offset(1.5, 4.5), Offset(4.5, 4.5)],
];

final List<Rect> _baseRects = [
  Rect.fromLTWH(0, 9, 6, 6),
  Rect.fromLTWH(9, 9, 6, 6),
  Rect.fromLTWH(9, 0, 6, 6),
  Rect.fromLTWH(0, 0, 6, 6),
];

class _BoardPainter extends CustomPainter {
  _BoardPainter({
    required this.players,
    required this.current,
    required this.movable,
  });

  final List<_LudoPlayer> players;
  final int current;
  final List<_Move> movable;

  static const int _cellCount = 15;

  @override
  void paint(Canvas canvas, Size size) {
    final cell = size.width / _cellCount;
    final board = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(cell * 0.5),
    );
    canvas.drawRRect(board, Paint()..color = const Color(0xFFFFF8EE));

    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2
      ..color = const Color(0xFFE8DCC8);
    canvas.drawRRect(board, border);

    // 四个基地
    for (var c = 0; c < 4; c++) {
      final rect = Rect.fromLTWH(
        _baseRects[c].left * cell,
        _baseRects[c].top * cell,
        _baseRects[c].width * cell,
        _baseRects[c].height * cell,
      );
      final base = RRect.fromRectAndRadius(
        rect.deflate(cell * 0.18),
        Radius.circular(cell * 0.6),
      );
      canvas.drawRRect(
        base,
        Paint()..color = _colors[c].withValues(alpha: 0.14),
      );
      canvas.drawRRect(
        base,
        border
          ..color = _colors[c].withValues(alpha: 0.5)
          ..strokeWidth = 1.4,
      );
      for (final slot in _baseSlots[c]) {
        canvas.drawCircle(
          Offset(slot.dx * cell, slot.dy * cell),
          cell * 0.34,
          Paint()..color = Colors.white.withValues(alpha: 0.75),
        );
        canvas.drawCircle(
          Offset(slot.dx * cell, slot.dy * cell),
          cell * 0.34,
          border
            ..color = _colors[c].withValues(alpha: 0.45)
            ..strokeWidth = 1,
        );
      }
    }

    // 外圈 52 格
    for (var i = 0; i < _track.length; i++) {
      final pos = _track[i];
      final rect = Rect.fromLTWH(
        pos.dx * cell + cell * 0.06,
        pos.dy * cell + cell * 0.06,
        cell * 0.88,
        cell * 0.88,
      );
      final rrect = RRect.fromRectAndRadius(rect, Radius.circular(cell * 0.18));
      Color fill = Colors.white;
      Color stroke = const Color(0xFFE8DCC8);
      final startColor = switch (i) {
        0 => _colors[0],
        13 => _colors[3],
        26 => _colors[2],
        39 => _colors[1],
        _ => null,
      };
      if (startColor != null) {
        fill = startColor.withValues(alpha: 0.22);
        stroke = startColor.withValues(alpha: 0.6);
      }
      canvas.drawRRect(rrect, Paint()..color = fill);
      canvas.drawRRect(
        rrect,
        border
          ..color = stroke
          ..strokeWidth = 0.8,
      );
    }

    // 终点跑道
    for (var c = 0; c < 4; c++) {
      for (final pos in _homeCells[c]) {
        final rect = Rect.fromLTWH(
          pos.dx * cell + cell * 0.06,
          pos.dy * cell + cell * 0.06,
          cell * 0.88,
          cell * 0.88,
        );
        final rrect = RRect.fromRectAndRadius(
          rect,
          Radius.circular(cell * 0.18),
        );
        canvas.drawRRect(
          rrect,
          Paint()..color = _colors[c].withValues(alpha: 0.3),
        );
        canvas.drawRRect(
          rrect,
          border
            ..color = _colors[c].withValues(alpha: 0.55)
            ..strokeWidth = 0.8,
        );
      }
    }

    // 中间终点
    final center = Offset(7.5 * cell, 7.5 * cell);
    final corners = [
      Offset(6 * cell, 6 * cell),
      Offset(9 * cell, 6 * cell),
      Offset(9 * cell, 9 * cell),
      Offset(6 * cell, 9 * cell),
    ];
    final centerColors = [_colors[2], _colors[1], _colors[0], _colors[3]];
    for (var i = 0; i < 4; i++) {
      final path = Path()
        ..moveTo(center.dx, center.dy)
        ..lineTo(corners[i].dx, corners[i].dy)
        ..lineTo(corners[(i + 1) % 4].dx, corners[(i + 1) % 4].dy)
        ..close();
      canvas.drawPath(
        path,
        Paint()..color = centerColors[i].withValues(alpha: 0.55),
      );
    }
    canvas.drawCircle(
      center,
      cell * 0.62,
      Paint()..color = Colors.white.withValues(alpha: 0.85),
    );
    canvas.drawCircle(
      center,
      cell * 0.62,
      border
        ..color = const Color(0xFFD9C8A8)
        ..strokeWidth = 1.2,
    );

    // 飞机
    for (var p = 0; p < players.length; p++) {
      final player = players[p];
      for (var i = 0; i < 4; i++) {
        final pos = player.planes[i];
        Offset base;
        if (pos == -1) {
          final slot = _baseSlots[player.color][i];
          base = Offset(slot.dx * cell, slot.dy * cell);
        } else if (pos >= 51) {
          final slot = _homeCells[player.color][pos - 51];
          base = Offset((slot.dx + 0.5) * cell, (slot.dy + 0.5) * cell);
        } else {
          final slot = _track[(39 * player.color + pos) % 52];
          base = Offset((slot.dx + 0.5) * cell, (slot.dy + 0.5) * cell);
        }
        final offset = Offset(
          ((i % 2) - 0.5) * cell * 0.2,
          ((i ~/ 2) - 0.5) * cell * 0.2,
        );
        final centerPos = base + offset;
        final color = _colors[player.color];
        final isMovable = p == current && movable.any((m) => m.plane == i);

        canvas.drawCircle(
          centerPos,
          cell * 0.3,
          Paint()
            ..color = Colors.black.withValues(alpha: 0.12)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
        );
        canvas.drawCircle(centerPos, cell * 0.29, Paint()..color = color);
        canvas.drawCircle(
          centerPos,
          cell * 0.29,
          border
            ..color = Colors.white
            ..strokeWidth = 1.6,
        );
        canvas.drawCircle(
          centerPos,
          cell * 0.1,
          Paint()..color = Colors.white.withValues(alpha: 0.9),
        );
        if (isMovable) {
          canvas.drawCircle(
            centerPos,
            cell * 0.38,
            border
              ..color = const Color(0xFFE7C46A)
              ..strokeWidth = 2.2,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BoardPainter oldDelegate) => true;
}

class _DiceFace extends StatelessWidget {
  const _DiceFace({required this.value, required this.rolling});

  final int value;
  final bool rolling;

  static const Map<int, List<int>> _pips = {
    1: [4],
    2: [0, 8],
    3: [0, 4, 8],
    4: [0, 2, 6, 8],
    5: [0, 2, 4, 6, 8],
    6: [0, 2, 3, 5, 6, 8],
  };

  @override
  Widget build(BuildContext context) {
    final size = 62.0;
    final active = _pips[value] ?? const <int>[];
    return Container(
      width: size,
      height: size,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: AppShadow.card,
        border: Border.all(
          color: rolling ? AppColors.pinkDeep : const Color(0xFFEBDCC4),
          width: rolling ? 2 : 1,
        ),
      ),
      child: Column(
        children: [
          for (var row = 0; row < 3; row++)
            Expanded(
              child: Row(
                children: [
                  for (var col = 0; col < 3; col++)
                    Expanded(
                      child: Center(
                        child: active.contains(row * 3 + col)
                            ? Container(
                                width: size * 0.13,
                                height: size * 0.13,
                                decoration: const BoxDecoration(
                                  color: AppColors.ink,
                                  shape: BoxShape.circle,
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
