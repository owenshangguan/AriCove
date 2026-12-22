// 数据模型：用户导入音源的配置长什么样。
//
// 版权红线（规格文档第一节第 2 条）：
// - App 不写死任何具体源、不提供任何源地址推荐；
// - 音源由用户自行导入，用户自行负责其已获授权；
// - 每个源按统一契约（SourceAccessContract）接入，App 只提供接入框架。
//
// 音源分两大形态（SourceKind）：
// ── 1. 静态配置源（staticConfig，推荐）────────────────────────────
//    用户导入一份"固定格式的接口配置"，App 按契约解析后**只做 HTTP 请求**，
//    不执行任何代码。支持三种文本格式（SourceFormat）：
//      · JSON（必做，第一阶段即定为默认格式）
//      · YAML（可选，与 JSON 同构，解析后统一转内部对象）
//      · TOML（可选，同上）
//    三种格式解析后**统一转成 AudioSourceConfig + SourceAccessContract**，
//    内部逻辑只认这一份结构，不区分原始格式 —— 这是"统一转内部音源对象"的落点，
//    见 数据层/取数仓库/源配置解析器.dart。
//    配置来源（ImportOrigin）两种，走同一套解析：
//      · localFile：用户从本机选一个 .json/.yaml/.toml 配置文件；
//      · remoteUrl：用户粘贴一个 URL，App 拉取远端配置文本（失败要提示）。
// ── 2. JS 脚本源（jsSandbox）────────────────────────────────────
//    ✅ 已裁决支持（用户确认），属"禁止在受控沙箱之外动态执行外部代码"的**唯一许可例外**：
//    （1）仅在受限沙箱内运行（引擎选型须核对 LICENSE 为 MIT/Apache/BSD，
//        引擎本体与 Dart 绑定层分开核对）；
//    （2）能力白名单（只允许搜索请求、单曲信息解析、可播放地址解析，
//        禁止文件系统 / 任意网络访问 / 遥测 / eval）；
//    （3）双重授权：设置层全局"启用 JS 源"开关（默认关闭，打开需二次确认）
//        + 每个源导入时单独勾选"已确认脚本来源可信"；
//    （4）沙箱崩溃 / 超时只影响该源自身，不打断播放主流程。
//    详细设计见项目根目录《JS音源沙箱接入设计.md》。

import '歌曲模型.dart' show PlaySourceType;

/// 音源状态（SourceStatus）：启用 / 停用。
///
/// 调参影响：仅 [SourceStatus.enabled] 的源会进入统一搜索的"已导入音源"来源，
/// 也会进入 AudioSource.available 判断；停用的源只保留配置、不参与任何请求。
enum SourceStatus {
  /// 启用：参与统一搜索与播放。
  enabled,

  /// 停用：仅保留配置，不参与搜索与播放（导入后的默认值，安全默认）。
  disabled,
}

/// 音源形态大类（SourceKind）。
///
/// 调参影响：决定取数仓库用哪个实现类去接（StaticConfigSource / JsSourceSandbox），
/// 也决定设置页是否显示"该源需要 JS 授权"的标记。新增形态时先扩本枚举，
/// 再到 数据层/取数仓库/ 下加对应实现，不要在页面里写 if-else 判断具体源。
enum SourceKind {
  /// 静态配置源：JSON / YAML / TOML 固定格式配置，App 按契约解析，不执行代码。
  /// 风险最低，在线源首选形态；被全局禁止项完全允许。
  staticConfig,

  /// JS 脚本源：须在受限沙箱 + 能力白名单 + 双重授权下运行。
  /// 是"禁止在受控沙箱之外动态执行外部代码"的唯一许可例外，见《JS音源沙箱接入设计.md》。
  jsSandbox,
}

/// 静态配置源的文本格式（SourceFormat）。
///
/// 调参影响：只影响解析器选择（源配置解析器.dart 的解析器注册表），
/// 解析产物结构完全一致；因此新增一种格式不需要改动画布、状态层、搜索编排。
/// 注意：本阶段不引入 YAML/TOML 解析依赖（体积控制），解析器为占位实现，
/// 第四阶段实装前需先核对所选解析包的 LICENSE 并登记 THIRD_PARTY_NOTICES.md。
enum SourceFormat {
  /// JSON（必做；第一阶段默认格式，最通用的标准接口配置写法）。
  json,

  /// YAML（可选；可读性更好，适合手写配置）。
  yaml,

  /// TOML（可选；适合带分节的结构化配置）。
  toml,

  /// JS 脚本源（v0.9.8）：用户导入的音源脚本正文。
  ///
  /// 与上面三种"配置格式"并列，只是为了持久化与界面展示时能区分；
  /// 它**不走配置解析器**（脚本是代码不是配置），实际执行须走沙箱。
  js,
}

/// 静态配置的来源方式（ImportOrigin）。
///
/// 调参影响：只影响"如何取得配置文本"这一步（读本地文件 / 发 HTTP 请求），
/// 取到文本后进入同一套解析流程，因此本地导入与在线 URL 拉取的行为完全一致。
enum ImportOrigin {
  /// 本地文件：用户从本机选择一个配置文件（.json / .yaml / .toml）。
  localFile,

  /// 在线 URL：用户粘贴一个地址，App 拉取远端配置文本（失败与格式错误须提示）。
  remoteUrl,
}

/// 用户导入的音源配置（AudioSourceConfig）。
///
/// 这是全 App 关于"一个音源"的唯一数据结构：设置状态层持有它的列表，
/// 取数仓库用它构造具体的 AudioSource 实现，页面只读它做展示。
/// 不可变对象；任何修改都通过 [copyWith] 生成新对象，再由设置状态层统一下发。
class AudioSourceConfig {
  const AudioSourceConfig({
    required this.sourceId,
    required this.name,
    required this.sourceUrl,
    this.kind = SourceKind.staticConfig,
    this.format = SourceFormat.json,
    this.origin = ImportOrigin.remoteUrl,
    this.status = SourceStatus.disabled,
    this.order = 0,
    this.sandboxAuthorized = false,
    this.contractVersion,
    this.scriptBody,
    this.configJson,
  });

  /// 本地生成的唯一 ID（UUID 或时间戳哈希，由第四阶段生成逻辑决定）。
  /// 调参影响：作为音源表主键与搜索结果的 sourceId 回溯键，一经生成不可变。
  final String sourceId;

  /// 用户命名的源显示名称；同时作为统一搜索结果的来源标记。
  /// 调参影响：直接显示在每条搜索结果的来源标记上（如"我的源 A"）。
  final String name;

  /// 用户提供的源地址或配置内容：
  /// - 静态配置源 + remoteUrl：远端配置的 URL；
  /// - 静态配置源 + localFile：本机配置文件路径（导入后复制到应用私有目录）；
  /// - JS 源：脚本文件路径或脚本内容的存放路径（脚本正文不入库）。
  /// 调参影响：只有取数仓库读取它；页面不得自行请求该地址（页面禁止直接联网）。
  final String sourceUrl;

  /// 音源形态大类，默认静态配置源（安全默认值）。
  final SourceKind kind;

  /// 静态配置源的文本格式，默认 JSON。
  /// 对 [SourceKind.jsSandbox] 无意义（JS 源恒为脚本，不参与格式解析）。
  final SourceFormat format;

  /// 静态配置的取得方式，默认在线 URL（粘贴地址是最常见的导入方式）。
  final ImportOrigin origin;

  /// 启用 / 停用，默认停用：导入后必须由用户手动启用，避免"导入即联网"。
  final SourceStatus status;

  /// 用户可排序（值越小越靠前）。
  /// 调参影响：统一搜索"在线区块"内多个源的结果拼接顺序，以及设置页列表顺序。
  final int order;

  /// JS 源双重授权之二：用户导入时单独勾选"已确认该脚本来源可信"。
  /// 仅 kind == jsSandbox 时有意义；静态配置源恒为 false。
  /// 与设置层的全局开关 jsSourceAuthorized 同时为 true，沙箱才允许加载脚本。
  final bool sandboxAuthorized;

  /// 契约版本号（来自配置文件的 contractVersion 字段；静态配置源使用）。
  /// 调参影响：导入校验时按版本决定是否接受（旧版本配置可提示升级）。
  final String? contractVersion;

  /// JS 脚本正文（静态配置源为 null）。
  final String? scriptBody;

  /// 解析后的静态配置对象（JS 源为 null）。
  final Map<String, Object?>? configJson;

  /// 对应的播放来源类型标记。
  /// 所有导入源统一为 importedSource，交给播放内核时不区分来源（内核无需知道是 JSON 还是 JS）。
  PlaySourceType get playSourceType => PlaySourceType.importedSource;

  /// 是否为 JS 沙箱源（供设置页显示"需 JS 授权"标记、供取数仓库选实现类）。
  bool get isJsSandbox => kind == SourceKind.jsSandbox;

  /// 复制并修改（不可变模型的标准更新方式）。
  /// 约束：更新后须经设置状态层（SettingsController）下发并持久化，
  /// 页面不得直接改本对象，也不得绕开状态层写库。
  AudioSourceConfig copyWith({
    String? name,
    String? sourceUrl,
    SourceKind? kind,
    SourceFormat? format,
    ImportOrigin? origin,
    SourceStatus? status,
    int? order,
    bool? sandboxAuthorized,
    String? contractVersion,
    String? scriptBody,
    Map<String, Object?>? configJson,
  }) {
    return AudioSourceConfig(
      sourceId: sourceId,
      name: name ?? this.name,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      kind: kind ?? this.kind,
      format: format ?? this.format,
      origin: origin ?? this.origin,
      status: status ?? this.status,
      order: order ?? this.order,
      sandboxAuthorized: sandboxAuthorized ?? this.sandboxAuthorized,
      contractVersion: contractVersion ?? this.contractVersion,
      scriptBody: scriptBody ?? this.scriptBody,
      configJson: configJson ?? this.configJson,
    );
  }

  /// 是否已经能真正参与搜索（有可用的接口配置或脚本正文）。
  bool get searchable {
    if (kind == SourceKind.jsSandbox) {
      return (scriptBody ?? '').trim().isNotEmpty;
    }
    return (configJson ?? const {}).isNotEmpty || sourceUrl.trim().isNotEmpty;
  }
}

/// 音源接入契约（SourceAccessContract）：用户导入的源须满足此结构才能接入。
///
/// 来源：静态配置源由解析器把 JSON/YAML/TOML 统一转成本结构（见 源配置解析器.dart）；
/// JS 源由脚本内的 manifest 声明成本结构。
/// App 只提供接入框架，不内置、不推荐任何源地址。
class SourceAccessContract {
  const SourceAccessContract({
    required this.contractVersion,
    required this.sourceName,
    required this.sourceUrl,
    this.kind = SourceKind.staticConfig,
    this.format = SourceFormat.json,
    this.origin = ImportOrigin.remoteUrl,
    this.sandboxVersion,
    this.scriptBody,
    this.configJson,
  });

  /// 标准接口契约版本号（防不兼容配置混入；如 "1.0"）。
  /// 调参影响：导入校验入口（SettingsController.importSource）按此版本决定是否接受，
  /// 版本不匹配时提示"配置版本不受支持"，而不是静默丢弃。
  final String contractVersion;

  /// 源显示名称（写入 AudioSourceConfig.name）。
  final String sourceName;

  /// 源服务地址或配置内容位置（写入 AudioSourceConfig.sourceUrl）。
  final String sourceUrl;

  /// 音源形态大类。
  final SourceKind kind;

  /// 静态配置文本格式（对 JS 源无意义）。
  final SourceFormat format;

  /// 配置取得方式（本地文件 / 在线 URL）。
  final ImportOrigin origin;

  /// JS 源的沙箱契约版本（脚本须声明兼容的沙箱 API 版本；静态配置源为 null）。
  /// 调参影响：与沙箱支持的 API 版本比对，不兼容则拒绝加载并在音源管理页提示。
  final String? sandboxVersion;

  /// JS 脚本正文（导入时原文留存）。
  ///
  /// 为什么要存正文：v0.9.8 及以前只存了"文件名/地址"，脚本内容导入完就丢了，
  /// 沙箱即使做出来也无脚本可跑（用户反馈"导入了却搜不到"的一半原因）。
  final String? scriptBody;

  /// 解析后的静态配置对象（搜索时从这里读搜索接口与字段映射）。
  final Map<String, Object?>? configJson;
}
