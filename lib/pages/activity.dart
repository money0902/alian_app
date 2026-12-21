import 'package:alian_app_2_0/pages/memory_page.dart';
import 'package:alian_app_2_0/pages/pet_first_page.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/activity_context.dart';
import 'package:alian_app_2_0/services/game_service.dart';
import 'habit_page.dart';
import 'star_calendar.dart';
import 'time_and_me.dart';
import 'pet_main_page.dart';
import 'package:alian_app_2_0/global.dart';
import 'story_list_page.dart';
import 'music_library_page.dart';
import 'changan_page.dart';
import 'games/game_hub_page.dart';
import 'period_page.dart';

class ActivityPage extends StatefulWidget {
  const ActivityPage({super.key});

  @override
  State<ActivityPage> createState() => _ActivityPageState();
}

class _ActivityPageState extends State<ActivityPage> {
  ActivitySnapshot? _snap;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    // 补给：上次玩完没回到活动中心就退出，遗留的对局总结在这里补发
    GameService.instance.flushPendingSummaries();
    _load();
  }

  Future<void> _load() async {
    try {
      final snap = await ActivitySnapshotService.instance.snapshot();
      if (!mounted) return;
      setState(() {
        _snap = snap;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loading = false);
    }
  }

  String _habitSub() {
    final s = _snap;
    if (s == null || s.habitTotal == 0) return '还没添加习惯';
    if (s.habitDone >= s.habitTotal) return '今日已全部打卡 ✓';
    return '今日 ${s.habitDone}/${s.habitTotal} · 还有 ${s.habitTotal - s.habitDone} 项待打卡';
  }

  String _periodSub() {
    final s = _snap;
    return s?.periodText ?? '还没记录';
  }

  String _diarySub() {
    final s = _snap;
    if (s == null) return '写一篇小日记';
    return s.diaryToday ? '今天已写日记 ✓' : '今天还没写';
  }

  String _timeSub() {
    final s = _snap;
    if (s == null || s.focusCount == 0) return '专注一下，和 TA 陪着你';
    return '今天已专注 ${s.focusCount} 个番茄 · ${s.focusMinutes} 分钟';
  }

  String _petSub() {
    final s = _snap;
    if (s == null || s.petPartner == null) return '领养专属小宠，和 TA 一起养';
    if (s.petLowCount > 0) return '有点饿/脏/没心情，去看看吧';
    return '状态还不错，一起玩耍吧';
  }

  String _memorySub() {
    final s = _snap;
    if (s == null || s.memoryCount == 0) return '把属于你们的回忆记下来';
    return '${s.memoryCount} 条回忆，随时翻翻看';
  }

  String _musicSub() {
    final s = _snap;
    if (s == null || s.latestSong == null) return '听首歌，或许 TA 会接一句';
    return '最近在听《${s.latestSong}》';
  }

  String _changanSub() {
    final s = _snap;
    if (s == null || s.changanTotal == 0) return '给关系添一条「常忆」';
    if (s.changanLow > 0) return '${s.changanLow} 项低于警戒线，去关心一下';
    return '状态还好，继续陪伴';
  }

  String _storySub() {
    final s = _snap;
    if (s == null) return '走进你们的故事';
    return '第 ${s.storyProgress} 章 · 已完成 ${s.storyDone} 章';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        title: const Text(
          "活动中心",
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 18,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.2,
          ),
        ),
        elevation: 0,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                children: [
                  // 习惯提醒
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const HabitPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon.png',
                      title: "习惯提醒",
                      subtitle: _habitSub(),
                    ),
                  ),

                  // 经期记录
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const PeriodPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      icon: Icons.water_drop_rounded,
                      title: "经期记录",
                      subtitle: _periodSub(),
                    ),
                  ),

                  // 星辰与我
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const StarCalendarPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon1.png',
                      title: "星辰与我",
                      subtitle: _diarySub(),
                    ),
                  ),

                  // 有我陪伴
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const TimeAndMePage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon2.png',
                      title: "有我陪伴",
                      subtitle: _timeSub(),
                    ),
                  ),

                  // 合养小宠
                  GestureDetector(
                    onTap: () async {
                      final supabase = Supabase.instance.client;

                      try {
                        final data = await supabase
                            .from(tablepets)
                            .select()
                            .eq('user_id', currentUserId)
                            .maybeSingle();

                        if (!mounted) return;

                        if (data != null) {
                          final partner = (data['partner'] ?? '') as String;
                          final petType = (data['pet_type'] ?? '') as String;

                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) => PetMainPage(
                                selectedChar: partner,
                                selectedPet: petType,
                                userId: currentUserId,
                              ),
                            ),
                          );
                          _load();
                        } else {
                          await Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (context) =>
                                  PetFirstPage(userId: currentUserId),
                            ),
                          );
                          _load();
                        }
                      } catch (e) {
                        if (!mounted) return;
                        await Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) =>
                                PetFirstPage(userId: currentUserId),
                          ),
                        );
                        _load();
                      }
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon3.png',
                      title: "合养小宠",
                      subtitle: _petSub(),
                    ),
                  ),

                  //你都记得
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const MemoryPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon4.png',
                      title: "你都记得",
                      subtitle: _memorySub(),
                    ),
                  ),

                  // 主线剧情
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const StoryListPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon5.png',
                      title: "主线剧情",
                      subtitle: _storySub(),
                    ),
                  ),

                  // 与你同行
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const MusicLibraryPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon6.png',
                      title: "与你同行",
                      subtitle: _musicSub(),
                    ),
                  ),

                  // 长安常忆
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const ChanganPage(),
                        ),
                      );
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      imagePath: 'assets/image/icon7.png',
                      title: "长安常忆",
                      subtitle: _changanSub(),
                    ),
                  ),

                  // 与你同游（最后一个入口）
                  GestureDetector(
                    onTap: () async {
                      await Navigator.push(
                        context,
                        MaterialPageRoute(
                          builder: (context) => const GameHubPage(),
                        ),
                      );
                      if (!mounted) return;
                      // 玩完退出、回到活动中心时才做总结：发消息 + 记记忆
                      await GameService.instance.flushPendingSummaries();
                      if (!mounted) return;
                      _load();
                    },
                    behavior: HitTestBehavior.opaque,
                    child: _buildItem(
                      icon: Icons.sports_esports_rounded,
                      title: "与你同游",
                      subtitle: "10 个小游戏 · 可和 TA 们开桌",
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  Widget _buildItem({
    String? imagePath,
    IconData? icon,
    required String title,
    String? subtitle,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        border: Border.all(color: AppColors.pinkLine.withOpacity(0.4)),
        boxShadow: AppShadow.card,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            height: 48,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppRadius.sm),
              child: imagePath != null
                  ? Image.asset(imagePath, fit: BoxFit.cover)
                  : Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [Color(0xFFFFE3EC), Color(0xFFFFF3F7)],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                      ),
                      child: Icon(
                        icon ?? Icons.water_drop_rounded,
                        color: AppColors.pinkDeep,
                        size: 24,
                      ),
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
                if (subtitle != null && subtitle.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      color: AppColors.inkSoft,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const Icon(
            Icons.arrow_forward_ios,
            color: AppColors.inkSoft,
            size: 16,
          ),
        ],
      ),
    );
  }
}
