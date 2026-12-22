// 数据层/数据模型：日常播放与曲库（规格十二·补 D）。
//
// 本文件只定义结构，不实现任何功能：
//   1. 睡眠定时（倒计时/固定时刻/播完当前曲，渐弱淡出）
//   2. 播放模式（顺序、单曲循环、列表循环、随机；随机=不重复随机，避开最近 10 首）
//   3. 队列恢复快照（恢复上次队列与播放位置）
//   4. 歌单 / 收藏 / 五星评分 / 标签
//   5. 分类浏览（歌手/专辑/文件夹/风格/年份）
//   6. 封面管理与扫描设置
//   7. 本地备份/导出（不上传）

/// 播放模式（PlayMode）——规格 D2 / 十六-4 的**四种**。
///
/// 注意：**随机 = 不重复随机**（不单列独立的"随机不重复"模式）：
/// 随机时自动避开最近 [ShufflePolicy.avoidRecentCount] 首已播曲目，
/// 播完一轮后才允许重复。跳过策略见 [ShufflePolicy]。
///
/// 命名约定：放在数据层，是因为它属于"播放行为的数据定义"，
/// 状态层与统一接口层都引用它，避免各处重复定义导致语义不一致。
enum PlayMode {
  /// 顺序播放（列表放完按 [QueueEndPolicy] 处理）
  sequential,

  /// 单曲循环（当前曲无限重复）
  singleLoop,

  /// 列表循环（放完回到第一首）
  listLoop,

  /// 随机播放（**不重复随机**：避开最近 10 首已播，一轮播完才可重复）
  shuffle,
}

/// 随机播放策略（ShufflePolicy）：规格 D2 / 十六-4 的"不重复随机"参数。
class ShufflePolicy {
  const ShufflePolicy._();

  /// 随机选下一首时，避开最近已播的曲目数。默认 **10**（规格固定值）。
  /// 调参影响：调大更难听到重复（但小队列可能无歌可选）；候选不足时放行重复。
  static const int avoidRecentCount = 10;
}

/// 睡眠定时模式（SleepTimerMode）。
enum SleepTimerMode {
  /// 关闭（不定时）
  off,

  /// 倒计时（N 分钟后停止）
  countdown,

  /// 固定时刻（到点停止，如 23:30）
  fixedTime,

  /// 播完当前曲目后停止
  endOfTrack,
}

/// 睡眠定时配置（SleepTimerConfig）：部分字段持久化（用户上次选择），
/// 但"剩余时间"属于运行态，见状态层。
class SleepTimerConfig {
  const SleepTimerConfig({
    this.mode = SleepTimerMode.off,
    this.countdownMinutes = 30,
    this.fixedHour = 23,
    this.fixedMinute = 0,
    this.fadeOutSeconds = 10,
    this.keepQueueAndPosition = true,
  });

  /// 定时模式。
  final SleepTimerMode mode;

  /// 倒计时分钟数（mode == countdown 时使用）。默认 30。
  /// 调参影响：常见 15/30/45/60/90；改动只影响下次启动定时。
  final int countdownMinutes;

  /// 固定时刻-小时（0–23，mode == fixedTime 时使用）。
  final int fixedHour;

  /// 固定时刻-分钟（0–59）。
  final int fixedMinute;

  /// 渐弱淡出时长（秒）。默认 10，**由用户自定义**（规格 D1）。
  /// 调参影响：0 = 直接停；10–30s 睡眠体验更自然（不会突然安静）。
  final int fadeOutSeconds;

  /// 到点停止后是否保留队列与播放位置（默认 true，规格 D1：
  /// "到点后停止播放（保留队列与位置）"，下次进入可续听）。
  final bool keepQueueAndPosition;

  /// 固定时刻文案（如 "23:30"）。
  String get fixedTimeLabel =>
      '${fixedHour.toString().padLeft(2, '0')}:'
      '${fixedMinute.toString().padLeft(2, '0')}';

  SleepTimerConfig copyWith({
    SleepTimerMode? mode,
    int? countdownMinutes,
    int? fixedHour,
    int? fixedMinute,
    int? fadeOutSeconds,
    bool? keepQueueAndPosition,
  }) {
    return SleepTimerConfig(
      mode: mode ?? this.mode,
      countdownMinutes: countdownMinutes ?? this.countdownMinutes,
      fixedHour: fixedHour ?? this.fixedHour,
      fixedMinute: fixedMinute ?? this.fixedMinute,
      fadeOutSeconds: fadeOutSeconds ?? this.fadeOutSeconds,
      keepQueueAndPosition: keepQueueAndPosition ?? this.keepQueueAndPosition,
    );
  }
}

/// 队列播完后的行为（QueueEndPolicy）：规格 D3 / 十六-5。
enum QueueEndPolicy {
  /// 默认：停止并**保留队列与位置**（下次进入可续）
  stopAndKeep,

  /// 自动循环整个列表（可选开启）
  loopList,
}

/// 队列操作约定（QueueOps）：结构位（规格 D3 / 十六-5）。
///
/// 说明：
///   · "下一首播放" = 插到**当前曲目之后**（即 index = currentIndex + 1）；
///   · 队列**不设硬上限**：以设备内存可承载为准（参考主流本地播放器的万级曲目），
///     不写死数字，避免人为封顶；
///   · 拖拽排序由渲染层发起、状态层落库，本类只登记插入位置的统一算法。
class QueueOps {
  const QueueOps._();

  /// "下一首播放"的插入下标（当前曲目之后；空队列视为 0）。
  static int playNextIndex({required int currentIndex, required int queueLength}) {
    if (queueLength <= 0) return 0;
    final i = currentIndex + 1;
    return i > queueLength ? queueLength : i;
  }
}

/// 队列快照（QueueSnapshot）：用于"恢复上次队列与播放位置"。
///
/// 只存歌曲 ID 与位置，不存整个 Song（歌曲元数据以曲库表为准，
/// 避免同一首歌在快照与曲库里数据不一致）。
class QueueSnapshot {
  const QueueSnapshot({
    required this.songIds,
    required this.currentIndex,
    required this.positionMs,
    required this.savedAt,
    this.sourceLabel,
    this.playMode = PlayMode.sequential,
    this.endPolicy = QueueEndPolicy.stopAndKeep,
  });

  /// 队列歌曲 ID（有序）。
  final List<String> songIds;

  /// 当前播放曲在队列中的下标（越界时由调用方夹紧）。
  final int currentIndex;

  /// 当前播放位置（毫秒）。
  final int positionMs;

  /// 保存时间。
  final DateTime savedAt;

  /// 队列来源说明（如"专辑：XXX"、"搜索结果"；用于 UI 显示从哪继续）。
  final String? sourceLabel;

  /// 当时的播放模式（恢复时一并还原，更贴近用户预期）。
  final PlayMode playMode;

  /// 当时的"播完后行为"（恢复时一并还原）。
  final QueueEndPolicy endPolicy;

  /// 快照是否可用（空队列视为不可恢复）。
  bool get isRestorable => songIds.isNotEmpty;

  /// 当前播放位置 Duration。
  Duration get position => Duration(milliseconds: positionMs);
}

/// 歌单（Playlist）。
class Playlist {
  const Playlist({
    required this.playlistId,
    required this.name,
    this.songIds = const <String>[],
    this.createdAt,
    this.updatedAt,
    this.coverSongId,
    this.note,
  });

  /// 歌单 ID。
  final String playlistId;

  /// 歌单名称（用户可改）。
  final String name;

  /// 歌曲 ID 列表（有序；重复添加由状态层去重）。
  final List<String> songIds;

  /// 创建时间 / 更新时间（列表排序与"最近修改"展示用）。
  final DateTime? createdAt;
  final DateTime? updatedAt;

  /// 封面来源歌曲 ID（null = 用第一首歌封面或默认占位）。
  final String? coverSongId;

  /// 备注（可选）。
  final String? note;

  /// 歌曲数量。
  int get songCount => songIds.length;

  Playlist copyWith({
    String? name,
    List<String>? songIds,
    DateTime? updatedAt,
    String? coverSongId,
    String? note,
  }) {
    return Playlist(
      playlistId: playlistId,
      name: name ?? this.name,
      songIds: songIds ?? this.songIds,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      coverSongId: coverSongId ?? this.coverSongId,
      note: note ?? this.note,
    );
  }
}

/// 一次播放事件（PlayEvent）：收听统计的唯一原料。
///
/// 只记"什么时候听了哪首"，不记时长：单曲时长从曲库真源取，
/// 避免两处数据不一致（曲库重扫改了时长，统计跟着自动修正）。
class PlayEvent {
  const PlayEvent({required this.songId, required this.at});

  /// 歌曲 ID。
  final String songId;

  /// 开始播放的时刻（本地时间）。
  final DateTime at;

  Map<String, Object?> toJson() => {
        'id': songId,
        'at': at.millisecondsSinceEpoch,
      };

  static PlayEvent? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = raw['id'];
    final at = raw['at'];
    if (id is! String || at is! num) return null;
    return PlayEvent(
      songId: id,
      at: DateTime.fromMillisecondsSinceEpoch(at.toInt()),
    );
  }
}

/// 聚合后的统计结果（给"收听统计"卡直接用）。
class ListenStatsSummary {
  const ListenStatsSummary({
    required this.plays,
    required this.uniqueSongs,
    required this.totalDuration,
    required this.topSongIds,
  });

  /// 播放次数。
  final int plays;

  /// 不同曲目数。
  final int uniqueSongs;

  /// 累计时长（按曲目时长求和；无时长信息的曲目按 0 计）。
  final Duration totalDuration;

  /// 播放最多的前三首（songId，可能不足 3 个）。
  final List<String> topSongIds;

  bool get isEmpty => plays == 0;
}

/// 歌曲的个人标记（SongMark）：收藏 / 喜欢 / 五星评分 / 标签 / 跳过 / 纯音乐。
///
/// 说明：全部挂在 songId 上，与歌曲表分离，
/// 曲库重扫（歌曲元数据变化）不会丢掉用户标记。
/// **收藏与"喜欢"是两个独立状态**（规格 D4）：
///   收藏（favorited）= 归入"我的收藏"清单；喜欢（liked）= 轻量红心表态；
///   互不联动，UI 也不得把一个当另一个显示。
/// 列表上**不显示**评分/标签（规格 D4），只在其详情/编辑入口可见。
class SongMark {
  const SongMark({
    required this.songId,
    this.favorited = false,
    this.liked = false,
    this.rating = 0,
    this.tags = const <String>[],
    this.skipForever = false,
    this.pureMusic = false,
    this.updatedAt,
  });

  /// 歌曲 ID。
  final String songId;

  /// 是否收藏（"我的收藏"清单成员资格）。
  final bool favorited;

  /// 是否喜欢（独立于收藏的红心表态，规格 D4）。
  final bool liked;

  /// 是否标记"不再播放"（规格 D10：随机/自动连播时跳过，曲库中仍可见）。
  final bool skipForever;

  /// 是否纯音乐（规格 D6：无人声曲目，歌词区隐藏）。
  final bool pureMusic;

  /// 五星评分（0 = 未评分，1–5 星）。
  /// 调参影响：只影响排序/筛选；0 表示"没打过分"，不是"0 星"。
  final int rating;

  /// 标签（用户自定义文本，如"通勤""睡前"）。
  final List<String> tags;

  /// 更新时间。
  final DateTime? updatedAt;

  /// 夹紧后的评分（0–5）。
  int get safeRating => rating < 0 ? 0 : (rating > 5 ? 5 : rating);

  SongMark copyWith({
    bool? favorited,
    bool? liked,
    int? rating,
    List<String>? tags,
    bool? skipForever,
    bool? pureMusic,
    DateTime? updatedAt,
  }) {
    return SongMark(
      songId: songId,
      favorited: favorited ?? this.favorited,
      liked: liked ?? this.liked,
      rating: rating ?? this.rating,
      tags: tags ?? this.tags,
      skipForever: skipForever ?? this.skipForever,
      pureMusic: pureMusic ?? this.pureMusic,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// 分类浏览维度（LibraryGroupBy）。
enum LibraryGroupBy {
  /// 按歌手
  artist,

  /// 按专辑
  album,

  /// 按文件夹（本地曲库常用）
  folder,

  /// 按风格（从元数据 genre 读取）
  genre,

  /// 按年份（从元数据 year 读取）
  year,
}

/// 分类分组结果（LibraryGroup）：重扫后由取数仓库层生成，页面只读。
class LibraryGroup {
  const LibraryGroup({
    required this.groupKey,
    required this.title,
    this.songIds = const <String>[],
    this.coverUri,
    this.subtitle,
  });

  /// 分组键（歌手名/专辑名/文件夹路径/风格/年份）。
  final String groupKey;

  /// 显示标题。
  final String title;

  /// 组内歌曲 ID（有序）。
  final List<String> songIds;

  /// 组封面（专辑/文件夹封面；可为 null）。
  final String? coverUri;

  /// 副标题（如"12 首 · 2020"）。
  final String? subtitle;

  /// 组内曲目数。
  int get count => songIds.length;
}

/// 扫描归类结果（ScanBucket）：规格 D12"录音及其他归档区"。
enum ScanBucket {
  /// 正式曲库（进入曲库、可进历史记录）
  normalLibrary,

  /// "录音及其他"归档区：未跳过的过大/过小音频。
  /// 可浏览、可一次性播放；**不进历史记录、不进正式曲库**。
  recordingsAndOthers,
}

/// 扫描设置（ScanSettings）：可选目录、排除目录、扫描时机、按格式扫描、归档规则。
class ScanSettings {
  const ScanSettings({
    this.includeDirectories = const <String>[],
    this.excludeDirectories = const <String>[],
    // v1.0.2：默认开启启动时自动扫描（大目录慢，扫描期间顶部有状态条提示）。
    this.scanOnStartup = true,
    this.includeHiddenFiles = false,
    this.minDurationSeconds = 5,
    this.followSymlinks = false,
    this.scanByFormat = false,
    this.skipUnsupportedFormats = true,
    this.backgroundScan = true,
    this.archiveOversizeMb = 100,
    this.recordingMaxDurationSeconds = 30,
  });

  /// 指定扫描的目录（空 = 由平台默认音乐目录 + 用户手动添加）。
  final List<String> includeDirectories;

  /// 排除的目录（如缓存、录音目录）。
  final List<String> excludeDirectories;

  /// 是否启动时自动扫描（默认 false：避免每次启动都扫盘耗电）。
  final bool scanOnStartup;

  /// 是否包含隐藏文件/隐藏目录（默认 false）。
  final bool includeHiddenFiles;

  /// 最短时长过滤（秒）：低于该时长的文件视为提示音/碎片，默认 5s。
  /// 调参影响：设为 0 会扫进大量系统提示音；过大可能漏掉短小的间奏曲。
  final int minDurationSeconds;

  /// 是否跟随符号链接（默认 false，防循环链接导致无限扫描）。
  final bool followSymlinks;

  /// 录音候选时长阈值（秒，默认 30）：低于该时长的文件配合录音特征
  /// （录音目录命中 / 低码率语音格式 / 时间戳命名）归入"录音及其他"。
  /// 可在扫描设置卡调节（10–120 秒）；调参影响见 本地扫描服务.dart 注释。
  final int recordingMaxDurationSeconds;

  /// 是否"按格式扫描"（规格 D12）。**按格式扫描时不跳过任何格式**：
  /// 所有音频文件都收（含平台原生不支持的），播放时再由格式分流提示；
  /// false 时是否跳过不支持的格式由 [skipUnsupportedFormats] 手动开关决定。
  final bool scanByFormat;

  /// 非按格式扫描时，是否跳过本平台不支持的格式（用户手动开关，默认跳过）。
  /// 被跳过的文件不进曲库也不进归档区（与"录音及其他归档"不同——那是"未跳过"的）。
  final bool skipUnsupportedFormats;

  /// 是否后台扫描（默认 true：规格 D12，大文件扫描不阻塞界面）。
  /// 实现约定：扫描走独立 isolate/后台任务，进度经状态层四态上抛。
  final bool backgroundScan;

  /// "过大音频"阈值（MB）：超过则归入"录音及其他"归档区（规格 D12）。
  /// 默认 100MB；"过小"阈值复用 [minDurationSeconds]。
  /// 归档区条目可浏览、可一次性播放，不进历史记录、不进正式曲库。
  final int archiveOversizeMb;

  /// 按文件大小归类（> archiveOversizeMb → 归档区）。
  ScanBucket classifyBySizeBytes(int bytes) =>
      bytes > archiveOversizeMb * 1024 * 1024
          ? ScanBucket.recordingsAndOthers
          : ScanBucket.normalLibrary;

  /// 按时长归类（< minDurationSeconds → 归档区；其余 → 正式曲库）。
  ScanBucket classifyByDuration(Duration duration) =>
      duration.inSeconds < minDurationSeconds
          ? ScanBucket.recordingsAndOthers
          : ScanBucket.normalLibrary;

  /// 某个路径是否应被跳过（在排除目录内，或隐藏且不包含隐藏文件）。
  ///
  /// 参数 [path]：待判断的绝对路径。
  /// 说明：只做前缀匹配（足够覆盖"排除整个目录"的需求），不解析符号链接。
  bool shouldSkipPath(String path) {
    for (final excluded in excludeDirectories) {
      if (excluded.isNotEmpty && path.startsWith(excluded)) return true;
    }
    if (!includeHiddenFiles) {
      final segments = path.split(RegExp(r'[/\\]'));
      for (final segment in segments) {
        if (segment.startsWith('.') && segment.length > 1) return true;
      }
    }
    return false;
  }
}

/// 收听统计周期（ListenStatsPeriod）：规格 D9"统计总时长/首数（按周/月）"。
///
/// 说明：最近播放/最近添加/最常播放/播放次数/历史全部**本地记录**，不上传；
/// 统计入口结构位（数据落库与聚合在第四阶段实现）。
enum ListenStatsPeriod {
  /// 按周
  week,

  /// 按月
  month,
}

/// 备份内容范围（BackupScope）：决定导出哪些数据（全部只写本地文件）。
class BackupScope {
  const BackupScope({
    this.includeSettings = true,
    this.includePlaylists = true,
    this.includeMarks = true,
    this.includeSourceConfigs = false,
    this.includeQueueSnapshot = true,
    this.includeHistory = false,
  });

  /// 是否包含设置项。
  final bool includeSettings;

  /// 是否包含歌单。
  final bool includePlaylists;

  /// 是否包含收藏/评分/标签。
  final bool includeMarks;

  /// 是否包含音源配置（默认 false：配置里可能含用户私有地址，默认不导出更安全）。
  final bool includeSourceConfigs;

  /// 是否包含上次播放队列快照。
  final bool includeQueueSnapshot;

  /// 是否包含播放历史。
  final bool includeHistory;

  /// 歌单导出/导入说明（规格 D4"歌单支持导出/导入"）：
  /// 歌单随本备份机制走（[includePlaylists]），导入走"预览 → 确认 → 写入"。
  bool get supportsPlaylistExchange => includePlaylists;
}

/// 导出结果（BackupResult）：本地文件路径 + 内容摘要。
class BackupResult {
  const BackupResult({
    required this.filePath,
    required this.createdAt,
    required this.bytes,
    required this.scope,
  });

  /// 导出文件路径（应用文档目录/用户选择目录）。
  final String filePath;

  /// 导出时间。
  final DateTime createdAt;

  /// 文件大小（字节）。
  final int bytes;

  /// 导出范围（便于 UI 说明"这份备份包含什么"）。
  final BackupScope scope;
}


// ─────────────────────────────────────────────────────────────────────────────
// 播放功能细节（规格十六"播放功能细节"）：只建数据结构位，第三阶段接入内核。
// ─────────────────────────────────────────────────────────────────────────────

/// 倍速播放配置（PlaybackSpeedConfig）：规格十六-1，0.5–2.0 倍速可调。
class PlaybackSpeedConfig {
  const PlaybackSpeedConfig({
    this.speed = 1.0,
    this.minSpeed = 0.5,
    this.maxSpeed = 2.0,
  });

  /// 当前倍速（默认 1.0 = 原速）。
  /// 调参影响：只改变播放速率，不变调的实现交由内核（实装时校验平台能力）。
  final double speed;

  /// 允许的最小倍速。固定 0.5（规格）。
  final double minSpeed;

  /// 允许的最大倍速。固定 2.0（规格）。
  final double maxSpeed;

  /// 夹紧后的倍速（越界收敛到 0.5–2.0）。
  double get safeSpeed =>
      speed < minSpeed ? minSpeed : (speed > maxSpeed ? maxSpeed : speed);

  /// 以指定倍速生成新配置（自动夹紧）。
  PlaybackSpeedConfig withSpeed(double value) =>
      PlaybackSpeedConfig(speed: value, minSpeed: minSpeed, maxSpeed: maxSpeed);
}

/// 逐歌进度记忆（SongProgressMemo）：规格十六-2。
///
/// 每首歌单独记忆听到的位置，再次进入续播；
/// 由播放器状态层在暂停/切歌/退后台时写入，第四阶段持久化。
class SongProgressMemo {
  const SongProgressMemo({
    required this.songId,
    required this.positionMs,
    required this.updatedAt,
  });

  /// 歌曲 ID。
  final String songId;

  /// 上次听到的位置（毫秒）。
  final int positionMs;

  /// 更新时间（清理策略用：例如只保留近 500 条，超出淘汰最旧的）。
  final DateTime updatedAt;

  /// 播放位置 Duration。
  Duration get position => Duration(milliseconds: positionMs);

  /// 是否接近曲尾（默认阈值：剩余不足 10 秒视为"听完"，续播时建议从头播）。
  /// 参数 [totalDuration]：该曲总时长（未知传 null，视为不接近曲尾）。
  bool isNearEnd(Duration? totalDuration) {
    final total = totalDuration;
    if (total == null) return false;
    return total - position < const Duration(seconds: 10);
  }
}

/// 线控/蓝牙耳机按键映射（HeadsetKeyMap）：规格十六-3 的**结构位**。
///
/// 约定（规格已定，实装时经 audio_service 的媒体按键事件分发）：
///   · 蓝牙耳机多键：三击音量减键 = 音量减；三击音量加键 = 音量加；
///   · 单按钮线控：三击 = 音量减，四击 = 音量加；
///   · 单击/双击（播放/暂停/切歌）由系统与 audio_service 常规映射承接，
///     本 App 不抢占默认行为，避免与系统语义冲突。
class HeadsetKeyMap {
  const HeadsetKeyMap._();

  /// 多键耳机：三击"音量减"键 → 音量减。
  static const String multiKeyTripleVolumeDown = 'triple_click_vol_down';

  /// 多键耳机：三击"音量加"键 → 音量加。
  static const String multiKeyTripleVolumeUp = 'triple_click_vol_up';

  /// 单按钮线控：三击 → 音量减。
  static const String singleButtonTriple = 'triple_click';

  /// 单按钮线控：四击 → 音量加。
  static const String singleButtonQuadruple = 'quadruple_click';
}
