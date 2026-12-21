import 'dart:convert';
import 'dart:io';

import 'package:alian_app_2_0/config/secret_vault.dart';

/// 本地密钥保险箱管理工具（Windows DPAPI）。
///
/// 用法（在项目根目录执行）：
///   dart tool/secrets_tool.dart set          交互式录入 / 更新密钥（回车保留原值）
///   dart tool/secrets_tool.dart set --stdin  从标准输入读取 JSON（脚本用）
///   dart tool/secrets_tool.dart show         查看当前配置（打码）
///   dart tool/secrets_tool.dart status       只显示是否已配置
///   dart tool/secrets_tool.dart clear        删除保险箱文件
///
/// 保险箱文件位置：`%APPDATA%\alian_app\secrets.dat`（DPAPI 加密，仅当前 Windows 用户可解密），
/// **不在项目目录、不会被 git 或打包带走**。
void main(List<String> args) {
  final cmd = args.isEmpty ? 'set' : args.first.toLowerCase();

  if (!Platform.isWindows) {
    stderr.writeln('当前系统不是 Windows，DPAPI 加密保险箱只在 Windows 上可用。');
    exitCode = 1;
    return;
  }

  switch (cmd) {
    case 'set':
      _set(fromStdin: args.contains('--stdin'));
      break;
    case 'show':
      _show();
      break;
    case 'status':
      _status();
      break;
    case 'clear':
      final ok = SecretVault.deleteVault();
      stdout.writeln(ok ? '已删除保险箱文件。' : '保险箱文件本来就不存在。');
      break;
    default:
      stdout.writeln('用法: dart tool/secrets_tool.dart [set|show|status|clear]');
  }
}

void _set({required bool fromStdin}) {
  if (fromStdin) {
    final raw = stdin.readLineSync() ?? '';
    Map<String, String> incoming;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException('不是 JSON 对象');
      incoming = {
        for (final e in decoded.entries) e.key.toString(): '${e.value}'.trim(),
      };
    } catch (e) {
      stderr.writeln('标准输入不是合法 JSON：$e');
      exitCode = 1;
      return;
    }
    final values = {
      'siliconflowApiKey': incoming['siliconflowApiKey'] ?? '',
      'supabaseUrl': incoming['supabaseUrl'] ?? '',
      'supabaseAnonKey': incoming['supabaseAnonKey'] ?? '',
    };
    final ok = SecretVault.writeVault(values);
    stdout.writeln(ok
        ? '已写入保险箱：${SecretVault.vaultFile()!.path}'
        : '写入失败（DPAPI 返回错误）。');
    exitCode = ok ? 0 : 1;
    return;
  }

  final current = SecretVault.readVault();
  stdout.writeln('录入密钥（直接回车 = 保留当前值；输入 -  = 清空该项）：');

  String ask(String label, String key, {bool mask = true}) {
    final cur = current[key] ?? '';
    final shown = cur.isEmpty ? '(未设置)' : (mask ? _mask(cur) : cur);
    stdout.write('$label [当前 $shown]: ');
    final line = stdin.readLineSync();
    if (line == null) return cur;
    final v = line.trim();
    if (v == '-') return '';
    if (v.isEmpty) return cur;
    return v;
  }

  final values = {
    'siliconflowApiKey': ask('硅基流动 API Key', 'siliconflowApiKey'),
    'supabaseUrl': ask('Supabase URL', 'supabaseUrl', mask: false),
    'supabaseAnonKey': ask('Supabase anon key', 'supabaseAnonKey'),
  };

  final ok = SecretVault.writeVault(values);
  stdout.writeln(ok
      ? '已加密写入：${SecretVault.vaultFile()!.path}'
      : '写入失败（DPAPI 返回错误）。');
  exitCode = ok ? 0 : 1;
}

void _show() {
  final values = SecretVault.readVault();
  if (values.isEmpty) {
    stdout.writeln('保险箱为空或无法解密（可能换了 Windows 账号 / 电脑）。');
    return;
  }
  stdout.writeln('保险箱文件：${SecretVault.vaultFile()!.path}');
  stdout.writeln('siliconflowApiKey : ${_mask(values['siliconflowApiKey'] ?? '')}');
  stdout.writeln('supabaseUrl       : ${values['supabaseUrl'] ?? ''}');
  stdout.writeln('supabaseAnonKey   : ${_mask(values['supabaseAnonKey'] ?? '')}');
}

void _status() {
  final values = SecretVault.readVault();
  stdout.writeln(values.isEmpty ? '未配置（解锁失败或文件不存在）' : '已配置（可解密）');
}

String _mask(String v) {
  if (v.isEmpty) return '(未设置)';
  if (v.length <= 10) return '****';
  return '${v.substring(0, 4)}…${v.substring(v.length - 4)}';
}
