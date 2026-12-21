import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game_common.dart';

/// 猜数字·读心：TA 想一个 1~100 的数，7 次机会，只回「大了 / 小了」。
class NumberGuessPage extends StatefulWidget {
  const NumberGuessPage({super.key, required this.opponent});

  final String opponent;

  @override
  State<NumberGuessPage> createState() => _NumberGuessPageState();
}

class _NumberGuessPageState extends State<NumberGuessPage> {
  static const int maxTries = 7;

  final Random _rnd = Random();
  final TextEditingController _controller = TextEditingController();

  late int _target;
  final List<int> _history = [];
  int _tries = 0;
  String _feedback = '';
  bool _over = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _target = 1 + _rnd.nextInt(100);
  }

  @override
  void dispose() {
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _controller.dispose();
    super.dispose();
  }

  void _guess() {
    if (_over) return;
    final n = int.tryParse(_controller.text.trim());
    if (n == null || n < 1 || n > 100) {
      gameToast(context, '请输入 1~100 的整数');
      return;
    }
    if (_history.contains(n)) {
      gameToast(context, '这个数已经猜过了');
      return;
    }
    _controller.clear();
    FocusScope.of(context).unfocus();

    final win = n == _target;
    setState(() {
      _tries++;
      _history.insert(0, n);
      _over = win || _tries >= maxTries;
      if (win) {
        _feedback = '猜中了！';
      } else {
        final bigger = n < _target;
        _feedback =
            '${bigger ? '小了' : '大了'}。${_flavor(bigger)}'
            '还剩 ${maxTries - _tries} 次';
      }
    });

    if (win) {
      _finish(true);
    } else if (_tries >= maxTries) {
      _finish(false);
    }
  }

  String _flavor(bool bigger) {
    if (bigger) {
      return ['往大里想。', '再大一点。', '你还没读到我心里。'][_rnd.nextInt(3)];
    }
    return ['往小里想。', '太大了，收着点。', '方向反了哦。'][_rnd.nextInt(3)];
  }

  void _finish(bool win, {bool gaveUp = false}) {
    GameService.instance.recordResult(GameService.gameNumber, win);
    GameService.instance.onGameFinished(
      game: GameService.gameNumber,
      opponents: [widget.opponent],
      win: win,
      detail: win
          ? '第 $_tries 次猜中 $_target'
          : gaveUp
          ? '放弃了，答案是 $_target'
          : '答案是 $_target，没猜中',
    );
    showGameResultDialog(
      context,
      title: win ? '你猜中了' : '没猜中',
      content:
          '${widget.opponent} 想的是 $_target。\n'
          '${win ? '${widget.opponent}：这都被你读到了。' : '${widget.opponent}：差了那么一点。'}',
      onRestart: _restart,
    );
  }

  void _restart() {
    setState(() {
      _target = 1 + _rnd.nextInt(100);
      _history.clear();
      _tries = 0;
      _feedback = '';
      _over = false;
    });
  }

  /// 直接放弃，算输，把答案亮出来
  void _giveUp() {
    if (_over) return;
    setState(() => _over = true);
    _finish(false, gaveUp: true);
  }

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
          '猜数字 · 读心',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          Center(
            child: TextButton(
              onPressed: _over ? null : _giveUp,
              child: const Text(
                '放弃',
                style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
              ),
            ),
          ),
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Text(
                '${maxTries - _tries} 次机会',
                style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            GameHeader(name: widget.opponent, subtitle: 'TA 在心里想了一个 1~100 的数'),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                children: [
                  _mindCard(),
                  const SizedBox(height: 18),
                  _inputRow(),
                  const SizedBox(height: 14),
                  if (_feedback.isNotEmpty)
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: AppColors.white,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        boxShadow: AppShadow.card,
                      ),
                      child: Text(
                        _feedback,
                        style: const TextStyle(
                          fontSize: 14,
                          height: 1.5,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  if (_history.isNotEmpty) ...[
                    const SizedBox(height: 18),
                    const Text(
                      '猜过的数',
                      style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final n in _history)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: n == _target
                                  ? const Color(0xFFE7F6EC)
                                  : AppColors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: n == _target
                                    ? const Color(0xFF4C9E6E)
                                    : Colors.transparent,
                              ),
                            ),
                            child: Text(
                              '$n',
                              style: TextStyle(
                                fontSize: 13,
                                color: n == _target
                                    ? const Color(0xFF2F7A50)
                                    : AppColors.ink,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                      ],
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

  Widget _mindCard() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFF0F6), Color(0xFFFFE3EE)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        children: [
          const Icon(
            Icons.psychology_alt_rounded,
            size: 52,
            color: AppColors.pinkDeep,
          ),
          const SizedBox(height: 10),
          Text(
            '${widget.opponent} 正在读你的心',
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            '输入你猜的数，TA 只会告诉你大了还是小了',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _inputRow() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _controller,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _guess(),
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: '1 ~ 100',
              hintStyle: const TextStyle(
                fontSize: 15,
                color: AppColors.inkSoft,
              ),
              filled: true,
              fillColor: AppColors.white,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 14,
              ),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppRadius.md),
                borderSide: BorderSide.none,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          height: 50,
          child: ElevatedButton(
            onPressed: _over ? null : _guess,
            child: const Text('猜'),
          ),
        ),
      ],
    );
  }
}
