// 核心层/常量：体积控制与架构瘦身约定（第十四节）。
//
// 本文件是"约束记录 + 常量位"，不是功能代码：它把规格里的体积纪律
// 固定成可引用的常量与说明，避免后续开发凭印象发挥。
// 每个新依赖、每次加资源，都应回到这里对照一遍。
//
// 说明：真正的构建优化（R8/资源裁剪/ABI 拆分/--split-debug-info）
// 属于构建配置，不在 Dart 代码里强行实现；本文件只登记"该做什么、在哪做"。

/// 体积控制约定（BuildSizeRules）。
///
/// 使用方式：新增依赖或资源时，逐条自检；任一条不满足就不要合并。
class BuildSizeRules {
  const BuildSizeRules._();

  // ── 1. 按需依赖 ──

  /// 原则：只引入实际用到的库；能用现有能力替代的不引新库。
  ///
  /// 具体约束：
  /// - 不为"远期功能"提前引入 DSP 库、软解码器、JS 引擎；
  /// - 新依赖先评估体积增量（pub.dev 页面 + 实际构建产物对比）；
  /// - 每个新依赖先核对 LICENSE（仅 MIT/Apache/BSD），并登记 THIRD_PARTY_NOTICES.md。
  static const onlyNeededDependencies = true;

  // ── 2. 平台隔离 ──

  /// 原则：平台专属逻辑用平台分支隔离，编译期剔除目标平台用不到的代码。
  ///
  /// 具体做法（后续阶段落地）：
  /// - 平台实现用"抽象接口 + 各平台实现类"，由工厂按 `Platform.isXxx` 选择，
  ///   避免把 Windows 专属代码编进 Android 包（反之亦然）；
  /// - 需要条件导入时用 `dart.library.io` / 平台专属包的结构区分；
  /// - 资源（字体、图标、样本）按平台声明，不把桌面资源打进手机包。
  static const platformIsolatedCode = true;

  // ── 3. 可延迟加载预留 ──

  /// 原则：后期大功能（在线源、音效链、AI 助手、软解码）预留延迟加载入口位。
  ///
  /// 现实约束（务必知悉，勿被"deferred"误导）：
  /// - Dart 的 `deferred as` 延迟加载目前主要面向 **Web(dart2js)**；
  ///   Flutter 的 Android/iOS/桌面 release **不支持** Dart 代码级 deferred loading；
  /// - 因此"延迟加载"在本项目里的实际落地手段是：
  ///   a) 把大功能拆成独立包/模块，靠**条件导入 + 平台分支**让不用的平台不编译；
  ///   b) 重资源（字体、样本）按需下载/按需声明，而非编进主包；
  ///   c) 大功能入口用"懒初始化"（首次使用时才构造对象），减少启动期内存与耗时。
  /// 本阶段所有模块都是普通引入（代码量小），待某模块体积显著上升再按上述方式拆分。
  static const deferredLoadingPlan = '按模块拆分 + 条件导入 + 懒初始化（非 Dart deferred）';

  // ── 4. 资源精简 ──

  /// 图标使用 SVG 矢量（避免多倍图位图膨胀）；本项目暂用 Material 图标，后续换 SVG。
  static const preferVectorIcons = true;

  /// 不内置大体积音频样本；格式检测样本必须极小（CC0/公共领域）。
  /// 调参影响：格式检测样本总体积建议 < 200KB（见 格式支持页占位 的检测接口位）。
  static const maxBundledTestSampleBytes = 200 * 1024;

  /// 字体按需子集化；不打包"全量 CJK 字体"（思源黑体全量 > 15MB）。
  /// 说明：本阶段不打包任何字体（仅声明回退链），实装时用子集化工具裁剪。
  static const subsetFonts = true;

  // ── 5. 避免反射与动态入口 ──

  /// 不使用 dart:mirrors；不写编译器无法摇树剔除的动态调用。
  ///
  /// 原因：release 构建靠 tree-shaking 剔除未用代码；反射/动态调用会让编译器
  /// 保守保留大量代码，直接推高包体积，也会破坏 AOT 优化。
  static const noReflection = true;

  // ── 6. 构建优化（配置层，后续在平台工程里开） ──

  /// Android：release 开启 R8/资源裁剪（shrinkResources true）、按 ABI 拆分。
  ///
  /// 落点：`android/app/build.gradle`（本阶段不动构建脚本，避免影响编译验证）。
  static const androidBuildNotes =
      'release: minifyEnabled true + shrinkResources true；按 abiFilters 或 App Bundle 拆分';

  /// 全平台：release 构建附带 `--split-debug-info` 与 `--obfuscate`（保留符号表归档）。
  ///
  /// 落点：CI/打包脚本（不在代码层实现）。
  static const symbolSplitNotes = 'flutter build <target> --release --split-debug-info=build/symbols';

  /// iOS/macOS：开启 bitcode 已不必要（Apple 已弃用），重点在资源目录裁剪与无用架构剔除。
  static const appleBuildNotes = '剔除无用架构；资源 catalog 按需声明';
}

/// 模块体积预算（ModuleSizeBudget）：给后续大功能一个"预警线"。
///
/// 用途：当某模块接近预算时，先按 [BuildSizeRules] 做拆分/瘦身，再继续加功能。
/// 数值为经验值，按实际安装包反馈调整。
class ModuleSizeBudget {
  const ModuleSizeBudget._();

  /// 在线音源模块（含 JSON/YAML/TOML 解析）建议增量上限（KB）。
  static const onlineSourceKb = 300;

  /// 音效链（不含软解码）建议增量上限（KB）。
  static const effectChainKb = 200;

  /// 软解码模块（FFmpeg 类）体积通常数 MB —— 必须独立评估，默认不打包。
  static const softDecoderKb = 8000;

  /// JS 沙箱引擎建议增量上限（KB）；超限则重新评估引擎选型。
  static const jsEngineKb = 3000;
}

/// 按安装包类型自动归档规则位（PlatformArchiveRules；规格第十四节补充项）。
///
/// 原则：**平台专属模块只在对应平台的安装包里出现**，其余平台的代码与资源不进包。
/// 本阶段只在构建配置里留规则位与说明，不在 Dart 代码里强行实现
/// （构建产物裁剪属于 Gradle / Xcode / CMake / 发布脚本的职责）。
class PlatformArchiveRules {
  const PlatformArchiveRules._();

  /// 核心原则（一句话）。
  static const principle =
      '一份界面与逻辑代码，多端分别打包；平台专属模块按目标平台条件归档，'
      '不把 A 端的原生库与资源打进 B 端的安装包。';

  /// 平台专属模块 → 归属平台（`*` 表示所有平台都需要）。
  ///
  /// 用途：新增原生模块时先在这里登记归属，再决定放在哪个平台的工程目录里；
  /// 构建脚本据此只打包对应平台的实现。
  static const Map<String, Set<String>> moduleOwners = <String, Set<String>>{
    // 桌面悬浮窗（真悬浮窗）：仅安卓
    'floating_lyrics_overlay': <String>{'android'},
    // 屏幕钉住（lock task）：仅安卓
    'screen_lock_task': <String>{'android'},
    // 系统闹钟精确唤醒：安卓；iOS 用本地通知实现（不同模块），桌面用定时器
    'alarm_exact_android': <String>{'android'},
    'alarm_local_notification': <String>{'ios'},
    'alarm_desktop_timer': <String>{'windows', 'macos', 'linux'},
    // 音效引擎：安卓先落地，其余端各自适配
    'eq_engine_android': <String>{'android'},
    'eq_engine_apple': <String>{'ios', 'macos'},
    'eq_engine_desktop': <String>{'windows', 'linux'},
    // 屏幕常亮：全平台（实现方式不同，但都要）
    'keep_awake': <String>{'android', 'ios', 'windows', 'macos', 'linux'},
    // 软解码器（后期）：默认不打包，按需分端
    'soft_decoder': <String>{'android', 'windows', 'linux'},
  };

  /// Android 落点与做法（`android/app/build.gradle`）。
  static const androidNotes =
      'release: minifyEnabled true + shrinkResources true；用 App Bundle 或 abiFilters 拆分 ABI；'
      '平台专属 Java/Kotlin 模块放 android/app/src/main 并在 gradle 里按 flavor/ABI 条件引入；'
      '不需要的桌面资源通过 flutter assets 的 platform 声明排除。';

  /// iOS/macOS 落点与做法（Xcode target / Podfile / Package.swift）。
  static const appleNotes =
      '按 target 归档：iOS 与 macOS 共用 Dart 代码但原生实现分 target；'
      '不使用的能力（如 lock task）不编译对应 Swift 文件；资源放各自 Assets.xcassets。';

  /// Windows/Linux 落点与做法（CMakeLists.txt）。
  static const desktopNotes =
      'CMake 里按 platform 条件 include 原生源文件；'
      '桌面专属依赖（如系统 EQ 适配）不链接进移动端；'
      '桌面资源不与移动端共享 assets 目录。';

  /// Flutter 资源按平台声明（pubspec.yaml assets 的 platform 字段）。
  ///
  /// 说明：本阶段未引入需要按平台区分的资源（字体/SVG 都还没打包）；
  /// 一旦加入，须在此登记并按平台声明，避免桌面大图进手机包。
  static const flutterAssetsNotes =
      'pubspec.yaml 的 assets 支持 platform: 字段，桌面专用资源须标注平台；'
      '大资源改为按需下载或按需声明。';

  /// 发布脚本落点：按目标打包，不要"一个包塞所有平台"。
  static const releaseScriptNotes =
      'flutter build apk --release --split-per-abi / appbundle；'
      'flutter build ipa；flutter build windows/macos/linux；'
      '每端构建脚本只归档该端模块与资源，并在 CI 里分别产出。';
}
