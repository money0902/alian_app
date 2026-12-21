import 'package:flutter/material.dart';
import '../config/story_config.dart';
import 'story_service.dart';

class StoryViewerPage extends StatefulWidget {
  final StoryChapter chapter;
  const StoryViewerPage({super.key, required this.chapter});

  @override
  State<StoryViewerPage> createState() => _StoryViewerPageState();
}

class _StoryViewerPageState extends State<StoryViewerPage> {
  int _index = 0;
  bool _completed = false;

  StoryLine get _line => widget.chapter.lines[_index];
  bool get _isNarration => _line.speaker == null;
  bool get _isLastPage => _index == widget.chapter.lines.length - 1;

  /// 当前生效的背景：从这一句往前找最近一次 bg 切换；没有就用章节默认
  String get _bg {
    for (int i = _index; i >= 0; i--) {
      final b = widget.chapter.lines[i].background;
      if (b != null && b.isNotEmpty) return b;
    }
    return widget.chapter.background;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      // 整屏一个手势：点任意位置前进（回顾/退出按钮在最上层，点击优先）
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _next,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // ---- 全屏背景（支持每句切换）----
            Image.asset(
              _bg,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) =>
                  Container(color: const Color(0xFFFCE4EC)),
            ),
            Container(color: Colors.black.withOpacity(0.08)),

            // ---- 人物立绘（只有台词页才显示；小熳不显示中间立绘）----
            // 立绘 ≈ 屏幕 90% 高，只比背景小 10%；略向上偏移避免压住对话框
            if (!_isNarration && _line.speaker != '小熳')
              Align(
                alignment: const Alignment(0, -0.12),
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 350),
                  child: _CharacterFigure(
                    key: ValueKey('$_index-${_line.speaker}'),
                    line: _line,
                  ),
                ),
              ),

            // ---- 底部文字区 ----
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 300),
                child: _isNarration
                    ? _NarrationBox(
                        key: ValueKey('narr-$_index'),
                        text: _line.text,
                      )
                    : _DialogueBox(
                        key: ValueKey('dlg-$_index'),
                        speaker: _line.speaker!,
                        text: _line.text,
                      ),
              ),
            ),

            // ---- 顶部信息栏（放最上层，按钮不被手势抢）----
            Positioned(
              top: MediaQuery.of(context).padding.top,
              left: 0,
              right: 0,
              child: _TopBar(
                chapter: widget.chapter,
                index: _index,
                total: widget.chapter.lines.length,
                onClose: _showCloseDialog,
                onReview: _showReview,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---- 翻页（仅前进）----
  void _next() {
    if (_isLastPage) {
      _finish();
      return;
    }
    setState(() => _index++);
  }

  // ---- × 退出确认 ----
  void _showCloseDialog() {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('退出剧情？'),
        content: const Text('退出后不保存进度，\n需要重新阅读该章节。'),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context, false);
            },
            child: const Text('退出', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
  }

  // ---- 回顾弹窗 ----
  void _showReview() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: '回顾',
      barrierColor: Colors.black.withOpacity(0.5),
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (_, __, ___) =>
          _ReviewOverlay(lines: widget.chapter.lines.sublist(0, _index + 1)),
    );
  }

  // ---- 通关 ----
  Future<void> _finish() async {
    if (_completed) {
      Navigator.pop(context, true);
      return;
    }
    _completed = true;
    await completeChapter(widget.chapter);
    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (_) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: const Text('完成', textAlign: TextAlign.center),
        content: Text(
          '${widget.chapter.title}\n${widget.chapter.sceneNote.isNotEmpty ? '节点：${widget.chapter.sceneNote}' : ''}',
          textAlign: TextAlign.center,
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(context);
              Navigator.pop(context, true);
            },
            child: const Text('确定'),
          ),
        ],
      ),
    );
  }
}

// ==================== 顶部栏 ====================

class _TopBar extends StatelessWidget {
  final StoryChapter chapter;
  final int index;
  final int total;
  final VoidCallback onClose;
  final VoidCallback onReview;

  const _TopBar({
    required this.chapter,
    required this.index,
    required this.total,
    required this.onClose,
    required this.onReview,
  });

  @override
  Widget build(BuildContext context) {
    final ratio = (index + 1) / total;
    return Container(
      padding: EdgeInsets.only(
        top: MediaQuery.of(context).padding.top + 6,
        left: 4,
        right: 4,
        bottom: 10,
      ),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black54, Colors.transparent],
        ),
      ),
      child: Column(
        children: [
          Row(
            children: [
              // × 退出
              IconButton(
                icon: const Icon(Icons.close, color: Colors.white, size: 26),
                onPressed: onClose,
              ),
              // 标题
              Expanded(
                child: Text(
                  chapter.title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
              // 回顾
              IconButton(
                icon: const Icon(Icons.replay, color: Colors.white, size: 22),
                onPressed: onReview,
              ),
            ],
          ),
          const SizedBox(height: 4),
          // 进度条
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '${index + 1}/$total',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.8),
                        fontSize: 12,
                      ),
                    ),
                    Text(
                      '${(ratio * 100).round()}%',
                      style: TextStyle(
                        color: Colors.white.withOpacity(0.8),
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: LinearProgressIndicator(
                    value: ratio,
                    backgroundColor: Colors.white.withOpacity(0.3),
                    valueColor: const AlwaysStoppedAnimation<Color>(
                      Color(0xFFFF5B81),
                    ),
                    minHeight: 3,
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

// ==================== 回顾弹窗 ====================

class _ReviewOverlay extends StatelessWidget {
  final List<StoryLine> lines;
  const _ReviewOverlay({required this.lines});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.pop(context),
      child: Material(
        color: Colors.transparent,
        child: Column(
          children: [
            const Spacer(flex: 2),
            Expanded(
              flex: 7,
              child: GestureDetector(
                onTap: () {}, // 点击内容区不关闭
                child: Container(
                  width: double.infinity,
                  margin: const EdgeInsets.symmetric(horizontal: 20),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 16,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.96),
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.18),
                        blurRadius: 16,
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '回顾',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Divider(),
                      Expanded(
                        child: ListView.separated(
                          padding: const EdgeInsets.only(top: 6, bottom: 20),
                          itemCount: lines.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 14),
                          itemBuilder: (_, i) {
                            final l = lines[i];
                            if (l.speaker == null) {
                              return Text(
                                l.text,
                                style: TextStyle(
                                  fontSize: 15,
                                  color: Colors.grey.shade700,
                                  height: 1.6,
                                  fontStyle: FontStyle.italic,
                                ),
                              );
                            }
                            return RichText(
                              text: TextSpan(
                                style: const TextStyle(
                                  fontSize: 15,
                                  color: Colors.black87,
                                  height: 1.6,
                                ),
                                children: [
                                  TextSpan(
                                    text: '${l.speaker}：',
                                    style: const TextStyle(
                                      color: Color(0xFFFF5B81),
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  TextSpan(text: l.text),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const Spacer(flex: 2),
          ],
        ),
      ),
    );
  }
}

// ==================== 人物立绘 ====================

class _CharacterFigure extends StatelessWidget {
  final StoryLine line;
  const _CharacterFigure({super.key, required this.line});

  @override
  Widget build(BuildContext context) {
    final imgPath = resolveCharImage(line);
    if (imgPath == null) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 100,
            height: 100,
            decoration: BoxDecoration(
              color: Colors.white24,
              shape: BoxShape.circle,
              border: Border.all(color: Colors.white30),
            ),
            child: const Icon(Icons.person, color: Colors.white54, size: 56),
          ),
          const SizedBox(height: 6),
          Text(
            line.speaker ?? '',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w600,
              shadows: [Shadow(blurRadius: 4, color: Colors.black54)],
            ),
          ),
        ],
      );
    }
    return Image.asset(
      imgPath,
      key: key,
      height: MediaQuery.of(context).size.height * 0.9,
      fit: BoxFit.contain,
      errorBuilder: (_, __, ___) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 90,
            height: 90,
            decoration: const BoxDecoration(
              color: Colors.white24,
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.person, color: Colors.white54, size: 48),
          ),
          const SizedBox(height: 4),
          Text(
            line.speaker ?? '',
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ],
      ),
    );
  }
}

// ==================== 台词框 ====================

class _DialogueBox extends StatelessWidget {
  final String speaker;
  final String text;
  const _DialogueBox({super.key, required this.speaker, required this.text});

  /// 小熳：不显示中间立绘，改为对话框左上角粉色半透明小框 + manman.jpg
  bool get _isMe => speaker == '小熳';

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 40),
      padding: _isMe
          ? const EdgeInsets.fromLTRB(10, 10, 16, 14)
          : const EdgeInsets.fromLTRB(18, 14, 18, 18),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.92),
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 8),
        ],
      ),
      child: _isMe
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 粉色半透明小框 + manman.jpg
                Container(
                  width: 46,
                  height: 46,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF5B81).withOpacity(0.25),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(7),
                    child: Image.asset(
                      'assets/image/manman.jpg',
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          const Icon(Icons.person, color: Colors.pink),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        speaker,
                        style: const TextStyle(
                          color: Color(0xFFFF5B81),
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        text,
                        style: const TextStyle(
                          fontSize: 17,
                          height: 1.5,
                          color: Color(0xFF333333),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            )
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  speaker,
                  style: const TextStyle(
                    color: Color(0xFFFF5B81),
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  text,
                  style: const TextStyle(
                    fontSize: 17,
                    height: 1.5,
                    color: Color(0xFF333333),
                  ),
                ),
              ],
            ),
    );
  }
}

// ==================== 旁白框 ====================

class _NarrationBox extends StatelessWidget {
  final String text;
  const _NarrationBox({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 0, 20, 60),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 18),
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(
          fontSize: 18,
          height: 1.7,
          color: Colors.white,
          fontWeight: FontWeight.w400,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}
