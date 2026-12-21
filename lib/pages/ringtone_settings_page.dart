import 'package:alian_app_2_0/config/app_theme.dart';
import 'package:alian_app_2_0/services/ringtone_service.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 铃声设置：TA 的铃声（来电）/ 我的铃声（去电回铃）
class RingtoneSettingsPage extends StatefulWidget {
  const RingtoneSettingsPage({super.key});

  @override
  State<RingtoneSettingsPage> createState() => _RingtoneSettingsPageState();
}

class _RingtoneSettingsPageState extends State<RingtoneSettingsPage> {
  String _incoming = '';
  String _outgoing = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final incoming = await RingtoneService.instance.incoming();
    final outgoing = await RingtoneService.instance.outgoing();
    if (!mounted) return;
    setState(() {
      _incoming = incoming;
      _outgoing = outgoing;
      _loading = false;
    });
  }

  Future<void> _pickFile({required bool incoming}) async {
    PlatformFile? picked;
    try {
      picked = await FilePicker.pickFile(type: FileType.audio);
    } catch (e) {
      debugPrint('选择音频失败: $e');
    }
    final path = picked?.path;
    if (path == null || path.isEmpty) return;
    final value = await RingtoneService.instance.importFile(path);
    if (value == null) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('这个文件读不了，换一个试试')));
      }
      return;
    }
    await _setValue(incoming: incoming, value: value);
  }

  Future<void> _setValue({
    required bool incoming,
    required String value,
  }) async {
    if (incoming) {
      await RingtoneService.instance.setIncoming(value);
    } else {
      await RingtoneService.instance.setOutgoing(value);
    }
    if (!mounted) return;
    setState(() {
      if (incoming) {
        _incoming = value;
      } else {
        _outgoing = value;
      }
    });
    if (value.isEmpty) {
      await RingtoneService.instance.stop();
    } else {
      await RingtoneService.instance.preview(value);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.cream,
      appBar: AppBar(
        backgroundColor: AppColors.cream,
        elevation: 0,
        centerTitle: true,
        title: const Text(
          '铃声',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                _tip(),
                const SizedBox(height: 14),
                _section(
                  title: 'TA 的铃声',
                  subtitle: '对方打给你时的响铃',
                  incoming: true,
                  value: _incoming,
                ),
                const SizedBox(height: 14),
                _section(
                  title: '我的铃声',
                  subtitle: '你打给对方时听到的回铃音',
                  incoming: false,
                  value: _outgoing,
                ),
              ],
            ),
    );
  }

  Widget _tip() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: const Text(
        '没有合适的铃声就先留空（静音），以后把音频文件放进 assets/music/ 或直接从这里选本机文件都可以。',
        style: TextStyle(fontSize: 12, height: 1.6, color: AppColors.inkSoft),
      ),
    );
  }

  Widget _section({
    required String title,
    required String subtitle,
    required bool incoming,
    required String value,
  }) {
    final hasFileValue = value.startsWith('file:');
    return Container(
      decoration: BoxDecoration(
        color: AppColors.white,
        borderRadius: BorderRadius.circular(AppRadius.md),
        boxShadow: AppShadow.card,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.inkSoft,
                        ),
                      ),
                    ],
                  ),
                ),
                TextButton.icon(
                  onPressed: value.isEmpty
                      ? null
                      : () => RingtoneService.instance.preview(value),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('试听'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.pinkDeep,
                  ),
                ),
              ],
            ),
          ),
          _option(
            label: '静音',
            value: '',
            groupValue: value,
            incoming: incoming,
          ),
          for (final item in RingtoneService.builtin)
            _option(
              label: '${item['label']}（内置）',
              value: item['value']!,
              groupValue: value,
              incoming: incoming,
            ),
          if (hasFileValue)
            _option(
              label: '${RingtoneService.labelOf(value)}（本机）',
              value: value,
              groupValue: value,
              incoming: incoming,
            ),
          ListTile(
            dense: true,
            leading: const Icon(
              Icons.folder_open_rounded,
              size: 20,
              color: AppColors.inkSoft,
            ),
            title: const Text(
              '从本机选择音频…',
              style: TextStyle(fontSize: 14, color: AppColors.ink),
            ),
            onTap: () => _pickFile(incoming: incoming),
          ),
          const SizedBox(height: 6),
        ],
      ),
    );
  }

  Widget _option({
    required String label,
    required String value,
    required String groupValue,
    required bool incoming,
  }) {
    final selected = value == groupValue;
    return RadioListTile<String>(
      value: value,
      groupValue: groupValue,
      dense: true,
      activeColor: AppColors.pinkDeep,
      title: Text(
        label,
        style: TextStyle(
          fontSize: 14,
          color: selected ? AppColors.pinkDeep : AppColors.ink,
          fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
        ),
      ),
      onChanged: (v) => _setValue(incoming: incoming, value: v ?? ''),
    );
  }
}
