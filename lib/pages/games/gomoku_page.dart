import 'dart:async';
import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 五子棋：你执黑先手，TA 执白。
class GomokuPage extends StatefulWidget {
  const GomokuPage({super.key, required this.opponent});

  final String opponent;

  @override
  State<GomokuPage> createState() => _GomokuPageState();
}

class _GomokuPageState extends State<GomokuPage> {
  static const int size = 15;
  static const int empty = 0;
  static const int black = 1;
  static const int white = 2;

  final Random _rnd = Random();

  late List<List<int>> _board;

  bool _myTurn = true;
  bool _over = false;
  bool _thinking = false;
  int _moves = 0;
  List<int>? _lastMove;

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
    setState(() {
      _board = List.generate(size, (_) => List<int>.filled(size, empty));
      _myTurn = true;
      _over = false;
      _thinking = false;
      _moves = 0;
      _lastMove = null;
    });
  }

  // ==================== 落子 ====================

  void _tapCell(int r, int c) {
    if (_over || !_myTurn || _thinking) return;
    if (r < 0 || r >= size || c < 0 || c >= size) return;
    if (_board[r][c] != empty) return;

    setState(() {
      _board[r][c] = black;
      _moves++;
      _lastMove = [r, c];
    });
    if (_isWin(r, c, black)) {
      _finish(true);
      return;
    }
    if (_moves >= size * size) {
      _finish(null);
      return;
    }
    setState(() => _myTurn = false);
    _aiMove();
  }

  Future<void> _aiMove() async {
    setState(() => _thinking = true);
    await Future.delayed(const Duration(milliseconds: 420));
    if (!mounted || _over) return;

    final move = _bestMove();
    if (move == null) {
      _finish(null);
      return;
    }
    final r = move[0];
    final c = move[1];
    setState(() {
      _board[r][c] = white;
      _moves++;
      _lastMove = [r, c];
      _thinking = false;
    });
    if (_isWin(r, c, white)) {
      _finish(false);
      return;
    }
    if (_moves >= size * size) {
      _finish(null);
      return;
    }
    setState(() => _myTurn = true);
  }

  bool _isWin(int r, int c, int who) {
    const dirs = [
      [0, 1],
      [1, 0],
      [1, 1],
      [1, -1],
    ];
    for (final d in dirs) {
      var count = 1;
      for (final sign in const [1, -1]) {
        var rr = r + d[0] * sign;
        var cc = c + d[1] * sign;
        while (rr >= 0 &&
            rr < size &&
            cc >= 0 &&
            cc < size &&
            _board[rr][cc] == who) {
          count++;
          rr += d[0] * sign;
          cc += d[1] * sign;
        }
      }
      if (count >= 5) return true;
    }
    return false;
  }

  // ==================== 简单 AI ====================

  List<int>? _bestMove() {
    List<int>? best;
    var bestScore = -1;
    for (var r = 0; r < size; r++) {
      for (var c = 0; c < size; c++) {
        if (_board[r][c] != empty) continue;
        if (!_hasNeighbor(r, c)) continue;
        final attack = _scorePoint(r, c, white);
        final defend = _scorePoint(r, c, black);
        final score = attack + defend * 9 ~/ 10 + _rnd.nextInt(4);
        if (score > bestScore) {
          bestScore = score;
          best = [r, c];
        }
      }
    }
    if (best == null) {
      for (var r = 0; r < size; r++) {
        for (var c = 0; c < size; c++) {
          if (_board[r][c] == empty) return [r, c];
        }
      }
    }
    return best;
  }

  bool _hasNeighbor(int r, int c) {
    for (var dr = -2; dr <= 2; dr++) {
      for (var dc = -2; dc <= 2; dc++) {
        final rr = r + dr;
        final cc = c + dc;
        if (rr < 0 || rr >= size || cc < 0 || cc >= size) continue;
        if (_board[rr][cc] != empty) return true;
      }
    }
    return false;
  }

  /// 假设在 (r,c) 落 who 的子，这条点位的进攻价值
  int _scorePoint(int r, int c, int who) {
    const dirs = [
      [0, 1],
      [1, 0],
      [1, 1],
      [1, -1],
    ];
    var total = 0;
    for (final d in dirs) {
      var count = 1;
      var openEnds = 0;
      for (final sign in const [1, -1]) {
        var rr = r + d[0] * sign;
        var cc = c + d[1] * sign;
        while (rr >= 0 &&
            rr < size &&
            cc >= 0 &&
            cc < size &&
            _board[rr][cc] == who) {
          count++;
          rr += d[0] * sign;
          cc += d[1] * sign;
        }
        if (rr >= 0 && rr < size && cc >= 0 && cc < size) {
          if (_board[rr][cc] == empty) openEnds++;
        }
      }
      if (count >= 5) {
        total += 10000000;
      } else if (count == 4 && openEnds == 2) {
        total += 1000000;
      } else if (count == 4 && openEnds == 1) {
        total += 120000;
      } else if (count == 3 && openEnds == 2) {
        total += 12000;
      } else if (count == 3 && openEnds == 1) {
        total += 1200;
      } else if (count == 2 && openEnds == 2) {
        total += 600;
      } else if (count == 2 && openEnds == 1) {
        total += 80;
      } else if (count == 1 && openEnds == 2) {
        total += 12;
      } else {
        total += 1;
      }
    }
    return total;
  }

  // ==================== 结算 ====================

  void _finish(bool? win, {bool resigned = false}) {
    if (_over) return;
    setState(() {
      _over = true;
      _thinking = false;
    });
    if (win != null) {
      GameService.instance.recordResult(GameService.gameGomoku, win);
    }
    GameService.instance.onGameFinished(
      game: GameService.gameGomoku,
      opponents: [widget.opponent],
      win: win == true,
      tie: win == null,
      detail: resigned
          ? '你认输了'
          : win == null
          ? '棋盘下满'
          : '共 $_moves 手',
    );
    showGameResultDialog(
      context,
      title: win == null ? '平局' : (win ? '你赢了' : '你输了'),
      content: win == true
          ? '${widget.opponent}：这局算你厉害，再来。'
          : resigned
          ? '${widget.opponent}：这就不下了？那我记这一分。'
          : win == false
          ? '${widget.opponent}：五子连珠，我又赢一局。'
          : '${widget.opponent}：棋盘都满了，谁也没赢。',
      onRestart: _reset,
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
        title: const Text(
          '五子棋',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          TextButton(
            onPressed: _over ? null : () => _finish(false, resigned: true),
            child: const Text(
              '认输',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
          ),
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
              subtitle: '你执黑先手 · 五子连珠获胜',
              trailing: Text(
                _over
                    ? '已结束'
                    : _thinking
                    ? 'TA 在想…'
                    : _myTurn
                    ? '轮到你'
                    : '等着',
                style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: AspectRatio(aspectRatio: 1, child: _boardWidget()),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: const [
                  _Legend(color: Colors.black87, label: '你'),
                  SizedBox(width: 18),
                  _Legend(color: Colors.white, label: 'TA', bordered: true),
                  SizedBox(width: 18),
                  Text(
                    '点击交叉点落子',
                    style: TextStyle(fontSize: 11, color: AppColors.inkSoft),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _boardWidget() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        return GestureDetector(
          onTapUp: (details) {
            final pad = width * 0.042;
            final step = (width - pad * 2) / (size - 1);
            final c = ((details.localPosition.dx - pad) / step).round();
            final r = ((details.localPosition.dy - pad) / step).round();
            _tapCell(r, c);
          },
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFFE9CD96),
              borderRadius: BorderRadius.circular(12),
              boxShadow: AppShadow.card,
            ),
            child: CustomPaint(
              painter: _BoardPainter(_board, _lastMove),
              size: Size(width, width),
            ),
          ),
        );
      },
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({
    required this.color,
    required this.label,
    this.bordered = false,
  });

  final Color color;
  final String label;
  final bool bordered;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 12,
          height: 12,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: bordered ? Border.all(color: Colors.black26) : null,
          ),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
        ),
      ],
    );
  }
}

class _BoardPainter extends CustomPainter {
  _BoardPainter(this.board, this.lastMove);

  final List<List<int>> board;
  final List<int>? lastMove;

  @override
  void paint(Canvas canvas, Size size) {
    final n = board.length;
    final pad = size.width * 0.042;
    final step = (size.width - pad * 2) / (n - 1);

    final line = Paint()
      ..color = const Color(0xFF8A6438)
      ..strokeWidth = 0.8;

    for (var i = 0; i < n; i++) {
      final p = pad + i * step;
      canvas.drawLine(Offset(pad, p), Offset(size.width - pad, p), line);
      canvas.drawLine(Offset(p, pad), Offset(p, size.height - pad), line);
    }

    // 星位
    final star = Paint()..color = const Color(0xFF8A6438);
    for (final r in const [3, 7, 11]) {
      for (final c in const [3, 7, 11]) {
        canvas.drawCircle(Offset(pad + c * step, pad + r * step), 2.2, star);
      }
    }

    for (var r = 0; r < n; r++) {
      for (var c = 0; c < n; c++) {
        final v = board[r][c];
        if (v == 0) continue;
        final center = Offset(pad + c * step, pad + r * step);
        final radius = step * 0.43;

        canvas.drawCircle(
          center + const Offset(0.8, 0.8),
          radius,
          Paint()..color = Colors.black.withValues(alpha: 0.18),
        );
        if (v == 1) {
          canvas.drawCircle(
            center,
            radius,
            Paint()
              ..shader = const RadialGradient(
                colors: [Color(0xFF4A4A4A), Color(0xFF111111)],
                center: Alignment(-0.3, -0.3),
              ).createShader(Rect.fromCircle(center: center, radius: radius)),
          );
        } else {
          canvas.drawCircle(
            center,
            radius,
            Paint()
              ..shader = const RadialGradient(
                colors: [Colors.white, Color(0xFFE2E2E2)],
                center: Alignment(-0.3, -0.3),
              ).createShader(Rect.fromCircle(center: center, radius: radius)),
          );
          canvas.drawCircle(
            center,
            radius,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 0.9
              ..color = Colors.black26,
          );
        }
      }
    }

    final last = lastMove;
    if (last != null) {
      final center = Offset(pad + last[1] * step, pad + last[0] * step);
      canvas.drawCircle(
        center,
        step * 0.12,
        Paint()..color = const Color(0xFFD9534F),
      );
    }
  }

  @override
  bool shouldRepaint(_BoardPainter oldDelegate) => true;
}
