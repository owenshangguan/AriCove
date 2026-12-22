// =============================================================================
// 📄 密钥存储.dart
// =============================================================================
// 所属层级：核心层 / 本地存储
// 职责：小体积敏感串（网络存储密码）的本机保险箱。
//
// 设计裁决（如实记录）：
//   · 安卓：走系统 Keystore（原生通道 aricove/secret，AES-GCM，密钥不进 App 目录）。
//   · 桌面端：Flutter 没有现成的系统密钥环，退化为「本机随机密钥 + HMAC-SHA256 流式异或」，
//     只保证**不明文落盘**，不是硬件级保护（真机验收在安卓）。
//   · 任一步失败都不能让保存链路崩：写失败返回 false，读失败返回 null。
// =============================================================================

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';

/// 敏感串本机保险箱（单例）。
class SecretVault {
  SecretVault._();

  static final SecretVault instance = SecretVault._();

  /// 原生通道（安卓 MainActivity 里注册的 SecretBridge）。
  static const MethodChannel _channel = MethodChannel('aricove/secret');

  /// 桌面兜底文件目录（应用文档目录；main 装配时注入）。
  String? _dir;

  /// 注入兜底目录（桌面端必需；安卓端用不到）。
  void attachDir(String dir) => _dir = dir;

  /// 写入一条密钥。返回是否成功（失败不抛异常）。
  Future<bool> write(String key, String value) async {
    try {
      final ok = await _channel
          .invokeMethod<bool>('put', <String, Object?>{'key': key, 'value': value});
      if (ok == true) return true;
    } on MissingPluginException {
      // 桌面：没有原生实现，走兜底。
    } on PlatformException {
      // 原生出错（如 Keystore 不可用）：不要让保存失败。
    }
    return _fallbackWrite(key, value);
  }

  /// 读取一条密钥；没有返回 null。
  Future<String?> read(String key) async {
    try {
      final v = await _channel
          .invokeMethod<String>('get', <String, Object?>{'key': key});
      if (v != null) return v;
    } on MissingPluginException {
      // 桌面
    } on PlatformException {
      // 原生出错：退到兜底文件试一下（可能之前存过）。
    }
    return _fallbackRead(key);
  }

  /// 删除一条密钥（读不到也不报错）。
  Future<void> delete(String key) async {
    try {
      await _channel.invokeMethod<bool>('delete', <String, Object?>{'key': key});
    } on MissingPluginException {
      // 桌面
    } on PlatformException {
      // 忽略
    }
    await _fallbackDelete(key);
  }

  // ── 桌面兜底：随机密钥 + HMAC 流异或（不明文落盘） ──

  File? get _vaultFile {
    final d = _dir;
    return d == null ? null : File('$d/aricove_secrets.json');
  }

  File? get _keyFile {
    final d = _dir;
    return d == null ? null : File('$d/aricove_secrets.key');
  }

  Future<Uint8List?> _keyBytes() async {
    final f = _keyFile;
    if (f == null) return null;
    try {
      if (await f.exists()) {
        final b = await f.readAsBytes();
        if (b.length >= 32) return Uint8List.fromList(b.sublist(0, 32));
      }
      final rnd = Random.secure();
      final made =
          Uint8List.fromList(List<int>.generate(32, (_) => rnd.nextInt(256)));
      await f.writeAsBytes(made, flush: true);
      return made;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, String>> _readVaultMap() async {
    final f = _vaultFile;
    if (f == null) return <String, String>{};
    try {
      if (!await f.exists()) return <String, String>{};
      final decoded = jsonDecode(await f.readAsString());
      final map = <String, String>{};
      if (decoded is Map) {
        decoded.forEach((k, v) {
          if (v is String) map[k.toString()] = v;
        });
      }
      return map;
    } catch (_) {
      return <String, String>{};
    }
  }

  Future<void> _writeVaultMap(Map<String, String> map) async {
    final f = _vaultFile;
    if (f == null) return;
    try {
      await f.writeAsString(jsonEncode(map), flush: true);
    } catch (_) {
      // 兜底也写不下去：只能放弃，卡片仍可用但重启后要重输密码。
    }
  }

  Uint8List _keystream(Uint8List key, Uint8List iv16, int length) {
    final out = BytesBuilder();
    final hmac = Hmac(sha256, key);
    var counter = 0;
    while (out.length < length) {
      final block = Uint8List(20)
        ..setRange(0, 16, iv16)
        ..setRange(16, 20, _u32(counter));
      out.add(hmac.convert(block).bytes);
      counter++;
    }
    return Uint8List.fromList(out.toBytes().sublist(0, length));
  }

  Uint8List _u32(int v) {
    final b = Uint8List(4);
    ByteData.view(b.buffer).setUint32(0, v & 0xffffffff);
    return b;
  }

  Uint8List _xor(Uint8List a, Uint8List b) {
    final out = Uint8List(a.length);
    for (var i = 0; i < a.length; i++) {
      out[i] = a[i] ^ b[i];
    }
    return out;
  }

  Future<bool> _fallbackWrite(String key, String value) async {
    final k = await _keyBytes();
    if (k == null) return false;
    final rnd = Random.secure();
    final iv = Uint8List.fromList(List<int>.generate(16, (_) => rnd.nextInt(256)));
    final plain = Uint8List.fromList(utf8.encode(value));
    final ct = _xor(plain, _keystream(k, iv, plain.length));
    final map = await _readVaultMap();
    map[key] = base64Encode(<int>[...iv, ...ct]);
    await _writeVaultMap(map);
    return true;
  }

  Future<String?> _fallbackRead(String key) async {
    final k = await _keyBytes();
    if (k == null) return null;
    final map = await _readVaultMap();
    final raw = map[key];
    if (raw == null) return null;
    try {
      final bytes = base64Decode(raw);
      if (bytes.length < 17) return null;
      final iv = Uint8List.fromList(bytes.sublist(0, 16));
      final ct = Uint8List.fromList(bytes.sublist(16));
      return utf8.decode(_xor(ct, _keystream(k, iv, ct.length)));
    } catch (_) {
      return null;
    }
  }

  Future<void> _fallbackDelete(String key) async {
    final map = await _readVaultMap();
    if (map.remove(key) != null) await _writeVaultMap(map);
  }
}
