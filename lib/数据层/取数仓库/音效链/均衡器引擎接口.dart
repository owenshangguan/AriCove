// 数据层/取数仓库/音效链：均衡器引擎接口（EqEngine）与预设存取（EqPresetStore）。
//
// 规格十一节要求：
//   - 十二段 EQ 的"频段中心频率、增益范围、默认值"先定义成数据结构（已在 均衡器模型.dart）；
//   - EQ 总开关、总增益、各段读写、预设应用，全部走抽象接口；
//   - **本阶段不连真实音频**；引擎按平台分别接（安卓先落地，其余端留适配位）。
//
// 分层位置：本文件属于"取数仓库层"——它是唯一允许碰音频引擎/原生能力的地方。
// 页面与状态层只能经此接口改 EQ，禁止直接调平台通道。

import '../../数据模型/均衡器模型.dart';

/// 均衡器引擎抽象（EqEngine）。
///
/// 实现约定（实装时）：
/// 1. 一个 App 只应有一个引擎实例（挂在播放内核侧），由取数仓库统一持有；
/// 2. 引擎只做"改频段增益/总增益/开关"，不负责 UI、不负责持久化（持久化在设置层）；
/// 3. 平台不支持时 [supported] 返回 false，调用方必须降级（置灰 UI），不得抛异常给播放主流程；
/// 4. 所有参数写入都要经 [EqBand.clampGain] 夹紧，防止把输出搞爆。
abstract class EqEngine {
  /// 当前平台是否支持原生 EQ（false → UI 置灰并提示）。
  bool get supported;

  /// 引擎当前是否已附着到播放输出（未附着时的写入应缓存，附着后一次性下发）。
  bool get attached;

  /// 把引擎附着到当前播放会话（第三阶段接播放内核时调用）。
  ///
  /// 参数 [sessionId]：播放会话标识，由播放器状态层提供；切换音频输出设备后需重新附着。
  Future<void> attach(String sessionId);

  /// 解除附着（停止播放/释放播放器时调用；不改变已保存的参数）。
  Future<void> detach();

  /// 应用整份 EQ 设置（开关 + 预增益 + 12 段）。
  ///
  /// 参数 [settings]：来自设置状态层的唯一真源；
  /// 实现方需先判断 [settings.enabled]：false 时必须等同于旁路（不改原声）。
  Future<void> applySettings(EqSettings settings);

  /// 单独设置某一频段增益（UI 拖动时高频调用，实现方应做节流合并）。
  ///
  /// 参数 [bandIndex]：0–11（见 [EqBands]）；越界应忽略而不是崩溃。
  /// 参数 [gainDb]：目标增益（会被夹紧到该频段范围）。
  Future<void> setBandGain(int bandIndex, double gainDb);

  /// 单独设置预增益（总增益）。
  Future<void> setPreampDb(double preampDb);

  /// 打开/关闭 EQ（false = 完全旁路）。
  Future<void> setEnabled(bool enabled);

  /// 读取引擎当前实际生效的增益（用于"参数被系统/设备重置"时的对账，可选实现）。
  Future<List<double>?> readAppliedGains();
}

/// EQ 预设存取抽象（EqPresetStore）。
///
/// 说明：预设数据最终落到本地数据库/设置表，**必须经取数仓库层**读写；
/// 状态层只调用本接口，不直接碰 sqflite。
abstract class EqPresetStore {
  /// 读取全部用户自定义预设（内置预设不在此列，见 [EqBuiltInPresets]）。
  Future<List<EqPreset>> loadUserPresets();

  /// 保存（新增或覆盖）一个用户预设。
  ///
  /// 参数 [preset]：presetId 已存在则覆盖，否则插入。
  Future<void> saveUserPreset(EqPreset preset);

  /// 删除用户预设（内置预设不应调用；实现方需校验 isBuiltIn 并拒绝）。
  Future<void> deleteUserPreset(String presetId);

  /// 读取"上次使用的预设 ID"（用于启动时恢复选中态）。
  Future<String?> loadActivePresetId();

  /// 保存"上次使用的预设 ID"（null 表示当前为自定义曲线）。
  Future<void> saveActivePresetId(String? presetId);
}
