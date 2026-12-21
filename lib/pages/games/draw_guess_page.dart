import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:ui' as ui;

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

/// 你画我猜：你画，角色用多模态模型看图猜词（最多 3 次）。
class DrawGuessPage extends StatefulWidget {
  const DrawGuessPage({super.key, required this.opponent});

  final String opponent;

  @override
  State<DrawGuessPage> createState() => _DrawGuessPageState();
}

class _DrawGuessPageState extends State<DrawGuessPage> {
  static const int totalRounds = 3;

  static const List<String> _words = [
    '熊猫',
    '太阳',
    '雨伞',
    '蛋糕',
    '汽车',
    '眼镜',
    '苹果',
    '气球',
    '雪人',
    '吉他',
    '风筝',
    '仙人掌',
    '汉堡',
    '星星',
    '蜗牛',
    '灯泡',
    '剪刀',
    '皇冠',
    '蘑菇',
    '篮球',
    '帆船',
    '闹钟',
    '西瓜',
    '梯子',
  ];

  final GlobalKey _canvasKey = GlobalKey();
  final Random _rnd = Random();

  final List<_Stroke> _strokes = [];
  _Stroke? _current;

  Color _color = Colors.black;
  double _brush = 4;

  String _word = '';
  int _round = 1;
  int _myScore = 0;
  int _aiScore = 0;
  final List<String> _guesses = [];
  bool _thinking = false;
  bool _roundOver = false;
  bool _gameOver = false;
  bool _correct = false;

  @override
  void initState() {
    super.initState();
    // 画布按竖屏设计，锁竖屏避免旋转后笔迹错位
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _word = _pickWord();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  String _pickWord() {
    return _words[_rnd.nextInt(_words.length)];
  }

  // ==================== 画布 ====================

  void _startStroke(Offset p) {
    if (_roundOver) return;
    setState(() {
      _current = _Stroke(color: _color, width: _brush, points: [p]);
      _strokes.add(_current!);
    });
  }

  void _extendStroke(Offset p) {
    if (_current == null) return;
    setState(() => _current!.points.add(p));
  }

  void _endStroke() {
    _current = null;
  }

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() => _strokes.removeLast());
  }

  void _clear() {
    if (_strokes.isEmpty) return;
    setState(_strokes.clear);
  }

  // ==================== 猜词 ====================

  Future<String?> _captureImage() async {
    try {
      final boundary =
          _canvasKey.currentContext?.findRenderObject()
              as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final image = await boundary.toImage(pixelRatio: 1.4);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (bytes == null) return null;
      return base64Encode(bytes.buffer.asUint8List());
    } catch (e) {
      debugPrint('画布截图失败: $e');
      return null;
    }
  }

  Future<String?> _askVision(String base64Image, List<String> previous) async {
    final history = previous.isEmpty
        ? ''
        : '你之前已经猜过：${previous.join('、')}，都不对。';
    final body = json.encode({
      'model': model,
      'temperature': 0.6,
      'max_tokens': 30,
      'messages': [
        {
          'role': 'system',
          'content':
              '你在玩你画我猜。用户画了一个常见的东西，请你猜。'
              '只输出一个词语（2~4 个字），不要解释、不要标点、不要句子。',
        },
        {
          'role': 'user',
          'content': [
            {'type': 'text', 'text': '这是用户的涂鸦，猜猜画的是什么。$history只回答一个词。'},
            {
              'type': 'image_url',
              'image_url': {'url': 'data:image/png;base64,$base64Image'},
            },
          ],
        },
      ],
    });

    final res = await http
        .post(
          Uri.parse(siliconflowChatUrl),
          headers: {
            'Authorization': 'Bearer $siliconflowApiKey',
            'Content-Type': 'application/json',
          },
          body: body,
        )
        .timeout(const Duration(seconds: 30));

    if (res.statusCode < 200 || res.statusCode >= 300) {
      debugPrint('看图猜词失败 ${res.statusCode}: ${res.body}');
      return null;
    }
    final data = json.decode(utf8.decode(res.bodyBytes));
    final content = data['choices']?[0]?['message']?['content'];
    if (content is! String) return null;
    return content
        .replaceAll(RegExp(r'[。！？，、\s"]'), '')
        .replaceAll(RegExp(r'^(答案|猜|是)'), '');
  }

  bool _isRight(String guess) {
    final g = guess.trim();
    if (g.isEmpty) return false;
    if (g == _word) return true;
    if (g.contains(_word)) return true;
    // 「猫」猜「熊猫」这种只差一个字的也算，但单字不认
    if (_word.contains(g) && g.length >= 2) return true;
    return false;
  }

  Future<void> _submitDrawing() async {
    if (_thinking || _roundOver) return;
    if (_strokes.isEmpty) {
      _toast('还没画呢');
      return;
    }
    setState(() {
      _thinking = true;
      _guesses.clear();
    });

    final image = await _captureImage();
    if (image == null) {
      setState(() => _thinking = false);
      _toast('画布读取失败，再试一次');
      return;
    }

    for (var attempt = 0; attempt < 3; attempt++) {
      String? guess;
      try {
        guess = await _askVision(image, List<String>.from(_guesses));
      } catch (e) {
        debugPrint('猜词请求失败: $e');
      }
      if (!mounted) return;
      if (guess == null || guess.isEmpty) {
        setState(() {
          _thinking = false;
          _roundOver = true;
          _correct = false;
        });
        _toast('TA 那边没看清，这局算 TA 没猜到');
        _afterRound();
        return;
      }
      setState(() => _guesses.add(guess!));
      if (_isRight(guess)) {
        setState(() {
          _thinking = false;
          _roundOver = true;
          _correct = true;
          _myScore++;
        });
        _afterRound();
        return;
      }
    }

    setState(() {
      _thinking = false;
      _roundOver = true;
      _correct = false;
      _aiScore++;
    });
    _afterRound();
  }

  void _giveUp() {
    if (_thinking || _roundOver) return;
    setState(() {
      _roundOver = true;
      _correct = false;
      _aiScore++;
    });
    _afterRound();
  }

  void _afterRound() {
    Future.delayed(const Duration(seconds: 2), () {
      if (!mounted) return;
      if (_round >= totalRounds) {
        _finishGame();
      } else {
        setState(() {
          _round++;
          _word = _pickWord();
          _strokes.clear();
          _guesses.clear();
          _roundOver = false;
          _correct = false;
        });
      }
    });
  }

  void _finishGame() {
    if (_gameOver) return;
    _gameOver = true;
    final win = _myScore > _aiScore;
    final tie = _myScore == _aiScore;
    if (!tie) {
      GameService.instance.recordResult(GameService.gameDraw, win);
    }
    // 只记下结果，等用户退出游戏、回到活动中心时才发消息 + 写记忆
    GameService.instance.onGameFinished(
      game: GameService.gameDraw,
      opponents: [widget.opponent],
      win: win,
      tie: tie,
      detail: '我 $_myScore : $_aiScore TA',
    );

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        title: Text(win ? '你赢了' : (_myScore == _aiScore ? '平局' : '你输了')),
        content: Text('我 $_myScore : $_aiScore ${widget.opponent}'),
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
              setState(() {
                _round = 1;
                _myScore = 0;
                _aiScore = 0;
                _strokes.clear();
                _guesses.clear();
                _roundOver = false;
                _correct = false;
                _gameOver = false;
                _word = _pickWord();
              });
            },
            child: const Text('再来一局'),
          ),
        ],
      ),
    );
  }

  void _toast(String text) {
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
          '你画我猜 · 第 $_round/$totalRounds 轮',
          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Text(
                '$_myScore : $_aiScore',
                style: const TextStyle(
                  fontSize: 14,
                  color: AppColors.pinkDeep,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          _header(),
          Expanded(child: _canvasArea()),
          _tools(),
          _footer(),
        ],
      ),
    );
  }

  Widget _header() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
      child: Row(
        children: [
          CircleAvatar(
            radius: 20,
            backgroundColor: AppColors.pinkSoft,
            child: ClipOval(
              child: Image.asset(
                AlianImage[widget.opponent] ?? 'assets/image/people.png',
                width: 40,
                height: 40,
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.person, color: AppColors.pinkDeep),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '画给 ${widget.opponent} 猜',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  '题目：$_word',
                  style: const TextStyle(
                    fontSize: 13,
                    color: AppColors.pinkDeep,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _canvasArea() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          RepaintBoundary(
            key: _canvasKey,
            child: GestureDetector(
              onPanStart: (d) => _startStroke(d.localPosition),
              onPanUpdate: (d) => _extendStroke(d.localPosition),
              onPanEnd: (_) => _endStroke(),
              child: Container(
                color: Colors.white,
                width: double.infinity,
                height: double.infinity,
                child: CustomPaint(painter: _StrokePainter(_strokes)),
              ),
            ),
          ),
          if (_roundOver)
            Container(
              color: Colors.white.withValues(alpha: 0.92),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _correct
                        ? Icons.celebration_rounded
                        : Icons.sentiment_neutral,
                    size: 42,
                    color: _correct ? AppColors.pinkDeep : AppColors.inkSoft,
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _correct ? '猜对了！' : '没猜到',
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '答案：$_word',
                    style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.inkSoft,
                    ),
                  ),
                  if (_guesses.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      '${widget.opponent} 猜的是：${_guesses.join('、')}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          if (_thinking)
            Container(
              color: Colors.white.withValues(alpha: 0.85),
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(strokeWidth: 2),
                  const SizedBox(height: 10),
                  Text(
                    '${widget.opponent} 正在看图…',
                    style: const TextStyle(
                      fontSize: 13,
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

  Widget _tools() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: Row(
        children: [
          for (final c in const [
            Colors.black,
            Color(0xFFD24B4B),
            Color(0xFF3B6FD4),
            Color(0xFF3C9E5E),
            Color(0xFFE0B450),
          ])
            GestureDetector(
              onTap: () => setState(() => _color = c),
              child: Container(
                margin: const EdgeInsets.only(right: 8),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: c,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: _color == c ? AppColors.pinkDeep : Colors.black12,
                    width: _color == c ? 3 : 1,
                  ),
                ),
              ),
            ),
          const Spacer(),
          IconButton(
            tooltip: '撤销',
            onPressed: _undo,
            icon: const Icon(Icons.undo_rounded, color: AppColors.inkSoft),
          ),
          IconButton(
            tooltip: '清空',
            onPressed: _clear,
            icon: const Icon(
              Icons.delete_outline_rounded,
              color: AppColors.inkSoft,
            ),
          ),
        ],
      ),
    );
  }

  Widget _footer() {
    if (_roundOver) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: SizedBox(
          height: 48,
          child: Center(
            child: Text(
              '准备下一轮…',
              style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
            ),
          ),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Row(
        children: [
          Expanded(
            child: OutlinedButton(
              onPressed: _thinking ? null : _giveUp,
              style: OutlinedButton.styleFrom(
                foregroundColor: AppColors.inkSoft,
                side: const BorderSide(color: AppColors.pinkLine),
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: const Text('放弃这轮'),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: ElevatedButton(
              onPressed: _thinking ? null : _submitDrawing,
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              child: const Text('画好了，让 TA 猜'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Stroke {
  _Stroke({required this.color, required this.width, required this.points});

  final Color color;
  final double width;
  final List<Offset> points;
}

class _StrokePainter extends CustomPainter {
  _StrokePainter(this.strokes);

  final List<_Stroke> strokes;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (stroke.points.length == 1) {
        canvas.drawCircle(stroke.points.first, stroke.width / 2, paint);
        continue;
      }
      final path = Path()
        ..moveTo(stroke.points.first.dx, stroke.points.first.dy);
      for (var i = 1; i < stroke.points.length; i++) {
        path.lineTo(stroke.points[i].dx, stroke.points[i].dy);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _StrokePainter oldDelegate) => true;
}
