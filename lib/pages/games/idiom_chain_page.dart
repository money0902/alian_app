import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'game_common.dart';

/// 成语接龙：TA 先出，你接；接不上或超时就输。
class IdiomChainPage extends StatefulWidget {
  const IdiomChainPage({super.key, required this.opponent});

  final String opponent;

  @override
  State<IdiomChainPage> createState() => _IdiomChainPageState();
}

class _IdiomChainPageState extends State<IdiomChainPage> {
  static const int secondsPerTurn = 30;

  /// 本地兜底词库（模型不可用时用）
  static const List<String> _idioms = [
    '一心一意',
    '意气风发',
    '发扬光大',
    '大器晚成',
    '成千上万',
    '万紫千红',
    '红颜知己',
    '己所不欲',
    '欲罢不能',
    '能者多劳',
    '劳苦功高',
    '高瞻远瞩',
    '天马行空',
    '空前绝后',
    '后来居上',
    '上善若水',
    '水到渠成',
    '成人之美',
    '美不胜收',
    '收放自如',
    '如鱼得水',
    '水落石出',
    '出人头地',
    '地久天长',
    '长驱直入',
    '入木三分',
    '分秒必争',
    '争先恐后',
    '后生可畏',
    '心花怒放',
    '放虎归山',
    '山清水秀',
    '秀外慧中',
    '中流砥柱',
    '柱石之坚',
    '坚不可摧',
    '守株待兔',
    '兔死狐悲',
    '悲欢离合',
    '合情合理',
    '理所当然',
    '然荻读书',
    '画龙点睛',
    '睛目清澈',
    '守口如瓶',
    '瓶沉簪折',
    '折戟沉沙',
    '沙里淘金',
    '金玉良言',
    '言而有信',
    '信以为真',
    '真相大白',
    '白手起家',
    '家喻户晓',
    '晓以大义',
    '义无反顾',
    '顾全大局',
    '局促不安',
    '安之若素',
    '素不相识',
    '识时务者',
    '举世闻名',
    '名副其实',
    '实事求是',
    '是非曲直',
    '直言不讳',
    '讳莫如深',
    '深思熟虑',
    '虑无不周',
    '周而复始',
    '始料未及',
    '及时行乐',
    '乐在其中',
    '中规中矩',
    '矩步方行',
    '行云流水',
    '水乳交融',
    '融为一体',
    '体贴入微',
    '微不足道',
    '道听途说',
    '说长道短',
    '短兵相接',
    '接二连三',
    '三心二意',
    '意味深长',
    '长年累月',
    '月明星稀',
    '稀奇古怪',
    '怪力乱神',
    '神清气爽',
    '爽然若失',
    '失之交臂',
    '臂有四肘',
    '肘腋之患',
    '患得患失',
  ];

  final Random _rnd = Random();
  final TextEditingController _controller = TextEditingController();

  final List<_ChainItem> _chain = [];
  final Set<String> _used = {};

  String _required = '';
  int _count = 0;
  int _secondsLeft = secondsPerTurn;
  Timer? _timer;
  bool _myTurn = false;
  bool _thinking = false;
  bool _over = false;

  @override
  void initState() {
    super.initState();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _startGame();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    super.dispose();
  }

  // ==================== 开局 ====================

  void _startGame() {
    _timer?.cancel();
    final opener = _idioms[_rnd.nextInt(_idioms.length)];
    _chain
      ..clear()
      ..add(_ChainItem(widget.opponent, opener));
    _used
      ..clear()
      ..add(opener);
    setState(() {
      _required = opener.substring(opener.length - 1);
      _count = 0;
      _myTurn = true;
      _thinking = false;
      _over = false;
      _secondsLeft = secondsPerTurn;
      _controller.clear();
    });
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _secondsLeft = secondsPerTurn;
    _timer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      setState(() => _secondsLeft = max(0, _secondsLeft - 1));
      if (_secondsLeft <= 0) {
        timer.cancel();
        _timer = null;
        _lose('时间到了，没接上');
      }
    });
  }

  // ==================== 玩家接龙 ====================

  Future<void> _submit() async {
    if (_over || !_myTurn || _thinking) return;
    final text = _controller.text.replaceAll(RegExp(r'\s'), '');
    if (text.isEmpty) return;
    if (!RegExp(r'^[\u4e00-\u9fa5]{4}$').hasMatch(text)) {
      gameToast(context, '请输入四字成语');
      return;
    }
    if (!text.startsWith(_required)) {
      gameToast(context, '要用「$_required」开头');
      return;
    }
    if (_used.contains(text)) {
      gameToast(context, '这个已经接过了');
      return;
    }

    _timer?.cancel();
    _controller.clear();
    FocusScope.of(context).unfocus();

    setState(() {
      _used.add(text);
      _chain.insert(0, _ChainItem('我', text));
      _count++;
      _myTurn = false;
      _thinking = true;
    });

    final nextChar = text.substring(text.length - 1);
    final reply = await _askAi(nextChar);
    if (!mounted) return;

    if (reply == null) {
      setState(() => _thinking = false);
      _win(reason: '${widget.opponent} 接不上「$nextChar」开头的成语了');
      return;
    }

    setState(() {
      _used.add(reply);
      _chain.insert(0, _ChainItem(widget.opponent, reply));
      _required = reply.substring(reply.length - 1);
      _thinking = false;
      _myTurn = true;
    });
    _startTimer();
  }

  Future<String?> _askAi(String startChar) async {
    try {
      final body = json.encode({
        'model': model,
        'temperature': 0.9,
        'max_tokens': 20,
        'messages': [
          {'role': 'system', 'content': '你在玩成语接龙。只输出一个四字成语，不要解释、不要标点、不要引号。'},
          {
            'role': 'user',
            'content':
                '请给出一个以「$startChar」开头的四字成语。'
                '${_used.isEmpty ? '' : '不要用这些：${_used.take(12).join('、')}。'}',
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
          .timeout(const Duration(seconds: 12));

      if (res.statusCode >= 200 && res.statusCode < 300) {
        final data = json.decode(utf8.decode(res.bodyBytes));
        final content = data['choices']?[0]?['message']?['content'];
        if (content is String) {
          final cleaned = content.replaceAll(RegExp(r'[^\u4e00-\u9fa5]'), '');
          if (cleaned.length >= 4) {
            final candidate = cleaned.substring(0, 4);
            if (candidate.startsWith(startChar) && !_used.contains(candidate)) {
              return candidate;
            }
          }
        }
      }
    } catch (e) {
      debugPrint('成语接龙请求失败: $e');
    }

    final pool = _idioms
        .where((i) => i.startsWith(startChar) && !_used.contains(i))
        .toList();
    if (pool.isEmpty) return null;
    return pool[_rnd.nextInt(pool.length)];
  }

  // ==================== 结算 ====================

  void _win({required String reason}) {
    if (_over) return;
    setState(() => _over = true);
    GameService.instance.recordResult(GameService.gameIdiom, true);
    GameService.instance.onGameFinished(
      game: GameService.gameIdiom,
      opponents: [widget.opponent],
      win: true,
      detail: '接了 $_count 个',
    );
    showGameResultDialog(
      context,
      title: '你赢了',
      content: '$reason\n${widget.opponent}：这轮算你厉害。',
      onRestart: _startGame,
    );
  }

  void _lose(String reason) {
    if (_over) return;
    _timer?.cancel();
    setState(() {
      _over = true;
      _myTurn = false;
      _thinking = false;
    });
    GameService.instance.recordResult(GameService.gameIdiom, false);
    GameService.instance.onGameFinished(
      game: GameService.gameIdiom,
      opponents: [widget.opponent],
      win: false,
      detail: '只接了 $_count 个',
    );
    showGameResultDialog(
      context,
      title: '你输了',
      content: '$reason\n${widget.opponent}：下次接快点。',
      onRestart: _startGame,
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
          '成语接龙',
          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
        ),
        actions: [
          Center(
            child: Padding(
              padding: const EdgeInsets.only(right: 14),
              child: Row(
                children: [
                  const Icon(
                    Icons.timer_outlined,
                    size: 15,
                    color: AppColors.inkSoft,
                  ),
                  const SizedBox(width: 3),
                  Text(
                    '$_secondsLeft s',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _secondsLeft <= 8
                          ? const Color(0xFFD9534F)
                          : AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: Column(
          children: [
            GameHeader(
              name: widget.opponent,
              subtitle: _thinking
                  ? 'TA 在想下一个…'
                  : _myTurn
                  ? '轮到你了，接「$_required」'
                  : '等着 TA 出招',
              trailing: Text(
                '已接 $_count 个',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.pinkDeep,
                ),
              ),
            ),
            Expanded(
              child: ListView.builder(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                itemCount: _chain.length,
                itemBuilder: (context, index) => _bubble(_chain[index]),
              ),
            ),
            _inputArea(),
          ],
        ),
      ),
    );
  }

  Widget _bubble(_ChainItem item) {
    final mine = item.speaker == '我';
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          if (!mine) ...[
            GameAvatar(name: widget.opponent, size: 28),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: mine ? AppColors.pinkDeep : AppColors.white,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(14),
                  topRight: const Radius.circular(14),
                  bottomLeft: Radius.circular(mine ? 14 : 3),
                  bottomRight: Radius.circular(mine ? 3 : 14),
                ),
                boxShadow: AppShadow.card,
              ),
              child: Text(
                item.idiom,
                style: TextStyle(
                  fontSize: 16,
                  letterSpacing: 1.2,
                  fontWeight: FontWeight.w600,
                  color: mine ? Colors.white : AppColors.ink,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _inputArea() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                '要接：',
                style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 3,
                ),
                decoration: BoxDecoration(
                  color: AppColors.pinkSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _required,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.pinkDeep,
                  ),
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: _over ? null : () => _lose('你主动认输了'),
                child: const Text('认输'),
              ),
            ],
          ),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _submit(),
                  enabled: !_over && _myTurn && !_thinking,
                  decoration: InputDecoration(
                    hintText: _myTurn ? '输入四字成语' : '等 TA 接…',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: AppColors.inkSoft,
                    ),
                    filled: true,
                    fillColor: AppColors.cream,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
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
                height: 44,
                child: ElevatedButton(
                  onPressed: (_over || !_myTurn || _thinking) ? null : _submit,
                  child: const Text('接'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ChainItem {
  const _ChainItem(this.speaker, this.idiom);

  final String speaker;
  final String idiom;
}
