// 核心层/主题：内置字体清单（v0.9.7，用户要求）。
import '../../核心层/多语言/多语言服务.dart';
//
// 内置字体直接在 pubspec.yaml 的 fonts: 段原生声明（编译进包、启动即可用），
// 本文件只维护"清单 + 展示名 + 许可信息"，供字体管理页渲染列表。
//
// 授权纪律（与 pubspec 依赖纪律一致）：
//   · 得意黑 Smiley Sans —— SIL OFL 1.1，可自由分发与商用；
//   · 站酷文艺体 —— 站酷官方免费商用字体（任何个人与企业可免费使用，含商用）；
//   · Noto Sans SC —— SIL OFL 1.1（Google 开源，多语言覆盖最好的兜底字体）。
//
// 「字体圈欣意冠黑体 3.0」**不打包内置**：作者明确要求仅从"字体圈"公众号
// 渠道分发字体文件与授权书，第三方平台不得擅自提供下载资源。把字体文件
// 打进 APK 属于再分发，与其授权冲突。因此本页只放一张说明卡，
// 引导用户从官方渠道获取后用"选文件"自行导入（导入功能早已可用）。

/// 一款内置字体的清单条目。
class BuiltInFont {
  const BuiltInFont({
    required this.family,
    required this.displayName,
    required this.license,
    required this.note,
    required this.licenseAsset,
  });

  /// 字体族名（必须与 pubspec.yaml fonts: 段声明一致）。
  final String family;

  /// 展示名。
  final String displayName;

  /// 许可简述。
  final String license;

  /// 一句话风格/用途说明。
  final String note;

  /// 许可全文的 assets 路径（App 内可查看）。
  final String licenseAsset;
}

/// 内置字体清单。
class BuiltInFonts {
  const BuiltInFonts._();

  /// 三款内置字体（按默认推荐顺序）。
  static final List<BuiltInFont> all = [
    BuiltInFont(
      family: t('得意黑'),
      displayName: t('得意黑（Smiley Sans）'),
      license: 'SIL OFL 1.1',
      note: t('斜体风格的现代黑体，标题感强，App 的默认观感字体。'),
      licenseAsset: 'assets/fonts/SmileySans-LICENSE.txt',
    ),
    BuiltInFont(
      family: t('站酷文艺体'),
      displayName: t('站酷文艺体'),
      license: t('免费商用（站酷官方授权）'),
      note: t('笔形圆润的文艺标题体，适合歌单名与封面感界面。'),
      licenseAsset: 'assets/fonts/ZCOOLWenYiTi-LICENSE.txt',
    ),
    BuiltInFont(
      family: 'Noto Sans SC',
      displayName: t('Noto Sans SC（思源黑体简中）'),
      license: 'SIL OFL 1.1',
      note: t('多语言覆盖最好的开源黑体，作为兜底可避免缺字方框。'),
      licenseAsset: 'assets/fonts/NotoSansSC-LICENSE.txt',
    ),
  ];

  /// 按族名查找。
  static BuiltInFont? byFamily(String family) {
    for (final f in all) {
      if (f.family == family) return f;
    }
    return null;
  }

  /// 「字体圈欣意冠黑体 3.0」的说明（不内置，见文件头注释）。
  static final String xinyiGuanheiNote =
      t('「字体圈欣意冠黑体 3.0」（免费商用）因作者要求仅从官方渠道（公众号"字体圈"）分发字体文件，本应用不能代为打包。请从官方渠道获取 .ttf 后，点上方"选文件"导入即可正常启用，效果与内置字体完全一致。');
}
