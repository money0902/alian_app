import 'package:flutter/material.dart';
import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:alian_app_2_0/config/constants.dart';
import 'package:alian_app_2_0/pages/character_media_service.dart';
import 'package:alian_app_2_0/services/user_sync_service.dart';

class VoiceSettingsPage extends StatefulWidget {
  final String characterName;
  const VoiceSettingsPage({super.key, required this.characterName});

  @override
  State<VoiceSettingsPage> createState() => _VoiceSettingsPageState();
}

class _VoiceSettingsPageState extends State<VoiceSettingsPage> {
  String _selectedVoice = '';
  double _speed = 1.0;
  double _gain = 0.0;
  bool _loading = true;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final uid = currentUserId;
    // 先把云端设置拉下来，另一台设备改的音色这里也能看到
    await UserSyncService.instance.pullSetting(
      'voice_${uid}_${widget.characterName}',
    );
    await UserSyncService.instance.pullSetting(
      'voice_speed_${uid}_${widget.characterName}',
    );
    await UserSyncService.instance.pullSetting(
      'voice_gain_${uid}_${widget.characterName}',
    );
    final prefs = await SharedPreferences.getInstance();
    final def = defaultVoiceByCharacter[widget.characterName] ?? 'alex';
    _selectedVoice =
        prefs.getString('voice_${uid}_${widget.characterName}') ?? def;
    _speed =
        prefs.getDouble('voice_speed_${uid}_${widget.characterName}') ?? 1.0;
    _gain = prefs.getDouble('voice_gain_${uid}_${widget.characterName}') ?? 0.0;
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _save() async {
    final uid = currentUserId;
    await UserSyncService.instance.setString(
      'voice_${uid}_${widget.characterName}',
      _selectedVoice,
    );
    await UserSyncService.instance.setDouble(
      'voice_speed_${uid}_${widget.characterName}',
      _speed,
    );
    await UserSyncService.instance.setDouble(
      'voice_gain_${uid}_${widget.characterName}',
      _gain,
    );
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已保存声音设置')));
    }
  }

  Future<void> _reset() async {
    await CharacterMediaService.instance.resetVoice(widget.characterName);
    await _load();
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('已恢复默认音色')));
    }
  }

  Future<void> _test() async {
    setState(() => _testing = true);
    try {
      final res = await CharacterMediaService.instance.generateVoice(
        charName: widget.characterName,
        text: '嗨，这个是我的声音试听哦~',
        voiceOverride: _selectedVoice,
        speedOverride: _speed,
        gainOverride: _gain,
        consumeQuota: false,
      );
      if (!mounted) return;
      if (res == null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('试听失败，请稍后再试')));
      } else {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('已生成试听（${res['seconds']}秒）')));
      }
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    final voices = presetVoices.entries.toList();

    return Scaffold(
      appBar: AppBar(
        backgroundColor: const Color(0xFFFFF4F8),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        title: Text(
          '${widget.characterName} · 声音设置',
          style: const TextStyle(color: AppColors.ink),
        ),
        iconTheme: const IconThemeData(color: AppColors.ink),
        actions: [
          TextButton(
            onPressed: _save,
            child: const Text(
              '保存',
              style: TextStyle(color: AppColors.pinkDeep),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
            '预置音色（CosyVoice2）',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: voices.map((e) {
              final key = e.key;
              final name = e.value;
              final selected = _selectedVoice == key;
              return ChoiceChip(
                label: Text(name),
                selected: selected,
                selectedColor: AppColors.pinkSoft,
                onSelected: (_) {
                  setState(() => _selectedVoice = key);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 24),
          Text(
            '语速：${_speed.toStringAsFixed(2)}x',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          ),
          Slider(
            value: _speed,
            min: 0.8,
            max: 1.3,
            divisions: 10,
            activeColor: AppColors.pinkDeep,
            onChanged: (v) => setState(() => _speed = v),
          ),
          const SizedBox(height: 12),
          Text(
            '音量增益：${_gain.toStringAsFixed(1)} dB',
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
          ),
          Slider(
            value: _gain,
            min: -5,
            max: 5,
            divisions: 10,
            activeColor: AppColors.pinkDeep,
            onChanged: (v) => setState(() => _gain = v),
          ),
          const SizedBox(height: 24),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _testing ? null : _test,
                  icon: _testing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.play_arrow),
                  label: const Text('试听'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _reset,
                  icon: const Icon(Icons.restore),
                  label: const Text('恢复默认'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          const Text(
            '提示：每个角色可独立调音。语音条会用此设置合成，已配置每日上限。',
            style: TextStyle(fontSize: 12, color: AppColors.inkSoft),
          ),
        ],
      ),
    );
  }
}
