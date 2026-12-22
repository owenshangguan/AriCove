// 取数仓库层：音频输出设备切换 + 远期模块占位（规格十二·补 D11 / D15 / D16）。
//
// 本文件只建抽象接口与枚举，**全部默认关闭/不实现**：
//   · D11 音频输出设备切换（桌面端重点）；
//   · D15 私有存储连接（WebDAV/SMB/NAS/私有音乐服务器/视频提取音轨；远期，默认关）；
//   · D16 BPM/曲风自动分析（远期占位）。
//
// 不实现：设备枚举、连接、凭证管理、分析算法。涉及联网与凭证的能力
// 单独成模块、默认关闭，本阶段仅留占位（规格一·联网边界 ③）。

/// 音频输出设备类型（AudioOutputKind）：规格 D11。
enum AudioOutputKind {
  /// 系统默认（跟随系统路由）
  systemDefault,

  /// 扬声器
  speaker,

  /// 蓝牙耳机
  bluetoothHeadset,

  /// 蓝牙音箱
  bluetoothSpeaker,

  /// 外接 DAC / USB 声卡
  externalDac,
}

/// 一个可选的输出设备描述（AudioOutputDevice）。
class AudioOutputDevice {
  const AudioOutputDevice({
    required this.deviceId,
    required this.kind,
    required this.displayName,
    this.isConnected = false,
  });

  /// 平台侧设备 ID（切换时回传给平台通道）。
  final String deviceId;

  /// 设备类型（用于 UI 分组/图标）。
  final AudioOutputKind kind;

  /// 显示名（如"XX 蓝牙耳机"）。
  final String displayName;

  /// 当前是否已连接。
  final bool isConnected;
}

/// 音频输出设备选择器（AudioOutputSelector）——规格 D11，**桌面端重点**。
///
/// 实现约定：
///   · 移动端通常跟随系统路由，仅提供"当前输出"展示与提示；
///   · 桌面端（Windows/macOS/Linux）允许在扬声器/蓝牙/外接 DAC 间显式切换；
///   · 切换不得中断播放（无缝切设备由内核保证，做不到时如实提示）。
abstract class AudioOutputSelector {
  /// 列出当前可用的输出设备。
  Future<List<AudioOutputDevice>> listDevices();

  /// 切换输出设备；失败返回 false（不崩溃，UI 提示切换失败并保持原设备）。
  Future<bool> select(AudioOutputDevice device);

  /// 当前生效的输出设备（未知返回 null）。
  Future<AudioOutputDevice?> get activeDevice;
}

/// 私有存储连接（PrivateStorageGateway）——规格 D15，**默认关，远期**。
///
/// 覆盖：WebDAV / SMB / NAS / Nextcloud、私有音乐服务器（Navidrome/Jellyfin）、
/// 本地视频提取音轨播放。这些都是**用户自己的私有来源**，不抓版权内容。
/// 红线：涉及联网与凭证 → 单独成模块、默认关闭、凭证只存本机加密存储，不上传。
abstract class PrivateStorageGateway {
  /// 用户是否已开启该模块（默认 false；关 = 完全不初始化、不联网）。
  bool get enabled;

  /// 测试连接（用户填入地址/账号后点"测试"才发起请求）。
  Future<bool> testConnection({
    required String endpoint,
    required String username,
    required String password,
  });

  /// 列出远端可播放条目（结构占位；远期实现）。
  Future<List<String>> listTracks({String? directory});

  /// 取某条目的可播放地址（与"可播放地址"抽象一致，内核不区分来源）。
  Future<String?> resolvePlayableUrl(String trackId);
}

/// BPM/曲风自动分析（BpmAnalysisService）——规格 D16，**远期占位**。
///
/// 说明：自动测速度/BPM、辅助分类；计算量大，实装需评估后台 isolate 与功耗，
/// 且分析结果只作为分类辅助，不改变任何播放行为。
abstract class BpmAnalysisService {
  /// 是否可用（远期实现前恒为 false，UI 据此隐藏/置灰入口）。
  bool get available;

  /// 分析单曲 BPM；未实现阶段调用必须抛 UnimplementedError 之外的安全提示
  /// （实现层自行决定：建议返回 null 并提示"暂不支持"）。
  Future<double?> analyzeBpm(String filePath);

  /// 猜测曲风标签（仅辅助分类，写不写入标签由用户确认）。
  Future<String?> suggestGenre(String filePath);
}
