import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// Windows DPAPI 的数据块结构（DATA_BLOB）。
final class _DataBlob extends Struct {
  @Uint32()
  external int cbData;

  external Pointer<Uint8> pbData;
}

typedef _CryptProtectDataNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Utf16> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptProtectDataDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Utf16> szDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _CryptUnprotectDataNative = Int32 Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Pointer<Utf16>> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  Uint32 dwFlags,
  Pointer<_DataBlob> pDataOut,
);
typedef _CryptUnprotectDataDart = int Function(
  Pointer<_DataBlob> pDataIn,
  Pointer<Pointer<Utf16>> ppszDataDescr,
  Pointer<_DataBlob> pOptionalEntropy,
  Pointer<Void> pvReserved,
  Pointer<Void> pPromptStruct,
  int dwFlags,
  Pointer<_DataBlob> pDataOut,
);

typedef _LocalFreeNative = Pointer<Void> Function(Pointer<Void> hMem);
typedef _LocalFreeDart = Pointer<Void> Function(Pointer<Void> hMem);

/// 运行时密钥保险箱（Windows DPAPI）。
///
/// 仓库和项目目录里**不保存任何明文或密文的密钥文件**：
/// - 密钥以 JSON 形式由 [writeVault] 用 Windows DPAPI 加密后，写到当前 Windows 用户的应用数据目录
///   `%APPDATA%\alian_app\secrets.dat`；
/// - DPAPI 密钥绑定"当前 Windows 账号 + 这台电脑"，换账号、换电脑、把项目打包发给别人都无法解密；
/// - App 启动时 [unlock] 在内存中解密，退出即消失；
/// - 没有密钥文件时（新电脑 / 非 Windows 平台）所有值返回空字符串，App 以离线模式启动
///   （云端登录、同步、AI 直连不可用）。
///
/// 重新写入密钥：`dart tool/secrets_tool.dart set`。
class SecretVault {
  SecretVault._();

  static const String _entropyText = 'money0902.alian_app.secret_vault.v1';
  static const String _appDataFolder = 'alian_app';
  static const String _fileName = 'secrets.dat';

  static Map<String, String> _values = const {};
  static bool _unlocked = false;

  static bool get isUnlocked => _unlocked && _values.isNotEmpty;

  /// 硅基流动 API Key
  static String get siliconflowApiKey => _values['siliconflowApiKey'] ?? '';

  /// Supabase 项目地址
  static String get supabaseUrl => _values['supabaseUrl'] ?? '';

  /// Supabase anon / publishable key
  static String get supabaseAnonKey => _values['supabaseAnonKey'] ?? '';

  /// 保险箱文件路径：`%APPDATA%\alian_app\secrets.dat`（非 Windows 为 null）。
  static File? vaultFile() {
    if (!Platform.isWindows) return null;
    final appData = Platform.environment['APPDATA'];
    if (appData == null || appData.trim().isEmpty) return null;
    return File('$appData${Platform.pathSeparator}$_appDataFolder'
        '${Platform.pathSeparator}$_fileName');
  }

  /// 启动时调用：从 DPAPI 密文文件解密到内存。失败/不存在时静默降级为空值。
  static void unlock() {
    if (_unlocked) return;
    _unlocked = true;
    _values = const {};
    try {
      final file = vaultFile();
      if (file == null || !file.existsSync()) return;
      final raw = base64Decode(file.readAsStringSync().trim());
      final plain = _dpapi(raw, protect: false);
      if (plain == null) return;
      final decoded = jsonDecode(utf8.decode(plain));
      if (decoded is! Map) return;
      _values = {
        for (final e in decoded.entries)
          if (e.value is String) e.key.toString(): e.value as String,
      };
    } catch (_) {
      _values = const {};
    }
  }

  static void clearMemory() {
    _values = const {};
    _unlocked = false;
  }

  /// 加密并写入保险箱文件。仅 Windows 可用，成功返回 true。
  static bool writeVault(Map<String, String> values) {
    if (!Platform.isWindows) return false;
    final file = vaultFile();
    if (file == null) return false;
    final plain = utf8.encode(jsonEncode(values));
    final encrypted = _dpapi(plain, protect: true);
    if (encrypted == null) return false;
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(base64Encode(encrypted), flush: true);
    _values = Map<String, String>.from(values);
    _unlocked = true;
    return true;
  }

  static bool deleteVault() {
    final file = vaultFile();
    if (file == null || !file.existsSync()) return false;
    file.deleteSync();
    clearMemory();
    return true;
  }

  /// 从磁盘重新读取并解密，供 `tool/secrets_tool.dart show` 校验使用。
  static Map<String, String> readVault() {
    clearMemory();
    unlock();
    return Map<String, String>.from(_values);
  }

  static List<int>? _dpapi(List<int> input, {required bool protect}) {
    if (!Platform.isWindows) return null;
    final crypt32 = DynamicLibrary.open('crypt32.dll');
    final kernel32 = DynamicLibrary.open('kernel32.dll');
    final cryptProtect = crypt32.lookupFunction<_CryptProtectDataNative,
        _CryptProtectDataDart>('CryptProtectData');
    final cryptUnprotect = crypt32.lookupFunction<_CryptUnprotectDataNative,
        _CryptUnprotectDataDart>('CryptUnprotectData');
    final localFree =
        kernel32.lookupFunction<_LocalFreeNative, _LocalFreeDart>('LocalFree');

    final entropy = utf8.encode(_entropyText);
    final inBuf = calloc<Uint8>(input.isEmpty ? 1 : input.length);
    final inBlob = calloc<_DataBlob>();
    final entBuf = calloc<Uint8>(entropy.length);
    final entBlob = calloc<_DataBlob>();
    final outBlob = calloc<_DataBlob>();

    try {
      if (input.isNotEmpty) {
        inBuf.asTypedList(input.length).setAll(0, input);
      }
      inBlob.ref.cbData = input.length;
      inBlob.ref.pbData = inBuf;

      entBuf.asTypedList(entropy.length).setAll(0, entropy);
      entBlob.ref.cbData = entropy.length;
      entBlob.ref.pbData = entBuf;

      // CRYPTPROTECT_UI_FORBIDDEN = 0x1，不弹任何系统对话框
      final int rc;
      if (protect) {
        rc = cryptProtect(inBlob, nullptr, entBlob, nullptr, nullptr, 0x1,
            outBlob);
      } else {
        rc = cryptUnprotect(inBlob, nullptr, entBlob, nullptr, nullptr, 0x1,
            outBlob);
      }
      if (rc == 0) return null;

      try {
        final len = outBlob.ref.cbData;
        if (len == 0 || outBlob.ref.pbData == nullptr) return <int>[];
        return List<int>.from(outBlob.ref.pbData.asTypedList(len));
      } finally {
        localFree(outBlob.ref.pbData.cast<Void>());
      }
    } finally {
      calloc.free(inBuf);
      calloc.free(inBlob);
      calloc.free(entBuf);
      calloc.free(entBlob);
      calloc.free(outBlob);
    }
  }
}
