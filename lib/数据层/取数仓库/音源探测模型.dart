// 数据层/取数仓库：音源可用性探测的结果模型。
//
// 单独成文件是为了让"静态源搜索"和"JS 沙箱"都能用它，而不互相 import
// （两者本来就是并列实现，不该有依赖方向）。

/// 源探测结果。
import '../../核心层/多语言/多语言服务.dart';

enum SourceProbeStatus {
  /// 连上了，且能识别出可用的搜索接口。
  ok,

  /// 连不上（DNS/超时/拒绝）。
  unreachable,

  /// 连上了，但返回内容不是可识别的 JSON 结构。
  badResponse,

  /// 配置里根本没有可用的搜索接口（缺少 url / searchUrl）。
  notConfigured,

  /// JS 源没有脚本正文，或沙箱不可用。
  sandboxUnavailable,
}

class SourceProbeResult {
  const SourceProbeResult({
    required this.status,
    required this.message,
    this.sampleCount = 0,
    this.at,
  });

  final SourceProbeStatus status;
  final String message;

  /// 探测时顺手拿到的样例条数（0 表示没有）。
  final int sampleCount;
  final DateTime? at;

  bool get ok => status == SourceProbeStatus.ok;
}

/// 脚本声明支持哪些动作（按脚本正文里的导出判断，探测界面如实显示）。
/// 不做运行时反射：真能跑通的动作由 probe/search 是否成功证明，
/// 这里只把「脚本自己声明了什么」摆出来，避免界面夸大能力。
String declaredActionText(String scriptBody) {
  if (scriptBody.trim().isEmpty) return t('脚本声明：无（正文为空）');
  final acts = <String>[];
  if (scriptBody.contains('search')) acts.add(t('搜索'));
  if (scriptBody.contains('getMediaSource') ||
      scriptBody.contains('getMusicUrl') ||
      scriptBody.contains('getUrl')) {
    acts.add(t('播放地址'));
  }
  if (scriptBody.contains('getLyric') || scriptBody.contains('lyric')) {
    acts.add(t('歌词'));
  }
  if (scriptBody.contains('EVENT_NAMES')) acts.add(t('LX 自定义源'));
  return t('脚本声明：{0}').replaceAll('{0}', acts.isEmpty ? t('未声明') : acts.join(' / '));
}