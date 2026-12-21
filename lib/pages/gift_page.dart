import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/config/story_config.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:flutter/material.dart';

import 'gift_service.dart';

/// 礼物商店：选一个角色，挑一件礼物，写一句话
class GiftPage extends StatefulWidget {
  const GiftPage({super.key, this.characterName});

  final String? characterName;

  @override
  State<GiftPage> createState() => _GiftPageState();
}

class _GiftPageState extends State<GiftPage> {
  late String _selected;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    final names = characterConfigs.keys.toList();
    _selected =
        (widget.characterName != null &&
            characterConfigs.containsKey(widget.characterName))
        ? widget.characterName!
        : names.first;
    // 进页面先对齐一次 Love（聊天/送礼都会改，列表里的值可能已经旧了）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      GiftService.instance.refreshLove();
    });
  }

  Future<void> _openGift(GiftItem gift) async {
    final controller = TextEditingController();
    final balance = globalLoveNotifier.value;
    final enough = balance >= gift.price;

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) {
        return Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.of(sheetContext).viewInsets.bottom,
          ),
          child: Container(
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
            decoration: const BoxDecoration(
              color: AppColors.white,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(AppRadius.lg),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: AppColors.line,
                      borderRadius: BorderRadius.circular(AppRadius.pill),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Text(gift.emoji, style: const TextStyle(fontSize: 34)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            gift.name,
                            style: const TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w600,
                              color: AppColors.ink,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            gift.desc,
                            style: const TextStyle(
                              fontSize: 12.5,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      '${gift.price} Love',
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: AppColors.pinkDeep,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: controller,
                  maxLength: 40,
                  decoration: InputDecoration(
                    hintText: '附带一句话（可以不写）',
                    counterText: '',
                    filled: true,
                    fillColor: AppColors.creamDeep,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide.none,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(AppRadius.sm),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    const Icon(Icons.favorite, size: 14, color: AppColors.pink),
                    const SizedBox(width: 5),
                    Text(
                      '送给 $_selected · 亲密 +${gift.affection}',
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.inkSoft,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    onPressed: enough
                        ? () => Navigator.pop(sheetContext, true)
                        : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppColors.pinkDeep,
                      disabledBackgroundColor: AppColors.pinkLine,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                    child: Text(
                      enough ? '送出' : 'Love 不够（还差 ${gift.price - balance}）',
                      style: const TextStyle(color: Colors.white, fontSize: 15),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (confirmed != true || !mounted) {
      controller.dispose();
      return;
    }

    setState(() => _sending = true);
    final result = await GiftService.instance.sendGift(
      characterName: _selected,
      gift: gift,
      note: controller.text.trim(),
    );
    controller.dispose();
    if (!mounted) return;
    setState(() => _sending = false);

    if (result['ok'] == true) {
      _showReply(gift, (result['reply'] ?? '').toString());
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text((result['error'] ?? '送礼失败').toString())),
      );
    }
  }

  void _showReply(GiftItem gift, String reply) {
    showDialog(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          backgroundColor: AppColors.white,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppRadius.lg),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(gift.emoji, style: const TextStyle(fontSize: 40)),
              const SizedBox(height: 10),
              Text(
                '$_selected 收下了',
                style: const TextStyle(fontSize: 14, color: AppColors.inkSoft),
              ),
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: AppColors.pinkSoft,
                  borderRadius: BorderRadius.circular(AppRadius.sm),
                ),
                child: Text(
                  reply.isEmpty ? '……谢谢。' : reply,
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.5,
                    color: AppColors.ink,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                '明天 TA 可能会在朋友圈提到这份礼物',
                style: TextStyle(fontSize: 11.5, color: AppColors.inkSoft),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('好'),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final names = characterConfigs.keys.toList();

    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        title: const Text('送一份礼物'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, size: 20),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Center(
              child: ValueListenableBuilder<int>(
                valueListenable: globalLoveNotifier,
                builder: (_, love, __) {
                  return Row(
                    children: [
                      const Icon(
                        Icons.favorite,
                        size: 15,
                        color: AppColors.pink,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        '$love',
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.pinkDeep,
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
            children: [
              const Padding(
                padding: EdgeInsets.only(left: 4, bottom: 8),
                child: Text(
                  '送给谁',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.inkSoft,
                  ),
                ),
              ),
              SizedBox(
                height: 92,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: names.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final name = names[index];
                    final selected = name == _selected;
                    return GestureDetector(
                      onTap: () => setState(() => _selected = name),
                      child: Column(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: selected
                                    ? AppColors.pinkDeep
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                            child: _avatar(name, 54),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            name,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: selected
                                  ? AppColors.pinkDeep
                                  : AppColors.inkSoft,
                              fontWeight: selected
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: AppColors.white,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  boxShadow: AppShadow.chip,
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline,
                      size: 16,
                      color: AppColors.inkSoft,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        '礼物会直接放进聊天里，TA 当场就会回应你。',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: giftCatalog.length,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.92,
                ),
                itemBuilder: (context, index) {
                  final gift = giftCatalog[index];
                  return _giftCard(gift);
                },
              ),
            ],
          ),
          if (_sending)
            Container(
              color: Colors.black.withValues(alpha: 0.15),
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 24, vertical: 18),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        SizedBox(width: 12),
                        Text('正在送出…', style: TextStyle(fontSize: 14)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _giftCard(GiftItem gift) {
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.md),
      onTap: _sending ? null : () => _openGift(gift),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: AppColors.white,
          borderRadius: BorderRadius.circular(AppRadius.md),
          boxShadow: AppShadow.card,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(gift.emoji, style: const TextStyle(fontSize: 30)),
            const Spacer(),
            Text(
              gift.name,
              style: const TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              gift.desc,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11.5,
                color: AppColors.inkSoft,
                height: 1.3,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.favorite, size: 12, color: AppColors.pink),
                const SizedBox(width: 3),
                Text(
                  '${gift.price}',
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.pinkDeep,
                  ),
                ),
                const Spacer(),
                Text(
                  '+${gift.affection}',
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: AppColors.inkSoft,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _avatar(String name, double size) {
    final asset = storyCharImages[name];
    return Container(
      width: size,
      height: size,
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        color: AppColors.pinkSoft,
      ),
      clipBehavior: Clip.antiAlias,
      child: asset == null
          ? Center(
              child: Text(
                name.isNotEmpty ? name[0] : '?',
                style: const TextStyle(
                  color: AppColors.pinkDeep,
                  fontWeight: FontWeight.w600,
                ),
              ),
            )
          : Image.asset(
              asset,
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => Center(
                child: Text(
                  name.isNotEmpty ? name[0] : '?',
                  style: const TextStyle(
                    color: AppColors.pinkDeep,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
    );
  }
}
