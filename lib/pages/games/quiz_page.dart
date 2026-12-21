import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:alian_app_2_0/services/memory_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 默契问答：从 TA 的记忆里抽题，答对多少算你多了解 TA。
class QuizPage extends StatefulWidget {
  const QuizPage({super.key, required this.opponent});

  final String opponent;

  @override
  State<QuizPage> createState() => _QuizPageState();
}

class _QuizPageState extends State<QuizPage> {
  static const int total = 5;

  final Random _rnd = Random();

  List<_QuizQuestion> _questions = const [];
  int _index = 0;
  int _score = 0;
  String? _picked;
  bool _loading = true;
  bool _finished = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _load();
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  Future<void> _load() async {
    final config = characterConfigs[widget.opponent];
    var memories = <MemoryItem>[];
    if (config != null) {
      try {
        memories = await MemoryService.instance.load(config.dbCharId);
      } catch (e) {
        debugPrint('默契问答读取记忆失败: $e');
      }
    }
    final questions = _buildQuestions(memories, config);
    if (!mounted) return;
    setState(() {
      _questions = questions;
      _loading = false;
    });
  }

  // ==================== 出题 ====================

  List<_QuizQuestion> _buildQuestions(
    List<MemoryItem> items,
    CharacterConfig? config,
  ) {
    final questions = <_QuizQuestion>[];
    final usedText = <String>{};

    final usable = items
        // 跳过「和用户玩游戏」这类战绩记忆，不适合拿来当题目
        .where((m) => !(m.category == '事实' && m.subject.contains('游戏')))
        .where((m) => !m.value.contains('和用户玩'))
        .where((m) => m.value.trim().length >= 2)
        .where((m) => m.value.trim().length <= 22)
        .toList();

    final values = usable.map((m) => m.value.trim()).toSet().toList();
    const fallbackValues = [
      '喜欢安静地待着',
      '讨厌下雨天',
      '最近在赶一个项目',
      '养了一只猫',
      '喜欢吃辣',
      '每天早上跑步',
      '爱看老电影',
      '有点怕冷',
    ];

    for (final item in usable) {
      if (questions.length >= total) break;
      final answer = item.value.trim();
      final subject = item.subject.isNotEmpty ? item.subject : item.category;
      final text = '你还记得我的「$subject」吗？';
      if (usedText.contains(text)) continue;

      final others = <String>{
        ...values.where((v) => v != answer),
        ...fallbackValues.where((v) => v != answer),
      }.toList()..shuffle(_rnd);
      if (others.length < 3) continue;

      final options = <String>[answer, ...others.take(3)]..shuffle(_rnd);
      usedText.add(text);
      questions.add(
        _QuizQuestion(text: text, options: options, answer: answer),
      );
    }

    // 记忆不够就用「状态 / 名字 / 性别」补足，保证至少 5 题
    if (questions.length < total) {
      final status = getCharacterStatusText(widget.opponent);
      final statusPool = <String>{
        ...GameService.instance.allCharacters
            .map(getCharacterStatusText)
            .where((s) => s != status),
        '在睡觉',
        '在忙',
      }.toList()..shuffle(_rnd);
      questions.add(
        _QuizQuestion(
          text: '我现在在做什么？',
          options: <String>[status, ...statusPool.take(3)]..shuffle(_rnd),
          answer: status,
        ),
      );
    }

    if (questions.length < total) {
      final names = <String>{
        widget.opponent,
        ...GameService.instance.allCharacters.where(
          (n) => n != widget.opponent,
        ),
      }.toList()..shuffle(_rnd);
      questions.add(
        _QuizQuestion(
          text: '我叫什么名字？',
          options: names.take(4).toList()..shuffle(_rnd),
          answer: widget.opponent,
        ),
      );
    }

    if (questions.length < total) {
      final gender = config?.gender ?? '男生';
      final other = gender == '女生' ? '男生' : '女生';
      questions.add(
        _QuizQuestion(
          text: '我是男生还是女生？',
          options: <String>[gender, other, '保密', '都不是']..shuffle(_rnd),
          answer: gender,
        ),
      );
    }

    // 万一记忆很多，只取前 5 题，再打乱顺序
    final picked = questions.take(total).toList()..shuffle(_rnd);
    return picked;
  }

  // ==================== 答题 ====================

  void _pick(String option) {
    if (_picked != null || _finished) return;
    final right = option == _questions[_index].answer;
    setState(() {
      _picked = option;
      if (right) _score++;
    });
    Future.delayed(const Duration(milliseconds: 1200), () {
      if (!mounted) return;
      if (_index + 1 >= _questions.length) {
        _finish();
      } else {
        setState(() {
          _index++;
          _picked = null;
        });
      }
    });
  }

  void _finish() {
    if (_finished) return;
    _finished = true;
    final win = _score >= (_questions.length / 2).ceil();
    GameService.instance.recordResult(GameService.gameQuiz, win);
    GameService.instance.onGameFinished(
      game: GameService.gameQuiz,
      opponents: [widget.opponent],
      win: win,
      detail: '答对 $_score/${_questions.length} 道',
    );
    showGameResultDialog(
      context,
      title: win ? '你赢了' : '你输了',
      content:
          '${widget.opponent}：$_score/${_questions.length} 道\n'
          '${_comment(win)}',
      onRestart: _restart,
    );
  }

  String _comment(bool win) {
    if (win) {
      return ['看来你确实把我放心上了。', '记性不错，这次算你了解我。', '这些你都记得，我有点开心。'][_rnd.nextInt(
        3,
      )];
    }
    return ['我的事你记这么少，罚你陪我多聊会儿。', '下次认真点，别把我忘了。', '看来还得再熟悉熟悉。'][_rnd.nextInt(
      3,
    )];
  }

  void _restart() {
    setState(() {
      _score = 0;
      _index = 0;
      _picked = null;
      _finished = false;
      _loading = true;
    });
    _load();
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
          '默契问答',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Text(
                '$_score 分',
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.pinkDeep,
                ),
              ),
            ),
          ),
        ],
      ),
      body: _loading ? _loadingView() : _body(),
    );
  }

  Widget _loadingView() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(strokeWidth: 2),
          SizedBox(height: 12),
          Text(
            '翻记忆出题中…',
            style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _body() {
    final q = _questions[_index];
    return Column(
      children: [
        GameHeader(
          name: widget.opponent,
          subtitle: '从 TA 的记忆里出的题',
          trailing: Text(
            '${_index + 1}/${_questions.length}',
            style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: (_index + 1) / _questions.length,
              minHeight: 5,
              backgroundColor: AppColors.pinkSoft,
              valueColor: const AlwaysStoppedAnimation(AppColors.pinkDeep),
            ),
          ),
        ),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 24),
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  boxShadow: AppShadow.card,
                ),
                child: Text(
                  q.text,
                  style: const TextStyle(
                    fontSize: 17,
                    height: 1.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              for (final option in q.options) ...[
                _optionTile(option, q.answer),
                const SizedBox(height: 10),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _optionTile(String option, String answer) {
    final picked = _picked;
    final isAnswer = option == answer;
    final isPicked = picked == option;
    Color bg = AppColors.white;
    Color border = Colors.transparent;
    Color text = AppColors.ink;
    IconData? icon;

    if (picked != null) {
      if (isAnswer) {
        bg = const Color(0xFFE7F6EC);
        border = const Color(0xFF4C9E6E);
        text = const Color(0xFF2F7A50);
        icon = Icons.check_circle_rounded;
      } else if (isPicked) {
        bg = const Color(0xFFFDEDEE);
        border = const Color(0xFFD9737B);
        text = const Color(0xFFB04850);
        icon = Icons.cancel_rounded;
      }
    }

    return GestureDetector(
      onTap: () => _pick(option),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.md),
          border: Border.all(color: border, width: 1.4),
          boxShadow: AppShadow.card,
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                option,
                style: TextStyle(fontSize: 14.5, height: 1.4, color: text),
              ),
            ),
            if (icon != null) Icon(icon, size: 20, color: border),
          ],
        ),
      ),
    );
  }
}

class _QuizQuestion {
  const _QuizQuestion({
    required this.text,
    required this.options,
    required this.answer,
  });

  final String text;
  final List<String> options;
  final String answer;
}
