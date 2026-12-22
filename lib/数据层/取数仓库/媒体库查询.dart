// 取数仓库层：系统媒体库（MediaStore）音频查询。
//
// 为什么需要这一层：
//   Android 11+ 分区存储下，app 无法用 POSIX 遍历 /storage/emulated/0，
//   Dart 的 Directory.list 会直接抛 Permission denied。唯一可靠的"看见全部音频"
//   的途径是系统媒体库索引（MediaStore），只要有 READ_MEDIA_AUDIO（13+）
//   或 READ_EXTERNAL_STORAGE（≤12）即可。
//
// 本层只做"查询 + 归一"，不做业务判定（归档/格式分流仍在本地扫描服务）。

import 'dart:io' show Platform;

import 'package:flutter/services.dart';

import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 媒体库中的一条音频记录。
class MediaStoreEntry {
  const MediaStoreEntry({
    required this.id,
    required this.uri,
    required this.displayName,
    required this.title,
    required this.artist,
    required this.album,
    required this.durationMs,
    required this.size,
    required this.mimeType,
    required this.dataPath,
    required this.trackNumber,
    required this.year,
    this.genre,
  });

  final int id;

  /// content://media/external/audio/media/{id}（交给播放内核，无需文件路径权限）。
  final String uri;

  final String? displayName;
  final String? title;
  final String? artist;
  final String? album;
  final int durationMs;
  final int size;
  final String? mimeType;

  /// 真实文件路径（分区存储下可能不可读，仅用于展示/歌词查找/写回标签）。
  final String? dataPath;
  final int trackNumber;
  final int year;

  /// 流派（Android 10+ 媒体库直接提供；低版本为 null，靠 audiotags 内嵌标签兜底）。
  final String? genre;

  /// 文件名（displayName 缺失时用路径末段兜底）。
  String get fileName {
    final name = displayName?.trim();
    if (name != null && name.isNotEmpty) return name;
    final path = dataPath;
    if (path != null && path.isNotEmpty) {
      final idx = path.lastIndexOf('/');
      if (idx >= 0 && idx + 1 < path.length) return path.substring(idx + 1);
    }
    return t('音频 {0}').replaceAll('{0}', '${id}');
  }

  /// 扩展名（小写，不含点）。
  String get extension {
    final name = fileName;
    final dot = name.lastIndexOf('.');
    if (dot <= 0 || dot == name.length - 1) return '';
    return name.substring(dot + 1).toLowerCase();
  }

  factory MediaStoreEntry.fromMap(Map<Object?, Object?> map) {
    int asInt(Object? v) => v is int ? v : (v is num ? v.toInt() : 0);
    String? asText(Object? v) {
      if (v is! String) return null;
      final t = v.trim();
      return t.isEmpty ? null : t;
    }

    return MediaStoreEntry(
      id: asInt(map['id']),
      uri: asText(map['uri']) ?? '',
      displayName: asText(map['displayName']),
      title: asText(map['title']),
      artist: asText(map['artist']),
      album: asText(map['album']),
      durationMs: asInt(map['durationMs']),
      size: asInt(map['size']),
      mimeType: asText(map['mimeType']),
      dataPath: asText(map['data']),
      trackNumber: asInt(map['track']),
      year: asInt(map['year']),
      genre: asText(map['genre']),
    );
  }
}

/// 媒体库查询入口（aricove/mediastore 通道）。
class MediaStoreQuery {
  MediaStoreQuery._();

  static const MethodChannel _channel = MethodChannel('aricove/mediastore');

  /// 测试钩子：强制视为 Android（单元测试里没有真实平台）。
  /// 生产代码不得赋值，默认 null 表示按真实平台判断。
  static bool? debugForceSupported;

  /// 只有 Android 有该原生通道；其它平台直接走目录遍历。
  static bool get supported => debugForceSupported ?? Platform.isAndroid;

  /// 查询全部音频（含录音；是否归档由上层判定）。
  ///
  /// 失败抛 [MediaStoreUnavailable]——调用方据此回退到目录遍历，
  /// 不静默返回空（"静默空结果"正是上一版扫不出任何歌的观感根因）。
  static Future<List<MediaStoreEntry>> queryAudio() async {
    try {
      final raw = await _channel.invokeMethod<List<Object?>>('queryAudio');
      if (raw == null) {
        throw MediaStoreUnavailable(t('媒体库返回空结果'));
      }
      final out = <MediaStoreEntry>[];
      for (final item in raw) {
        if (item is Map) out.add(MediaStoreEntry.fromMap(item));
      }
      AppLog.i('scan', '媒体库查询完成', detail: '${out.length} 条音频');
      return out;
    } on MissingPluginException {
      throw MediaStoreUnavailable(t('当前平台无媒体库通道'));
    } on PlatformException catch (e) {
      throw MediaStoreUnavailable(e.message ?? e.code);
    }
  }

  /// 是否拥有"所有文件访问权限"（用于补充扫描未被索引的文件）。
  static Future<bool> hasAllFilesAccess() async {
    try {
      return await _channel.invokeMethod<bool>('hasAllFilesAccess') ?? false;
    } catch (_) {
      return false;
    }
  }

  /// 跳系统"所有文件访问权限"设置页。
  static Future<bool> requestAllFilesAccess() async {
    try {
      return await _channel.invokeMethod<bool>('requestAllFilesAccess') ?? false;
    } catch (_) {
      return false;
    }
  }
}

/// 媒体库不可用（非 Android / 无通道 / 无权限）。
class MediaStoreUnavailable implements Exception {
  const MediaStoreUnavailable(this.message);

  final String message;

  @override
  String toString() => 'MediaStoreUnavailable: $message';
}
