// 取数仓库层：在线音源实现占位（静态配置源 / JS 脚本源沙箱）。
//
// 本阶段只定结构与安全边界，不实现网络请求、不引入任何 JS 引擎依赖。
// 上层（状态层/页面层）只能经 AudioSource 抽象与本文件实现接触。
//
// ── 两种形态 ──
// 1. StaticConfigSource：用户导入的固定格式标准接口源（推荐形态）。
//    配置文件可为 JSON / YAML / TOML（解析器见 源配置解析器.dart），
//    解析后统一为 SourceAccessContract，本类只按契约做 HTTP 检索/取址，
//    不执行任何代码；网络请求仅发往用户配置的源地址本身，禁止向第三方转发。
// 2. JsSourceSandbox：用户导入的 JS 脚本源。
//    ✅ 已裁决（用户确认支持）：全局禁止项"禁止在受控沙箱之外动态执行外部代码"
//    的边界调整为——禁止在沙箱白名单之外执行外部代码；
//    JS 源必须在受限沙箱内运行，属唯一许可例外。安全边界：
//    - 运行在受限沙箱引擎内（选型须核对 LICENSE，仅限 MIT/Apache/BSD，
//      引擎本体与 Dart 绑定层分开核对）；
//    - 能力白名单（见 JsSandboxCapability），白名单外 API 不可见；
//    - 设置内全局"启用 JS 源"开关，默认关闭，**打开时须二次确认并提示风险**；
//    - 每个源导入后还需单独勾选"我已确认该脚本来源可信"才可启用；
//    - 沙箱内脚本崩溃/超时不得影响播放主流程（只订阅，不拦截）。
//    详细设计见项目根目录《JS音源沙箱接入设计.md》。

import '../数据模型/歌曲模型.dart';
import '../数据模型/音源配置模型.dart';
import '音源抽象接口.dart';

/// JS 沙箱能力白名单（JsSandboxCapability）。
/// 未来实现 JS 源时，沙箱只注入以下能力，白名单之外的 API 一律不可见。
/// 本阶段仅作结构说明，不实现。
abstract class JsSandboxCapability {
  /// 白名单 1：发起搜索请求（仅可访问该源自身的地址）。
  static const searchRequest = 'searchRequest';

  /// 白名单 2：解析单曲信息。
  static const parseTrackInfo = 'parseTrackInfo';

  /// 白名单 3：解析可播放地址。
  static const resolvePlayableUri = 'resolvePlayableUri';

  // 明确禁止注入的能力：
  // - 文件系统读写；- 任意网络访问（非该源地址）；
  // - 平台通道/原生调用；- 遥测上报；- 动态 import / eval。
}

/// 静态配置标准接口源（StaticConfigSource；占位实现）。
///
/// 支持 JSON / YAML / TOML 三种配置格式：格式差异只在"解析阶段"（源配置解析器.dart），
/// 解析完成后本类拿到的永远是同一个 [AudioSourceConfig]，
/// 因此搜索/取址逻辑与配置格式完全解耦 —— 新增格式不需要改本类。
class StaticConfigSource implements AudioSource {
  StaticConfigSource({required this.config, required this.contract});

  /// 对应的音源配置（由设置状态层下发，经取数仓库构造）。
  final AudioSourceConfig config;

  /// 统一解析契约（JSON/YAML/TOML 解析后的内部对象；三种格式共用此结构）。
  final SourceAccessContract contract;

  @override
  String get sourceTag => config.name; // 来源标记 = 用户命名的源名称。

  @override
  bool get available => config.status == SourceStatus.enabled;

  @override
  Future<AudioSourceResult> search(String keyword, {int? limit}) async {
    // TODO(后续阶段)：按 contract.sourceUrl 描述的标准接口发起检索请求，
    // 映射为 Song 列表（带来源标记）。limit 控制单源返回条数（null=源默认）。
    // 出错时向上抛出（经 SearchResultState.error），禁止空抓错。
    throw UnimplementedError('StaticConfigSource.search 尚未实现');
  }

  @override
  Future<TrackInfo> fetchTrackInfo(String songId) {
    // TODO(后续阶段)：按契约取单曲信息接口。
    throw UnimplementedError('StaticConfigSource.fetchTrackInfo 尚未实现');
  }

  @override
  Future<PlayableUri> fetchPlayableUri(String songId) {
    // TODO(后续阶段)：按契约取可播放地址接口，返回 PlayableUri（在线流地址）。
    throw UnimplementedError('StaticConfigSource.fetchPlayableUri 尚未实现');
  }
}

/// JS 脚本源沙箱（JsSourceSandbox；结构已定，本期不实现引擎绑定）。
/// 脚本只在沙箱内执行，沙箱只暴露 JsSandboxCapability 白名单；
/// 实现契约详见《JS音源沙箱接入设计.md》。
abstract class JsSourceSandbox implements AudioSource {
  /// 对应的音源配置（含 sandboxAuthorized 双重授权标记）。
  AudioSourceConfig get config;

  /// 沙箱加载用户脚本。调用前置条件（实现方必须校验，缺一不可）：
  /// 1. 设置层全局授权开关 jsSourceAuthorized == true（UI 打开时已二次确认）；
  /// 2. config.sandboxAuthorized == true（用户对该源单独确认）；
  /// 3. config.status == enabled。
  /// 任一不满足则不得加载脚本，应返回明确的拒绝原因。
  Future<void> loadScript(String scriptContent);

  /// 卸载脚本并释放沙箱资源（停用/删除源、关闭全局开关、退出播放时调用）。
  Future<void> unload();

  /// 沙箱健康检查：脚本超时/崩溃后返回 false，编排器据此将该源临时下线。
  /// 约束：沙箱异常只影响该源自身，不得抛出到播放主流程。
  bool get healthy;
}

// TODO(后续阶段)：StaticConfigSource 网络请求实现
// （HTTP 客户端经取数仓库层统一管理；离线/超时/非 2xx 均须转成明确错误提示）。
// TODO(在线源实现阶段)：JS 引擎选型落地——候选引擎见 THIRD_PARTY_NOTICES.md，
// 引入前逐个核对 LICENSE（引擎本体与 Dart 绑定层分开核对），并登记本文件。
