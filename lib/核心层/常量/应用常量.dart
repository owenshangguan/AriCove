// 常量：全局固定值、默认值、格式清单。
// 命名约定：Dart 语法限制标识符只能用 ASCII，中文命名体现在目录/文件名与注释中；
// 每个英文标识符在注释里给出与规格文档对应的中文含义。

import '../多语言/多语言服务.dart';

/// 应用版本信息（**唯一真源**）。
///
/// 为什么要这个：启动日志曾经硬编码 "AriCove 0.8.1"，一路发版到 0.9.3
/// 日志里还写着 0.8.1，用户报问题时版本号对不上、排查白费。
/// 发版只改这里 + pubspec.yaml 的 version（两处必须一致）。
class AppVersionInfo {
  const AppVersionInfo._();

  /// 版本名（与 pubspec.yaml `version:` 的 `+` 前一致）。
  static const String name = '1.0.6';

  /// 构建号（与 pubspec.yaml `version:` 的 `+` 后一致）。
  static const int build = 76;

  /// 展示用（"0.9.5 (15)"）。
  static const String display = '$name ($build)';
}

/// 路由路径与命名常量（与 核心层/路由/应用路由.dart 对应）。
/// 注意：go_router 的 path 匹配不支持非 ASCII 字符串，
/// 因此 URL 路径用 ASCII，中文语义保留在 RouteNames 与页面标签中。
class RoutePaths {
  /// 首页
  static const home = '/';

  /// 曲库
  static const library = '/library';

  /// 歌单歌曲列表页（v0.17.0：左一屏点歌单/系统列表跳这里；
  /// query: playlist=<歌单 id> 或 section=<LibrarySection 名>）
  static const librarySongs = '/library/songs';

  /// 设置
  static const settings = '/settings';

  /// 设置内二级页（相对 设置 的子路径）：音效设置
  static const equalizerSub = 'equalizer';

  /// 音源管理（相对子路径）
  static const sourceManageSub = 'sources';

  /// 字体管理（相对子路径）
  static const fontManageSub = 'fonts';

  /// 多语言管理（v0.14.0：设置页原"字体管理"入口换成本页）。
  static const languageSub = 'language';

  /// 本机支持格式（相对子路径）：只读展示平台解码能力。
  static const formatSupportSub = 'formats';

  // ── 十二·补 新增模块的二级页（相对"设置"子路径） ──

  /// 外观自定义（质感/色轮/动态取色联动）
  static const appearanceSub = 'appearance';

  /// 配色方案管理
  static const skinPresetsSub = 'skin-presets';

  /// 背景图管理
  static const backgroundImagesSub = 'backgrounds';

  /// 动效与视效设置
  static const motionSub = 'motion';

  /// 防烧屏设置（静置微漂开关与参数）：规格十二·补 D11。
  static const burnInGuardSub = 'burn-in-guard';

  /// 问候与天气设置
  static const greetingSub = 'greeting';

  /// 音乐闹钟
  static const alarmSub = 'alarms';

  /// 番茄钟
  static const pomodoroSub = 'pomodoro';

  /// 悬浮歌词设置
  static const floatingLyricsSub = 'floating-lyrics';

  /// 播放与曲库设置（睡眠定时/队列/扫描/备份）
  static const playDailySub = 'play-daily';

  /// 曲库内二级页（相对"曲库"子路径）：歌单与分类
  static const libraryPlaylistsSub = 'playlists';

  /// 播放页（点击直达，独立路由，不能滑动到达）
  static const playPage = '/play';

  /// 沉浸式歌词页（顶层全屏路由；含番茄钟同窗切换，?mode=pomodoro）
  static const immersiveLyrics = '/lyrics/immersive';

  /// 日志查看（设置二级页；维护通道）
  static const logsSub = 'logs';

  /// 定时停止播放（竖条菜单入口，设置同级独立页）
  static const sleepTimerPage = '/sleep-timer';

  /// 录音机（竖条菜单入口；本阶段接口占位页）
  static const recorderPage = '/recorder';

  /// AI 助手注册位路径：仅注册，不暴露入口。
  static const aiAssistant = '/ai-assistant';
}

class RouteNames {
  static const home = '首页';
  static const library = '曲库';
  static const librarySongs = '歌单歌曲列表';
  static const settings = '设置';
  static const equalizer = '音效设置';
  static const sourceManage = '音源管理';
  static const fontManage = '字体管理';
  static const language = '多语言';
  static const formatSupport = '本机支持格式';

  // 十二·补 新增模块
  static const appearance = '外观自定义';
  static const skinPresets = '配色方案';
  static const backgroundImages = '背景图';
  static const motion = '动效与视效';
  static const burnInGuard = '防烧屏';
  static const greeting = '问候与天气';
  static const alarm = '音乐闹钟';
  static const pomodoro = '番茄钟';
  static const floatingLyrics = '悬浮歌词';
  static const playDaily = '播放与曲库';
  static const libraryPlaylists = '歌单与分类';
  static const immersiveLyrics = '沉浸式歌词';
  static const playPage = '播放';
  static const logs = '运行日志';
  static const sleepTimer = '定时停止';
  static const recorder = '录音机';
  static const aiAssistant = 'AI助手';
}

/// 首页视觉规格默认值（见规格文档第五节）。
/// 本阶段只存默认值与取值范围，不做任何视觉实现。
class HomeVisualDefaults {
  /// 第2层 中间毛玻璃层透明度：0%–100% 可调，默认 50%。
  static const frostedGlassOpacityDefault = 0.5;
  static const frostedGlassOpacityMin = 0.0;
  static const frostedGlassOpacityMax = 1.0;

  /// 第3层 信息卡片层透明度：30%–100% 可调。
  static const cardOpacityDefault = 1.0;
  static const cardOpacityMin = 0.3;
  static const cardOpacityMax = 1.0;
}

/// 联网边界说明（NetworkBoundaryNotices；规格一·第 2 条"联网边界"）。
///
/// 本 App 是"本地功能强 + 用户自授权在线音源"合一，不是纯本地。
/// **允许且仅允许三类联网，全部需要用户主动配置/开启**，不主动替用户联网：
///   ① 用户自行导入、已获授权的在线音源（JSON/YAML/TOML 静态配置、受控 JS 沙箱；
///      JS 开关默认关，打开须二次确认并展示风险提示文案）；
///   ② 用户主动开启后，从公共开放歌词库（LRCLIB 类：免费开放、无需密钥）
///      拉取**纯歌词文本**存本地——不抓音乐、不下载音频；
///   ③ 用户主动连接自己的私有存储（NAS/WebDAV 等，见 D15，默认关、远期）。
class NetworkBoundaryNotices {
  const NetworkBoundaryNotices._();

  /// 三类联网的一句话总述（设置"关于"或首启展示用）。
  static final summary = t('本应用默认不联网。仅在您主动配置后才会：访问您导入的在线音源、从开放歌词库获取歌词文本、或连接您自己的私有存储；不会上传您的任何文件。');

  /// 分类文案（按类目展示，UI 阶段逐条引用）。
  static final List<String> items = <String>[
    t('在线音源：仅使用您自行导入、已获授权的源配置（JSON/YAML/TOML/JS 沙箱）'),
    t('歌词补全：默认关闭；开启后仅从开放歌词库拉取纯文本歌词，不抓音乐、不下载音频'),
    t('私有存储：默认关闭；仅连接您自己的 NAS/WebDAV 等私有来源'),
  ];
}

/// 背景来源三选一（纯色 / 动态取色 / 用户上传图片）。
/// 本阶段仅定义枚举结构，动态取色具体算法后期实现。
enum BackgroundSourceType { solidColor, dynamicColor, userImage }

/// 版权提示文案（规格文档第二节红线；音源导入页面必显）。
class CopyrightNotices {
  /// 音源/文件导入通用提示（最终修整版措辞：导入外部音源时使用，责任归用户）。
  static final firstLaunch = t('导入外部音源时请使用您合法拥有或已获授权的音频文件与音源，版权责任由用户自行承担。');

  /// 音源管理页提示（含"不提供源地址推荐"红线）。
  static final sourceManage = t('仅导入已获授权音源，责任自负；本应用不提供任何源地址推荐。');

  /// 字体导入提示。
  static final fontImport = t('导入字体须由您自行确认授权，本应用不提供字体下载、不推荐字体来源；导入字体仅本机显示，不上传服务器。');

  /// 音源导入的格式说明（JSON / YAML / TOML 三种都支持；YAML/TOML 解析包在实装阶段引入）。
  static final sourceFormatHint = t('支持 JSON、YAML、TOML 三种静态配置文件格式（本阶段仅 JSON 可解析，YAML/TOML 后续版本支持）；本地文件与在线 URL 均可导入，解析后统一转内部音源对象。');

  /// JS 源风险提示（用户指定文案，打开全局开关时二次确认弹窗正文）。
  /// 用途：设置 → JS 源开关 → 打开时弹确认框展示；
  /// 属于安全红线文案，禁止在 UI 适配阶段弱化或缩短。
  static final jsSourceWarning = t('仅能引入已获授权的、安全的 JS 源。未知的恶意 JS 脚本运行时可能对您的隐私安全造成威胁。虽然本应用已为 JS 源提供受控沙箱（双重授权、能力白名单、故障隔离等措施），但仍然请您不要引入未知的 JS 源。');

  /// JS 源开关的标题与操作文案（二次确认对话框使用）。
  static final jsSourceSwitchTitle = t('启用 JS 源');
  static final jsSourceSwitchSubtitle = t('默认关闭；开启后可运行您导入的 JS 音源脚本');
  static final jsSourceConfirmAction = t('我已了解风险，仍要启用');
  static final jsSourceCancelAction = t('取消');
}

/// JS 源沙箱默认参数（见《JS音源沙箱接入设计.md》第 5 节）。
/// 本阶段只定义默认值，不实现执行逻辑；参数位在此集中，避免散落在实现代码里。
class JsSandboxDefaults {
  /// 单次脚本调用超时（毫秒）：超时即判定该源异常并临时下线，不影响播放主流程。
  /// 调参影响：过小会让慢源频繁掉线；过大会拖慢搜索响应。默认 8000ms。
  static const timeoutMs = 8000;

  /// 沙箱支持的最高脚本 API 版本（脚本 manifest 声明的 sandboxVersion 须 ≤ 此值）。
  /// 调参影响：升级沙箱 API 时同步提升；旧脚本仍按旧版本兼容运行。
  static const apiVersion = '1.0';

  /// 单个源每次搜索返回的最大条数上限（防止恶意脚本返回海量结果拖垮列表）。
  /// 调参影响：与 AudioSource.search 的 limit 参数配合，取两者较小值。
  static const maxResultsPerSource = 100;
}

/// 音源导入相关默认值。
class SourceImportDefaults {
  /// 在线拉取远端配置的超时（毫秒）。
  /// 调参影响：弱网下过大会让导入长时间无反馈；默认 10s，超时须明确提示失败。
  static const remoteFetchTimeoutMs = 10000;

  /// 远端配置文件体积上限（字节），防止拉取超大文件占用内存。
  /// 调参影响：正常源配置几 KB；默认 512KB 足够，超限直接拒绝并提示。
  static const maxConfigBytes = 512 * 1024;
}

/// 本地数据库表名与建表清单（sqflite；结构与字段名先定，CRUD 后续阶段实现）。
class DbSchema {
  static const dbName = 'local_music.db';
  static const dbVersion = 1;

  /// 设置表
  static const tableSettings = '设置表';

  /// 收藏表
  static const tableFavorites = '收藏表';

  /// 历史表
  static const tableHistory = '历史表';

  /// 歌曲表
  static const tableSongs = '歌曲表';

  /// 音源表
  static const tableSources = '音源表';
}

/// 统一搜索规格常量（见规格文档第九节）。
class SearchConstants {
  /// 搜索防抖间隔（毫秒）；旧请求返回须丢弃。
  static const debounceMs = 300;
}
