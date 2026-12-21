import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:gal/gal.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/services/memory_service.dart';
import 'package:alian_app_2_0/pages/memory_book_page.dart';

/// 我和 TA：把散在数据库里的东西收成一页
///
/// - 认识第几天、聊过多少句、通话总时长、礼物
/// - TA 记得你的事
/// - 你们的高光时刻
/// - 一张可以存到相册的「我们」卡片
class RelationshipPage extends StatefulWidget {
  const RelationshipPage({super.key, required this.characterName});

  final String characterName;

  @override
  State<RelationshipPage> createState() => _RelationshipPageState();
}

class _RelationshipPageState extends State<RelationshipPage> {
  final GlobalKey _cardKey = GlobalKey();
  final Map<String, dynamic> _stats = {};
  List<MemoryItem> _memories = [];
  List<_Highlight> _highlights = [];
  bool _loading = true;
  bool _saving = false;

  CharacterConfig get _config => characterConfigs[widget.characterName]!;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final stats = <String, dynamic>{
      'total': 0,
      'user': 0,
      'ai': 0,
      'callSeconds': 0,
      'calls': 0,
      'gifts': 0,
      'transfers': 0,
      'longestCall': 0,
      'days': 0,
      'firstAt': null,
      'firstSender': '',
    };
    final highlights = <_Highlight>[];

    try {
      final uid = currentUserId;
      final rows = <Map<String, dynamic>>[];
      if (uid.isNotEmpty) {
        rows.addAll(
          await Supabase.instance.client
              .from(_config.chatTable)
              .select('sender, message, create_time')
              .eq('user_id', uid),
        );
      }
      rows.addAll(
        await Supabase.instance.client
            .from(_config.chatTable)
            .select('sender, message, create_time')
            .filter('user_id', 'is', 'null'),
      );
      rows.sort(
        (a, b) => (a['create_time'] ?? '').toString().compareTo(
          (b['create_time'] ?? '').toString(),
        ),
      );

      int total = 0, user = 0, ai = 0, callSeconds = 0, calls = 0;
      int gifts = 0, transfers = 0, longestCall = 0;
      DateTime? firstAt;
      String firstSender = '';
      DateTime? firstCallAt;
      DateTime? firstGiftAt;
      DateTime? firstTransferAt;
      DateTime? longestCallAt;
      DateTime? firstChatAt;

      for (final row in rows) {
        final sender = (row['sender'] ?? '').toString();
        final text = (row['message'] ?? '').toString();
        final at = DateTime.tryParse((row['create_time'] ?? '').toString());
        if (at == null) continue;

        if (text.trim().isNotEmpty) {
          total++;
          if (sender == 'user') user++;
          if (sender == 'ai') ai++;
          firstAt ??= at;
          if (firstAt == at && firstSender.isEmpty) firstSender = sender;
        }

        final call = RegExp(r'^\[通话:(\d+)\|').firstMatch(text);
        if (call != null) {
          final secs = int.tryParse(call.group(1) ?? '') ?? 0;
          callSeconds += secs;
          calls++;
          firstCallAt ??= at;
          if (secs > longestCall) {
            longestCall = secs;
            longestCallAt = at;
          }
        }
        if (text.startsWith('[礼物:')) {
          gifts++;
          firstGiftAt ??= at;
        }
        if (text.startsWith('[转账:')) {
          transfers++;
          firstTransferAt ??= at;
        }
        if (sender == 'user' || sender == 'ai') firstChatAt ??= at;
      }

      final days = firstChatAt == null
          ? 0
          : DateTime.now().difference(firstChatAt).inDays + 1;

      stats
        ..['total'] = total
        ..['user'] = user
        ..['ai'] = ai
        ..['callSeconds'] = callSeconds
        ..['calls'] = calls
        ..['gifts'] = gifts
        ..['transfers'] = transfers
        ..['longestCall'] = longestCall
        ..['days'] = days
        ..['firstAt'] = firstChatAt
        ..['firstSender'] = firstSender;

      if (firstChatAt != null) {
        highlights.add(
          _Highlight(
            icon: Icons.chat_bubble_outline,
            title: '第一次说话',
            subtitle: '从这里开始认识',
            at: firstChatAt,
          ),
        );
      }
      if (firstCallAt != null) {
        highlights.add(
          _Highlight(
            icon: Icons.call_outlined,
            title: '第一次通话',
            subtitle: '听见过彼此的声音',
            at: firstCallAt,
          ),
        );
      }
      if (firstGiftAt != null) {
        highlights.add(
          _Highlight(
            icon: Icons.card_giftcard,
            title: '第一份礼物',
            subtitle: '你送出的心意',
            at: firstGiftAt,
          ),
        );
      }
      if (firstTransferAt != null) {
        highlights.add(
          _Highlight(
            icon: Icons.redeem,
            title: '第一次转账',
            subtitle: '偷偷塞过去的心意',
            at: firstTransferAt,
          ),
        );
      }
      if (longestCallAt != null) {
        highlights.add(
          _Highlight(
            icon: Icons.timer_outlined,
            title: '最长的一次通话',
            subtitle: '聊了 ${_duration(longestCall)}',
            at: longestCallAt,
          ),
        );
      }
    } catch (e) {
      debugPrint('关系主页读取失败: $e');
    }

    List<MemoryItem> memories = [];
    try {
      memories = await MemoryService.instance.load(_config.dbCharId);
    } catch (_) {}

    if (!mounted) return;
    setState(() {
      _stats
        ..clear()
        ..addAll(stats);
      _memories = memories.take(4).toList();
      _highlights = highlights;
      _loading = false;
    });
  }

  String _duration(int seconds) {
    if (seconds < 60) return '$seconds 秒';
    final m = seconds ~/ 60;
    if (m < 60) return '$m 分钟';
    return '${m ~/ 60} 小时 ${m % 60} 分';
  }

  String _date(DateTime? at) {
    if (at == null) return '';
    final local = at.toLocal();
    final mm = local.month.toString().padLeft(2, '0');
    final dd = local.day.toString().padLeft(2, '0');
    return '${local.year}.$mm.$dd';
  }

  Future<void> _saveCard() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final boundary =
          _cardKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return;
      final image = await boundary.toImage(pixelRatio: 2.6);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      if (bytes == null) return;
      await Gal.putImageBytes(
        bytes.buffer.asUint8List(),
        name:
            'alian_us_${widget.characterName}_${DateTime.now().millisecondsSinceEpoch}',
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('已存到相册，可以拿去发了'),
          duration: Duration(seconds: 2),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('保存失败：$e'),
          duration: const Duration(seconds: 2),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(
            Icons.arrow_back_ios_new,
            size: 20,
            color: AppColors.ink,
          ),
          onPressed: () => Navigator.pop(context),
        ),
        title: Text(
          '我和${widget.characterName}',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(18, 6, 18, 30),
              children: [
                RepaintBoundary(key: _cardKey, child: _buildCard()),
                const SizedBox(height: 20),
                _sectionTitle('TA 记得你的事'),
                _buildMemories(),
                const SizedBox(height: 20),
                _sectionTitle('你们的高光时刻'),
                _buildHighlights(),
                const SizedBox(height: 26),
                SizedBox(
                  height: 46,
                  child: ElevatedButton.icon(
                    onPressed: _saving ? null : _saveCard,
                    icon: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.ios_share, size: 18),
                    label: Text(_saving ? '正在生成…' : '保存「我们」卡片'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.pinkDeep,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(AppRadius.pill),
                      ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: AppColors.inkSoft,
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  Widget _buildCard() {
    final days = (_stats['days'] as int?) ?? 0;
    final total = (_stats['total'] as int?) ?? 0;
    final callSeconds = (_stats['callSeconds'] as int?) ?? 0;
    final gifts = (_stats['gifts'] as int?) ?? 0;
    final avatar = AlianImage[widget.characterName];

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFF1F5), Color(0xFFFFFBF7)],
        ),
        borderRadius: BorderRadius.circular(AppRadius.lg),
        border: Border.all(color: AppColors.pinkLine),
      ),
      child: Column(
        children: [
          Row(
            children: [
              ClipOval(
                child: Container(
                  width: 58,
                  height: 58,
                  color: AppColors.pinkSoft,
                  child: avatar == null
                      ? const Icon(Icons.person, color: AppColors.pinkDeep)
                      : Image.asset(
                          avatar,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                            Icons.person,
                            color: AppColors.pinkDeep,
                          ),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.characterName,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w600,
                        color: AppColors.ink,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      days > 0 ? '认识第 $days 天' : '还没开始聊天',
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ],
                ),
              ),
              Text(
                _date((_stats['firstAt'] as DateTime?)),
                style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              _statCell('$total', '条消息'),
              _divider(),
              _statCell(callSeconds <= 0 ? '0' : _duration(callSeconds), '通话'),
              _divider(),
              _statCell('$gifts', '份礼物'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statCell(String value, String label) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            style: const TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: AppColors.ink,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }

  Widget _divider() {
    return Container(width: 0.6, height: 26, color: AppColors.line);
  }

  Widget _buildMemories() {
    if (_memories.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: const Text(
          'TA 还没记住什么。多聊聊你的事，会慢慢记住的。',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.6,
            color: AppColors.inkSoft,
          ),
        ),
      );
    }

    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          decoration: BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.circular(AppRadius.md),
            boxShadow: AppShadow.chip,
          ),
          child: Column(
            children: [
              for (var i = 0; i < _memories.length; i++) ...[
                if (i > 0) const Divider(height: 1, color: AppColors.line),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.pinkSoft,
                          borderRadius: BorderRadius.circular(AppRadius.pill),
                        ),
                        child: Text(
                          _memories[i].category.isEmpty
                              ? '记得'
                              : _memories[i].category,
                          style: const TextStyle(
                            fontSize: 10,
                            color: AppColors.pinkDeep,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          _memories[i].value,
                          style: const TextStyle(
                            fontSize: 13.5,
                            height: 1.5,
                            color: AppColors.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: TextButton(
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => MemoryBookPage(
                    characterId: _config.dbCharId,
                    characterName: widget.characterName,
                  ),
                ),
              ).then((_) => _load());
            },
            child: const Text(
              '全部记忆 >',
              style: TextStyle(fontSize: 12, color: AppColors.pinkDeep),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHighlights() {
    if (_highlights.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
        ),
        child: const Text(
          '还没有值得纪念的时刻。聊聊天，慢慢就有了。',
          style: TextStyle(
            fontSize: 12.5,
            height: 1.6,
            color: AppColors.inkSoft,
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.chip,
      ),
      child: Column(
        children: [
          for (var i = 0; i < _highlights.length; i++) ...[
            if (i > 0) const Divider(height: 1, color: AppColors.line),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Row(
                children: [
                  Icon(
                    _highlights[i].icon,
                    size: 18,
                    color: AppColors.pinkDeep,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _highlights[i].title,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w500,
                            color: AppColors.ink,
                          ),
                        ),
                        if (_highlights[i].subtitle.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            _highlights[i].subtitle,
                            style: const TextStyle(
                              fontSize: 11.5,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Text(
                    _date(_highlights[i].at),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Highlight {
  const _Highlight({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.at,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final DateTime? at;
}
