// 数据层/取数仓库：SMB / NAS 只读访问（v0.18.0）。
//
// 为什么用第三方库：SMB2 协议需要 NTLMv2 会话建立与签名，自写风险高；用
// `smb_connect`（Apache-2.0，纯 Dart，无原生库）只读浏览与流式读文件。
// 该库默认只连 445；本仓库用本地补丁版（third_party/smb_connect）支持自定义端口。
//
// 边界：只读（列目录 / 读文件），不写入、不删除；账号密码只存本机设置表。

import 'dart:async';
import 'dart:io';

import '../../核心层/本地存储/密钥存储.dart';

import 'package:smb_connect/smb_connect.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/多语言/多语言服务.dart';
import '../数据模型/歌曲模型.dart';
import '../格式分流/平台音频格式表.dart' show AudioFormat, AudioFormatInfo;
import 'smb流桥.dart';

/// SMB 连接配置（存本机，不上传）。
class SmbConfig {
  const SmbConfig({
    required this.host,
    this.port = 445,
    required this.share,
    this.subPath = '',
    this.user = '',
    this.pass = '',
    this.domain = '',
  });

  final String host;
  final int port;
  final String share;
  final String subPath;
  final String user;
  final String pass;
  final String domain;

  bool get isConfigured => host.trim().isNotEmpty && share.trim().isNotEmpty;

  /// 当前 SMB 密码在系统密钥库里的键（v1.0.5）。
  static const String secretKey = 'smb/current';

  String get normalizedShare => share.trim().replaceAll(RegExp(r'^/+|/+$'), '');

  String get normalizedSub =>
      subPath.trim().replaceAll(RegExp(r'^/+|/+$'), '');

  /// 库内绝对路径：`/共享名/子目录`（无尾斜杠）。
  String get basePath {
    final s = normalizedShare;
    final sub = normalizedSub;
    return sub.isEmpty ? '/$s' : '/$s/$sub';
  }

  Map<String, Object?> toJson() => <String, Object?>{
        'host': host.trim(),
        'port': port,
        'share': share.trim(),
        'sub': subPath.trim(),
        'user': user,
        'pass': pass,
        'domain': domain,
      };

  static SmbConfig fromJson(Map raw) => SmbConfig(
        host: raw['host']?.toString() ?? '',
        port: (raw['port'] is num)
            ? (raw['port'] as num).toInt()
            : int.tryParse(raw['port']?.toString() ?? '') ?? 445,
        share: raw['share']?.toString() ?? '',
        subPath: raw['sub']?.toString() ?? '',
        user: raw['user']?.toString() ?? '',
        pass: raw['pass']?.toString() ?? '',
        domain: raw['domain']?.toString() ?? '',
      );

  static Future<SmbConfig> load() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return const SmbConfig(host: '', share: '');
    try {
      final raw = await store.readJson(SettingsKeys.smb);
      if (raw is! Map) return const SmbConfig(host: '', share: '');
      final cfg = SmbConfig.fromJson(raw);
      if (cfg.pass.isNotEmpty) return cfg;
      // v1.0.5：密码优先从系统密钥库取（旧版明文配置仍兼容）。
      final stored = await SecretVault.instance.read(secretKey) ?? '';
      if (stored.isEmpty) return cfg;
      return SmbConfig(
        host: cfg.host,
        port: cfg.port,
        share: cfg.share,
        subPath: cfg.subPath,
        user: cfg.user,
        pass: stored,
        domain: cfg.domain,
      );
    } catch (_) {
      return const SmbConfig(host: '', share: '');
    }
  }

  Future<void> save() async {
    final store = SettingsStore.instance;
    if (!store.isAttached) return;
    // v1.0.5：密码进系统密钥库；普通设置文件里不再落明文。
    final map = toJson();
    if (pass.isEmpty) {
      await SecretVault.instance.delete(secretKey);
      map['pass'] = '';
    } else {
      final kept = await SecretVault.instance.write(secretKey, pass);
      map['pass'] = kept ? '' : pass;
    }
    await store.writeJson(SettingsKeys.smb, map);
  }
}

/// 共享内一个条目（文件或目录）。
class SmbEntry {
  const SmbEntry({
    required this.name,
    required this.path,
    required this.isDir,
    this.sizeBytes = 0,
  });

  final String name;

  /// 共享内相对路径（以 `/` 开头）。
  final String path;

  final bool isDir;
  final int sizeBytes;
}

/// SMB 只读客户端（浏览建一个，用完 close；串流桥另建短命连接）。
class SmbClient {
  SmbClient(this.config);

  final SmbConfig config;
  SmbConnect? _conn;

  Future<SmbConnect> _connect() async {
    final existing = _conn;
    if (existing != null) return existing;
    if (!config.isConfigured) {
      throw const PrivateStorageException('请先填写 SMB 服务器地址与共享名');
    }
    try {
      final conn = await SmbConnect.connectAuth(
        host: config.host.trim(),
        port: config.port,
        username: config.user,
        password: config.pass,
        domain: config.domain,
      ).timeout(const Duration(seconds: 15));
      _conn = conn;
      return conn;
    } on TimeoutException {
      throw const PrivateStorageException('连接 SMB 超时：服务器无响应或端口不对');
    } catch (e) {
      throw PrivateStorageException(_humanize(e));
    }
  }

  /// 共享内相对路径 → 库内绝对路径。
  String fullPath(String rel) {
    final base = config.basePath;
    final r = rel.trim();
    if (r.isEmpty || r == '/') return base;
    final cleaned = r.replaceAll(RegExp(r'^/+|/+$'), '');
    return cleaned.isEmpty ? base : '$base/$cleaned';
  }

  Future<List<SmbEntry>> list(String rel) async {
    final conn = await _connect();
    final String full = fullPath(rel);
    try {
      final folder = await conn.file(full);
      if (!folder.isExists) {
        throw PrivateStorageException('目录不存在或无权访问：$full');
      }
      if (!folder.isDirectory()) {
        throw PrivateStorageException('不是目录：$full');
      }
      final items = await conn.listFiles(folder);
      final out = <SmbEntry>[];
      for (final item in items) {
        var relPath = item.path;
        final sharePrefix = '/${config.normalizedShare}';
        if (relPath.startsWith(sharePrefix)) {
          relPath = relPath.substring(sharePrefix.length);
        }
        if (relPath.isEmpty) relPath = '/';
        if (!relPath.startsWith('/')) relPath = '/$relPath';
        final name = item.name;
        if (name == '.' || name == '..' || name.isEmpty) continue;
        out.add(SmbEntry(
          name: name,
          path: relPath,
          isDir: item.isDirectory(),
          sizeBytes: item.size,
        ));
      }
      out.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return out;
    } on PrivateStorageException {
      rethrow;
    } catch (e) {
      throw PrivateStorageException(_humanize(e));
    }
  }

  /// 测试连接：连上后列共享根，返回可展示的中文结果。
  Future<String> testConnection() async {
    final conn = await _connect();
    final folder = await conn.file(fullPath('/'));
    if (!folder.isExists) {
      throw PrivateStorageException(
          '已登录，但共享「${config.normalizedShare}」不存在或无权访问');
    }
    final items = await conn.listFiles(folder);
    var dirs = 0;
    var files = 0;
    for (final item in items) {
      if (item.isDirectory()) {
        dirs++;
      } else {
        files++;
      }
    }
    return t('连接成功（SMB）：共享「{0}」下有 {1} 个目录、{2} 个文件')
        .replaceAll('{0}', config.normalizedShare)
        .replaceAll('{1}', '$dirs')
        .replaceAll('{2}', '$files');
  }

  /// 打开文件用于串流桥随机读。
  Future<RandomAccessFile> openRaw(String rel) async {
    final conn = await _connect();
    final f = await conn.file(fullPath(rel));
    if (!f.isExists) {
      throw PrivateStorageException('文件不存在：$rel');
    }
    return conn.open(f);
  }

  /// 文件大小（读不到返回 0）。
  Future<int> sizeOf(String rel) async {
    final conn = await _connect();
    final f = await conn.file(fullPath(rel));
    return f.isExists ? f.size : 0;
  }

  /// 当前目录条目 → 歌曲列表（封面用同目录 cover/front/folder 图）。
  Future<List<Song>> songsOfDirectory(List<SmbEntry> entries) async {
    final audio = <SmbEntry>[];
    SmbEntry? cover;
    for (final e in entries) {
      if (e.isDir) continue;
      if (_isAudio(e.name)) {
        audio.add(e);
      } else if (cover == null && _isImage(e.name) && _looksLikeCover(e.name)) {
        cover = e;
      }
    }
    audio.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    String? coverUrl;
    if (cover != null) {
      coverUrl = await SmbStreamBridge.instance.urlFor(cover.path);
    }
    final songs = <Song>[];
    for (final e in audio) {
      final url = await SmbStreamBridge.instance.urlFor(e.path);
      songs.add(Song(
        songId: 'smb:${e.path}',
        title: e.name.replaceAll(_audioExtRegex, ''),
        artist: 'SMB',
        album: config.normalizedShare,
        playableUri: PlayableUri(
          uri: url,
          sourceType: PlaySourceType.importedSource,
          sourceId: 'smb',
        ),
        coverUri: coverUrl,
        sourceTag: 'SMB',
        audioFormat: _formatOfName(e.name),
      ));
    }
    return songs;
  }

  Future<void> close() async {
    final c = _conn;
    _conn = null;
    if (c == null) return;
    try {
      await c.close();
    } catch (e) {
      AppLog.d('smb', '关闭连接失败（忽略）', detail: '$e');
    }
  }

  static String _humanize(Object e) {
    final s = '$e';
    if (s.contains('STATUS_LOGON_FAILURE') ||
        s.contains('SmbAuthException') ||
        s.contains('LOGON_FAILURE')) {
      return '连接失败：账号或密码不对';
    }
    if (s.contains('STATUS_ACCESS_DENIED')) {
      return '连接失败：共享拒绝访问（检查账号权限）';
    }
    if (s.contains('SocketException') || s.contains('Connection refused')) {
      return '连不上 SMB 服务器：请检查地址、端口与网络';
    }
    return 'SMB 失败：$s';
  }

  static final RegExp _audioExtRegex =
      RegExp(r'\.(m4a|mp3|aac|wav|flac|ogg|opus|amr|3gp|wma|ape|wv|aiff?|mka)$',
          caseSensitive: false);

  static bool _isAudio(String name) => _audioExtRegex.hasMatch(name);

  static bool _isImage(String name) =>
      RegExp(r'\.(jpe?g|png|webp)$', caseSensitive: false).hasMatch(name);

  static bool _looksLikeCover(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('cover') ||
        lower.startsWith('front') ||
        lower.startsWith('folder') ||
        lower.startsWith('albumart');
  }

  static AudioFormat? _formatOfName(String name) {
    final lower = name.toLowerCase();
    for (final format in AudioFormat.values) {
      for (final ext in format.extensions) {
        if (lower.endsWith('.${ext.toLowerCase()}')) return format;
      }
    }
    return null;
  }
}

/// 私有存储（SMB / Navidrome）操作失败：中文原因，界面直接展示。
class PrivateStorageException implements Exception {
  const PrivateStorageException(this.message);
  final String message;

  @override
  String toString() => message;
}
