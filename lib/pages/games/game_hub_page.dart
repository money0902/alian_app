import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'aeroplane_chess_page.dart';
import 'doudizhu_page.dart';
import 'draw_guess_page.dart';
import 'blackjack_page.dart';
import 'dice_bluff_page.dart';
import 'gomoku_page.dart';
import 'idiom_chain_page.dart';
import 'memory_flip_page.dart';
import 'number_guess_page.dart';
import 'quiz_page.dart';

/// 小游戏合集：斗地主 / 你画我猜 / 默契问答 / 五子棋 / 猜数字 /
/// 记忆翻牌 / 21 点 / 成语接龙 / 吹牛骰 / 飞行棋。
/// 邀请对象只在「在线」的角色里挑，离线会婉拒；偶尔角色也会主动约你。
/// 21 点、吹牛骰、飞行棋支持 2~4 人开桌。
class GameHubPage extends StatefulWidget {
  const GameHubPage({super.key});

  @override
  State<GameHubPage> createState() => _GameHubPageState();
}

class _GameHubPageState extends State<GameHubPage> {
  final Random _rnd = Random();

  static const List<String> _allGames = [
    GameService.gameDdz,
    GameService.gameDraw,
    GameService.gameQuiz,
    GameService.gameGomoku,
    GameService.gameNumber,
    GameService.gameFlip,
    GameService.gameBlackjack,
    GameService.gameIdiom,
    GameService.gameDice,
    GameService.gameAeroplane,
  ];

  Map<String, int> _ddzStat = {'win': 0, 'lose': 0};
  Map<String, int> _drawStat = {'win': 0, 'lose': 0};
  Map<String, int> _quizStat = {'win': 0, 'lose': 0};
  Map<String, int> _gomokuStat = {'win': 0, 'lose': 0};
  Map<String, int> _numberStat = {'win': 0, 'lose': 0};
  Map<String, int> _flipStat = {'win': 0, 'lose': 0};
  Map<String, int> _blackjackStat = {'win': 0, 'lose': 0};
  Map<String, int> _idiomStat = {'win': 0, 'lose': 0};
  Map<String, int> _diceStat = {'win': 0, 'lose': 0};
  Map<String, int> _aeroplaneStat = {'win': 0, 'lose': 0};

  @override
  void initState() {
    super.initState();
    // 合集页固定竖屏（斗地主退出时也会恢复，这里再兜一次底）
    SystemChrome.setPreferredOrientations(const [DeviceOrientation.portraitUp]);
    _loadStats();
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _maybeCharacterInvite(),
    );
  }

  Future<void> _loadStats() async {
    final service = GameService.instance;
    final ddz = await service.stats(GameService.gameDdz);
    final draw = await service.stats(GameService.gameDraw);
    final quiz = await service.stats(GameService.gameQuiz);
    final gomoku = await service.stats(GameService.gameGomoku);
    final number = await service.stats(GameService.gameNumber);
    final flip = await service.stats(GameService.gameFlip);
    final blackjack = await service.stats(GameService.gameBlackjack);
    final idiom = await service.stats(GameService.gameIdiom);
    final dice = await service.stats(GameService.gameDice);
    final aeroplane = await service.stats(GameService.gameAeroplane);
    if (!mounted) return;
    setState(() {
      _ddzStat = ddz;
      _drawStat = draw;
      _quizStat = quiz;
      _gomokuStat = gomoku;
      _numberStat = number;
      _flipStat = flip;
      _blackjackStat = blackjack;
      _idiomStat = idiom;
      _diceStat = dice;
      _aeroplaneStat = aeroplane;
    });
  }

  Future<void> _maybeCharacterInvite() async {
    final name = await GameService.instance.maybeInvite();
    if (name == null || !mounted) return;
    final online = GameService.instance.onlineCharacters;
    var game = _allGames[_rnd.nextInt(_allGames.length)];
    if (game == GameService.gameDdz && online.length < 3) {
      game = GameService.gameDraw;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        title: Text(name),
        content: Text(
          GameService.instance.inviteLine(name, game),
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('下次吧'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('好啊'),
          ),
        ],
      ),
    );
    if (accepted != true || !mounted) return;
    _launchWith(game, name);
  }

  /// 角色主动邀约时按游戏决定人数
  void _launchWith(String game, String name) {
    if (game != GameService.gameDdz) {
      // 多人游戏被主动邀约时，先开两人桌，想加人可以自己开桌
      _openGame(game, [name]);
      return;
    }
    final others = GameService.instance.onlineCharacters
        .where((n) => n != name)
        .toList();
    if (others.isEmpty) {
      // 凑不齐三个人就改成你画我猜
      _openGame(GameService.gameDraw, [name]);
      return;
    }
    _openGame(game, [name, others[_rnd.nextInt(others.length)]]);
  }

  void _openGame(
    String game,
    List<String> names, {
    bool diceElimination = false,
  }) {
    if (names.isEmpty) return;
    final Widget page;
    switch (game) {
      case GameService.gameDdz:
        page = DoudizhuPage(opponents: names);
      case GameService.gameDraw:
        page = DrawGuessPage(opponent: names.first);
      case GameService.gameQuiz:
        page = QuizPage(opponent: names.first);
      case GameService.gameGomoku:
        page = GomokuPage(opponent: names.first);
      case GameService.gameNumber:
        page = NumberGuessPage(opponent: names.first);
      case GameService.gameFlip:
        page = MemoryFlipPage(opponent: names.first);
      case GameService.gameBlackjack:
        page = BlackjackPage(opponents: names);
      case GameService.gameIdiom:
        page = IdiomChainPage(opponent: names.first);
      case GameService.gameDice:
        page = DiceBluffPage(opponents: names, elimination: diceElimination);
      case GameService.gameAeroplane:
        page = AeroplaneChessPage(opponents: names);
      default:
        return;
    }
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => page),
    ).then((_) => _loadStats());
  }

  // ==================== 邀请流程 ====================

  Future<void> _inviteFor(String game) async {
    final need = game == GameService.gameDdz ? 2 : 1;
    final picked = <String>[];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final names = GameService.instance.allCharacters;
            return Container(
              padding: EdgeInsets.only(
                top: 16,
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 16,
              ),
              decoration: const BoxDecoration(
                color: AppColors.cream,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '邀请谁来玩$game',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '已选 ${picked.length}/$need',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(width: 4),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        behavior: HitTestBehavior.opaque,
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    '在线的角色会应约，没看手机的会婉拒你。',
                    style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 10),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: names.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final name = names[index];
                        final online = GameService.instance.isOnline(name);
                        final selected = picked.contains(name);
                        final status = getCharacterStatusText(name);
                        return GestureDetector(
                          onTap: () {
                            if (!online) {
                              _showDecline(name, game);
                              return;
                            }
                            setSheetState(() {
                              if (selected) {
                                picked.remove(name);
                              } else {
                                if (picked.length >= need) {
                                  picked.removeAt(0);
                                }
                                picked.add(name);
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? AppColors.pinkSoft
                                  : AppColors.white,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(
                                color: selected
                                    ? AppColors.pinkDeep
                                    : Colors.transparent,
                              ),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 20,
                                  backgroundColor: AppColors.pinkSoft,
                                  child: ClipOval(
                                    child: Image.asset(
                                      AlianImage[name] ??
                                          'assets/image/people.png',
                                      width: 40,
                                      height: 40,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Icon(
                                        Icons.person,
                                        color: AppColors.pinkDeep,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: AppColors.ink,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        status,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: online
                                              ? const Color(0xFF4C9E6E)
                                              : AppColors.inkSoft,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (selected)
                                  const Icon(
                                    Icons.check_circle,
                                    color: AppColors.pinkDeep,
                                  )
                                else if (!online)
                                  const Text(
                                    '不在',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.inkSoft,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: picked.length < need
                          ? null
                          : () {
                              Navigator.pop(context);
                              _confirmStart(game, List<String>.from(picked));
                            },
                      child: Text(
                        picked.length < need
                            ? '还差 ${need - picked.length} 人'
                            : '开始',
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// 多人游戏开桌：先选人数和玩法，再挑在线角色
  Future<void> _openTableSetup(String game) async {
    final online = GameService.instance.onlineCharacters;
    if (online.isEmpty) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.md),
          ),
          title: Text('暂时开不了$game'),
          content: const Text(
            '现在没有在线的角色，等他们上线了再来开一桌吧。',
            style: TextStyle(height: 1.6),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('好吧'),
            ),
          ],
        ),
      );
      return;
    }

    var players = 2;
    var elimination = false;
    final picked = <String>[];

    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            final names = GameService.instance.allCharacters;
            final need = players - 1;
            // 固定高度 + Expanded 列表：避免内容溢出把「开始」按钮挤出可点击区域
            return Container(
              height: MediaQuery.of(context).size.height * 0.82,
              padding: EdgeInsets.only(
                top: 16,
                left: 16,
                right: 16,
                bottom: MediaQuery.of(context).padding.bottom + 16,
              ),
              decoration: const BoxDecoration(
                color: AppColors.cream,
                borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '开一桌$game',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        '已选 ${picked.length}/$need',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                      const SizedBox(width: 4),
                      GestureDetector(
                        onTap: () => Navigator.pop(context),
                        behavior: HitTestBehavior.opaque,
                        child: const Padding(
                          padding: EdgeInsets.all(4),
                          child: Icon(
                            Icons.close_rounded,
                            size: 20,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    '几个人玩',
                    style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final p in const [2, 3, 4])
                        ChoiceChip(
                          label: Text('$p 人'),
                          selected: players == p,
                          onSelected: p - 1 > online.length
                              ? null
                              : (_) {
                                  setSheetState(() {
                                    players = p;
                                    while (picked.length > players - 1) {
                                      picked.removeLast();
                                    }
                                  });
                                },
                        ),
                    ],
                  ),
                  if (game == GameService.gameDice) ...[
                    const SizedBox(height: 10),
                    const Text(
                      '玩法',
                      style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('单局定胜负'),
                          selected: !elimination,
                          onSelected: (_) =>
                              setSheetState(() => elimination = false),
                        ),
                        ChoiceChip(
                          label: const Text('淘汰赛'),
                          selected: elimination,
                          onSelected: (_) =>
                              setSheetState(() => elimination = true),
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 10),
                  const Text(
                    '邀请谁（只有在线的会应约）',
                    style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
                  ),
                  const SizedBox(height: 6),
                  Expanded(
                    child: ListView.separated(
                      itemCount: names.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final name = names[index];
                        final isOnline = GameService.instance.isOnline(name);
                        final selected = picked.contains(name);
                        final status = getCharacterStatusText(name);
                        return GestureDetector(
                          onTap: () {
                            if (!isOnline) {
                              _showDecline(name, game);
                              return;
                            }
                            setSheetState(() {
                              if (selected) {
                                picked.remove(name);
                              } else {
                                if (picked.length >= need) {
                                  picked.removeAt(0);
                                }
                                picked.add(name);
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: selected
                                  ? AppColors.pinkSoft
                                  : AppColors.white,
                              borderRadius: BorderRadius.circular(AppRadius.md),
                              border: Border.all(
                                color: selected
                                    ? AppColors.pinkDeep
                                    : Colors.transparent,
                              ),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 18,
                                  backgroundColor: AppColors.pinkSoft,
                                  child: ClipOval(
                                    child: Image.asset(
                                      AlianImage[name] ??
                                          'assets/image/people.png',
                                      width: 36,
                                      height: 36,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Icon(
                                        Icons.person,
                                        color: AppColors.pinkDeep,
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        name,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: AppColors.ink,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      Text(
                                        status,
                                        style: TextStyle(
                                          fontSize: 12,
                                          color: isOnline
                                              ? const Color(0xFF4C9E6E)
                                              : AppColors.inkSoft,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (selected)
                                  const Icon(
                                    Icons.check_circle,
                                    color: AppColors.pinkDeep,
                                  )
                                else if (!isOnline)
                                  const Text(
                                    '不在',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: AppColors.inkSoft,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton(
                      onPressed: picked.length < need
                          ? null
                          : () {
                              Navigator.pop(context);
                              _confirmStart(
                                game,
                                List<String>.from(picked),
                                diceElimination: elimination,
                              );
                            },
                      child: Text(
                        picked.length < need
                            ? '还差 ${need - picked.length} 人'
                            : '开始 · $players 人局',
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showDecline(String name, String game) async {
    await showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        title: Text(name),
        content: Text(
          '${getCharacterStatusText(name)}，${GameService.instance.declineLine(name)}',
          style: const TextStyle(height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('好吧'),
          ),
        ],
      ),
    );
  }

  void _confirmStart(
    String game,
    List<String> names, {
    bool diceElimination = false,
  }) {
    for (final name in names) {
      final ok = GameService.instance.isOnline(name);
      if (!ok) {
        _showDecline(name, game);
        return;
      }
    }
    _openGame(game, names, diceElimination: diceElimination);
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
          '与你同游',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _gameCard(
            title: '斗地主',
            subtitle: '三人局 · 你和两个角色',
            desc: '横屏/竖屏可切换 · 叫分、炸弹翻倍、春天',
            image: 'assets/image/icon3.png',
            color: const Color(0xFF3C9E5E),
            stat: _ddzStat,
            onTap: () => _inviteFor(GameService.gameDdz),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '你画我猜',
            subtitle: '你画，TA 看图猜',
            desc: '竖屏 · 画布涂鸦 · 三轮定胜负',
            image: 'assets/image/icon1.png',
            color: AppColors.pinkDeep,
            stat: _drawStat,
            onTap: () => _inviteFor(GameService.gameDraw),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '默契问答',
            subtitle: '从 TA 的记忆里出题',
            desc: '竖屏 · 从 TA 的记忆出题 · 答对一半算赢',
            icon: Icons.favorite_rounded,
            color: const Color(0xFFB07CC6),
            stat: _quizStat,
            onTap: () => _inviteFor(GameService.gameQuiz),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '五子棋',
            subtitle: '你执黑，TA 执白',
            desc: '竖屏 · 15×15 · 五子连珠获胜',
            icon: Icons.grid_on_rounded,
            color: const Color(0xFF8A6A45),
            stat: _gomokuStat,
            onTap: () => _inviteFor(GameService.gameGomoku),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '猜数字 · 读心',
            subtitle: 'TA 想，你来猜',
            desc: '竖屏 · 1~100 · 7 次机会',
            icon: Icons.psychology_alt_rounded,
            color: const Color(0xFF4C89B8),
            stat: _numberStat,
            onTap: () => _inviteFor(GameService.gameNumber),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '记忆翻牌',
            subtitle: '和 TA 比记性',
            desc: '竖屏 · 4×4 配对 · 配对多的赢',
            icon: Icons.style_rounded,
            color: const Color(0xFFD98A5B),
            stat: _flipStat,
            onTap: () => _inviteFor(GameService.gameFlip),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '21 点',
            subtitle: '2~4 人同桌 · 同一个庄家',
            desc: '竖屏 · 三局 · 每人起始 100 筹码',
            icon: Icons.casino_rounded,
            color: const Color(0xFF2F7A50),
            stat: _blackjackStat,
            onTap: () => _openTableSetup(GameService.gameBlackjack),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '成语接龙',
            subtitle: '接不上就输',
            desc: '竖屏 · 30 秒一回合 · 越接越长',
            icon: Icons.menu_book_rounded,
            color: const Color(0xFF9E6B3C),
            stat: _idiomStat,
            onTap: () => _inviteFor(GameService.gameIdiom),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '吹牛骰',
            subtitle: '2~4 人 · 各 5 颗骰子，不信就开',
            desc: '竖屏 · 单局 / 淘汰赛 · 开盅定输赢',
            icon: Icons.grain_rounded,
            color: const Color(0xFFB54A5A),
            stat: _diceStat,
            onTap: () => _openTableSetup(GameService.gameDice),
          ),
          const SizedBox(height: 12),
          _gameCard(
            title: '飞行棋',
            subtitle: '2~4 人 · 经典 4 架飞机',
            desc: '竖屏 · 掷 6 起飞 · 撞子回基地 · 先到终点',
            icon: Icons.flight_takeoff_rounded,
            color: const Color(0xFF5B6FB5),
            stat: _aeroplaneStat,
            onTap: () => _openTableSetup(GameService.gameAeroplane),
          ),
          const SizedBox(height: 18),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.circular(AppRadius.md),
              boxShadow: AppShadow.card,
            ),
            child: const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '怎么玩',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.ink,
                  ),
                ),
                SizedBox(height: 8),
                Text(
                  '· 只能邀请在线的角色，没看手机的会婉拒，晚点再试\n'
                  '· 21 点 / 吹牛骰 / 飞行棋可以先选 2~4 人，再挑在线角色同桌\n'
                  '· 角色也会偶尔主动约你，记得在活动中心看看\n'
                  '· 玩完退出、回到活动中心时，TA 才会对刚才的对局做个小结，\n'
                  '   那句总结也会记进 TA 的记忆里',
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.7,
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

  Widget _gameCard({
    required String title,
    required String subtitle,
    required String desc,
    String? image,
    IconData? icon,
    required Color color,
    required Map<String, int> stat,
    required VoidCallback onTap,
  }) {
    final win = stat['win'] ?? 0;
    final lose = stat['lose'] ?? 0;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
          boxShadow: AppShadow.card,
        ),
        child: Row(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(16),
              ),
              clipBehavior: Clip.antiAlias,
              child: icon != null
                  ? Icon(icon, color: color, size: 32)
                  : Image.asset(
                      image ?? '',
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Icon(
                        Icons.sports_esports_rounded,
                        color: color,
                        size: 30,
                      ),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: AppColors.ink,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 12,
                      color: AppColors.inkSoft,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    desc,
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSoft,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    win + lose == 0 ? '还没打过' : '$win 胜 $lose 负',
                    style: TextStyle(
                      fontSize: 12,
                      color: win >= lose && win > 0 ? color : AppColors.inkSoft,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded, color: AppColors.inkSoft),
          ],
        ),
      ),
    );
  }
}
