import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'custom_character.dart';
import 'custom_character_service.dart';
import 'create_alian.dart';
import 'chat_custom.dart';
import 'package:alian_app_2_0/global.dart';

class CharAlianPage extends StatefulWidget {
  const CharAlianPage({super.key});

  @override
  State<CharAlianPage> createState() => _CharAlianPageState();
}

class _CharAlianPageState extends State<CharAlianPage> {
  final CustomCharacterService _service = CustomCharacterService();
  List<CustomCharacter> _list = [];
  bool _isLoading = true;

  // 缓存每个角色的最后一条消息和时间
  final Map<int, Map<String, dynamic>> _lastMessageCache = {};

  // 数据变更总线：自定义角色聊天/亲密度变化后实时刷新
  late final DataRefreshWatcher _dataWatcher;

  @override
  void initState() {
    super.initState();
    _loadList();
    _dataWatcher = DataRefreshWatcher(
      categories: const {'custom'},
      onRefresh: _loadList,
    )..attach();
  }

  @override
  void dispose() {
    _dataWatcher.detach();
    super.dispose();
  }

  Future<void> _loadList() async {
    setState(() => _isLoading = true);
    try {
      final data = await _service.getMyCharacters();
      setState(() => _list = data);
      await _loadAllLastMessages();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text("加载失败：$e")));
      }
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  // 加载所有角色的最后一条消息
  Future<void> _loadAllLastMessages() async {
    for (final char in _list) {
      try {
        final logs = await _service.getChatLogs(char.id);
        if (logs.isNotEmpty) {
          final lastLog = logs.last;
          _lastMessageCache[char.id] = {
            'text': lastLog.message,
            'time': lastLog.createTime,
          };
        }
      } catch (e) {
        debugPrint("加载角色${char.name}的消息失败: $e");
      }
    }
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          "我的AI角色",
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
        iconTheme: const IconThemeData(color: AppColors.pinkDeep, size: 22),
        actions: [
          IconButton(
            icon: const Icon(Icons.add, color: AppColors.pinkDeep),
            onPressed: () async {
              final result = await Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const CreateAlianPage()),
              );
              if (result == true) _loadList();
            },
          ),
        ],
      ),
      body: _isLoading
          ? const Center(
              child: CircularProgressIndicator(color: AppColors.pink),
            )
          : _list.isEmpty
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: const [
                  Icon(
                    Icons.person_outline,
                    size: 56,
                    color: AppColors.inkSoft,
                  ),
                  SizedBox(height: 10),
                  Text(
                    "暂无角色，点击右上角+创建",
                    style: TextStyle(color: AppColors.inkSoft, fontSize: 14),
                  ),
                ],
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 16),
              itemCount: _list.length,
              separatorBuilder: (context, index) => const SizedBox(height: 10),
              itemBuilder: (_, index) {
                final item = _list[index];
                final lastMsgData = _lastMessageCache[item.id];

                String showSub = "暂无消息";
                if (lastMsgData != null) {
                  final msgText = (lastMsgData['text'] ?? '').toString().trim();
                  showSub = "${item.name}：$msgText";
                  if (showSub.length > 30) {
                    showSub = "${showSub.substring(0, 30)}...";
                  }
                }

                String showTime = "";
                if (lastMsgData != null) {
                  try {
                    showTime = formatTime(lastMsgData['time']);
                  } catch (_) {}
                }

                return GestureDetector(
                  onTap: () async {
                    // 进入聊天页，返回后刷新【整个角色列表】，实现亲密度实时更新
                    await Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (_) => ChatCustomPage(charId: item.id),
                      ),
                    );
                    // 退出聊天页后，重新加载整个角色列表，亲密度会同步更新
                    await _loadList();
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.white,
                      borderRadius: BorderRadius.circular(AppRadius.md),
                      boxShadow: AppShadow.card,
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(AppRadius.sm),
                          child: Container(
                            width: 56,
                            height: 56,
                            color: AppColors.pinkSoft,
                            child: item.avatarUrl.isNotEmpty
                                ? Image.network(
                                    item.avatarUrl,
                                    width: 56,
                                    height: 56,
                                    fit: BoxFit.cover,
                                    errorBuilder:
                                        (context, error, stackTrace) =>
                                            const Icon(
                                              Icons.person,
                                              color: AppColors.pinkDeep,
                                              size: 28,
                                            ),
                                  )
                                : const Icon(
                                    Icons.person,
                                    color: AppColors.pinkDeep,
                                    size: 28,
                                  ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.name,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.ink,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 5),
                              Text(
                                showSub,
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: AppColors.inkSoft,
                                  height: 1.2,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            if (showTime.isNotEmpty)
                              Text(
                                showTime,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: AppColors.inkSoft,
                                ),
                              )
                            else
                              const SizedBox(height: 12.5),
                            const SizedBox(height: 4),
                            Text(
                              "亲密度：${item.closeness}",
                              style: const TextStyle(
                                fontSize: 11,
                                color: AppColors.inkSoft,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
    );
  }
}
