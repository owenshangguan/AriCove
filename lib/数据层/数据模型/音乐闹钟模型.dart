// 数据层/数据模型：音乐闹钟（规格十二·补 C1）。
import '../../核心层/多语言/多语言服务.dart';
//
// 本文件只定义**闹钟数据模型与平台能力位**：
//   多条闹钟 / 重复规则（每天、工作日、自定义周几；一次性为超集保留）/
//   渐入 / 贪睡（时长自选、次数默认 2）/ 独立音量（不跟随系统）/
//   到点打断当前音乐 / 响铃 1 分钟自动停、3 分钟未关再响一次 /
//   响铃来源（随机曲库、指定歌单、指定单曲）。
//
// 不实现：系统唤醒、后台调度、响铃播放。系统唤醒引擎按平台差异后期分端接入
// （见 AlarmPlatformCapability 与 取数仓库/闹钟调度接口.dart）。

/// 重复规则类型（AlarmRepeatKind）。
enum AlarmRepeatKind {
  /// 一次性（响过后自动关闭）
  once,

  /// 每天
  daily,

  /// 工作日（周一至周五）
  workdays,

  /// 自定义周几（见 [AlarmRepeat.customDays]）
  custom,
}

/// 重复规则（AlarmRepeat）。
///
/// 星期编号约定：1 = 周一 … 7 = 周日（与 Dart 的 DateTime.weekday 一致，
/// 避免自己发明一套编号导致边界换算错误）。
class AlarmRepeat {
  const AlarmRepeat({
    this.kind = AlarmRepeatKind.once,
    this.customDays = const <int>{},
  });

  /// 重复类型。
  final AlarmRepeatKind kind;

  /// 自定义周几集合（仅 kind == custom 时使用；值 1–7）。
  final Set<int> customDays;

  /// 工作日规则（周一至周五）。
  static const Set<int> workdaySet = <int>{1, 2, 3, 4, 5};

  /// 针对某个日期，本规则是否命中。
  ///
  /// 参数 [date]：待判断的日期（只看 weekday，不看时分）。
  /// 返回 false 表示今天不响；一次性闹钟由启用状态与"已响过"标记共同决定。
  bool matchesDate(DateTime date) {
    switch (kind) {
      case AlarmRepeatKind.once:
      case AlarmRepeatKind.daily:
        return true;
      case AlarmRepeatKind.workdays:
        return workdaySet.contains(date.weekday);
      case AlarmRepeatKind.custom:
        return customDays.contains(date.weekday);
    }
  }

  /// 人类可读描述（设置页列表展示，如"工作日"、"周一、周三"）。
  String get label {
    switch (kind) {
      case AlarmRepeatKind.once:
        return t('仅一次');
      case AlarmRepeatKind.daily:
        return t('每天');
      case AlarmRepeatKind.workdays:
        return t('工作日');
      case AlarmRepeatKind.custom:
        if (customDays.isEmpty) return t('未选择');
        final names = <String>[t('一'), t('二'), t('三'), t('四'), t('五'), t('六'), t('日')];
        final sorted = customDays.toList()..sort();
        return sorted.map((d) => t('周{0}').replaceAll('{0}', '${names[d - 1]}')).join('、');
    }
  }

  AlarmRepeat copyWith({AlarmRepeatKind? kind, Set<int>? customDays}) {
    return AlarmRepeat(
      kind: kind ?? this.kind,
      customDays: customDays ?? this.customDays,
    );
  }
}

/// 响铃来源类型（AlarmRingSourceKind）。
enum AlarmRingSourceKind {
  /// 从整个曲库随机挑一首
  randomLibrary,

  /// 播放指定歌单（顺序或随机由播放模式决定）
  playlist,

  /// 播放指定单曲
  singleSong,
}

/// 响铃来源（AlarmRingSource）。
///
/// 约束：只引用**用户本机曲库**中的内容，不引用任何在线音源，
/// 避免闹钟依赖网络（断网也必须能响）。
class AlarmRingSource {
  const AlarmRingSource({
    this.kind = AlarmRingSourceKind.randomLibrary,
    this.playlistId,
    this.songId,
  });

  /// 来源类型。
  final AlarmRingSourceKind kind;

  /// 歌单 ID（kind == playlist 时必填）。
  final String? playlistId;

  /// 歌曲 ID（kind == singleSong 时必填）。
  final String? songId;

  /// 配置是否完整（缺 ID 时回落为随机曲库，避免到点无歌可播）。
  bool get isComplete {
    switch (kind) {
      case AlarmRingSourceKind.randomLibrary:
        return true;
      case AlarmRingSourceKind.playlist:
        return playlistId != null && playlistId!.isNotEmpty;
      case AlarmRingSourceKind.singleSong:
        return songId != null && songId!.isNotEmpty;
    }
  }
}

/// 一条音乐闹钟（MusicAlarm）。
class MusicAlarm {
  MusicAlarm({
    required this.alarmId,
    required this.hour,
    required this.minute,
    String? label,
    this.enabled = true,
    this.repeat = const AlarmRepeat(),
    this.ringSource = const AlarmRingSource(),
    this.fadeInSeconds = 15,
    this.snoozeEnabled = true,
    this.snoozeMinutes = 5,
    this.snoozeTimes = 2,
    this.volumePercent = 70,
    this.interruptsPlayback = true,
    this.ringStopSeconds = 60,
    this.reRingAfterSeconds = 180,
    this.vibrate = true,
    this.createdAt,
  }) : label = label ?? t('闹钟');

  /// 闹钟 ID（时间戳生成；多条闹钟靠它区分）。
  final String alarmId;

  /// 小时（0–23）。
  final int hour;

  /// 分钟（0–59）。
  final int minute;

  /// 标签（用户可写"起床""午休"等）。
  final String label;

  /// 是否启用（关闭的闹钟不参与调度，但保留配置）。
  final bool enabled;

  /// 重复规则。
  final AlarmRepeat repeat;

  /// 响铃来源。
  final AlarmRingSource ringSource;

  /// 渐入时长（秒）。0 = 直接原音量。
  /// 调参影响：15–30s 唤醒体验较自然；过长可能让人错过闹钟。
  final int fadeInSeconds;

  /// 是否允许贪睡。
  final bool snoozeEnabled;

  /// 贪睡间隔（分钟）。默认 5 分钟，常见可调范围 1–30。
  final int snoozeMinutes;

  /// 贪睡次数上限。默认 **2 次**（规格 C1），用完即按"响铃停止规则"收尾。
  final int snoozeTimes;

  /// 闹钟音量（0–100）。**单独设置，不跟随系统音量**（规格 C1）。
  /// 调参影响：响铃时以此值覆盖播放音量，停止后恢复播放器原音量。
  final int volumePercent;

  /// 到点是否打断当前音乐（默认 true，规格 C1）。
  final bool interruptsPlayback;

  /// 响铃自动停止时长（秒）。默认 **60**：响 1 分钟后停（规格 C1）。
  final int ringStopSeconds;

  /// 停铃后再响的等待时长（秒）。默认 **180**：停铃 3 分钟后若仍未关闭，再响一次（规格 C1）。
  /// 再响次数固定 1 次；之后彻底停止，等用户处理（防无限骚扰）。
  final int reRingAfterSeconds;

  /// 是否震动（仅移动端有效；桌面端忽略）。
  final bool vibrate;

  /// 创建时间（列表排序用）。
  final DateTime? createdAt;

  /// 夹紧后的闹钟音量（0–100）。
  int get safeVolumePercent =>
      volumePercent < 0 ? 0 : (volumePercent > 100 ? 100 : volumePercent);

  /// 时分显示文案（如 "07:30"）。
  String get timeLabel =>
      '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';

  /// 序列化（闹钟列表持久化用；见 状态层闹钟番茄状态）。
  Map<String, Object?> toJson() => <String, Object?>{
        'alarmId': alarmId,
        'hour': hour,
        'minute': minute,
        'label': label,
        'enabled': enabled,
        'repeatKind': repeat.kind.name,
        'customDays': repeat.customDays.toList(),
        'ringSourceKind': ringSource.kind.name,
        'ringSourcePlaylistId': ringSource.playlistId,
        'ringSourceSongId': ringSource.songId,
        'fadeInSeconds': fadeInSeconds,
        'snoozeEnabled': snoozeEnabled,
        'snoozeMinutes': snoozeMinutes,
        'snoozeTimes': snoozeTimes,
        'volumePercent': volumePercent,
        'interruptsPlayback': interruptsPlayback,
        'ringStopSeconds': ringStopSeconds,
        'reRingAfterSeconds': reRingAfterSeconds,
        'vibrate': vibrate,
        'createdAt': createdAt?.millisecondsSinceEpoch,
      };

  /// 反序列化（字段缺失/非法时回落默认值，绝不抛出——坏数据只影响这一条）。
  static MusicAlarm fromJson(Object? raw) {
    if (raw is! Map) {
      return MusicAlarm(alarmId: 'invalid', hour: 0, minute: 0);
    }
    String str(Object? v) => v is String ? v : '';
    int intOf(Object? v, int fallback) => v is int ? v : fallback;
    bool boolOf(Object? v, bool fallback) => v is bool ? v : fallback;
    final repeatKind = AlarmRepeatKind.values.firstWhere(
      (k) => k.name == str(raw['repeatKind']),
      orElse: () => AlarmRepeatKind.once,
    );
    final ringKind = AlarmRingSourceKind.values.firstWhere(
      (k) => k.name == str(raw['ringSourceKind']),
      orElse: () => AlarmRingSourceKind.randomLibrary,
    );
    final customDays = (raw['customDays'] as List?)
            ?.whereType<int>()
            .where((d) => d >= 1 && d <= 7)
            .toSet() ??
        const <int>{};
    final createdAtMs = raw['createdAt'];
    return MusicAlarm(
      alarmId: str(raw['alarmId']),
      hour: intOf(raw['hour'], 7).clamp(0, 23),
      minute: intOf(raw['minute'], 0).clamp(0, 59),
      label: str(raw['label']),
      enabled: boolOf(raw['enabled'], true),
      repeat: AlarmRepeat(kind: repeatKind, customDays: customDays),
      ringSource: AlarmRingSource(
        kind: ringKind,
        playlistId: raw['ringSourcePlaylistId'] as String?,
        songId: raw['ringSourceSongId'] as String?,
      ),
      fadeInSeconds: intOf(raw['fadeInSeconds'], 15).clamp(0, 120),
      snoozeEnabled: boolOf(raw['snoozeEnabled'], true),
      snoozeMinutes: intOf(raw['snoozeMinutes'], 5).clamp(1, 30),
      snoozeTimes: intOf(raw['snoozeTimes'], 2).clamp(0, 5),
      volumePercent: intOf(raw['volumePercent'], 70).clamp(0, 100),
      interruptsPlayback: boolOf(raw['interruptsPlayback'], true),
      ringStopSeconds: intOf(raw['ringStopSeconds'], 60).clamp(10, 600),
      reRingAfterSeconds: intOf(raw['reRingAfterSeconds'], 180).clamp(0, 1800),
      vibrate: boolOf(raw['vibrate'], true),
      createdAt: createdAtMs is int
          ? DateTime.fromMillisecondsSinceEpoch(createdAtMs)
          : null,
    );
  }

  MusicAlarm copyWith({
    String? label,
    int? hour,
    int? minute,
    bool? enabled,
    AlarmRepeat? repeat,
    AlarmRingSource? ringSource,
    int? fadeInSeconds,
    bool? snoozeEnabled,
    int? snoozeMinutes,
    int? snoozeTimes,
    int? volumePercent,
    bool? interruptsPlayback,
    int? ringStopSeconds,
    int? reRingAfterSeconds,
    bool? vibrate,
  }) {
    return MusicAlarm(
      alarmId: alarmId,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      label: label ?? this.label,
      enabled: enabled ?? this.enabled,
      repeat: repeat ?? this.repeat,
      ringSource: ringSource ?? this.ringSource,
      fadeInSeconds: fadeInSeconds ?? this.fadeInSeconds,
      snoozeEnabled: snoozeEnabled ?? this.snoozeEnabled,
      snoozeMinutes: snoozeMinutes ?? this.snoozeMinutes,
      snoozeTimes: snoozeTimes ?? this.snoozeTimes,
      volumePercent: volumePercent ?? this.volumePercent,
      interruptsPlayback: interruptsPlayback ?? this.interruptsPlayback,
      ringStopSeconds: ringStopSeconds ?? this.ringStopSeconds,
      reRingAfterSeconds: reRingAfterSeconds ?? this.reRingAfterSeconds,
      vibrate: vibrate ?? this.vibrate,
      createdAt: createdAt,
    );
  }
}

/// 闹钟运行态（AlarmRuntimeState）：记录"正在响"与"贪睡中"。
///
/// 说明：这是**瞬时状态**，不需要持久化（进程被杀后重新计算下次触发即可）；
/// 因此放在状态层内存态，不写入设置表。
class AlarmRuntimeState {
  const AlarmRuntimeState({
    this.ringingAlarmId,
    this.snoozedUntil,
    this.lastTriggeredAt,
    this.reRingUsed = false,
    this.stoppedButNotDismissed = false,
  });

  /// 正在响铃的闹钟 ID（null = 没有闹钟在响）。
  final String? ringingAlarmId;

  /// 贪睡截止时间（null = 不在贪睡中）。
  final DateTime? snoozedUntil;

  /// 上次触发时间（防止同一分钟重复触发）。
  final DateTime? lastTriggeredAt;

  /// "停铃后再响一次"是否已用掉（规格 C1：只再响一次）。
  final bool reRingUsed;

  /// 已自动停铃但用户尚未关闭（触发再响等待计时）。
  final bool stoppedButNotDismissed;

  /// 是否正在响铃。
  bool get isRinging => ringingAlarmId != null;

  /// 是否正在贪睡。
  bool get isSnoozing =>
      snoozedUntil != null && snoozedUntil!.isAfter(DateTime.now());

  AlarmRuntimeState copyWith({
    String? ringingAlarmId,
    DateTime? snoozedUntil,
    DateTime? lastTriggeredAt,
    bool? reRingUsed,
    bool? stoppedButNotDismissed,
    bool clearRinging = false,
    bool clearSnooze = false,
  }) {
    return AlarmRuntimeState(
      ringingAlarmId:
          clearRinging ? null : (ringingAlarmId ?? this.ringingAlarmId),
      snoozedUntil: clearSnooze ? null : (snoozedUntil ?? this.snoozedUntil),
      lastTriggeredAt: lastTriggeredAt ?? this.lastTriggeredAt,
      reRingUsed: reRingUsed ?? this.reRingUsed,
      stoppedButNotDismissed:
          stoppedButNotDismissed ?? this.stoppedButNotDismissed,
    );
  }
}

/// 闹钟的平台能力位（AlarmPlatformCapability）。
///
/// 规格明确"系统唤醒引擎后期分端，安卓/iOS 差异大，本阶段只留位"。
/// 这里把差异登记成常量，调度接口据此决定"能不能做到精确唤醒"，
/// 做不到时 UI 需明确提示，而不是假装能响。
class AlarmPlatformCapability {
  const AlarmPlatformCapability({
    required this.platformKey,
    required this.exactWakeSupported,
    required this.backgroundPlaybackSupported,
    required this.noteForUi,
  });

  /// 平台标识（'android' / 'ios' / 'macos' / 'windows' / 'linux'）。
  final String platformKey;

  /// 是否支持精确定时唤醒（到点准时响）。
  final bool exactWakeSupported;

  /// 是否支持应用退到后台后继续响铃（需后台播放/通知能力）。
  final bool backgroundPlaybackSupported;

  /// 给 UI 的提示文案（平台限制时展示）。
  final String noteForUi;

  /// 各平台能力占位（后期按实际实现校准）。
  static final Map<String, AlarmPlatformCapability> byPlatform =
      <String, AlarmPlatformCapability>{
    'android': AlarmPlatformCapability(
      platformKey: 'android',
      exactWakeSupported: true,
      backgroundPlaybackSupported: true,
      noteForUi: t('需"精确闹钟"权限（Android 12+），未授予时可能延迟响铃。'),
    ),
    'ios': AlarmPlatformCapability(
      platformKey: 'ios',
      exactWakeSupported: false,
      backgroundPlaybackSupported: true,
      noteForUi:
          t('iOS 不允许第三方应用像系统闹钟那样抢占响铃；App 在后台/被关闭时可能无法准时响铃。'),
    ),
    'macos': AlarmPlatformCapability(
      platformKey: 'macos',
      exactWakeSupported: false,
      backgroundPlaybackSupported: true,
      noteForUi: t('桌面端依赖应用运行；系统睡眠时可能不响。'),
    ),
    'windows': AlarmPlatformCapability(
      platformKey: 'windows',
      exactWakeSupported: false,
      backgroundPlaybackSupported: true,
      noteForUi: t('桌面端依赖应用运行；系统睡眠时可能不响。'),
    ),
    'linux': AlarmPlatformCapability(
      platformKey: 'linux',
      exactWakeSupported: false,
      backgroundPlaybackSupported: true,
      noteForUi: t('桌面端依赖应用运行；系统休眠时可能不响。'),
    ),
  };
}
