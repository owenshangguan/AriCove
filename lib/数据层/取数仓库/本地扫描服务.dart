// 取数仓库层：本地扫描服务（LocalScanService）。
//
// 规格依据（功能逻辑说明书 §2）：
//   · 扫描目录：默认常见音乐目录 + 用户自定义目录；排除目录不进；
//   · 按格式扫描时不跳过任何格式；非按格式时是否跳过由用户开关决定；
//   · 过大/过短的音频归入"录音及其他"归档区（ScanBucket），不进正式曲库；
//   · 扫描可取消、不阻塞界面（异步逐目录推进，UI 随时可发取消）；
//   · 元数据本阶段先取文件名（标题=文件名、无歌手/专辑），TagLib 读取留接口位。
//
// 权限：Android 13+ 申请 READ_MEDIA_AUDIO；12 及以下 READ_EXTERNAL_STORAGE。
//       拒绝权限 → 返回明确错误态，由 UI 提示用户去系统设置开启。

import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';

import '../数据模型/播放日常模型.dart';
import '../数据模型/歌曲模型.dart';
import '../格式分流/平台音频格式表.dart';
import 'package:audiotags/audiotags.dart';
import '../../核心层/工具/应用日志.dart';
import '../../核心层/多语言/多语言服务.dart';
import '媒体库查询.dart';
import '系统权限.dart';

/// 单曲扫描结果条目（ScannedSong）。
class ScannedSong {
  const ScannedSong({
    required this.song,
    required this.bucket,
    this.filePath = '',
    this.fileSizeBytes = 0,
  });

  /// 归一后的歌曲对象（可直接进曲库或播放队列）。
  final Song song;

  /// 归类：正式曲库 / 录音及其他。
  final ScanBucket bucket;

  /// 文件绝对路径（song.playableUri.uri 的冗余，便于归档区展示）。
  final String filePath;

  /// 文件大小（字节；归档判定与列表展示用）。
  final int fileSizeBytes;
}

// 第十一批恢复（用户反馈"流派读不到内嵌标签、年份大部分未知"）：
// audiotags 重新启用——上批摘掉是因为沙箱构建期 crates.io 拉取超时，
// 本批网络就绪后恢复。流派/年份优先取媒体库列（Android 10+），
// 这里再按文件读一遍内嵌标签兜底（媒体库没索引到的字段、目录遍历扫描的文件都靠它）。
Future<Song> _enrichWithTags(Song song) async {
  try {
    final path = song.playableUri.uri;
    final tag = await AudioTags.read(path).timeout(const Duration(seconds: 4));
    if (tag == null) return song;
    return song.copyWith(
      title: (tag.title?.trim().isNotEmpty ?? false) ? tag.title!.trim() : null,
      artist: (tag.trackArtist?.trim().isNotEmpty ?? false)
          ? tag.trackArtist!.trim()
          : null,
      album: (tag.album?.trim().isNotEmpty ?? false) ? tag.album!.trim() : null,
      genre: (tag.genre?.trim().isNotEmpty ?? false) ? tag.genre!.trim() : null,
      year: tag.year,
      trackNumber: tag.trackNumber,
      embeddedLyrics:
          (tag.lyrics?.trim().isNotEmpty ?? false) ? tag.lyrics!.trim() : null,
      duration:
          tag.duration != null && tag.duration! > 0 && song.duration == null
              ? Duration(seconds: tag.duration!)
              : null,
    );
  } catch (_) {
    return song;
  }
}

/// 扫描结果汇总（ScanResult）。
class ScanResult {
  const ScanResult({
    required this.librarySongs,
    required this.archivedSongs,
    required this.skippedCount,
    required this.elapsed,
    this.mediaStoreCount = 0,
    this.traversalCount = 0,
    this.notes = const <String>[],
    this.suspectCount = 0,
  });

  /// 正式曲库歌曲。
  final List<ScannedSong> librarySongs;

  /// "录音及其他"归档区歌曲。
  final List<ScannedSong> archivedSongs;

  /// 被跳过的文件数（排除目录/隐藏文件/用户选择跳过不支持格式）。
  final int skippedCount;

  /// 扫描耗时。
  final Duration elapsed;

  /// 媒体库通道拿到的条目数（诊断用：0 = 通道没出东西）。
  final int mediaStoreCount;

  /// 目录遍历通道拿到的条目数（诊断用）。
  final int traversalCount;

  /// 异常情况说明（如"指定目录不存在已忽略"），UI 可展示以便远程排查。
  final List<String> notes;

  /// 疑似非正常的音频文件数（v0.16.5）：
  /// 文件明显过小/读不出时长，已归入归档区，**不收录进正式歌单**。
  final int suspectCount;

  /// 曲库总数。
  int get libraryCount => librarySongs.length;
}

/// 扫描进行中的进度事件（ScanProgress）。
class ScanProgress {
  const ScanProgress({required this.scannedCount, required this.currentPath});

  /// 已扫描文件数。
  final int scannedCount;

  /// 当前正在处理的路径（展示用）。
  final String currentPath;
}

/// 本地扫描服务（LocalScanService）。
class LocalScanService {
  LocalScanService._();

  static final LocalScanService instance = LocalScanService._();

  bool _cancelRequested = false;

  /// 请求取消当前扫描（幂等；下一次循环生效）。
  void requestCancel() => _cancelRequested = true;

  /// 申请本地音频读取权限；授予返回 true，拒绝/永久拒绝返回 false。
  ///
  /// v0.14.0 加固（第十四批"扫描不到音乐"）：先走**原生直申**
  /// （Activity.requestPermissions 经典路径，最可靠）；
  /// 原生通道不可用再退第三方权限插件（Android 13+ READ_MEDIA_AUDIO /
  /// 12 及以下 READ_EXTERNAL_STORAGE）。两路都拒绝才判失败。
  Future<bool> ensurePermission() async {
    // v1.0.1（2026-12-18 实测修复）：桌面端（Linux/macOS）没有
    // permission_handler 的原生实现，继续往下走必然抛
    // MissingPluginException(checkPermissionStatus)，扫描当场中断、
    // 曲库恒 0 首，还连带播放/暂停/切歌全部失效（用户真机反馈）。
    // 桌面文件系统本来就按登录用户权限读取，无需运行时授权——直接放行。
    if (Platform.isLinux || Platform.isMacOS) return true;
    // 第一优先：原生直申（不依赖权限插件的行为差异）。
    try {
      final native = await SystemCapability.requestMediaAudio();
      if (native) return true;
    } catch (_) {
      // 原生桥异常（如桌面端）继续走插件路径。
    }
    // 兜底：第三方权限插件。
    var status = await Permission.audio.status;
    if (!status.isGranted) {
      status = await Permission.audio.request();
    }
    if (!status.isGranted) {
      status = await Permission.storage.status;
      if (!status.isGranted) {
        status = await Permission.storage.request();
      }
    }
    if (!status.isGranted) {
      AppLog.w('scan', '用户未授予音频读取权限');
      return false;
    }
    return true;
  }

  /// 默认扫描目录（本轮整改）：默认**全盘扫描**。
  ///
  /// 之前只扫 Music/Download/netdisk 三个目录，用户把歌放在别处（如
  /// 网易云/QQ音乐的下载目录、微信文件夹）就扫不到，还得手动填路径——
  /// 普通用户根本不知道路径怎么写。现在默认扫内部存储根目录，
  /// 有外置 SD 卡时一并扫描；用户确实想缩小范围时再在设置里"指定文件夹"。
  static List<String> defaultDirectories() {
    // 桌面端（Windows/macOS/Linux）：路径根本不是 Android 那一套。
    // 照搬 /storage/emulated/0 会让每次扫描都"目录不存在"→ 曲库恒为 0 首
    // （Windows 实测日志：目录不存在或无权限，跳过 | /storage/emulated/0）。
    if (!Platform.isAndroid && !Platform.isIOS) {
      return _desktopDefaultDirectories();
    }
    final roots = <String>['/storage/emulated/0'];
    try {
      final storage = Directory('/storage');
      if (storage.existsSync()) {
        for (final entity in storage.listSync(followLinks: false)) {
          if (entity is! Directory) continue;
          final name = entity.path.split('/').last;
          // 跳过 emulated（已包含）与 self（应用自身沙箱）。
          if (name == 'emulated' || name == 'self') continue;
          roots.add(entity.path);
        }
      }
    } catch (_) {
      // 无权限列举 /storage 时只用内部存储。
    }
    return roots;
  }

  /// 桌面端默认扫描目录：用户目录下的 音乐/下载/文档/桌面。
  ///
  /// 不做全盘扫描——桌面全盘遍历太慢，且会扫进大量系统音频；
  /// 想扫别处可在设置里"指定文件夹"。
  static List<String> _desktopDefaultDirectories() {
    final env = Platform.environment;
    final home = env['USERPROFILE'] ?? env['HOME'] ?? '';
    if (home.isEmpty) return const <String>[];
    final sep = Platform.pathSeparator;
    final roots = <String>[];
    // 不默认扫桌面：实测桌面上表格/安装包最多，会混进曲库。
    for (final name in const ['Music', 'Downloads', 'Documents']) {
      try {
        final path = '$home$sep$name';
        if (Directory(path).existsSync()) roots.add(path);
      } catch (_) {}
    }
    // 再扫各固定盘的用户级与公共音乐目录：用户常把歌放在 D:/E: 盘，
    // 只扫 C:\Users 下会"扫不到本地音乐"（用户反馈）。
    for (var c = 67; c <= 90; c++) {
      final drive = '${String.fromCharCode(c)}:$sep';
      try {
        if (!Directory(drive).existsSync()) continue;
      } catch (_) {
        continue;
      }
      for (final rel in const [
        'Music',
        '音乐',
        'Users\\Public\\Music',
        'Users\\Public\\Music\\音乐',
      ]) {
        try {
          final path = '$drive$rel';
          if (Directory(path).existsSync() && !roots.contains(path)) {
            roots.add(path);
          }
        } catch (_) {}
      }
    }
    // 2026-12-17 用户反馈：D:\music-test\海市蜃楼.mp3 扫不到——歌常常放在
    // 盘里任意自建文件夹（不是 drive\Music）。所以固定盘根目录也纳入扫描，
    // 靠 _desktopSkipDirNames 剪掉系统/开发目录 + 深度与文件数上限控住耗时。
    for (var c = 67; c <= 90; c++) {
      final drive = '${String.fromCharCode(c)}:$sep';
      try {
        if (!Directory(drive).existsSync()) continue;
      } catch (_) {
        continue;
      }
      // 盘根按 2 级深度扫（drive\自建文件夹\*.mp3 最常见）；深度上限在
      // 调用处统一给 desktop=3，避免 C:\ 全树几十万文件把扫描拖成分钟级。
      if (!roots.contains(drive)) roots.add(drive);
    }
    return roots;
  }

  /// 全盘扫描时要整目录跳过的名字（小写比较）：
  /// 系统目录、包管理器缓存、开发工具目录——这些里面全是提示音/素材音频，
  /// 既不可能是用户歌单，又会把扫描拖到几十万文件。
  static const Set<String> _desktopSkipDirNames = {
    'windows',
    'program files',
    'program files (x86)',
    'programdata',
    'appdata',
    'recovery',
    'perflogs',
    'system volume information',
    r'$recycle.bin',
    'node_modules',
    '.git',
    '.gradle',
    '.dart_tool',
    '.temp',
    'android-sdk',
    'flutter',
    'steamapps',
    'windowsapps',
    // 开发/工具目录（实测整盘扫描会把 SDK 提示音、构建产物里的测试 wav
    // 混进曲库：E:\...\wavtest2、D:\ANZHUANG\android-sdk\...\fallbackring）
    'anzhuang',
    'anzhuag',
    'git',
    'steam',
    'games',
    'wegameapps',
    'temp',
    'apkstart',
  };

  // ── 录音识别规则（返工指令整改7，对照功能说明书 2.1a） ──

  /// 录音/提示音常见目录名（路径任一段命中即视为录音目录，直接归档）。
  static const List<String> _recordingDirNames = [
    'recordings',
    'sounds',
    'callrecord',
    'voice recorder',
    'voicerecorder',
    'voices',
    'ringtones',
    'notifications',
    'alarms',
    'whatsapp audio',
    'telegram audio',
    '录音',
  ];

  /// 低码率语音格式（强录音特征，配合时长阈值归档）。
  static const List<String> _voiceFormats = ['amr', '3gp', 'awb', 'm4a'];

  /// 路径是否命中录音目录（对最后几级目录段做包含匹配，容忍命名变体）。
  static bool isRecordingDirectory(String path) {
    final segments = path
        .split('/')
        .where((s) => s.isNotEmpty)
        .map((s) => s.toLowerCase())
        .toList(growable: false);
    for (final seg in segments) {
      for (final name in _recordingDirNames) {
        if (seg.contains(name)) return true;
      }
    }
    return false;
  }

  /// 文件名是否是时间戳命名（相机/录音笔常见，如 20250101_123456 / 13 位毫秒）。
  static bool isTimestampNamed(String fileName) {
    final base =
        fileName.contains('.') ? fileName.substring(0, fileName.lastIndexOf('.')) : fileName;
    final dateLike = RegExp(r'^\d{4}[-_ ]?\d{2}[-_ ]?\d{2}[-_ T]?\d{2}[-_:]?\d{2}');
    final epochLike = RegExp(r'^\d{13}$');
    return epochLike.hasMatch(base) || dateLike.hasMatch(base);
  }

  /// 按体积估算时长（秒）。本阶段不解码音频，用 128kbps 码率近似：
  /// 估算 ≈ 字节数 / 16KB每秒。仅用于录音候选判定，误差可接受（存疑按音乐）。
  static int estimateDurationSeconds(int sizeBytes) =>
      (sizeBytes / (16 * 1024)).round();

  /// 录音归档判定（规则按序短路；存疑一律先按音乐，不删原文件）：
  ///   1. 目录命中 Recordings/Sounds/Ringtones 等 → 归档；
  ///   2. 低码率语音格式（amr/3gp 等）且估算时长 < 阈值 → 归档；
  ///   3. 时间戳命名且估算时长 < 阈值 → 归档。
  static bool shouldArchiveAsRecording({
    required String path,
    required String fileName,
    required int sizeBytes,
    required int recordingMaxDurationSeconds,
  }) {
    // v0.16.5：AriCove 自己录的文件一律归入录音区，绝不进歌曲列表
    //（旧版本导出到 Music/AriCove 根目录，不在"录音"子目录，容易漏判）。
    if (fileName.toLowerCase().startsWith('aricoverec_')) return true;
    if (isRecordingDirectory(path)) return true;
    final shortEnough =
        estimateDurationSeconds(sizeBytes) < recordingMaxDurationSeconds;
    if (!shortEnough) return false;
    final ext = fileName.contains('.')
        ? fileName.substring(fileName.lastIndexOf('.') + 1).toLowerCase()
        : '';
    if (_voiceFormats.contains(ext) && ext != 'm4a') return true;
    if (isTimestampNamed(fileName)) return true;
    return false;
  }

  /// 执行扫描。
  ///
  /// 通道设计（本版重点修复）：
  ///   **A. 媒体库（Android 主通道）**——系统 MediaStore 索引里的全部音频。
  ///      Android 11+ 分区存储后，dart:io 遍历公共目录一律 Permission denied，
  ///      上一版"一首也扫不出来"就是这个原因。媒体库只需读音频权限，
  ///      MP3/FLAC/M4A/WAV/OGG/AMR 全覆盖，并且能拿到真实时长与标签。
  ///   **B. 目录遍历（补充通道）**——捡漏未被媒体库索引的文件（刚拷贝进来、
  ///      媒体扫描器还没收录），以及桌面平台。Android 上只有拿到
  ///      "所有文件访问权限"时才全盘递归，否则只扫应用自身可读目录。
  ///
  /// [onProgress]：逐条进度回调（UI 四态"加载中"用）。
  Future<ScanResult> scan({
    ScanSettings settings = const ScanSettings(),
    void Function(ScanProgress progress)? onProgress,
  }) async {
    _cancelRequested = false;
    final watch = Stopwatch()..start();
    final library = <ScannedSong>[];
    final archived = <ScannedSong>[];
    final notes = <String>[];
    var skipped = 0;
    var scanned = 0;
    var mediaStoreCount = 0;
    var traversalCount = 0;

    // 扩展名 → 格式映射（只认这一份表；未知扩展名按"未知格式"处理）。
    final extToFormat = <String, AudioFormat>{};
    for (final format in AudioFormat.values) {
      for (final ext in format.extensions) {
        extToFormat[ext] = format;
      }
    }

    // 去重键：同一首歌可能既被媒体库收录、又被目录遍历扫到。
    final seen = <String>{};

    /// 疑似非正常音频计数（v0.16.5）：文件小到不可能是一首完整音频
    /// （<4KB，多为下载中断/0 字节残留），不收录进正式歌单，单独归入归档区。
    var suspectCount = 0;

    void accept(ScannedSong entry) {
      final key = entry.song.localFilePath ?? entry.song.playableUri.uri;
      if (key.isEmpty || !seen.add(key)) return;
      final suspect = entry.fileSizeBytes > 0 && entry.fileSizeBytes < 4096;
      if (suspect) suspectCount++;
      if (suspect || entry.bucket == ScanBucket.recordingsAndOthers) {
        archived.add(entry);
      } else {
        library.add(entry);
      }
    }

    // ── 通道 A：媒体库 ──
    if (MediaStoreQuery.supported) {
      // v0.14.0 加固：用户指定的目录如果全都不存在（换机/目录被删/手输错路径），
      // 过滤器会把媒体库条目全部滤掉 → "扫描不到音乐"却没有任何提示。
      // 全部失效时忽略过滤器照扫全库，并在 notes 里如实说明。
      var include = settings.includeDirectories;
      if (include.isNotEmpty) {
        final existing = <String>[
          for (final d in include)
            if (Directory(d).existsSync()) d,
        ];
        if (existing.isEmpty) {
          notes.add(t('指定的扫描目录都不存在，已忽略"指定文件夹"设置照扫全库'));
          AppLog.w('scan', '指定目录全部不存在，忽略过滤器', detail: include.join('、'));
          include = const <String>[];
        } else {
          include = existing;
        }
      }
      List<MediaStoreEntry> entries = const [];
      try {
        entries = await MediaStoreQuery.queryAudio();
      } on MediaStoreUnavailable catch (e) {
        notes.add(t('媒体库通道不可用：{0}').replaceAll('{0}', '${e.message}'));
        AppLog.w('scan', '媒体库不可用，转目录遍历', detail: e.message);
      }
      mediaStoreCount = entries.length;
      for (final e in entries) {
        if (_cancelRequested) break;
        final path = e.dataPath ?? e.fileName;
        // 用户指定了文件夹：只收落在这些目录下的条目。
        if (include.isNotEmpty &&
            (e.dataPath == null ||
                !include.any((dir) => path.startsWith(dir)))) {
          continue;
        }
        if (settings.shouldSkipPath(path)) {
          skipped++;
          continue;
        }
        scanned++;
        onProgress?.call(ScanProgress(scannedCount: scanned, currentPath: path));
        // v1.0.2 大目录保护：每 64 条让出一次事件循环，进度条才刷得出来，
        // 界面也不会因为一口气处理几千条而假死。
        if (scanned % 64 == 0) {
          await Future<void>.delayed(Duration.zero);
        }
        final entry = _fromMediaStore(e, settings, extToFormat);
        if (entry == null) {
          skipped++;
          continue;
        }
        accept(entry);
      }
    }

    // ── 通道 B：目录遍历（补充） ──
    final userDirs = settings.includeDirectories;
    final allFiles = MediaStoreQuery.supported
        ? await MediaStoreQuery.hasAllFilesAccess()
        : true;
    final List<String> dirs;
    if (userDirs.isNotEmpty) {
      dirs = userDirs;
    } else if (!MediaStoreQuery.supported || allFiles) {
      dirs = defaultDirectories();
    } else if (mediaStoreCount == 0) {
      // v0.14.0 加固：媒体库通道一首都没拿到时，即便没有全盘权限也把常见
      // 音乐目录试一遍（个别 ROM 允许应用读这些路径；读不了的目录
      // _listSafe 会静默跳过，代价只是一次尝试）。
      dirs = [...defaultDirectories(), ...await _appReadableDirectories()];
      notes.add(t('媒体库没有返回任何音频，已尝试直接遍历常见目录'));
    } else {
      dirs = await _appReadableDirectories();
    }
    final beforeChannelB = library.length + archived.length;

    for (final dirPath in dirs) {
      if (_cancelRequested) break;
      final dir = Directory(dirPath);
      bool exists;
      try {
        exists = await dir.exists();
      } catch (_) {
        exists = false;
      }
      if (!exists) {
        AppLog.i('scan', '目录不存在或无权限，跳过', detail: dirPath);
        continue;
      }
      await for (final entity in _listSafe(
        dir,
        recursive: true,
        followLinks: settings.followSymlinks,
        // 桌面全盘扫描要剪枝：Directory.list(recursive:true) 没法跳过子树，
        // 只能自己走（见 _listSafe 的手动遍历分支）。
        skipDirNames:
            Platform.isAndroid || Platform.isIOS ? null : _desktopSkipDirNames,
        maxDepth: Platform.isAndroid || Platform.isIOS ? 24 : 3,
      )) {
        if (_cancelRequested) break;
        if (entity is! File) continue;
        final path = entity.path;
        if (settings.shouldSkipPath(path)) {
          skipped++;
          continue;
        }
        // 跳过 Flutter 自身运行目录：app_flutter 下的 kernel_blob /
        // isolate_snapshot_data / vm_snapshot_data / res_timestamp-* 不是音频，
        // 之前会被当成"歌曲"塞进列表（一堆 Unknown artist 的假歌）。
        // 只保留应用录音目录 /app_flutter/recordings/。
        final normPath = path.replaceAll('\\', '/');
        if (normPath.contains('/app_flutter/') &&
            !normPath.contains('/app_flutter/recordings/')) {
          skipped++;
          continue;
        }
        final ext = path.contains('.')
            ? path.substring(path.lastIndexOf('.') + 1).toLowerCase()
            : '';
        // 桌面：.mp4 在格式表里是“只取音轨的容器”，但盘里绝大多数 .mp4 是
        // 教程/录屏视频（实测 C:\图吧工具箱\新手指引\*.mp4 被收成 16 首歌，
        // 曲库一点就报错）。桌面端一律不收视频扩展名。
        if (Platform.isWindows || Platform.isMacOS || Platform.isLinux) {
          if (const {
            'mp4', 'm4v', 'mkv', 'avi', 'mov', 'wmv', 'flv', 'webm',
          }.contains(ext)) {
            skipped++;
            continue;
          }
        }
        final format = extToFormat[ext];
        try {
          final stat = await entity.stat();
          // Windows 路径分隔符是 '\'，按 '/' 切会把整条路径当文件名（实测桌面
          // 曲库里出现 "C:\Users\...\x.xlsx" 这种标题）。两种分隔符都处理。
          final fileName = path.split(RegExp(r'[\\/]')).last;
          final sizeBucket = settings.classifyBySizeBytes(stat.size);
          final recordingHit = shouldArchiveAsRecording(
            path: path,
            fileName: fileName,
            sizeBytes: stat.size,
            recordingMaxDurationSeconds:
                settings.recordingMaxDurationSeconds,
          );
          final archiveBound = sizeBucket == ScanBucket.recordingsAndOthers ||
              recordingHit;
          // 格式分流（规格 2.1/11）：
          //   · 按格式扫描：不跳过任何格式（未知/不支持全收）；
          //   · 非按格式：是否跳过不支持格式由用户开关决定；
          //   · 只拦进正式曲库的候选——归档区是兜底桶，录音若因格式被丢弃，
          //     用户在归档区里就永远看不到它（与媒体库通道规则一致）。
          // 非音频文件（.xlsx / .apk / 图片…）任何模式下都不该进曲库：
          // 桌面实测默认扫描把桌面上的表格和安装包收成了"歌曲"，一点播放就
          // 报 unrecognized file format。
          if (format == null) {
            skipped++;
            continue;
          }
          if (!archiveBound &&
              !settings.scanByFormat &&
              settings.skipUnsupportedFormats &&
              !PlatformAudioFormatTable.currentPlatformFormats
                  .contains(format)) {
            skipped++;
            continue;
          }
          scanned++;
          onProgress?.call(
              ScanProgress(scannedCount: scanned, currentPath: path));
          // v1.0.2 大目录保护：每 64 个文件让出一次事件循环（同上）。
          if (scanned % 64 == 0) {
            await Future<void>.delayed(Duration.zero);
          }
          final title = fileName.contains('.')
              ? fileName.substring(0, fileName.lastIndexOf('.'))
              : fileName;
          final song = Song(
            songId: 'local:$path',
            title: title,
            artist: null,
            album: null,
            playableUri: PlayableUri(
              uri: path,
              sourceType: PlaySourceType.localFile,
            ),
            sourceTag: t('本地'),
            audioFormat: format,
            localFilePath: path,
          );
          // 第十一批恢复：内嵌标签补全（流派/年份/歌手/专辑/内嵌歌词）。
          final enriched = await _enrichWithTags(song);
          accept(ScannedSong(
            song: enriched,
            bucket: archiveBound
                ? ScanBucket.recordingsAndOthers
                : ScanBucket.normalLibrary,
            filePath: path,
            fileSizeBytes: stat.size,
          ));
        } catch (e) {
          AppLog.w('scan', '读取文件信息失败', detail: '$path: $e');
        }
      }
    }

    // 结果排序：曲库按标题，归档按文件名（新媒体库顺序已是文件名，这里保证一致）。
    library.sort(
        (a, b) => a.song.title.toLowerCase().compareTo(b.song.title.toLowerCase()));
    archived.sort((a, b) =>
        a.song.title.toLowerCase().compareTo(b.song.title.toLowerCase()));

    watch.stop();
    traversalCount = library.length + archived.length - beforeChannelB;
    if (suspectCount > 0) {
      notes.add(t('发现 {0} 个疑似非正常的音频文件（文件过小或不完整），已单独归入归档区，未收录进歌单')
          .replaceAll('{0}', '$suspectCount'));
    }
    AppLog.i('scan',
        '扫描完成：曲库 ${library.length} 首，归档 ${archived.length}，跳过 $skipped，'
        '耗时 ${watch.elapsedMilliseconds}ms，已取消=$_cancelRequested，'
        '媒体库=$mediaStoreCount，遍历新增=$traversalCount');
    return ScanResult(
      librarySongs: library,
      archivedSongs: archived,
      skippedCount: skipped,
      elapsed: watch.elapsed,
      mediaStoreCount: mediaStoreCount,
      traversalCount: traversalCount,
      notes: notes,
      suspectCount: suspectCount,
    );
  }

  /// 媒体库条目 → 扫描结果（格式分流 + 归档判定）。
  ///
  /// 与目录遍历版的关键差别：时长来自媒体库真实解析值（不是按码率估算），
  /// 所以"时长过短归归档"的判断准确得多（提示音/语音片段不会混进曲库）。
  ScannedSong? _fromMediaStore(
    MediaStoreEntry e,
    ScanSettings settings,
    Map<String, AudioFormat> extToFormat,
  ) {
    if (e.uri.isEmpty) return null;
    final format = extToFormat[e.extension];

    final fileName = e.fileName;
    // 媒体库 title 常常就是文件名（带扩展名），这里统一去扩展名。
    String rawTitle = e.title ?? fileName;
    if (rawTitle.contains('.') &&
        rawTitle.substring(rawTitle.lastIndexOf('.') + 1).toLowerCase() ==
            e.extension) {
      rawTitle = rawTitle.substring(0, rawTitle.lastIndexOf('.'));
    }
    final title = rawTitle.trim().isEmpty ? fileName : rawTitle.trim();

    // "<unknown>" 之类的占位值当成没有，避免 UI 出现一堆 unknown。
    String? clean(String? v) {
      if (v == null) return null;
      final t = v.trim();
      if (t.isEmpty) return null;
      if (t.toLowerCase() == '<unknown>') return null;
      return t;
    }

    final duration =
        e.durationMs > 0 ? Duration(milliseconds: e.durationMs) : null;
    final path = e.dataPath ?? fileName;
    final sizeBucket = settings.classifyBySizeBytes(e.size);
    final recordingHit = shouldArchiveAsRecording(
      path: path,
      fileName: fileName,
      sizeBytes: e.size,
      recordingMaxDurationSeconds: settings.recordingMaxDurationSeconds,
    );
    final tooShort =
        duration != null && duration.inSeconds < settings.minDurationSeconds;

    final archiveBound = sizeBucket == ScanBucket.recordingsAndOthers ||
        recordingHit ||
        tooShort;

    // 格式分流只拦"进正式曲库"的候选。
    //
    // 归档区（录音及其他）本来就是"收下但不进曲库"的兜底桶，如果把录音
    // 因格式不在当前平台表里直接丢掉，用户在归档区里就永远看不到自己的
    // 录音——Android 上录音常见 amr/m4a，而桌面端表里未必收录这些格式。
    if (!archiveBound &&
        !settings.scanByFormat &&
        settings.skipUnsupportedFormats &&
        (format == null ||
            !PlatformAudioFormatTable.currentPlatformFormats.contains(format))) {
      return null;
    }

    final song = Song(
      // songId 用真实路径（跨重扫稳定，且与旧版本曲库 ID 兼容）；无路径时退回 media id。
      songId: 'local:${e.dataPath ?? 'media/${e.id}'}',
      title: title,
      artist: clean(e.artist),
      album: clean(e.album),
      duration: duration,
      playableUri: PlayableUri(
        // content:// URI：分区存储下最稳的播放方式（无需文件路径权限）。
        uri: e.uri,
        sourceType: PlaySourceType.localFile,
      ),
      sourceTag: t('本地'),
      audioFormat: format,
      genre: clean(e.genre),
      year: e.year > 0 ? e.year : null,
      trackNumber: e.trackNumber > 0 ? e.trackNumber : null,
      localFilePath: e.dataPath,
    );

    return ScannedSong(
      song: song,
      bucket: archiveBound
          ? ScanBucket.recordingsAndOthers
          : ScanBucket.normalLibrary,
      filePath: path,
      fileSizeBytes: e.size,
    );
  }

  /// 应用自身可读目录（无全盘权限时唯一能可靠遍历的地方）。
  ///
  /// 录音机等模块把产物写在这里，不依赖外部存储权限，所以这部分永远可扫。
  static Future<List<String>> _appReadableDirectories() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      return <String>[dir.path];
    } catch (_) {
      return const <String>[];
    }
  }

  /// 安全递归列举：权限不足/目录被删时结束该目录而不是抛异常中断全盘扫描。
  ///
  /// [skipDirNames] 非空时改为手动广度遍历：命中该集合的目录整棵跳过
  /// （`Directory.list(recursive: true)` 无法剪枝，全盘扫 C:\ 会被
  /// Windows / Program Files 之类拖到几十万文件）。
  Stream<FileSystemEntity> _listSafe(
    Directory dir, {
    required bool recursive,
    required bool followLinks,
    Set<String>? skipDirNames,
    int maxDepth = 24,
  }) async* {
    if (!recursive || skipDirNames == null) {
      try {
        await for (final entity in dir.list(
          recursive: recursive,
          followLinks: followLinks,
        )) {
          yield entity;
        }
      } on FileSystemException catch (e) {
        AppLog.w('scan', '目录不可读，已跳过',
            detail: '${dir.path}: ${e.message}');
      }
      return;
    }
    final pending = <(Directory, int)>[(dir, 0)];
    var yielded = 0;
    while (pending.isNotEmpty) {
      final (cur, depth) = pending.removeLast();
      try {
        await for (final entity in cur.list(followLinks: followLinks)) {
          if (entity is Directory) {
            final name = entity.path.split(RegExp(r'[\\/]')).last.toLowerCase();
            if (skipDirNames.contains(name)) continue;
            // 本项目自己的构建/工作目录（AriCove_work_* / AriCove_build_run_* /
            // AriCove_Windows）里全是测试音频，不该进用户曲库。
            if (name.startsWith('aricove')) continue;
            if (depth < maxDepth) pending.add((entity, depth + 1));
          } else if (entity is File) {
            yielded++;
            if (yielded > 200000) {
              AppLog.w('scan', '全盘扫描达到文件数上限，提前结束',
                  detail: cur.path);
              return;
            }
            yield entity;
          }
        }
      } on FileSystemException catch (e) {
        AppLog.w('scan', '目录不可读，已跳过',
            detail: '${cur.path}: ${e.message}');
      }
    }
  }
}
