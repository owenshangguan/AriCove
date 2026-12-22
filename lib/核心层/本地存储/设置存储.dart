// 本地存储：设置项读写封装。
// 只被取数仓库层调用；页面层与状态层禁止直接访问。
// 本阶段只定接口与键名清单，实现后续阶段补齐。

import '本地文件存储.dart';

/// 设置项存储键名清单（存于设置表，键-值结构）。
class SettingsKeys {
  /// 明暗模式：浅色/深色/跟随系统，默认跟随系统，重启保留
  static const brightnessMode = '明暗模式';

  /// 背景来源：纯色/动态取色/用户图片
  static const backgroundSource = '背景来源';

  /// 背景纯色值
  static const backgroundSolidColor = '背景纯色值';

  /// 毛玻璃透明度（默认 0.5）
  static const frostedGlassOpacity = '毛玻璃透明度';

  /// 卡片透明度（范围 0.3–1.0）
  static const cardOpacity = '卡片透明度';

  /// 用户字体配置
  static const userFontConfig = '用户字体配置';

  /// 字体显示（全局字号倍率 + 文字颜色），v0.9.5 新增
  static const fontDisplay = '字体显示';

  /// 封面缓存索引（songId → 提取出的封面文件路径），v0.9.5 新增
  static const coverIndex = '封面索引';

  /// 已从列表移除的歌曲 ID（v0.9.8）。
  ///
  /// 用户点"仅从列表移除"时记在这里：下次重新扫描不再把它收回来，
  /// 否则"删了又回来"会被当成 bug（文件还在，媒体库当然还会索引到）。
  static const hiddenSongs = '已移出列表的歌曲';

  /// 按歌曲绑定 EQ 预设（{enabled, map:{songId: presetId}}），v0.9.5 新增
  static const eqSongPresets = 'EQ按曲绑定';

  /// JS 源全局授权开关（默认关闭；与每源 sandboxAuthorized 双重授权）。
  /// 关闭时 JS 沙箱一律拒绝加载脚本，JSON 配置源不受影响。
  static const jsSourceAuthorized = 'js源全局授权';

  /// JS 沙箱（脚本运行环境）开关。默认开启；关闭需三次确认。
  static const jsSandbox = 'js沙箱开关';

  /// 用户导入的音源列表（JSON 数组；音源管理页读写）
  static const sourceList = '音源列表';

  /// 私有存储（WebDAV）连接配置
  static const webdav = '私有存储WebDAV';

  /// 网络存储快捷入口卡片（v1.0.5）：名称/类型/地址/上次状态，不含密码。
  static const networkStorages = '网络存储入口';

  /// 私有存储（SMB / NAS）连接配置（v0.18.0）
  static const smb = '私有存储SMB';

  /// 私有存储（Navidrome / Subsonic）连接配置（v0.18.0）
  static const navidrome = '私有存储Navidrome';

  /// 下载偏好（码率/目录/仅 Wi-Fi/并发/命名），v0.9.4 新增。
  static const downloadSettings = '下载设置';

  // ── 十二·补 新增模块的持久化键（值统一存 JSON 字符串） ──

  /// 十二段 EQ 设置（开关/预增益/12 段增益/当前预设/用户预设）
  static const eqSettings = '音效设置';

  /// 音效链设置（整链旁路 + 节点顺序/开关/参数）
  static const effectChain = '音效链';

  /// 外观设置（质感/质感参数/当前方案/用户方案/背景图/动态取色）
  static const appearance = '外观设置';

  /// 配色方案列表（用户自定义；内置方案不存）
  static const skinPresets = '配色方案';

  /// 背景图列表（仅本机路径）
  static const backgroundImages = '背景图列表';

  /// 动效与视效设置（总级别/进度条形态/转场/反馈开关/光斑参数）
  static const motion = '动效设置';

  /// 日志设置（级别开关/是否落盘；规格十七·补第 1 条，本地不联网）
  static const appLog = '日志设置';

  /// 播放细节（倍速 0.5–2.0/逐歌进度记忆/线控按键映射偏好；规格十六）
  static const playbackDetails = '播放细节';

  /// 发烧播放增强（v0.13.0）：gapless / crossfade / ReplayGain / 音调。
  static const playbackEnhance = '播放增强';

  /// v0.14.0：应用语言设置（跟随系统/手动选择 + 语言代码）。
  static const appLanguage = '应用语言';

  /// 歌词增强（在线歌词补全开关——默认关、逐词/翻译/罗马音偏好；规格 D6）
  static const lyricsEnhance = '歌词增强';

  /// 用户自建歌词资源库（v0.16.5）：LRCLIB 兼容的 base URL 列表。
  static const lyricsSources = '歌词资源库';

  /// 用户导入的歌词插件（v0.18.5）：脚本正文 + 启用状态 + 顺序。
  ///
  /// 与上面的 `lyricsSources`（LRCLIB 兼容 base URL 列表）分开存：
  /// 一个是"网址"，一个是"脚本"，删掉一个不能影响另一个。
  static const lyricsPlugins = '歌词插件';

  /// 音频焦点争抢策略（v0.16.7）：'pause' 暂停 / 'duck' 压低音量。
  /// 来电一律暂停，结束后恢复。
  static const audioFocusPolicy = '音频焦点策略';

  /// 防烧屏微漂设置（总开关/静置阈值/幅度/周期/动效关闭时是否保留）。
  ///
  /// 单独一键而不是塞进 `motion`：防烧屏是**保护性行为**，不随"动效设置"
  /// 整体重置，也不因动效关闭而失效（规格 D11 / E5）。
  static const burnInGuard = '防烧屏微漂';

  /// 问候与天气设置（问候开关/授权选择/手动城市/缓存天气）
  static const greeting = '问候设置';

  /// 音乐闹钟列表（含重复规则、响铃来源）
  static const alarms = '音乐闹钟';

  /// 番茄钟配置（时长/自动开始/常亮/取色）
  static const pomodoro = '番茄钟';

  /// 悬浮歌词配置（开关/字号/颜色/透明度/位置）
  static const floatingLyrics = '悬浮歌词';

  /// 播放与曲库设置（睡眠定时偏好/扫描设置/分类维度）
  static const playDaily = '播放与曲库';

  /// 上次播放队列快照（歌曲 ID 列表 + 位置）
  static const queueSnapshot = '队列快照';

  /// 扫描设置（目录/排除目录/扫描时机）
  static const scanSettings = '扫描设置';

  /// 内置预设的"上次使用"记录（EQ 与配色方案各一份，见下）
  static const lastActiveEqPreset = '上次EQ预设';

  /// 上次使用的配色方案 ID
  static const lastActiveSkinPreset = '上次配色方案';

  /// 歌单与收藏/喜欢/最近播放（JSON：歌单列表 + 三个 ID 集合 + 最近播放）
  static const playlists = '歌单数据';

  /// 手动主色（ARGB int；null/无值 = 跟随封面取色）
  static const manualAccent = '手动主色';

  /// 主色来源：'1' = 跟随封面（默认），'0' = 固定手动主色。
  ///
  /// 为什么需要这个键：v0.9.8 及以前，只要 [manualAccent] 里存过值（例如用户
  /// 点过一次内置配色方案"白昼"），启动时就会无条件恢复它，于是**换任何歌
  /// 主色都不再变**——用户真机反馈"取色值永远是 #3D5AFE"。现在用显式开关
  /// 区分"用户主动固定"与"跟随封面"，默认跟随。
  static const accentFollowCover = '主色跟随封面';

  /// 悬浮歌词样式（JSON：行数 / 是否下划线 / 字号 / 不透明度）
  static const lyricOverlayStyle = '悬浮歌词样式';

  /// 已导入音源的健康状态（JSON：sourceId → 最近探测结果）
  static const sourceHealth = '音源健康状态';

  /// 问候与天气设置（JSON：开关 / 授权选择 / 城市 / 天气缓存）
  static const greetingSettings = '问候与天气设置';

  /// 音效预设绑定（JSON：按歌曲 / 按歌单）
  static const effectBindings = '音效预设绑定';
}

/// 设置项存储封装（SettingsStore）。
///
/// 实现：底层为键值 JSON 文件（见 本地文件存储.dart）；
/// 文件路径在首次使用时经 [attach] 注入（应用文档目录），测试可注入临时路径。
class SettingsStore {
  SettingsStore._();

  static final SettingsStore instance = SettingsStore._();

  KeyValueFileStore? _store;

  /// 注入存储文件路径（main 启动装配时调用一次；重复注入以最后一次为准）。
  void attach(String filePath) {
    _store = KeyValueFileStore(filePath: filePath);
  }

  KeyValueFileStore get _backend {
    final s = _store;
    if (s == null) {
      throw StateError('SettingsStore 未初始化：请先调用 attach() 注入文件路径');
    }
    return s;
  }

  /// 是否已初始化（测试/纯 Dart 逻辑判断用）。
  bool get isAttached => _store != null;

  /// 读取单个设置项（JSON 字符串）；无值返回 null。
  Future<String?> read(String key) => _backend.readString(key);

  /// 写入单个设置项。
  Future<void> write(String key, String value) => _backend.writeString(key, value);

  /// 写入结构化设置项（自动 JSON 序列化）。
  Future<void> writeJson(String key, Object? value) =>
      _backend.writeJson(key, value);

  /// 读取结构化设置项；无值返回 null。
  Future<Object?> readJson(String key) => _backend.readJson(key);
}
