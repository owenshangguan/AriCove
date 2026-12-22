// =============================================================================
// 📄 网络存储仓库.dart
// =============================================================================
// 所属层级：数据层 / 取数仓库
// 职责：网络存储快捷入口的持久化 + 连接探测 + 点卡片时的“激活”。
//
// 关键设计：
//   · 卡片列表（名称/类型/地址/上次状态）存普通设置存储（非敏感）。
//   · 密码存系统 keystore（SecretVault），JSON 里只留 hasSecret 标记。
//   · “点卡片直连”不做一套新的浏览链路：先把该条目的配置激活到
//     SettingsKeys.webdav / SettingsKeys.smb（浏览页与播放链路只认这两个键），
//     再进已有的浏览页——避免两套配置源各说各话。
//   · 错误分类：认证失败 / 网络不可达 / 路径不存在，三类分开给文案。
// =============================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/本地存储/密钥存储.dart';
import '../数据模型/网络存储模型.dart';
import 'smb仓库.dart';

/// 网络存储快捷入口仓库。
class NetworkStorageStore {
  NetworkStorageStore._();

  /// 密码在 keystore 里的键（按条目 id）。
  static String _secretKey(String id) => 'netstorage/$id/pass';

  /// 读取全部卡片（没存过返回空列表）。
  static Future<List<NetworkStorageEntry>> loadAll() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const <NetworkStorageEntry>[];
    try {
      final raw = await store.readJson(SettingsKeys.networkStorages);
      if (raw is! List) return const <NetworkStorageEntry>[];
      final out = <NetworkStorageEntry>[];
      for (final item in raw) {
        if (item is Map) out.add(NetworkStorageEntry.fromJson(item));
      }
      return out;
    } catch (_) {
      return const <NetworkStorageEntry>[];
    }
  }

  /// 写入全部卡片。
  static Future<void> saveAll(List<NetworkStorageEntry> entries) async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    await store.writeJson(
      SettingsKeys.networkStorages,
      <Object?>[for (final e in entries) e.toJson()],
    );
  }

  static Future<void> writePassword(String id, String pass) =>
      SecretVault.instance.write(_secretKey(id), pass);

  static Future<String?> readPassword(String id) =>
      SecretVault.instance.read(_secretKey(id));

  static Future<void> deletePassword(String id) =>
      SecretVault.instance.delete(_secretKey(id));

  /// 把某条入口的配置激活成“当前生效配置”（密码从 keystore 取回）。
  static Future<void> activate(NetworkStorageEntry entry) async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    final pass = await readPassword(entry.id) ?? '';
    final cfg = entry.config;
    if (entry.kind == NetworkStorageKind.webdav) {
      await store.writeJson(SettingsKeys.webdav, <String, Object?>{
        'url': cfg['url'] ?? '',
        'user': cfg['user'] ?? '',
        'pass': pass,
      });
    } else {
      await store.writeJson(SettingsKeys.smb, <String, Object?>{
        'host': cfg['host'] ?? '',
        'port': int.tryParse(cfg['port'] ?? '') ?? 445,
        'share': cfg['share'] ?? '',
        'sub': cfg['sub'] ?? '',
        'user': cfg['user'] ?? '',
        'pass': pass,
        'domain': cfg['domain'] ?? '',
      });
    }
  }

  /// 探测一条入口能不能连上（带密码）。
  static Future<NetworkStorageStatus> probe(NetworkStorageEntry entry) async {
    final pass = await readPassword(entry.id) ?? '';
    if (entry.kind == NetworkStorageKind.webdav) {
      return _probeWebdav(entry, pass);
    }
    return _probeSmb(entry, pass);
  }

  // ── WebDAV：PROPFIND Depth:0，按 HTTP 状态码分类 ──
  static Future<NetworkStorageStatus> _probeWebdav(
      NetworkStorageEntry entry, String pass) async {
    final rawUrl = (entry.config['url'] ?? '').trim();
    if (rawUrl.isEmpty) return NetworkStorageStatus.pathMissing;
    final base = rawUrl.replaceAll(RegExp(r'/+$'), '');
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 6);
    try {
      final req = await client.openUrl('PROPFIND', Uri.parse('$base/'));
      final user = entry.config['user'] ?? '';
      if (user.isNotEmpty || pass.isNotEmpty) {
        req.headers.set(
            'Authorization',
            'Basic ${base64Encode(utf8.encode('$user:$pass'))}');
      }
      req.headers.set('Depth', '0');
      final res = await req.close().timeout(const Duration(seconds: 10));
      await res.drain<void>();
      if (res.statusCode == 207 || res.statusCode == 200) {
        return NetworkStorageStatus.ok;
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        return NetworkStorageStatus.authFailed;
      }
      if (res.statusCode == 404) return NetworkStorageStatus.pathMissing;
      if (res.statusCode >= 500) return NetworkStorageStatus.unreachable;
      // 405/400 之类：服务器在，但不像是 WebDAV（地址填错到普通网页）。
      return NetworkStorageStatus.pathMissing;
    } on SocketException {
      return NetworkStorageStatus.unreachable;
    } on TimeoutException {
      return NetworkStorageStatus.unreachable;
    } on HandshakeException {
      return NetworkStorageStatus.unreachable;
    } on FormatException {
      // 地址格式不对（没写 http:// 等）。
      return NetworkStorageStatus.pathMissing;
    } catch (_) {
      return NetworkStorageStatus.unreachable;
    } finally {
      client.close(force: true);
    }
  }

  // ── SMB / NAS：复用 smb_connect 的登录探测，按异常文案分类 ──
  static Future<NetworkStorageStatus> _probeSmb(
      NetworkStorageEntry entry, String pass) async {
    final cfg = SmbConfig(
      host: (entry.config['host'] ?? '').trim(),
      port: int.tryParse(entry.config['port'] ?? '') ?? 445,
      share: (entry.config['share'] ?? '').trim(),
      subPath: (entry.config['sub'] ?? '').trim(),
      user: entry.config['user'] ?? '',
      pass: pass,
      domain: entry.config['domain'] ?? '',
    );
    if (!cfg.isConfigured) return NetworkStorageStatus.pathMissing;
    final client = SmbClient(cfg);
    try {
      await client.testConnection();
      return NetworkStorageStatus.ok;
    } on PrivateStorageException catch (e) {
      return _classifySmb(e.message);
    } catch (e) {
      return _classifySmb('$e');
    } finally {
      await client.close();
    }
  }

  /// SMB 异常文案 → 三类错误（smb_connect 的原生文案不稳定，只能按关键词归）。
  static NetworkStorageStatus _classifySmb(String message) {
    final m = message.toLowerCase();
    if (m.contains('密码') ||
        m.contains('账号') ||
        m.contains('认证') ||
        m.contains('登录取') ||
        m.contains('password') ||
        m.contains('logon') ||
        m.contains('auth')) {
      return NetworkStorageStatus.authFailed;
    }
    if (m.contains('共享') ||
        m.contains('路径') ||
        m.contains('不存在') ||
        m.contains('share') ||
        m.contains('not found')) {
      return NetworkStorageStatus.pathMissing;
    }
    return NetworkStorageStatus.unreachable;
  }
}
