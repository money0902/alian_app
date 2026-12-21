import 'package:flutter/material.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/memory_service.dart';

/// 「TA 记得你什么」
///
/// 记忆 2.0 的可见入口：分组展示、能改能删。
/// 让人看见「它真的记得我」，比什么都重要。
class MemoryBookPage extends StatefulWidget {
  const MemoryBookPage({
    super.key,
    required this.characterId,
    required this.characterName,
  });

  final int characterId;
  final String characterName;

  @override
  State<MemoryBookPage> createState() => _MemoryBookPageState();
}

class _MemoryBookPageState extends State<MemoryBookPage> {
  bool _loading = true;
  List<MemoryItem> _items = [];

  static const _order = ['承诺', '在忙', '雷区', '事实', '偏好', ''];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await MemoryService.instance.load(
      widget.characterId,
      force: true,
    );
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  String _age(DateTime? at) {
    if (at == null) return '';
    final days = DateTime.now().difference(at).inDays;
    if (days <= 0) return '今天';
    if (days == 1) return '昨天';
    if (days < 7) return '$days 天前';
    if (days < 30) return '${days ~/ 7} 周前';
    return '${days ~/ 30} 个月前';
  }

  Future<void> _edit(MemoryItem item) async {
    final controller = TextEditingController(text: item.value);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        title: const Text(
          '改一改 TA 记住的事',
          style: TextStyle(fontSize: 16, color: AppColors.ink),
        ),
        content: TextField(
          controller: controller,
          maxLines: 3,
          maxLength: 60,
          autofocus: true,
          decoration: InputDecoration(
            hintText: '比如：10月12日生日',
            filled: true,
            fillColor: AppColors.creamDeep,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(AppRadius.md),
              borderSide: BorderSide.none,
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('取消', style: TextStyle(color: AppColors.inkSoft)),
          ),
          TextButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text(
              '保存',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
    );
    if (result == null || result.isEmpty || !mounted) return;
    await MemoryService.instance.updateValue(
      widget.characterId,
      item.id,
      result,
    );
    await _load();
  }

  Future<void> _delete(MemoryItem item) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppRadius.lg),
        ),
        title: const Text(
          '让 TA 忘掉这件事？',
          style: TextStyle(fontSize: 16, color: AppColors.ink),
        ),
        content: Text(
          '「${item.value}」\n\n删掉之后，${widget.characterName} 就不会再提起了。',
          style: const TextStyle(
            fontSize: 13.5,
            height: 1.6,
            color: AppColors.inkSoft,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('留下', style: TextStyle(color: AppColors.inkSoft)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('删掉', style: TextStyle(color: Colors.redAccent)),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await MemoryService.instance.remove(widget.characterId, item.id);
    await _load();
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
          '${widget.characterName} 记得你什么',
          style: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _items.isEmpty
          ? _buildEmpty()
          : _buildList(),
    );
  }

  Widget _buildEmpty() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 48),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.auto_awesome, size: 34, color: AppColors.pinkLine),
            const SizedBox(height: 14),
            Text(
              '${widget.characterName} 还没记住什么',
              style: const TextStyle(
                fontSize: 14.5,
                color: AppColors.ink,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              '多聊聊你的事：生日、在忙什么、喜欢什么、约好了什么。\nTA 会慢慢记住的。',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.7,
                color: AppColors.inkSoft,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList() {
    final groups = <String, List<MemoryItem>>{};
    for (final item in _items) {
      final key = item.category.isEmpty ? '' : item.category;
      groups.putIfAbsent(key, () => []).add(item);
    }

    final sections = <Widget>[];
    for (final category in _order) {
      final list = groups[category];
      if (list == null || list.isEmpty) continue;
      sections.add(
        Padding(
          padding: const EdgeInsets.only(top: 22, bottom: 8, left: 4),
          child: Text(
            category.isEmpty ? '其他' : category,
            style: const TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: AppColors.inkSoft,
              letterSpacing: 1.2,
            ),
          ),
        ),
      );
      for (final item in list) {
        sections.add(_buildItem(item));
      }
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(18, 8, 18, 28),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(2, 4, 2, 2),
          child: Text(
            '这些是 TA 自己记下来的。不准的可以改，不想被记住的可以删。',
            style: TextStyle(
              fontSize: 12,
              height: 1.6,
              color: AppColors.inkSoft,
            ),
          ),
        ),
        ...sections,
      ],
    );
  }

  Widget _buildItem(MemoryItem item) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.chip,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  item.subject,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.pinkDeep,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  item.value,
                  style: const TextStyle(
                    fontSize: 14.5,
                    height: 1.5,
                    color: AppColors.ink,
                  ),
                ),
                if (_age(item.time).isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    _age(item.time),
                    style: const TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSoft,
                    ),
                  ),
                ],
              ],
            ),
          ),
          IconButton(
            tooltip: '改一改',
            onPressed: () => _edit(item),
            icon: const Icon(
              Icons.edit_outlined,
              size: 17,
              color: AppColors.inkSoft,
            ),
            visualDensity: VisualDensity.compact,
          ),
          IconButton(
            tooltip: '让 TA 忘掉',
            onPressed: () => _delete(item),
            icon: const Icon(Icons.close, size: 17, color: AppColors.inkSoft),
            visualDensity: VisualDensity.compact,
          ),
        ],
      ),
    );
  }
}
