import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:alian_app_2_0/pages/char_group.dart';
import 'package:alian_app_2_0/pages/chat_page.dart';

/// 跨会话搜索：一次搜完 7 个私聊 + 家族群聊。
///
/// 只搜文字（图片/语音/转账在库里是 `[图片:...]` 这种文本，也能命中关键字）。
/// 点结果直接进对应会话，不会再尝试定位到某条消息（旧消息分页加载，
/// 定位需要按时间游标二次拉取，留待聊天日历完善后再做）。
class ChatSearchPage extends StatefulWidget {
  const ChatSearchPage({super.key});

  @override
  State<ChatSearchPage> createState() => _ChatSearchPageState();
}

class _ChatSearchPageState extends State<ChatSearchPage> {
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;
  bool _searching = false;
  bool _hasSearched = false;
  String _query = '';
  List<_SearchHit> _hits = [];

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    final q = value.trim();
    if (q.isEmpty) {
      setState(() {
        _hasSearched = false;
        _hits = [];
        _searching = false;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(q));
  }

  Future<void> _search(String query) async {
    if (currentUserId.isEmpty) return;
    setState(() {
      _searching = true;
      _query = query;
    });

    final hits = <_SearchHit>[];
    final jobs = <Future<void>>[];

    for (final entry in characterConfigs.entries) {
      final cfg = entry.value;
      jobs.add(
        _searchTable(
          cfg.chatTable,
          cfg.name,
          query,
          filterUserId: true,
          out: hits,
        ),
      );
    }
    // 群聊是共享表，没有 user_id，单独查
    jobs.add(
      _searchTable(
        chatTable,
        'Alian家族群聊',
        query,
        filterUserId: false,
        out: hits,
      ),
    );

    await Future.wait(jobs);
    hits.sort((a, b) {
      final at = a.time?.millisecondsSinceEpoch ?? 0;
      final bt = b.time?.millisecondsSinceEpoch ?? 0;
      return bt.compareTo(at);
    });

    if (!mounted) return;
    setState(() {
      _hits = hits;
      _searching = false;
      _hasSearched = true;
    });
  }

  Future<void> _searchTable(
    String table,
    String charName,
    String query, {
    required bool filterUserId,
    required List<_SearchHit> out,
  }) async {
    try {
      var q = Supabase.instance.client
          .from(table)
          .select('id, message, sender, create_time')
          .ilike('message', '%$query%');
      if (filterUserId) q = q.eq('user_id', currentUserId);
      final rows = await q
          .order('create_time', ascending: false)
          .limit(20)
          .timeout(const Duration(seconds: 10));
      for (final row in rows) {
        out.add(
          _SearchHit(
            charName: charName,
            table: table,
            text: (row['message'] ?? '').toString(),
            sender: (row['sender'] ?? '').toString(),
            time: DateTime.tryParse((row['create_time'] ?? '').toString()),
          ),
        );
      }
    } catch (_) {
      // 单表失败不影响其他角色
    }
  }

  Future<void> _openChat(_SearchHit hit) async {
    final isGroup = hit.table == chatTable;
    if (isGroup) {
      await Navigator.push(
        context,
        MaterialPageRoute(builder: (_) => const CharGroupPage()),
      );
      return;
    }
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ChatPage(characterName: hit.charName)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () => Navigator.pop(context),
        ),
        title: Container(
          height: 40,
          margin: const EdgeInsets.only(right: 14),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(AppRadius.pill),
          ),
          child: TextField(
            controller: _controller,
            autofocus: true,
            textInputAction: TextInputAction.search,
            style: const TextStyle(fontSize: 14),
            decoration: const InputDecoration(
              isDense: true,
              border: InputBorder.none,
              hintText: '搜所有聊天记录',
              hintStyle: TextStyle(fontSize: 13.5, color: AppColors.inkSoft),
              icon: Icon(Icons.search, size: 18, color: AppColors.inkSoft),
            ),
            onChanged: _onChanged,
            onSubmitted: (v) {
              final q = v.trim();
              if (q.isNotEmpty) _search(q);
            },
          ),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_searching) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_hasSearched) {
      return const Center(
        child: Text(
          '输入关键词，搜遍所有角色和群聊',
          style: TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
      );
    }
    if (_hits.isEmpty) {
      return Center(
        child: Text(
          '没有找到「$_query」',
          style: const TextStyle(fontSize: 13, color: AppColors.inkSoft),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 6),
          child: Text(
            '共 ${_hits.length} 条 · 只显示每个会话最近 20 条',
            style: const TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
          ),
        ),
        ..._hits.map(_buildHit),
      ],
    );
  }

  Widget _buildHit(_SearchHit hit) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.sm),
        boxShadow: AppShadow.chip,
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadius.sm),
        onTap: () => _openChat(hit),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      hit.charName,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ),
                  Text(
                    _fmtTime(hit.time),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              _highlighted(hit.preview, hit.sender),
            ],
          ),
        ),
      ),
    );
  }

  /// 关键词高亮 + 发送者前缀
  Widget _highlighted(String text, String sender) {
    final prefix = sender == 'user' ? '我：' : '';
    final lower = text.toLowerCase();
    final q = _query.toLowerCase();
    final idx = lower.indexOf(q);
    const base = TextStyle(fontSize: 13.5, height: 1.4, color: AppColors.ink);
    if (idx < 0) {
      return Text(
        '$prefix$text',
        maxLines: 3,
        overflow: TextOverflow.ellipsis,
        style: base,
      );
    }
    return Text.rich(
      TextSpan(
        style: base,
        children: [
          TextSpan(text: prefix),
          TextSpan(text: text.substring(0, idx)),
          TextSpan(
            text: text.substring(idx, idx + _query.length),
            style: const TextStyle(
              color: AppColors.pinkDeep,
              fontWeight: FontWeight.w600,
            ),
          ),
          TextSpan(text: text.substring(idx + _query.length)),
        ],
      ),
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
    );
  }

  String _fmtTime(DateTime? t) {
    if (t == null) return '';
    final now = DateTime.now();
    final sameDay =
        t.year == now.year && t.month == now.month && t.day == now.day;
    final hm =
        '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    if (sameDay) return hm;
    final md =
        '${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';
    return t.year == now.year ? '$md $hm' : '${t.year}-$md';
  }
}

class _SearchHit {
  _SearchHit({
    required this.charName,
    required this.table,
    required this.text,
    required this.sender,
    required this.time,
  });

  final String charName;
  final String table;
  final String text;
  final String sender;
  final DateTime? time;

  /// 媒体消息转成可读预览，避免搜索结果里出现一整串 `[图片:https://...]`
  String get preview {
    final t = text;
    if (t.startsWith('[图片:')) return '[图片]';
    if (t.startsWith('[语音:')) return '[语音]';
    if (t.startsWith('[转账:')) return '[转账]';
    if (t.startsWith('[礼物:')) return '[礼物]';
    if (t.startsWith('[通话:')) return '[语音通话]';
    if (t.startsWith('[拍一拍]')) return t.replaceFirst('[拍一拍]', '');
    final quote = RegExp(r'【回复.+?的消息】.+?\n([\s\S]*)$').firstMatch(t);
    if (quote != null) return quote.group(1) ?? t;
    return t;
  }
}
