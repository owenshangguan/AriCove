// 第三方许可登记（v0.16.9+32 许可合规版新增）。
//
// 为什么要这个文件：
//   1. libmpv 与 FFmpeg 不是 pub 依赖，Flutter 自动生成的许可页收不到它们；
//   2. LGPL-3.0 要求分发时随附许可全文并可在应用内查阅；
//   3. 这里把随包 assets/licenses/ 的全文注册进 LicenseRegistry，
//      使「设置 → 本机与关于 → 开源许可」能显示条款与源码地址。
//
// 与随包 06_许可与第三方声明/ 的内容保持一致；替换 libmpv 见同目录
// 《libmpv_替换说明.md》。
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../多语言/多语言服务.dart';

/// 许可全文清单：标题（许可页条目名）+ asset 路径。
final List<({String title, String asset})> kThirdPartyLicenseAssets =
    <({String title, String asset})>[
  (
    title: t('libmpv（libmpv-r27，LGPL-3.0-or-later，动态链接、未修改源码）'),
    asset: 'assets/licenses/LGPL-3.0.txt',
  ),
  (
    title: t('FFmpeg（LGPL-3.0-or-later，--enable-version3，未启用 --enable-gpl）'),
    asset: 'assets/licenses/FFmpeg-LICENSE.md',
  ),
  (
    title: t('mpv 本体（LGPL-2.1-or-later）'),
    asset: 'assets/licenses/LGPL-2.1.txt',
  ),
  (
    title: t('mpv Copyright（版权归属）'),
    asset: 'assets/licenses/mpv-Copyright.txt',
  ),
  (
    title: t('libmpv 构建脚本 NOTICE'),
    asset: 'assets/licenses/libmpv-scripts-NOTICE.txt',
  ),
  (
    title: t('libmpv / FFmpeg 源码获取地址（LGPL-3.0 第 4 条 d 项）'),
    asset: 'assets/licenses/LICENSE-SOURCES.txt',
  ),
];

bool _registered = false;

/// 在 runApp 之前调用一次；重复调用无副作用。
void registerThirdPartyLicenses() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    for (final entry in kThirdPartyLicenseAssets) {
      final text = await _loadLicenseText(entry.asset);
      if (text.trim().isEmpty) continue;
      yield LicenseEntryWithLineBreaks(<String>[entry.title], text);
    }
  });
}

/// 读取 asset 全文；缺文件时返回空串（许可页少一条，不影响启动）。
Future<String> _loadLicenseText(String asset) async {
  try {
    return await rootBundle.loadString(asset);
  } catch (_) {
    return '';
  }
}
