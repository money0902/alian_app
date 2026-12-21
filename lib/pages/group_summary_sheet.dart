import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/story_config.dart';
import 'package:alian_app_2_0/global.dart';
import 'package:flutter/material.dart';

import 'group_members_page.dart';
import 'group_relations.dart';

/// 群聊右上角的「这个群」汇总：
/// 先用一段话把这个群的关系讲清楚，再把每个人数据库里的人设摘一行出来，
/// 让人点开就知道「谁是谁、为什么在这个群里」。
Future<void> showGroupSummary(
  BuildContext context, {
  required Map<String, dynamic> profiles,
}) {
  // 提前拿到外层 Navigator：sheet 关闭后它自己的 context 就失效了
  final navigator = Navigator.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => GroupSummarySheet(profiles: profiles, navigator: navigator),
  );
}

class GroupSummarySheet extends StatelessWidget {
  const GroupSummarySheet({
    super.key,
    required this.profiles,
    required this.navigator,
  });

  final Map<String, dynamic> profiles;
  final NavigatorState navigator;

  Color _statusColor(String status) {
    switch (status) {
      case 'online':
        return const Color(0xFF57A867);
      case 'busy':
        return const Color(0xFFE5A23A);
      default:
        return AppColors.inkSoft;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case 'online':
        return '在线';
      case 'busy':
        return '忙碌';
      default:
        return '离线';
    }
  }

  @override
  Widget build(BuildContext context) {
    final names = groupMembers.keys.toList();
    final online = names.where((n) => getCharacterStatus(n) == 'online').length;

    return DraggableScrollableSheet(
      initialChildSize: 0.74,
      minChildSize: 0.45,
      maxChildSize: 0.94,
      expand: false,
      builder: (_, scrollController) {
        return Container(
          decoration: const BoxDecoration(
            color: AppColors.white,
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(AppRadius.lg),
            ),
          ),
          child: ListView(
            controller: scrollController,
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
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
              const SizedBox(height: 16),
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '这个群',
                          style: TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w600,
                            color: AppColors.ink,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Alian家族群聊 · 一段话说清谁是谁',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close, color: AppColors.inkSoft),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // 头像横向排一排，顺便标出谁在线
              SizedBox(
                height: 68,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: names.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (context, index) {
                    final name = names[index];
                    final status = getCharacterStatus(name);
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Stack(
                          clipBehavior: Clip.none,
                          children: [
                            _avatar(name, 42),
                            Positioned(
                              right: -1,
                              bottom: -1,
                              child: Container(
                                width: 12,
                                height: 12,
                                decoration: BoxDecoration(
                                  color: _statusColor(status),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: AppColors.white,
                                    width: 2,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          nicknameOf(name),
                          style: const TextStyle(
                            fontSize: 10.5,
                            color: AppColors.inkSoft,
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 14),

              // 群像总结
              Container(
                padding: const EdgeInsets.all(15),
                decoration: BoxDecoration(
                  color: AppColors.pinkSoft,
                  borderRadius: BorderRadius.circular(AppRadius.md),
                ),
                child: Text(
                  _overview(online),
                  style: const TextStyle(
                    fontSize: 13.5,
                    height: 1.7,
                    color: AppColors.ink,
                  ),
                ),
              ),
              const SizedBox(height: 18),

              Row(
                children: [
                  const Text(
                    '各自的人设',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.inkSoft,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    '来自角色设定',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.inkSoft.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              ...names.map((name) {
                final member = groupMembers[name]!;
                final status = getCharacterStatus(name);
                final statusText = getCharacterStatusText(name);
                final persona = personaLine(profiles[name]);

                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(AppRadius.md),
                    onTap: () {
                      Navigator.pop(context);
                      navigator.push(
                        MaterialPageRoute(
                          builder: (_) => GroupMembersPage(profiles: profiles),
                        ),
                      );
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.cream,
                        borderRadius: BorderRadius.circular(AppRadius.md),
                        border: Border.all(color: AppColors.line, width: 0.6),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _avatar(name, 40),
                          const SizedBox(width: 11),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Text(
                                      member.nickname,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                        color: AppColors.ink,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      statusText.isEmpty
                                          ? _statusLabel(status)
                                          : '${_statusLabel(status)} · $statusText',
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: _statusColor(status),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  persona.isEmpty ? member.tagline : persona,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    height: 1.45,
                                    color: AppColors.inkSoft,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  '和你：${member.withUser}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.pinkDeep,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const Padding(
                            padding: EdgeInsets.only(top: 2, left: 4),
                            child: Icon(
                              Icons.chevron_right,
                              size: 17,
                              color: AppColors.inkSoft,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              }),

              const SizedBox(height: 4),
              OutlinedButton(
                onPressed: () {
                  Navigator.pop(context);
                  navigator.push(
                    MaterialPageRoute(
                      builder: (_) => GroupMembersPage(profiles: profiles),
                    ),
                  );
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.pinkDeep,
                  side: const BorderSide(color: AppColors.pinkLine),
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(AppRadius.pill),
                  ),
                ),
                child: const Text('看每个人和彼此的关系'),
              ),
            ],
          ),
        );
      },
    );
  }

  String _overview(int online) {
    return '这个群七个人，中心是你。'
        '莉莉是你身边的人，也是你的下属，温柔、黏你；'
        '言伶跟你关系最好，永远笑着，把话说得很妥当；'
        '陈斯年和司木楠是同父异母的兄弟——一个冷硬的总裁，一个嘴硬的驻场歌手，'
        '这是群里唯一一条私人关系，两个人都很少主动提；'
        '沈颜、谢意、白昇都是因为你才认识彼此，客气、有分寸，不深交。'
        '现在 $online 个人在线。';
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
