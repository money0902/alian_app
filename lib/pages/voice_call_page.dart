import 'dart:async';
import 'dart:math';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/story_config.dart';
import 'package:alian_app_2_0/services/ringtone_service.dart';
import 'package:alian_app_2_0/services/voice_call_service.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import 'character_media_service.dart';

enum _CallPhase { ringing, calling, talking, ended }

/// 全屏语音通话页：来电 / 去电 / 接通后角色连说几句
class VoiceCallPage extends StatefulWidget {
  const VoiceCallPage({
    super.key,
    required this.characterName,
    this.outgoing = true,
  });

  final String characterName;

  /// true = 我打给 TA；false = TA 打给我
  final bool outgoing;

  @override
  State<VoiceCallPage> createState() => _VoiceCallPageState();
}

class _VoiceCallPageState extends State<VoiceCallPage>
    with SingleTickerProviderStateMixin {
  static const Color _bgTop = Color(0xFF241C22);
  static const Color _bgBottom = Color(0xFF3A2A33);

  final AudioPlayer _player = AudioPlayer();

  late final AnimationController _pulse;

  _CallPhase _phase = _CallPhase.ringing;
  String _subtitle = '';
  bool _scriptDone = false;
  bool _ended = false;
  bool _speaking = false;
  bool _generatingScript = false;

  final List<String> _transcript = [];
  DateTime? _talkStart;
  Timer? _timer;
  Timer? _ringTimeout;
  int _seconds = 0;
  Completer<void>? _speechDone;

  /// 来电最多响 60 秒，没人接就自动挂断
  static const Duration ringTimeout = Duration(seconds: 60);

  @override
  void initState() {
    super.initState();
    VoiceCallService.inCall = true;

    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..repeat();

    _player.onPlayerComplete.listen((_) {
      final completer = _speechDone;
      _speechDone = null;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    });

    if (widget.outgoing) {
      _phase = _CallPhase.calling;
      RingtoneService.instance.playOutgoing();
      _startOutgoing();
    } else {
      _phase = _CallPhase.ringing;
      RingtoneService.instance.playIncoming();
      _ringTimeout = Timer(ringTimeout, _autoMiss);
    }
  }

  /// 来电响满一分钟自动挂断（不记录通话，避免刷出 0 秒记录）
  void _autoMiss() {
    if (!mounted || _phase != _CallPhase.ringing) return;
    _ended = true;
    _ringTimeout?.cancel();
    RingtoneService.instance.stop();
    setState(() => _phase = _CallPhase.ended);
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    VoiceCallService.inCall = false;
    _timer?.cancel();
    _ringTimeout?.cancel();
    RingtoneService.instance.stop();
    _pulse.dispose();
    _player.dispose();
    super.dispose();
  }

  // ==================== 呼叫流程 ====================

  Future<void> _startOutgoing() async {
    await Future.delayed(const Duration(seconds: 2, milliseconds: 600));
    if (!mounted || _phase != _CallPhase.calling) return;
    _accept();
  }

  void _accept() {
    if (!mounted) return;
    _ringTimeout?.cancel();
    RingtoneService.instance.stop();
    setState(() {
      _phase = _CallPhase.talking;
      _talkStart = DateTime.now();
    });
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || _phase != _CallPhase.talking) return;
      setState(
        () => _seconds = DateTime.now().difference(_talkStart!).inSeconds,
      );
    });
    _runScript();
  }

  Future<void> _runScript() async {
    setState(() => _generatingScript = true);
    final lines = await VoiceCallService.instance.generateScript(
      widget.characterName,
      outgoing: widget.outgoing,
    );
    if (!mounted || _phase != _CallPhase.talking) return;
    setState(() => _generatingScript = false);

    for (final line in lines) {
      if (!mounted || _phase != _CallPhase.talking) return;
      await _speak(line, record: true);
      if (!mounted || _phase != _CallPhase.talking) return;
      await Future.delayed(const Duration(milliseconds: 500));
    }

    if (mounted) setState(() => _scriptDone = true);
  }

  Future<void> _speak(String line, {bool record = true}) async {
    if (!mounted) return;
    setState(() {
      _subtitle = line;
      _speaking = true;
    });
    if (record) _transcript.add('你：$line');

    try {
      final voice = await CharacterMediaService.instance.generateVoice(
        charName: widget.characterName,
        text: line,
        consumeQuota: false,
      );
      if (!mounted || _phase != _CallPhase.talking) return;

      final url = voice?['url']?.toString();
      if (url != null && url.isNotEmpty) {
        final completer = Completer<void>();
        _speechDone = completer;
        try {
          await _player.stop();
          await _player.play(UrlSource(url));
          await completer.future.timeout(
            Duration(seconds: max(4, (line.length / 4).ceil() + 4)),
          );
        } catch (_) {
          await Future.delayed(
            Duration(milliseconds: max(1800, line.length * 160)),
          );
        } finally {
          if (identical(_speechDone, completer)) _speechDone = null;
        }
      } else {
        // TTS 没成功就按朗读速度停一会儿，至少字幕能看完
        await Future.delayed(
          Duration(milliseconds: max(1800, line.length * 160)),
        );
      }
    } catch (_) {
      await Future.delayed(
        Duration(milliseconds: max(1800, line.length * 160)),
      );
    }

    if (mounted) setState(() => _speaking = false);
  }

  Future<void> _sayBack(String text) async {
    if (_phase != _CallPhase.talking || _speaking) return;
    setState(() {
      _subtitle = text;
      _transcript.add('我：$text');
      _scriptDone = false;
    });

    final reply = await VoiceCallService.instance.generateReply(
      widget.characterName,
      _transcript,
    );
    if (!mounted || _phase != _CallPhase.talking) return;
    await _speak(reply);
    if (mounted) setState(() => _scriptDone = true);
  }

  Future<void> _hangUp() async {
    if (_ended) return;
    _ended = true;
    _timer?.cancel();
    _ringTimeout?.cancel();
    RingtoneService.instance.stop();
    await _player.stop();

    final seconds = _talkStart == null
        ? 0
        : DateTime.now().difference(_talkStart!).inSeconds;

    if (seconds > 0) {
      await VoiceCallService.instance.recordCall(
        charName: widget.characterName,
        seconds: seconds,
        outgoing: widget.outgoing,
      );
    }

    if (!mounted) return;
    setState(() => _phase = _CallPhase.ended);
    Navigator.of(context).pop();
  }

  // ==================== UI ====================

  String get _statusText {
    switch (_phase) {
      case _CallPhase.ringing:
        return '邀请你语音通话…';
      case _CallPhase.calling:
        return '正在呼叫…';
      case _CallPhase.talking:
        final m = (_seconds ~/ 60).toString().padLeft(2, '0');
        final s = (_seconds % 60).toString().padLeft(2, '0');
        return '$m:$s';
      case _CallPhase.ended:
        return '通话结束';
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _hangUp();
      },
      child: Scaffold(
        // Scaffold.body 给出的是宽松约束：这里必须撑满，否则接通后
        // 底部按钮变窄会让整页宽度塌缩，右边露出一条白底。
        body: SizedBox.expand(
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [_bgTop, _bgBottom],
              ),
            ),
            child: SafeArea(
              child: Column(
                children: [
                  const SizedBox(height: 24),
                  Text(
                    widget.outgoing ? '语音通话' : '来电',
                    style: const TextStyle(
                      color: Colors.white54,
                      fontSize: 13,
                      letterSpacing: 2,
                    ),
                  ),
                  const Spacer(flex: 2),
                  _buildAvatar(),
                  const SizedBox(height: 22),
                  Text(
                    widget.characterName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    _statusText,
                    style: const TextStyle(color: Colors.white70, fontSize: 14),
                  ),
                  const SizedBox(height: 36),
                  Expanded(flex: 3, child: _buildConversation()),
                  _buildActions(),
                  const SizedBox(height: 30),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildAvatar() {
    final asset = storyCharImages[widget.characterName];
    return SizedBox(
      width: 220,
      height: 220,
      child: AnimatedBuilder(
        animation: _pulse,
        builder: (context, child) {
          final t = _pulse.value;
          return Stack(
            alignment: Alignment.center,
            children: [
              if (_phase != _CallPhase.ended)
                Container(
                  width: 150 + 66 * t,
                  height: 150 + 66 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.pink.withValues(alpha: 0.12 * (1 - t)),
                  ),
                ),
              if (_phase == _CallPhase.talking)
                Container(
                  width: 150 + 40 * ((t + 0.5) % 1),
                  height: 150 + 40 * ((t + 0.5) % 1),
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: AppColors.pink.withValues(
                      alpha: 0.08 * (1 - ((t + 0.5) % 1)),
                    ),
                  ),
                ),
              child!,
            ],
          );
        },
        child: Container(
          width: 132,
          height: 132,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white24, width: 2),
          ),
          clipBehavior: Clip.antiAlias,
          child: asset == null
              ? const ColoredBox(
                  color: Color(0xFF4A3A43),
                  child: Icon(Icons.person, color: Colors.white54, size: 56),
                )
              : Image.asset(
                  asset,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => const ColoredBox(
                    color: Color(0xFF4A3A43),
                    child: Icon(Icons.person, color: Colors.white54, size: 56),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildConversation() {
    // 字幕 + 快捷回复可能同时出现，用居中的可滚动区域兜住，避免小屏溢出
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (_phase == _CallPhase.talking)
              if (_generatingScript && _subtitle.isEmpty)
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white38,
                  ),
                )
              else if (_subtitle.isNotEmpty)
                AnimatedSwitcher(
                  duration: const Duration(milliseconds: 320),
                  child: Text(
                    _subtitle,
                    key: ValueKey(_subtitle),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      height: 1.6,
                    ),
                  ),
                ),
            if (_phase == _CallPhase.talking && _scriptDone && !_speaking) ...[
              const SizedBox(height: 22),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: ['嗯，我在。', '你怎么了？', '想你了。'].map((text) {
                  return GestureDetector(
                    onTap: () => _sayBack(text),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.09),
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Text(
                        text,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActions() {
    // 统一用满宽的 Row 包一层：单个按钮时也不会让整页宽度塌缩
    if (_phase == _CallPhase.ringing) {
      return SizedBox(
        width: double.infinity,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _roundButton(
              icon: Icons.call_end,
              color: const Color(0xFFE05555),
              label: '拒绝',
              onTap: _hangUp,
            ),
            _roundButton(
              icon: Icons.call,
              color: const Color(0xFF4CAF70),
              label: '接听',
              onTap: _accept,
            ),
          ],
        ),
      );
    }

    final label = _phase == _CallPhase.calling ? '取消' : '挂断';
    return SizedBox(
      width: double.infinity,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _roundButton(
            icon: Icons.call_end,
            color: const Color(0xFFE05555),
            label: label,
            onTap: _hangUp,
          ),
        ],
      ),
    );
  }

  Widget _roundButton({
    required IconData icon,
    required Color color,
    required String label,
    required VoidCallback onTap,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        GestureDetector(
          onTap: onTap,
          child: Container(
            width: 66,
            height: 66,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: 0.35),
                  blurRadius: 22,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Icon(icon, color: Colors.white, size: 28),
          ),
        ),
        const SizedBox(height: 8),
        Text(
          label,
          style: const TextStyle(color: Colors.white60, fontSize: 12),
        ),
      ],
    );
  }
}
