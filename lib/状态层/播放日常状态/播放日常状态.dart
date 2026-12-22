// 状态层：日常播放与曲库状态（全 App 唯一数据存放处）。
//
// 规格十二·补 D：
//   1 睡眠定时（倒计时/固定时刻/播完当前曲 + 渐弱）
//   3 队列管理（恢复上次队列与播放位置）
//   4 歌单 / 收藏 / 五星评分 / 标签
//   5 分类浏览维度
//   8 扫描设置（可选目录、排除目录、扫描时机）
//
// 本阶段：结构与内存态；持久化、文件扫描、播放动作全标 TODO。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../数据层/数据模型/播放日常模型.dart';

/// 日常播放状态数据（PlayDailyStateData）。
class PlayDailyStateData {
  const PlayDailyStateData({
    this.sleepConfig = const SleepTimerConfig(),
    this.sleepDeadline,
    this.queueSnapshot,
    this.playlists = const <Playlist>[],
    this.marks = const <String, SongMark>{},
    this.scanSettings = const ScanSettings(),
    this.groupBy = LibraryGroupBy.artist,
  });

  /// 睡眠定时配置。
  final SleepTimerConfig sleepConfig;

  /// 睡眠定时截止时间（null = 未启动）。倒计时/固定时刻都折算成绝对时间，
  /// 这样应用被挂起再恢复也能正确判断"是否已到点"。
  final DateTime? sleepDeadline;

  /// 上次播放队列快照（用于"恢复上次队列与播放位置"）。
  final QueueSnapshot? queueSnapshot;

  /// 用户歌单列表。
  final List<Playlist> playlists;

  /// 歌曲标记：songId → SongMark（收藏/评分/标签）。
  final Map<String, SongMark> marks;

  /// 扫描设置。
  final ScanSettings scanSettings;

  /// 曲库分类维度（默认按歌手）。
  final LibraryGroupBy groupBy;

  /// 睡眠定时是否处于激活状态。
  bool get isSleepTimerActive => sleepDeadline != null;

  /// 睡眠定时剩余时间（未启动返回 null；已到点返回 Duration.zero）。
  Duration? get sleepRemaining {
    final deadline = sleepDeadline;
    if (deadline == null) return null;
    final left = deadline.difference(DateTime.now());
    return left.isNegative ? Duration.zero : left;
  }

  /// 某首歌的标记（无标记时返回默认空标记，避免调用方判空）。
  SongMark markOf(String songId) =>
      marks[songId] ?? SongMark(songId: songId);

  /// 收藏列表（按更新时间倒序）。
  List<SongMark> get favorites {
    final list = marks.values.where((m) => m.favorited).toList()
      ..sort((a, b) {
        final at = a.updatedAt?.millisecondsSinceEpoch ?? 0;
        final bt = b.updatedAt?.millisecondsSinceEpoch ?? 0;
        return bt.compareTo(at);
      });
    return list;
  }

  PlayDailyStateData copyWith({
    SleepTimerConfig? sleepConfig,
    DateTime? sleepDeadline,
    QueueSnapshot? queueSnapshot,
    List<Playlist>? playlists,
    Map<String, SongMark>? marks,
    ScanSettings? scanSettings,
    LibraryGroupBy? groupBy,
    bool clearSleepDeadline = false,
  }) {
    return PlayDailyStateData(
      sleepConfig: sleepConfig ?? this.sleepConfig,
      sleepDeadline:
          clearSleepDeadline ? null : (sleepDeadline ?? this.sleepDeadline),
      queueSnapshot: queueSnapshot ?? this.queueSnapshot,
      playlists: playlists ?? this.playlists,
      marks: marks ?? this.marks,
      scanSettings: scanSettings ?? this.scanSettings,
      groupBy: groupBy ?? this.groupBy,
    );
  }
}

/// 日常播放控制器（PlayDailyController；空壳）。
class PlayDailyController extends Notifier<PlayDailyStateData> {
  @override
  PlayDailyStateData build() {
    // TODO(第四阶段)：经取数仓库读回歌单/标记/扫描设置/上次队列快照。
    return const PlayDailyStateData();
  }

  // ── 睡眠定时 ──

  /// 启动倒计时睡眠定时。
  ///
  /// 参数 [minutes]：多少分钟后停止（≤ 0 视为取消）。
  Future<void> startSleepCountdown(int minutes) async {
    if (minutes <= 0) return stopSleepTimer();
    final config = state.sleepConfig.copyWith(
      mode: SleepTimerMode.countdown,
      countdownMinutes: minutes,
    );
    state = state.copyWith(
      sleepConfig: config,
      sleepDeadline: DateTime.now().add(Duration(minutes: minutes)),
    );
    // TODO(播放实装后)：到点经播放器状态层"渐弱 → 暂停"（fadeOutSeconds）。
  }

  /// 启动固定时刻睡眠定时。
  ///
  /// 参数 [hour]/[minute]：目标时刻；若今天已过，则顺延到明天。
  Future<void> startSleepFixedTime(int hour, int minute) async {
    final now = DateTime.now();
    var target = DateTime(now.year, now.month, now.day, hour, minute);
    if (!target.isAfter(now)) target = target.add(const Duration(days: 1));
    state = state.copyWith(
      sleepConfig: state.sleepConfig.copyWith(
        mode: SleepTimerMode.fixedTime,
        fixedHour: hour,
        fixedMinute: minute,
      ),
      sleepDeadline: target,
    );
  }

  /// 播完当前曲目后停止。
  Future<void> startSleepEndOfTrack() async {
    state = state.copyWith(
      sleepConfig: state.sleepConfig.copyWith(mode: SleepTimerMode.endOfTrack),
      // 无固定截止时间：由播放器状态层的"播放结束"事件触发停止。
      clearSleepDeadline: true,
    );
  }

  /// 取消睡眠定时。
  Future<void> stopSleepTimer() async {
    state = state.copyWith(
      sleepConfig: state.sleepConfig.copyWith(mode: SleepTimerMode.off),
      clearSleepDeadline: true,
    );
  }

  /// 修改渐弱时长（秒）。
  Future<void> setSleepFadeOut(int seconds) async {
    state = state.copyWith(
      sleepConfig: state.sleepConfig.copyWith(fadeOutSeconds: seconds),
    );
  }

  // ── 队列快照 ──

  /// 保存当前队列与播放位置（退出应用/切歌时调用，用于下次恢复）。
  Future<void> saveQueueSnapshot(QueueSnapshot snapshot) async {
    state = state.copyWith(queueSnapshot: snapshot);
    // TODO(第四阶段)：持久化（只存 songIds + 位置，元数据以曲库为准）。
  }

  /// 恢复上次队列快照（返回快照供播放器状态层重建队列；null = 无可恢复内容）。
  QueueSnapshot? takeRestorableSnapshot() {
    final snapshot = state.queueSnapshot;
    if (snapshot == null || !snapshot.isRestorable) return null;
    return snapshot;
  }

  /// 清空队列快照。
  Future<void> clearQueueSnapshot() async {
    state = state.copyWith(queueSnapshot: null);
  }

  // ── 歌单 ──

  /// 新建歌单。
  Future<Playlist> createPlaylist(String name) async {
    final playlist = Playlist(
      playlistId: 'pl.${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(
      playlists: <Playlist>[...state.playlists, playlist],
    );
    return playlist;
  }

  /// 向歌单添加歌曲（重复添加自动去重）。
  Future<void> addSongToPlaylist(String playlistId, String songId) async {
    state = state.copyWith(
      playlists: [
        for (final p in state.playlists)
          if (p.playlistId == playlistId)
            p.copyWith(
              songIds: p.songIds.contains(songId)
                  ? p.songIds
                  : <String>[...p.songIds, songId],
              updatedAt: DateTime.now(),
            )
          else
            p,
      ],
    );
  }

  /// 从歌单移除歌曲。
  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    state = state.copyWith(
      playlists: [
        for (final p in state.playlists)
          if (p.playlistId == playlistId)
            p.copyWith(
              songIds: p.songIds.where((id) => id != songId).toList(),
              updatedAt: DateTime.now(),
            )
          else
            p,
      ],
    );
  }

  /// 删除歌单（不删除歌曲本身）。
  Future<void> deletePlaylist(String playlistId) async {
    state = state.copyWith(
      playlists: state.playlists.where((p) => p.playlistId != playlistId).toList(),
    );
  }

  // ── 收藏 / 评分 / 标签 ──

  /// 切换收藏状态。
  Future<void> toggleFavorite(String songId) async {
    final current = state.markOf(songId);
    final updated = current.copyWith(
      favorited: !current.favorited,
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(
      marks: <String, SongMark>{...state.marks, songId: updated},
    );
  }

  /// 设置五星评分（0 = 清除评分，1–5 星）。
  Future<void> setRating(String songId, int stars) async {
    final current = state.markOf(songId);
    final updated = current.copyWith(
      rating: stars < 0 ? 0 : (stars > 5 ? 5 : stars),
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(
      marks: <String, SongMark>{...state.marks, songId: updated},
    );
  }

  /// 设置某首歌的标签（整组替换；去重由 UI 侧输入时保证）。
  Future<void> setTags(String songId, List<String> tags) async {
    final current = state.markOf(songId);
    state = state.copyWith(
      marks: <String, SongMark>{
        ...state.marks,
        songId: current.copyWith(tags: tags, updatedAt: DateTime.now()),
      },
    );
  }

  // ── 分类与扫描设置 ──

  /// 切换分类维度（歌手/专辑/文件夹/风格/年份）。
  Future<void> setGroupBy(LibraryGroupBy groupBy) async {
    state = state.copyWith(groupBy: groupBy);
  }

  /// 更新扫描设置（目录、排除项、扫描时机）。
  Future<void> updateScanSettings(ScanSettings settings) async {
    state = state.copyWith(scanSettings: settings);
    // TODO(第四阶段)：持久化；下次扫描按新设置执行。
  }
}

/// 日常播放 Provider（全 App 唯一）。
final playDailyStateProvider =
    NotifierProvider<PlayDailyController, PlayDailyStateData>(
        PlayDailyController.new);
