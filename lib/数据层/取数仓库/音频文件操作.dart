// 数据层/取数仓库：本地音频文件操作（v0.9.8）。
//
// 用户反馈（第九批）：搜索结果与播放页的"三点"要有删除，删除时问一句
// "只从列表移除 / 连本地文件一起删"。
//
// 为什么不能只用 dart:io 删：Android 11+ 分区存储下，别的 App 写进公共目录的
// 音频文件对本 App 是"只读"的，File.delete() 会抛 EACCES。唯一合规路径是
// MediaStore：
//   1. 先 ContentResolver.delete(content://…) —— 自己录的音、本 App 写的文件能直接过；
//   2. 被系统拒绝 → 拉起系统"删除确认"框（MediaStore.createDeleteRequest），
//      用户点头后由系统删除（这正是系统给普通 App 的正规出口）；
//   3. 再退一步用真实路径 File.delete()（用户开了"所有文件访问权限"时可行）。
// 原生侧（MediaStoreBridge.deleteAudio）把这三步串完，这里只负责把结果翻译成
// 对用户有意义的状态，绝不在失败时假装成功。

import 'dart:io';

import 'package:flutter/services.dart';

import '../../核心层/工具/应用日志.dart';
import '../数据模型/歌曲模型.dart';

/// 删除结果（给界面提示用）。
enum AudioDeleteOutcome {
  /// 已删除（文件已不在磁盘上）。
  deleted,

  /// 用户在系统确认框里点了取消。
  denied,

  /// 失败了（权限/被占用/系统拒绝且没有可用兜底）。
  failed,

  /// 当前平台没有该能力（桌面端先用 dart:io 兜底）。
  unsupported,
}

class AudioFileOps {
  AudioFileOps._();

  static const MethodChannel _channel = MethodChannel('aricove/mediastore');

  /// 删除 [song] 对应的本地音频文件。
  ///
  /// 只对本地曲库有意义；在线源歌曲调用会返回 [AudioDeleteOutcome.unsupported]。
  static Future<AudioDeleteOutcome> deleteSongFile(Song song) async {
    final uri = song.playableUri.uri;
    final path = song.localFilePath ??
        (uri.startsWith('file://') ? Uri.parse(uri).toFilePath() : null);
    return delete(uri: uri.startsWith('content://') ? uri : null, path: path);
  }

  /// 底层删除入口（[uri] 为 content:// 地址，[path] 为真实文件路径）。
  static Future<AudioDeleteOutcome> delete({
    String? uri,
    String? path,
  }) async {
    if (!Platform.isAndroid) {
      // 桌面端：直接用 dart:io（没有分区存储那套限制）。
      if (path == null || path.isEmpty) return AudioDeleteOutcome.unsupported;
      try {
        final file = File(path);
        if (!await file.exists()) return AudioDeleteOutcome.deleted;
        await file.delete();
        return AudioDeleteOutcome.deleted;
      } catch (e) {
        AppLog.w('library', '删除文件失败', detail: '$path: $e');
        return AudioDeleteOutcome.failed;
      }
    }
    try {
      final status = await _channel.invokeMethod<String>('deleteAudio', {
        'uri': uri,
        'path': path,
      });
      return switch (status) {
        'deleted' => AudioDeleteOutcome.deleted,
        'denied' => AudioDeleteOutcome.denied,
        _ => AudioDeleteOutcome.failed,
      };
    } on MissingPluginException {
      return AudioDeleteOutcome.unsupported;
    } catch (e) {
      AppLog.w('library', '删除音频失败', detail: '$e');
      return AudioDeleteOutcome.failed;
    }
  }
}
