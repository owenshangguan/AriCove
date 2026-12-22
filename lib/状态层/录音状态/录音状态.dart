// 状态层：录音（沉浸式界面里的麦克风功能）。
//
// 用户要求「录音功能完整落地，用户使用时自动向系统发起权限请求」。
// 原生侧（aricove/recorder）已用 MediaRecorder 录成 m4a 写进私有目录，
// 这里只管三件事：
//   1. 点开始 → 自动申请麦克风权限 → 原生开始录音；
//   2. 点结束 → 原生停止 → 文件进入列表（可在界面里看到时长/名称）；
//   3. 取消 → 删掉当前这段。
//
// 录音文件只在应用私有目录，不上传；列表刷新走目录扫描（不额外建索引文件）。

import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../../核心层/工具/应用日志.dart';
import '../../数据层/取数仓库/系统权限.dart';

class RecorderState {
  const RecorderState({
    this.recording = false,
    this.startedAt,
    this.files = const <RecordingFile>[],
    this.loading = false,
    this.lastSaved,
  });

  final bool recording;
  final DateTime? startedAt;
  final List<RecordingFile> files;
  final bool loading;

  /// 最近一次录音的保存结果（停止后用于提示"存到哪儿了"）。
  final RecordingSaveResult? lastSaved;

  Duration get elapsed {
    final start = startedAt;
    if (start == null) return Duration.zero;
    return DateTime.now().difference(start);
  }

  RecorderState copyWith({
    bool? recording,
    DateTime? startedAt,
    List<RecordingFile>? files,
    bool? loading,
    RecordingSaveResult? lastSaved,
    bool clearStartedAt = false,
  }) =>
      RecorderState(
        recording: recording ?? this.recording,
        startedAt: clearStartedAt ? null : (startedAt ?? this.startedAt),
        files: files ?? this.files,
        loading: loading ?? this.loading,
        lastSaved: lastSaved ?? this.lastSaved,
      );
}

class RecordingFile {
  const RecordingFile({
    required this.path,
    required this.name,
    required this.createdAt,
    required this.sizeBytes,
  });

  final String path;
  final String name;
  final DateTime createdAt;
  final int sizeBytes;

  bool get isEmpty => sizeBytes < 1024;
}

class RecorderController extends Notifier<RecorderState> {
  Timer? _ticker;

  @override
  RecorderState build() {
    ref.onDispose(() => _ticker?.cancel());
    Future.microtask(loadFiles);
    return const RecorderState();
  }

  /// 开始录音（自动申请麦克风权限；被拒绝则原样返回 false 并记日志）。
  Future<bool> start() async {
    if (state.recording) return true;
    final granted = await SystemCapability.requestMicrophone();
    if (!granted) {
      AppLog.w('recorder', '用户未授予麦克风权限');
      return false;
    }
    final path = await SystemCapability.startRecording();
    if (path == null) return false;
    state = state.copyWith(recording: true, startedAt: DateTime.now());
    _ticker?.cancel();
    // 每秒刷新一次"已录时长"；只在录音期间跑，停下来就取消。
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!state.recording) {
        _ticker?.cancel();
        return;
      }
      state = state.copyWith();
    });
    return true;
  }

  /// 结束并保存；返回保存结果（太短/失败返回 null）。
  Future<RecordingSaveResult?> stop() async {
    if (!state.recording) return null;
    _ticker?.cancel();
    final saved = await SystemCapability.stopRecording();
    state = state.copyWith(
      recording: false,
      clearStartedAt: true,
      lastSaved: saved,
    );
    await loadFiles();
    return saved;
  }

  /// 取消当前这段（删除文件）。
  Future<void> cancel() async {
    if (!state.recording) return;
    _ticker?.cancel();
    await SystemCapability.cancelRecording();
    state = state.copyWith(recording: false, clearStartedAt: true);
    await loadFiles();
  }

  /// 扫描私有录音目录（新的在前）。
  Future<void> loadFiles() async {
    state = state.copyWith(loading: true);
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}/recordings');
      if (!await dir.exists()) {
        state = state.copyWith(files: const <RecordingFile>[], loading: false);
        return;
      }
      final entries = <RecordingFile>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final stat = await entity.stat();
        entries.add(RecordingFile(
          path: entity.path,
          name: entity.uri.pathSegments.last,
          createdAt: stat.modified,
          sizeBytes: stat.size,
        ));
      }
      entries.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      state = state.copyWith(files: entries, loading: false);
    } catch (e) {
      AppLog.w('recorder', '录音列表读取失败', detail: '$e');
      state = state.copyWith(loading: false);
    }
  }

  /// 删除一条录音（私有原文件 + 公共「Music/AriCove/录音」同名副本）。
  ///
  /// v0.16.5：以前只删私有目录那份，公共目录的副本还在、媒体库还索引着，
  /// 用户感觉"删除没反应"。现在交给原生把两处一起删。
  Future<bool> delete(String path, {String? name}) async {
    final fname = name ?? path.split('/').last;
    final ok = await SystemCapability.deleteRecording(path, fname);
    if (!ok) AppLog.w('recorder', '删除录音未成功', detail: path);
    await loadFiles();
    return ok;
  }

  /// 扫描"其他渠道"的录音（第十二批用户要求：录音列表分两个标签——
  /// AriCove 录制的 + 其他渠道录的）。
  ///
  /// 范围：AriCove 的导出目录（Music/AriCove）+ 常见系统/第三方录音目录
  /// （Recordings、Music/Recordings、Download、Documents）。只收音频后缀，
  /// 读不到的目录静默跳过（无存储权限时列表为空并如实提示）。
  static const List<String> _otherChannelDirs = <String>[
    '/storage/emulated/0/Recordings',
    '/storage/emulated/0/Music/Recordings',
    '/storage/emulated/0/Download',
    '/storage/emulated/0/Documents',
  ];

  static const List<String> _audioExtensions = <String>[
    '.m4a', '.aac', '.mp3', '.wav', '.amr', '.3gp', '.ogg',
  ];

  Future<List<RecordingFile>> scanOtherChannelFiles() async {
    final out = <RecordingFile>[];
    for (final dirPath in _otherChannelDirs) {
      try {
        final dir = Directory(dirPath);
        if (!await dir.exists()) continue;
        await for (final entity in dir.list()) {
          if (entity is! File) continue;
          final lower = entity.path.toLowerCase();
          if (!_audioExtensions.any(lower.endsWith)) continue;
          final stat = await entity.stat();
          // 录音目录里也可能有完整歌曲（Download/Documents 全收会混入音乐库）：
          // 小于 50MB 且不是已在曲库索引里的长文件才按"录音"展示——
          // 简化处理：只过滤明显过小的（<3KB 的损坏片段）与超大文件。
          if (stat.size < 3 * 1024 || stat.size > 200 * 1024 * 1024) continue;
          out.add(RecordingFile(
            path: entity.path,
            name: entity.uri.pathSegments.last,
            createdAt: stat.modified,
            sizeBytes: stat.size,
          ));
        }
      } catch (e) {
        // 单个目录读不到（权限/不存在）就跳过，不影响其他目录。
        AppLog.d('recorder', '跳过目录 $dirPath', detail: '$e');
      }
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }
}

final recorderProvider =
    NotifierProvider<RecorderController, RecorderState>(RecorderController.new);
