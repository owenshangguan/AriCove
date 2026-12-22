// 数据层/取数仓库：闹钟/番茄钟配置持久仓库（AlarmPomodoroStore）。
//
// 底层：SettingsStore 键值文件（键：设置存储.dart 的 SettingsKeys.alarms / pomodoro）。
// 纪律：只被状态层调用；读写失败不阻塞（坏数据回落空表/默认值，见模型 fromJson）。

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '../数据模型/番茄钟模型.dart';
import '../数据模型/音乐闹钟模型.dart';

/// 闹钟与番茄钟配置持久仓库。
class AlarmPomodoroStore {
  const AlarmPomodoroStore._();

  /// 读取全部闹钟（无数据/损坏 → 空表）。
  static Future<List<MusicAlarm>> loadAlarms() async {
    try {
      if (!SettingsStore.instance.isAttached) return const <MusicAlarm>[];
      final raw = await SettingsStore.instance.readJson(SettingsKeys.alarms);
      if (raw is! List) return const <MusicAlarm>[];
      final alarms = <MusicAlarm>[
        for (final item in raw)
          if ((item as Map?)?['alarmId'] != null) MusicAlarm.fromJson(item),
      ];
      return alarms;
    } catch (e) {
      AppLog.w('alarm', '闹钟列表读取失败，回退空表', detail: '$e');
      return const <MusicAlarm>[];
    }
  }

  /// 保存全部闹钟。
  static Future<void> saveAlarms(List<MusicAlarm> alarms) async {
    try {
      if (!SettingsStore.instance.isAttached) return;
      await SettingsStore.instance.writeJson(
        SettingsKeys.alarms,
        <Object?>[for (final a in alarms) a.toJson()],
      );
    } catch (e) {
      // 写失败必须可见：向上抛给状态层记日志并提示，不静默丢数据。
      AppLog.w('alarm', '闹钟列表保存失败', detail: '$e');
      rethrow;
    }
  }

  /// 读取番茄钟配置（无数据 → 默认配置）。
  static Future<PomodoroConfig> loadPomodoroConfig() async {
    try {
      if (!SettingsStore.instance.isAttached) return const PomodoroConfig();
      final raw = await SettingsStore.instance.readJson(SettingsKeys.pomodoro);
      return PomodoroConfig.fromJson(raw);
    } catch (e) {
      AppLog.w('pomodoro', '番茄钟配置读取失败，回退默认', detail: '$e');
      return const PomodoroConfig();
    }
  }

  /// 保存番茄钟配置。
  static Future<void> savePomodoroConfig(PomodoroConfig config) async {
    try {
      if (!SettingsStore.instance.isAttached) return;
      await SettingsStore.instance
          .writeJson(SettingsKeys.pomodoro, config.toJson());
    } catch (e) {
      AppLog.w('pomodoro', '番茄钟配置保存失败', detail: '$e');
      rethrow;
    }
  }
}
