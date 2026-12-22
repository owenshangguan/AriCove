# AriCove · 阿瑞湾音乐

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)
[![Flutter](https://img.shields.io/badge/Flutter-3.50.1-02569B.svg)](https://flutter.dev)
[![Version](https://img.shields.io/badge/version-1.0.6%2B76-informational.svg)](../../releases/tag/v1.0.6)

**简体中文** ｜ [English](#english)

## 简介

AriCove（阿瑞湾音乐）是一个本地优先的 **Flutter 音乐播放器**：本地功能扎实，同时允许用户自行接入**已获授权的在线音源**。应用本身**不内置、不分发任何曲库与音源**，不提供任何源地址；本地文件只保存在本地，不上传服务器。

当前版本：**1.0.6+76**（Android / Windows / Linux 三端版本号统一）。

## 功能特点

- **本地音乐与播放**：本地目录扫描（可配置目录 / 排除目录、启动自动扫描、隐藏文件、最小时长、格式筛选、后台扫描等），扫描结果分为入库、归档、跳过、疑似四类；支持 **18 种格式**：AAC、AC3、AIFF、AMR、AU、CAF、FLAC、M4A、MKA、MP2、MP3、OGG、Opus、TTA、WAV、WMA、WV、ALAC（M4A）。
- **播放内核**：基于 `mpv_audio_kit`（libmpv），支持全量软解、12 段均衡器与音效滤镜链、ReplayGain 与无缝播放（Gapless）。
- **歌词**：支持填写歌词网址、导入兼容社区格式的第三方歌词插件；可选择从 LRCLIB 一类的开放歌词库拉取**纯歌词文本**（不下载音频）。联网默认关闭。
- **歌单与首页**：左一屏为歌单目录（收藏、随机漫游、最近播放、本地音乐），独立歌曲列表页，底部常驻播放条（封面、切歌、进度、时长、音量）。
- **音效**：内置 **8 款 AutoEQ 耳机补偿曲线**（AKG K371、Anker Soundcore Life Q30 (ANC off)、Apple AirPods Max、Bose QuietComfort 45、Sennheiser HD 560S、HD 600、HD 650、Sony WH-1000XM4）；内置 3 个**卷积混响**脉冲响应（`room_0.3s.wav`、`plate_0.8s.wav`、`hall_1.2s.wav`）。
- **网络存储**：可自行添加 **WebDAV / SMB** 网络存储，保存后在歌单页生成快捷卡片。
- **在线音源（可选，默认关闭）**：支持 JSON / YAML / TOML 静态源，以及受控沙箱 JS 源（能力白名单 + 双重授权）；沙箱内置 cheerio、crypto-js、dayjs、he、lodash、qs 六个库。**不预填、不内置任何源地址**。
- **多语言**：9 种界面语言：简体中文、英语、日语、韩语、德语、西班牙语、法语、巴西葡萄牙语、俄语。
- **主题与外观**：封面动态取色、主题预设（如 `builtin.midnight`）、内置横 / 竖背景图、明暗模式持久化、玻璃拟态 / 毛玻璃卡片、Windows 11 深色标题栏。
- **氛围粒子**：轻盈 / 均衡 / 丰富三档；1.0.6 起粒子间为真实的两两弹性碰撞与软边界反弹。
- **桌面体验**：窗口尺寸记忆（默认 1240×820，小屏自动夹取）、`Esc` 与 `Alt + ←` 返回、小窗响应式布局。
- **性能**：封面纹理缓存、滚动时毛玻璃去抖冻结、播放内核预热。

## 技术栈

- **框架**：Flutter（Dart），Flutter 3.50.1 stable
- **播放内核**：[mpv_audio_kit](https://pub.dev/packages/mpv_audio_kit)（libmpv 动态库）
- **状态管理 / 路由 / 数据库**：Riverpod、go_router、sqflite
- **其他**：`material_color_utilities`（封面取色）、flutter_lyric（歌词渲染）、audiotags（标签读写）、audio_service / audio_session、permission_handler、path_provider，以及内置的 `smb_connect`（Apache-2.0，已修改并内嵌）

## 下载安装

安装包发布在 [Releases](../../releases/tag/v1.0.6) 页面。

| 平台 | 文件 | 大小 | 说明 |
| --- | --- | --- | --- |
| Android | [AriCove_1.0.6_universal.apk](../../releases/download/v1.0.6/AriCove_1.0.6_universal.apk) | 115,152,700 B（109.82 MiB） | 通用版：arm64-v8a + armeabi-v7a + x86_64，Android 7.0+ |
| Android | [AriCove_1.0.6_arm64.apk](../../releases/download/v1.0.6/AriCove_1.0.6_arm64.apk) | 47,696,151 B（45.49 MiB） | 精简版：仅 arm64-v8a |
| Windows x64 | [AriCove_1.0.6_Windows_x64.zip](../../releases/download/v1.0.6/AriCove_1.0.6_Windows_x64.zip) | 32,481,086 B（30.98 MiB） | 解压即用，入口 `AriCove.exe`；Windows 10 1809+ / 11 x64 |
| Windows x64 | [AriCove_1.0.6_Windows_x64_portable.zip](../../releases/download/v1.0.6/AriCove_1.0.6_Windows_x64_portable.zip) | 绿色版压缩包 | 与 zip 包内容相同的已解压绿色版，双击 `AriCove.exe` 即可 |
| Linux x64 | [AriCove_1.0.6_Linux_x64.tar.gz](../../releases/download/v1.0.6/AriCove_1.0.6_Linux_x64.tar.gz) | 25,821,184 B（24.62 MiB） | 解包为 `bundle/`，内含 `AriCove`、`data/`、`lib/` |
| 源码 | [AriCove_src_1.0.6+76.tar.gz](../../releases/download/v1.0.6/AriCove_src_1.0.6%2B76.tar.gz) | 34,323,975 B（32.73 MiB） | 源码归档包（仓库内亦可直接浏览源码树） |

**Android 注意**：当前 APK 使用 **debug 签名**（`CN=Android Debug`），适合自用与内测，不能上架应用商店；之后若换成正式签名，与 1.0.6 的 debug 包签名不一致，**需要先卸载旧版再安装**。本版 `versionCode = 2076`，可直接覆盖升级 1.0.5（2075）。

**Windows**：解压 `AriCove_1.0.6_Windows_x64.zip` → 双击 `AriCove.exe`。绿色版无需安装、不写注册表，配置与缓存位于 `%APPDATA%\com.workbuddy\AriCove\`。

**Linux**：

```bash
tar -xzf AriCove_1.0.6_Linux_x64.tar.gz
cd bundle
chmod +x AriCove
./AriCove
```

首次运行前建议安装系统依赖（Ubuntu 24.04 / Debian 12 及以上）：

```bash
sudo apt install libgtk-3-0t64 libmpv2 libsecret-1-0 libjsoncpp25 libpulse0 \
                 libasound2t64 fonts-noto-cjk libgl1-mesa-dri
```

老发行版请去掉 `t64` 后缀。首次启动后可到「设置 → 外观」选择主题预设，并在首页右上角「扫描本地音乐」选择音乐目录。

## 构建说明要点

完整说明见 [文档/构建说明.md](文档/构建说明.md)。

- 工具链：**Flutter 3.50.1 stable**；Windows 侧使用 Visual Studio Build Tools 17.14 + Windows SDK 10.0.26100；Android JDK 17 / Android SDK 36.1.0；Linux 侧 clang / cmake / ninja + libgtk-3-dev、libmpv-dev、libsecret-1-dev。
- **所有 Flutter 命令都带 `--no-version-check`**。
- **Windows**：必须先 `set CL=/utf-8`（否则 MSVC 按 GBK 解析中文会报 C4819 或编译失败），入口用 `-t lib\main.dart`：

  ```bat
  set CL=/utf-8
  flutter build windows --release --no-version-check -t lib\main.dart
  ```

- **Linux**：入口同样为 `-t lib/main.dart`；必须在 `linux/my_application.cc` 中调用官方 C++ API 关闭 Impeller：`fl_dart_project_set_enable_impeller(project, FALSE);`（否则部分集显会黑屏）。
- **libmpv 改名与安装**：Windows 的 `libmpv_windows-x86_64.dll` 需改名为 `mpv_audio_kit.dll`；Linux 的 `libmpv_linux-x86_64.so` 需改名为 `libmpv_audio_kit.so` 并放进 `bundle/lib/`（现已固化为 CMake install 规则，源文件缺失时只打 WARNING；出包后请确认文件在包内，否则会「有界面没声音」）。
- **Android**：`versionCode = 2000 + build`（1.0.6+76 → 2076）；构建 arm64 精简包前需在 `android/` 放一个空的 `arm64only.flag`，构建后删除；`--target-platform android-arm64` 只切 Dart AOT，需配合该开关排除其它 ABI。正式签名可通过 `android/key.properties` 启用，缺失时回退 debug 签名。

## 许可与第三方声明

本项目以 **GNU General Public License v3.0 或任何更新版本** 发布，SPDX 表达式：**`GPL-3.0-or-later`**。完整许可文本见 [LICENSE](LICENSE)。

**第三方组件要点**：

- **libmpv** 为 **LGPL-3.0-or-later** 动态库（构建参数含 `--enable-version3`、`-Dgpl=false`，未启用 x264 / x265 等 GPL 组件），本项目以动态链接方式使用、未修改其源码；随包的 libmpv 来自 [mpv_audio_kit libmpv-r27](https://github.com/ales-drnz/mpv_audio_kit/releases/tag/libmpv-r27)。FFmpeg 随 libmpv 并入动态库，同为 LGPL-3.0-or-later（`--enable-version3`，未启用 `--enable-gpl`）。
- **LGPL 义务的履行方式**：libmpv 为**可替换的动态库**——Windows 替换 `mpv_audio_kit.dll` 即可；Linux 替换 `bundle/lib/libmpv_audio_kit.so` 并重新启动即可；Android 可重新打包 APK 或按 `文档/构建说明.md` 自行交叉编译。上游源码地址：[mpv](https://mpv.io)、[FFmpeg](https://ffmpeg.org)、[mpv_audio_kit](https://github.com/ales-drnz/mpv_audio_kit)。许可原文与声明见 [文档/许可原文/](文档/许可原文/)，应用内「设置 → 本机与关于 → 开源许可」亦可查看。
- 依赖的 Dart / Flutter 包均为 MIT / BSD-3-Clause / BSD-2-Clause / Apache-2.0 等宽松许可；`smb_connect` 以 Apache-2.0 内嵌于 `third_party/smb_connect`（已修改：增加可选 TCP 端口参数，修改说明见该目录 `NOTICE-修改说明.md`）。详见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
- 字体：Noto Sans SC（OFL 1.1）、Smiley Sans 得意黑（OFL 1.1），各自许可文本随 `资源/字体/` 提供。

> **许可待确认事项（1.0.6 发布时如实标注）**
> 1. `资源/字体/ZCOOLWenYiTi.ttf` 的嵌入 / 再分发许可尚未取得站酷书面确认，后续版本可能替换为 OFL 字体或移出仓库。
> 2. `文档/许可原文/THIRD_PARTY_NOTICES.md` 中仍有过期引用（如 `06_许可与第三方声明/`、`licenses.zip`）与部分许可归类需要修订。
> 3. 源码包缺少根目录 `LICENSE`（本仓库已补）与完整构建脚本；本次仓库已剔除源码包内的 `.bak` 备份文件。AutoEQ 曲线、混响 IR、多语言 JSON 及品牌素材的来源凭证仍在核对中。

## 免责声明

- 本应用**不内置、不分发任何曲库与音源**，不提供、不预填、不推荐任何源地址，也不提供歌曲下载或链接抓取功能。
- 在线音源能力仅用于接入**用户自行配置且已获得合法授权**的音源：静态源只按契约发起标准接口请求，JS 源仅在受控沙箱内经双重授权后运行，且默认关闭。
- 请仅使用你**拥有合法授权的内容**（自有文件、公共领域素材或获得许可的音乐）；因使用未授权内容产生的一切责任由使用者自行承担。
- 本地文件只保存在本地，不上传服务器，不做用户间分享。

## 已知限制（1.0.6）

1. **Android 使用 debug 签名**：能装能跑，但不能上架，也不能覆盖安装到其它签名版本上。
2. **1200×600 小窗溢出只做了加固**：未在真实曲库环境 1:1 复现原症状，仍需目视确认。
3. **约 30–40 条硬编码文案尚未进入 i18n**：英文界面下的个别角落（主要在新功能与错误提示）仍可能显示中文。
4. **切换语言后设置主页需要重启**才完全生效。
5. **Linux 缺少三个插件实现**：`audio_service` / `permission_handler` / `sqflite` 没有 Linux 实现，已旁路；锁屏媒体控制与系统媒体通知不可用，播放记忆降级为仅内存。
6. **深色标题栏仅支持 Windows 11**：`DWMWA_CAPTION_COLOR(35)` 在 Windows 10 上无效，标题栏保持系统色。
7. **Linux 走 Skia**：Impeller 已在 Linux 端关闭。
8. **桌面端播放记忆仅存内存**：Windows / Linux 上 sqflite 未初始化 `databaseFactoryFfi`，关闭重开后播放进度会丢失（不影响播放本身），日志中会以警告形式出现。

## 文档索引

| 文档 | 内容 |
| --- | --- |
| [文档/功能特点.md](文档/功能特点.md) | 按功能模块说明能做什么 |
| [文档/构建说明.md](文档/构建说明.md) | 工具链、三端构建命令、平台补丁与踩坑记录 |
| [文档/更新日志.md](文档/更新日志.md) | 版本更新日志（按时间倒序） |
| [文档/更新记录/](文档/更新记录/) | 按批次留存的改动存档 |
| [文档/许可原文/](文档/许可原文/) | 第三方许可原文与声明 |
| [资源/README.md](资源/README.md) | 资源目录说明（格式样本、native 动态库、字体等） |
| [文件清单.md](文件清单.md) | 归档文件字节数与 SHA-256 |

---

<a id="english"></a>

# AriCove

[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)

**English** ｜ [简体中文](#aricove--阿瑞湾音乐)

## About

AriCove (阿瑞湾音乐, "Ari Bay Music") is a **local-first music player built with Flutter** with solid offline features and optional support for **user-configured, lawfully authorized online sources**. The app itself **does not bundle or distribute any music library or source** and provides no source URLs; local files stay on your device and are never uploaded.

Current version: **1.0.6+76** (same version across Android, Windows and Linux).

## Features

- **Local library and playback**: configurable folder scanning (include / exclude directories, auto-scan on launch, hidden files, minimum duration, format filters, background scanning, etc.), with results split into library, archived, skipped and suspect. Plays **18 formats**: AAC, AC3, AIFF, AMR, AU, CAF, FLAC, M4A, MKA, MP2, MP3, OGG, Opus, TTA, WAV, WMA, WV, and ALAC (M4A).
- **Playback engine**: `mpv_audio_kit` (libmpv) with full software decoding, 12-band equalizer and audio filter chain, ReplayGain and gapless playback.
- **Lyrics**: custom lyrics URL and third-party lyric plugins compatible with the community plugin format; optional plain-text lyrics from open lyric libraries such as LRCLIB (no audio is downloaded). Networking is off by default.
- **Playlists and home**: a playlist hub (Favorites, Random Roam, Recently Played, Local Music), a dedicated song-list page, and a persistent bottom player bar (cover, prev / play / next, progress, duration, volume).
- **Audio effects**: **8 built-in AutoEQ headphone compensation curves** (AKG K371, Anker Soundcore Life Q30 (ANC off), Apple AirPods Max, Bose QuietComfort 45, Sennheiser HD 560S / HD 600 / HD 650, Sony WH-1000XM4) and 3 **convolution reverb** impulse responses (`room_0.3s.wav`, `plate_0.8s.wav`, `hall_1.2s.wav`).
- **Network storage**: add your own **WebDAV / SMB** storage; saved connections appear as shortcut cards on the playlist page.
- **Online sources (optional, off by default)**: static JSON / YAML / TOML sources and sandboxed JS sources (capability allow-list + two-step authorization). The sandbox bundles cheerio, crypto-js, dayjs, he, lodash and qs. **No source URLs are prefilled or bundled.**
- **Localization**: 9 UI languages — Simplified Chinese, English, Japanese, Korean, German, Spanish, French, Brazilian Portuguese and Russian.
- **Themes and appearance**: cover-based dynamic color, theme presets (e.g. `builtin.midnight`), built-in landscape / portrait backgrounds, persisted light / dark mode, glassmorphism / frosted-glass cards, and a dark title bar on Windows 11.
- **Ambient particles**: Light / Balanced / Rich presets; since 1.0.6 particles collide elastically with each other and bounce softly off edges.
- **Desktop experience**: remembered window size (default 1240×820, clamped on small displays), `Esc` and `Alt + ←` to go back, responsive small-window layout.
- **Performance**: cover texture cache, debounced glass-blur freezing while scrolling, and playback-engine warm-up.

## Tech Stack

- **Framework**: Flutter (Dart) 3.50.1 stable
- **Playback engine**: [mpv_audio_kit](https://pub.dev/packages/mpv_audio_kit) (libmpv dynamic library)
- **State / routing / database**: Riverpod, go_router, sqflite
- **Other**: `material_color_utilities` (cover color extraction), flutter_lyric, audiotags, audio_service / audio_session, permission_handler, path_provider, and a vendored `smb_connect` (Apache-2.0, modified)

## Download & Install

Builds are published on the [Releases](../../releases/tag/v1.0.6) page.

| Platform | File | Size | Notes |
| --- | --- | --- | --- |
| Android | [AriCove_1.0.6_universal.apk](../../releases/download/v1.0.6/AriCove_1.0.6_universal.apk) | 115,152,700 B (109.82 MiB) | Universal: arm64-v8a + armeabi-v7a + x86_64, Android 7.0+ |
| Android | [AriCove_1.0.6_arm64.apk](../../releases/download/v1.0.6/AriCove_1.0.6_arm64.apk) | 47,696,151 B (45.49 MiB) | Slim build: arm64-v8a only |
| Windows x64 | [AriCove_1.0.6_Windows_x64.zip](../../releases/download/v1.0.6/AriCove_1.0.6_Windows_x64.zip) | 32,481,086 B (30.98 MiB) | Extract and run `AriCove.exe`; Windows 10 1809+ / 11 x64 |
| Windows x64 | [AriCove_1.0.6_Windows_x64_portable.zip](../../releases/download/v1.0.6/AriCove_1.0.6_Windows_x64_portable.zip) | Portable zip | Same build as the zip above, pre-extracted; just run `AriCove.exe` |
| Linux x64 | [AriCove_1.0.6_Linux_x64.tar.gz](../../releases/download/v1.0.6/AriCove_1.0.6_Linux_x64.tar.gz) | 25,821,184 B (24.62 MiB) | Extracts to `bundle/` containing `AriCove`, `data/`, `lib/` |
| Source | [AriCove_src_1.0.6+76.tar.gz](../../releases/download/v1.0.6/AriCove_src_1.0.6%2B76.tar.gz) | 34,323,975 B (32.73 MiB) | Source archive (the full source tree is also in this repository) |

**Android note**: the APKs are currently signed with the **debug key** (`CN=Android Debug`) — fine for personal use and beta testing, but not for app-store distribution. Switching to a release key later changes the signature, so users must **uninstall the 1.0.6 debug build before installing** a release-signed build. `versionCode = 2076` upgrades cleanly over 1.0.5 (2075).

**Windows**: unzip `AriCove_1.0.6_Windows_x64.zip` and run `AriCove.exe`. The portable build needs no installation and writes no registry keys; settings and cache live in `%APPDATA%\com.workbuddy\AriCove\`.

**Linux**:

```bash
tar -xzf AriCove_1.0.6_Linux_x64.tar.gz
cd bundle
chmod +x AriCove
./AriCove
```

Install runtime dependencies first (Ubuntu 24.04 / Debian 12 or newer):

```bash
sudo apt install libgtk-3-0t64 libmpv2 libsecret-1-0 libjsoncpp25 libpulse0 \
                 libasound2t64 fonts-noto-cjk libgl1-mesa-dri
```

On older distributions drop the `t64` suffix. On first launch, pick a theme preset under Settings → Appearance and choose a music folder via "Scan local music" at the top-right of the home page.

## Build Notes

See [文档/构建说明.md](文档/构建说明.md) (Chinese) for the full guide.

- Toolchain: **Flutter 3.50.1 stable**; Visual Studio Build Tools 17.14 + Windows SDK 10.0.26100 on Windows; JDK 17 / Android SDK 36.1.0 for Android; clang / cmake / ninja + libgtk-3-dev, libmpv-dev and libsecret-1-dev on Linux.
- **Always pass `--no-version-check` to Flutter commands.**
- **Windows**: set `set CL=/utf-8` first (MSVC otherwise parses Chinese comments / strings as GBK and may fail with C4819), and use `-t lib\main.dart`:

  ```bat
  set CL=/utf-8
  flutter build windows --release --no-version-check -t lib\main.dart
  ```

- **Linux**: build with `-t lib/main.dart`, and disable Impeller through the official C++ API in `linux/my_application.cc`: `fl_dart_project_set_enable_impeller(project, FALSE);` (otherwise some integrated GPUs show a black screen).
- **libmpv naming**: rename `libmpv_windows-x86_64.dll` to `mpv_audio_kit.dll` on Windows, and `libmpv_linux-x86_64.so` to `libmpv_audio_kit.so` inside `bundle/lib/` on Linux. Both are now install rules in CMake (a missing file only logs a WARNING); always confirm the library is present in the output bundle, otherwise the app starts but produces no sound.
- **Android**: `versionCode = 2000 + build` (1.0.6+76 → 2076). For the arm64 slim APK, create an empty `android/arm64only.flag` before building and delete it afterwards; `--target-platform android-arm64` only switches Dart AOT, so the flag is needed to exclude other ABIs. Release signing activates automatically when `android/key.properties` exists, otherwise it falls back to the debug key.

## License & Third-Party Notices

This project is licensed under the **GNU General Public License, version 3 or any later version**. SPDX expression: **`GPL-3.0-or-later`**. The full license text is in [LICENSE](LICENSE).

**Key third-party components**:

- **libmpv** is a dynamically linked **LGPL-3.0-or-later** library (built with `--enable-version3` and `-Dgpl=false`, without GPL components such as x264 / x265); it is used unmodified. The bundled binaries come from [mpv_audio_kit libmpv-r27](https://github.com/ales-drnz/mpv_audio_kit/releases/tag/libmpv-r27). FFmpeg is linked into the same dynamic library under LGPL-3.0-or-later (`--enable-version3`, no `--enable-gpl`).
- **How LGPL obligations are met**: libmpv is a **replaceable dynamic library** — replace `mpv_audio_kit.dll` on Windows, or `bundle/lib/libmpv_audio_kit.so` on Linux and restart; on Android you may repack the APK or cross-compile libmpv yourself following `文档/构建说明.md`. Upstream sources: [mpv](https://mpv.io), [FFmpeg](https://ffmpeg.org), [mpv_audio_kit](https://github.com/ales-drnz/mpv_audio_kit). License texts and notices are in [文档/许可原文/](文档/许可原文/) and in-app under Settings → About → Open-source licenses.
- All Dart / Flutter dependencies use permissive licenses (MIT / BSD-3-Clause / BSD-2-Clause / Apache-2.0). `smb_connect` is vendored under Apache-2.0 in `third_party/smb_connect` (modified to add an optional TCP port parameter; see `NOTICE-修改说明.md` there). See [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
- Fonts: Noto Sans SC (OFL 1.1) and Smiley Sans (OFL 1.1), with their license texts shipped in `资源/字体/`.

> **Pending license items (noted as-is for 1.0.6)**
> 1. Written confirmation from ZCOOL for embedding / redistributing `资源/字体/ZCOOLWenYiTi.ttf` is still pending; a later release may replace it with an OFL font or remove it from the repository.
> 2. `文档/许可原文/THIRD_PARTY_NOTICES.md` still contains outdated references (e.g. `06_许可与第三方声明/`, `licenses.zip`) and a few license classifications need correction.
> 3. The source archive lacks a root `LICENSE` (added in this repository) and complete build scripts; `.bak` backup files have been removed from this repository. Provenance records for the AutoEQ curves, reverb IRs, i18n JSON files and branding assets are still being verified.

## Disclaimer

- This app **does not bundle or distribute any music library or source**, provides no source URLs, and offers no song downloading or link scraping.
- Online-source features are only for **user-configured sources you are lawfully authorized to use**: static sources only make standard API requests as specified by their contract, and JS sources run only inside a controlled sandbox after two-step authorization; everything is off by default.
- Only use content you are **legally authorized to use** (your own files, public-domain material, or licensed music). You are solely responsible for any content you choose to access.
- Local files stay on your device; nothing is uploaded and there is no user-to-user sharing.

## Known Limitations (1.0.6)

1. **Android uses the debug signing key**: installs and runs, but cannot be published on app stores or used to upgrade builds signed with a different key.
2. **Small-window (1200×600) overflow was only hardened**: the original symptom was not reproduced 1:1 with a real library; visual confirmation is still needed.
3. **About 30–40 hard-coded strings are not yet localized**: a few corners of the English UI (mainly new features and error messages) may still show Chinese.
4. **Changing the language requires restarting** for the Settings home to fully update.
5. **Linux lacks three plugin implementations**: `audio_service`, `permission_handler` and `sqflite` have no Linux implementation and are bypassed; lock-screen media controls and system media notifications are unavailable, and playback memory falls back to memory-only.
6. **Dark title bar is Windows 11 only**: `DWMWA_CAPTION_COLOR(35)` has no effect on Windows 10, which keeps the system title-bar color.
7. **Linux renders with Skia**: Impeller is disabled on Linux.
8. **Desktop playback memory is memory-only**: sqflite does not initialize `databaseFactoryFfi` on Windows / Linux, so playback position is lost after restart (playback itself is unaffected); this is logged as a warning.

## Documentation

| Document | Contents |
| --- | --- |
| [文档/功能特点.md](文档/功能特点.md) | Feature guide by module (Chinese) |
| [文档/构建说明.md](文档/构建说明.md) | Toolchain, build commands, platform patches and pitfalls (Chinese) |
| [文档/更新日志.md](文档/更新日志.md) | Changelog in reverse chronological order (Chinese) |
| [文档/更新记录/](文档/更新记录/) | Per-batch change archive (Chinese) |
| [文档/许可原文/](文档/许可原文/) | Third-party license texts and notices |
| [资源/README.md](资源/README.md) | Resource directory guide (sample files, native libraries, fonts) |
| [文件清单.md](文件清单.md) | Archive file sizes and SHA-256 checksums |
