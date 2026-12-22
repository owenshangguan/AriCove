# 第三方依赖许可与声明（THIRD_PARTY_NOTICES）

本清单登记本项目直接使用的第三方依赖及其许可协议。纪律要求（规格文档第十节）：

- 仅使用宽松协议（MIT / BSD / Apache-2.0 等）依赖，可商用闭源；
- **禁止引入 GPL / AGPL / CC-NC（禁止商用）协议依赖**；每个新依赖先核对 LICENSE；
- 直接使用的第三方库属于正常依赖，不算抄袭；其 LICENSE/NOTICE 须在本项目内保留；
- 参考项目只取设计思路，禁止复制任何开源项目的源代码、配置文件、资源文件。

## 许可全文与源码地址（随包位置，2026-12-14 补齐）

- 完整许可文本：`06_许可与第三方声明/licenses/`（按平台分目录，含 ffmpeg/COPYING.LGPLv3、mpv/LICENSE.LGPL、mpv/Copyright、libmpv-scripts/NOTICE 等）与 `licenses.zip`（2,748,025 字节）；
- 应用内入口：设置 → 本机与关于 → 开源许可（`showLicensePage`，由 `lib/核心层/许可/第三方许可登记.dart` 注册 libmpv/FFmpeg 全文）；
- 源码获取与替换方法：`06_许可与第三方声明/LICENSE_SOURCES.md`、`libmpv_替换说明.md`；
- 内置副本：`assets/licenses/`（随 APK 打包，供应用内展示）。

## 运行时依赖

| 依赖包 | 用途 | 许可协议 | 官方仓库 |
| --- | --- | --- | --- |
| mpv_audio_kit（v0.13.0 起已启用） | 音频播放内核（libmpv 后端）：全量软解、12段EQ/音效滤镜链/ReplayGain/Gapless | 包 BSD-3-Clause；libmpv/FFmpeg **LGPL 动态链接**（.so 分发、不静态链接 GPL 构建，合规） | https://pub.dev/packages/mpv_audio_kit |
| libmpv（libmpv-r27 预编译 .so，随包分发） | mpv_audio_kit 的原生内核（arm64/armv7/x86_64/android + linux x86_64） | **LGPL-3.0-or-later**（动态链接；本项目不改其源码、不静态捆绑 GPL 组件。已核：构建串 -Dgpl=false、-Drubberband=disabled，无 x264/x265 等 GPL 组件） | https://mpv.io ；二进制发布 https://github.com/ales-drnz/mpv_audio_kit/releases/tag/libmpv-r27 |
| FFmpeg（随 libmpv 并入 .so） | 解码、滤镜与协议栈 | **LGPL-3.0-or-later**（--enable-version3 构建，未启用 --enable-gpl） | https://ffmpeg.org ；源码 https://github.com/FFmpeg/FFmpeg |
| lpinyin 2.0.3 | 中文标题取拼音首字母（A–Z 索引条） | **BSD-2-Clause**（Copyright (c) 2018, Sky24n） | https://pub.dev/packages/lpinyin |
| flutter_riverpod | 状态管理 | MIT | https://pub.dev/packages/flutter_riverpod |
| go_router | 路由 | BSD-3-Clause | https://pub.dev/packages/go_router |
| sqflite | 本地数据库（播放记忆/历史） | MIT | https://pub.dev/packages/sqflite |
| audio_service | 后台媒体会话/前台服务（锁屏/通知栏/耳机键） | MIT | https://pub.dev/packages/audio_service |
| audio_session | 音频会话（耳机拔出 becomingNoisy 自动暂停） | MIT | https://pub.dev/packages/audio_session |
| flutter_lyric | 歌词渲染（LRC/QRC/YRC、翻译、逐字、自动滚动） | MIT | https://pub.dev/packages/flutter_lyric |
| audiotags | 音频标签读写 ID3/FLAC/MP4（Rust 原生） | MIT | https://pub.dev/packages/audiotags |
| permission_handler | 运行时权限申请（真机扫描本地音频） | MIT | https://pub.dev/packages/permission_handler |
| path_provider | 应用目录定位（设置/日志/进度记忆落盘） | BSD-3-Clause | https://pub.dev/packages/path_provider |
| clock | 可注入时钟（番茄钟计时，测试可控） | MIT | https://pub.dev/packages/clock |

### v0.15.0 备注：libmpv 二进制重新校验
- 随包 libmpv 三架构 .so 已按 mpv_audio_kit 官方发布清单**重新下载并校验
  SHA-256**（此前本地文件下载截断导致加载失败）；许可不变（LGPL 动态链接）；
- 应用图标与 logo 为用户提供的品牌素材，本项目自用；抠图/图标由本仓库脚本
  生成（Pillow），不含第三方素材。

### v0.14.0 备注：i18n 未引入新第三方依赖

- 多语言基础设施为**本项目自研**（`lib/核心层/多语言/`）：JSON 语言表
  （`assets/i18n/`，9 门语言）+ 自写回退链与运行时切换，无第三方 i18n 包；
- `flutter_localizations` / `intl` 为 **Flutter SDK 官方组件**（BSD-3），
  非第三方依赖，随 SDK 许可结构不变；
- 应用名 "AriCove" 及全部界面文案为本项目自写，九语言译文为本项目翻译。

### v0.13.0 备注：播放内核迁移到 mpv_audio_kit（libmpv）

- just_audio 已移除，替换为 mpv_audio_kit ^0.8.0（包 BSD-3）；libmpv/FFmpeg 以
  **LGPL 动态链接**方式随 APK 分发预编译 .so（来自 mpv_audio_kit 官方推荐的
  libmpv-r27 构建），未修改其源码、未静态链接 GPL 编码器——合规。
- 内置卷积混响 IR（`assets/ir/` room/hall/plate）为**本项目自研合成脉冲**
  （指数衰减白噪声，Python 生成），royalty-free，无第三方版权。
- 内置 AutoEq 耳机校正曲线（`assets/autoeq/`，8 款耳机 ParametricEQ 参数文本）
  取自 jaakkopasanen/AutoEq 项目，**MIT** 许可；只取数值参数文本，随包保留来源声明
  （https://github.com/jaakkopasanen/AutoEq）。
- Flutter SDK 已升级 3.38.10（BSD-3）；Gradle/AGP/Kotlin/NDK 均为 Apache-2.0 官方发行版。

### v0.9.3+ 备注：均衡器没有引入新依赖

12 段均衡器改用 `just_audio` **自带**的 `AndroidEqualizer`（底层是 ExoPlayer 的
`android.media.audiofx.Equalizer`，属 Android SDK 系统 API）：**未新增任何第三方依赖**，
不涉及 FFmpeg/libmpv 的 LGPL 动态链接问题，也未改变本文件上表的许可结构。
将来若改用 `mpv_audio_kit`（libmpv）以获得真正的 12 段与音效节点链，须按上表
"待启用"条目完成 LGPL 动态链接合规检查后再替换。

本批同样未引入新的原生库：`MediaStoreBridge.kt` / `PickerBridge.kt` / `AlarmBridge.kt`
只调用 Android SDK 公开 API（`MediaStore`、`ActivityResultContracts`、`AlarmManager`），
不含第三方源码。

以上包的完整许可文本随 `flutter pub get` 下载于 pub 缓存（各包源码目录内 `LICENSE` 文件），发布前须随分发物一并保留。

## 开发期依赖

| 依赖包 | 用途 | 许可协议 |
| --- | --- | --- |
| flutter_lints | 官方推荐 Lint 规则 | BSD-3-Clause |
| fake_async | 可控时间测试（闹钟响铃状态机/番茄钟计时） | BSD-3-Clause（Apache-2.0 兼容） |
| Flutter SDK | 框架本体 | BSD-3-Clause |

## 计划引入（尚未引入；引入前须逐一核对 LICENSE 并登记）

> v0.5 说明：本轮细化了 12 段 EQ、问候天气、外观自定义、音乐闹钟、番茄钟、悬浮歌词、
> 日常播放与曲库、动效视效等模块的**结构与接口**，
> **依旧没有引入任何新依赖**（光斑布局、时段问候、闹钟下次触发等均为纯 Dart 计算）。
> 下表候选均为"实装时才评估"，未裁决前不得引入。

- 得意黑 Smiley Sans —— 默认主字体，SIL OFL 1.1，可商用；仅覆盖简体中文/英文/越南文。
- 思源黑体 Source Han Sans / Noto Sans CJK —— 兜底多语言字体，SIL OFL 1.1，可商用。
  - OFL 许可声明须随字体文件一并保留。
- **YAML 解析包**（第四阶段引入，候选 `yaml`，MIT）—— 引入前核对 LICENSE 与维护状态；
  仅用于把配置文本解析为 Map，不执行任何代码。
- **TOML 解析包**（第四阶段引入，候选 `toml`，MIT）—— 同上。
  - 解析结果必须统一映射为 `SourceAccessContract`，不得让上层感知格式差异。
- **屏幕常亮包**（第五阶段引入，候选 `wakelock_plus`，MIT）—— 仅用于
  `KeepAwakeService` 的平台实现；不得引入带遥测/网络权限的同类包。
- **本地通知 / 闹钟包**（第五阶段，候选 `flutter_local_notifications`，BSD-3）——
  仅用于 iOS/桌面通知与提醒；Android 精确闹钟优先走系统 AlarmManager 平台通道。
- **定位包**（第五阶段，候选 `geolocator`，MIT）—— 仅在用户明确选择"允许定位取天气"
  后调用；不得后台静默定位。
- **SVG 渲染包**（UI 适配阶段，候选 `flutter_svg`，MIT）—— 用于手绘表情与矢量图标；
  素材本身须 OFL/CC0 可商用授权。
- JS 引擎（**已裁决引入 JS 脚本源**，实装阶段引入）—— 候选见《JS音源沙箱接入设计.md》第 6 节：
  QuickJS/quickjs-ng 系 Dart 绑定（flutter_qjs、flutter_js 等）、JavaScriptCore、LiquidCore 等。
  核对纪律：引擎本体与 Dart/平台绑定层分开核对，任一层为 GPL/AGPL/CC-NC 即否决；
  核对结论须登记本文件并随包保留 LICENSE/NOTICE。

## 参考项目声明（只学思路，禁止抄代码）

- Flick（MIT）https://github.com/moss-apps/Flick —— 参考播放状态管理、媒体库扫描与元数据提取、专辑取色思路；其 Rust 音频后端、USB DAC 部分不采用。若实际参考其 MIT 代码之外的思路，不影响本项目；一旦引用其代码片段须保留其原始版权声明。
- Songloft Player https://github.com/songloft-org/songloft-player —— 仅参考前端模块划分思路，不拉取代码；其二进制发布另有 GPL 条款，严禁引入。

## 禁止参考/引入清单（硬性红线）

- 绑定网易云 / QQ / 酷狗等抓取 API 的项目；
- GPL-3.0、AGPL-3.0 项目代码；
- md3Music 中绑定第三方 API 的代码严禁采用。

## 版权红线声明

- 本 App 不内置、不分发任何曲库和音源；不提供歌曲下载或链接拉取；
- 音源仅接入用户自行导入、已获授权的源：
  · **静态配置源**（JSON/YAML/TOML）只按契约发起标准接口请求，**不执行任何代码**；
  · **JS 脚本源**仅在受控沙箱内、经双重授权（全局开关默认关闭 + 每源单独确认）后运行，
    能力受白名单限制，崩溃/超时只影响该源自身；
- 用户文件只保存在本地，不上传服务器，不做用户间分享；
- 字体、图标、图片素材必须使用开源可商用许可，禁止使用无授权素材。

## smb_connect 0.0.9 (vendored, modified)

- License: Apache License 2.0
- Upstream: https://pub.dev/packages/smb_connect
- Location in this repository: third_party/smb_connect (used via dependency_overrides)
- Purpose: read-only SMB/NAS browsing and streaming (AriCove v0.18.0)
- Modification: optional TCP port parameter (upstream hardcodes 445).
  See third_party/smb_connect/NOTICE-修改说明.md for the exact two-file diff.
- Transitive dependencies of this package: crypto (BSD-3-Clause), pointycastle (BSD-3-Clause),
  cryptography (Apache-2.0), asn1lib (BSD-3-Clause), mutex (MIT), convert / typed_data / collection (BSD-3-Clause).
