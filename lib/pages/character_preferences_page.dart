import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/config/character_data.dart';
import 'package:alian_app_2_0/services/morning_service.dart';
import 'package:alian_app_2_0/services/night_service.dart';
import 'package:alian_app_2_0/services/notification_service.dart';
import 'package:alian_app_2_0/services/preferences_service.dart';

/// 单个角色的偏好设置。
///
/// 入口在聊天页右上角菜单。所有开关默认开启，用户按需关闭；
/// 角色级设置只影响这个角色，账号通用设置所有角色共享。
class CharacterPreferencesPage extends StatefulWidget {
  const CharacterPreferencesPage({super.key, required this.characterName});

  final String characterName;

  @override
  State<CharacterPreferencesPage> createState() =>
      _CharacterPreferencesPageState();
}

class _CharacterPreferencesPageState extends State<CharacterPreferencesPage> {
  final PreferencesService _prefs = PreferencesService.instance;

  bool _loading = true;
  int _charId = 0;

  @override
  void initState() {
    super.initState();
    _charId = characterConfigs[widget.characterName]?.dbCharId ?? 0;
    _load();
  }

  Future<void> _load() async {
    if (_charId != 0) {
      await _prefs.refreshFromCloud(_charId);
    } else {
      await _prefs.warmUp();
    }
    if (!mounted) return;
    setState(() => _loading = false);
  }

  Future<void> _setChar(String key, bool value) async {
    if (_charId == 0) return;
    await _prefs.setBool(_charId, key, value);
    if (mounted) setState(() {});
  }

  Future<void> _setGlobal(String key, bool value) async {
    await _prefs.setGlobalBool(key, value);
    // 「早安 / 签到 / 晚安」不只是记一个开关：通知要真的排上 / 撤掉，
    // 否则会出现「开关打开了但没有提醒」或「关了还在弹」。
    switch (key) {
      case PrefKeys.notifyCheckin:
        // 个人中心的签到开关用的是本地 key，这里同步一份，两个页面才不会打架
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool('checkin_reminder_on', value);
        if (value) {
          await NotificationService.instance.scheduleCheckinReminder(hour: 21);
        } else {
          await NotificationService.instance.cancelCheckinReminder();
        }
        break;
      case PrefKeys.notifyMorning:
        if (value) {
          await MorningService.instance.reschedule();
        } else {
          await NotificationService.instance.cancelMorning();
        }
        break;
      case PrefKeys.notifyNight:
        if (value) {
          await NightService.instance.reschedule();
        } else {
          await NotificationService.instance.cancelNight();
        }
        break;
    }
    if (mounted) setState(() {});
  }

  bool _char(String key) => _prefs.boolFor(_charId, key);
  bool _global(String key) => _prefs.globalBool(key);

  /// 默认关闭的账号级开关（签到提醒这类需要用户主动打开的功能）
  bool _globalOffByDefault(String key) =>
      _prefs.globalBool(key, fallback: false);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        title: Text('偏好设置 · ${widget.characterName}'),
        backgroundColor: AppColors.cream,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _hintCard(
                  '下面这些设置只对「${widget.characterName}」生效，'
                  '切换角色后是各自独立的。',
                ),
                const SizedBox(height: 12),
                _sectionTitle('这个角色'),
                _card([
                  _switchTile(
                    icon: Icons.chat_bubble_outline,
                    title: '主动发消息',
                    subtitle: '一段时间没聊天时，TA 会主动找你',
                    value: _char(PrefKeys.autoMessage),
                    onChanged: (v) => _setChar(PrefKeys.autoMessage, v),
                  ),
                  if (_char(PrefKeys.autoMessage)) ...[
                    const Divider(height: 1),
                    _levelTile(),
                  ],
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.notifications_off_outlined,
                    title: '这个角色免打扰',
                    subtitle: '只保留聊天消息，不弹通知',
                    value: !_char(PrefKeys.notifyChar),
                    onChanged: (v) => _setChar(PrefKeys.notifyChar, !v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.account_balance_wallet_outlined,
                    title: '随机转账',
                    subtitle: 'TA 偶尔会主动给你转一点 Love',
                    value: _char(PrefKeys.randomTransfer),
                    onChanged: (v) => _setChar(PrefKeys.randomTransfer, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.phone_in_talk_outlined,
                    title: '主动来电',
                    subtitle: 'TA 偶尔会给你打语音电话',
                    value: _char(PrefKeys.incomingCall),
                    onChanged: (v) => _setChar(PrefKeys.incomingCall, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.photo_camera_outlined,
                    title: '发图片',
                    subtitle: '允许 TA 发随手拍 / 生活照',
                    value: _char(PrefKeys.sendPhoto),
                    onChanged: (v) => _setChar(PrefKeys.sendPhoto, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.mic_none,
                    title: '发语音',
                    subtitle: '允许 TA 用语音条回复',
                    value: _char(PrefKeys.sendVoice),
                    onChanged: (v) => _setChar(PrefKeys.sendVoice, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.wb_sunny_outlined,
                    title: '生活播报',
                    subtitle: '天气、情绪、纪念日之类的关心',
                    value: _char(PrefKeys.lifeBroadcast),
                    onChanged: (v) => _setChar(PrefKeys.lifeBroadcast, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.wb_twilight_outlined,
                    title: '早安问候',
                    subtitle: '每天早上给你发一条早安',
                    value: _char(PrefKeys.morningGreeting),
                    onChanged: (v) => _setChar(PrefKeys.morningGreeting, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.public_outlined,
                    title: '自动发朋友圈',
                    subtitle: 'TA 会自己发一些日常动态',
                    value: _char(PrefKeys.momentsAutoPost),
                    onChanged: (v) => _setChar(PrefKeys.momentsAutoPost, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.favorite_border,
                    title: '朋友圈互动',
                    subtitle: '你发动态时，TA 会点赞或评论',
                    value: _char(PrefKeys.momentsReact),
                    onChanged: (v) => _setChar(PrefKeys.momentsReact, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.forum_outlined,
                    title: '角色之间互动',
                    subtitle: 'TA 会给其他角色的动态点赞或留言',
                    value: _char(PrefKeys.momentsCrossComment),
                    onChanged: (v) => _setChar(PrefKeys.momentsCrossComment, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.done_all,
                    title: '已读回执',
                    subtitle: '聊天底部显示「已读」',
                    value: _char(PrefKeys.readReceipt),
                    onChanged: (v) => _setChar(PrefKeys.readReceipt, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.more_horiz,
                    title: '正在输入',
                    subtitle: 'TA 回复前显示「正在输入…」',
                    value: _char(PrefKeys.typingIndicator),
                    onChanged: (v) => _setChar(PrefKeys.typingIndicator, v),
                  ),
                ]),
                const SizedBox(height: 20),
                _sectionTitle('账号通用（所有角色共享）'),
                _card([
                  _switchTile(
                    icon: Icons.groups_outlined,
                    title: '群聊环境消息',
                    subtitle: '角色之间自己闲聊几句（每天最多 2 条）',
                    value: _global(PrefKeys.groupAmbient),
                    onChanged: (v) => _setGlobal(PrefKeys.groupAmbient, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.lightbulb_outline,
                    title: '群聊话题',
                    subtitle: '群聊冷场时，角色主动抛话题',
                    value: _global(PrefKeys.groupTopic),
                    onChanged: (v) => _setGlobal(PrefKeys.groupTopic, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.assessment_outlined,
                    title: '自动生成周报',
                    subtitle: '每周自动整理一次聊天回顾',
                    value: _global(PrefKeys.weeklyReport),
                    onChanged: (v) => _setGlobal(PrefKeys.weeklyReport, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.notifications_active_outlined,
                    title: '私聊通知',
                    subtitle: '角色私聊来消息时弹通知',
                    value: _global(PrefKeys.notifyPrivate),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyPrivate, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.groups,
                    title: '群聊通知',
                    subtitle: '家族群有新消息时弹通知',
                    value: _global(PrefKeys.notifyGroup),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyGroup, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.wb_sunny,
                    title: '早安通知',
                    subtitle: '早上的问候也弹出通知',
                    value: _global(PrefKeys.notifyMorning),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyMorning, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.event_available_outlined,
                    title: '签到提醒',
                    subtitle: '每天固定时间提醒签到',
                    value: _globalOffByDefault(PrefKeys.notifyCheckin),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyCheckin, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.assignment_outlined,
                    title: '周报通知',
                    subtitle: '周报生成后提醒你看',
                    value: _global(PrefKeys.notifyWeekly),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyWeekly, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.checklist,
                    title: '习惯提醒',
                    subtitle: '到点让角色提醒你完成习惯',
                    value: _global(PrefKeys.notifyHabit),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyHabit, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.water_drop_outlined,
                    title: '经期提醒',
                    subtitle: '经期前后让角色多关心你一点',
                    value: _global(PrefKeys.notifyPeriod),
                    onChanged: (v) => _setGlobal(PrefKeys.notifyPeriod, v),
                  ),
                  const Divider(height: 1),
                  _switchTile(
                    icon: Icons.visibility_off_outlined,
                    title: '隐藏通知内容',
                    subtitle: '开启后通知里不显示具体消息',
                    value: !_global(PrefKeys.notifyShowContent),
                    onChanged: (v) =>
                        _setGlobal(PrefKeys.notifyShowContent, !v),
                  ),
                ]),
                const SizedBox(height: 20),
                Center(
                  child: Text(
                    '所有开关默认开启，关掉只影响对应功能，不会删除已有数据',
                    style: TextStyle(
                      fontSize: 12,
                      color: AppColors.inkSoft.withValues(alpha: 0.8),
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
    );
  }

  Widget _levelTile() {
    final level = _prefs.levelFor(_charId);
    Widget chip(String value, String label) {
      final selected = level == value;
      return Padding(
        padding: const EdgeInsets.only(right: 8),
        child: ChoiceChip(
          label: Text(label, style: const TextStyle(fontSize: 13)),
          selected: selected,
          onSelected: (_) async {
            await _prefs.setLevel(_charId, value);
            if (mounted) setState(() {});
          },
          selectedColor: AppColors.pinkDeep.withValues(alpha: 0.16),
          showCheckmark: false,
          labelStyle: TextStyle(
            color: selected ? AppColors.pinkDeep : AppColors.ink,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.speed, size: 20, color: AppColors.inkSoft),
              const SizedBox(width: 12),
              const Text('主动频率', style: TextStyle(fontSize: 15)),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              chip(PreferencesService.levelLow, '低频'),
              chip(PreferencesService.levelNormal, '标准'),
              chip(PreferencesService.levelHigh, '高频'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _switchTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SwitchListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      secondary: Icon(icon, size: 20, color: AppColors.inkSoft),
      title: Text(title, style: const TextStyle(fontSize: 15)),
      subtitle: Text(
        subtitle,
        style: const TextStyle(fontSize: 12, color: AppColors.inkSoft),
      ),
      value: value,
      onChanged: onChanged,
      activeThumbColor: AppColors.pinkDeep,
    );
  }

  Widget _sectionTitle(String text) {
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.inkSoft,
        ),
      ),
    );
  }

  Widget _card(List<Widget> children) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppRadius.lg),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0F000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Column(children: children),
    );
  }

  Widget _hintCard(String text) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.pinkDeep.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Row(
        children: [
          Icon(
            Icons.tune,
            size: 18,
            color: AppColors.pinkDeep.withValues(alpha: 0.8),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.5,
                color: AppColors.inkSoft,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
