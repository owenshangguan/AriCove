# 资源目录说明

本目录是 AriCove 0.18.11+68 的**美术 / 音频 / 语言资源**归档，与源码里 `assets/` 一一对应。
所有文件均为项目自带、可随包分发的内容（无版权不明的第三方音乐）。

| 子目录 | 内容 | 文件数 | 大小 |
| --- | --- | ---: | ---: |
| `图标/windows` | Windows 应用图标 `app_icon.ico`（多尺寸 ICO） | 1 | 125,420 B |
| `图标/android` | Android 启动图标，按密度分目录（mdpi~xxxhdpi）+ 自适应图标前景/XML | 7 | 39,496 B |
| `图标/branding` | 品牌图：`logo_mark.png`、`logo_lockup_dark.png`、`logo_lockup_light.png` | 3 | 393,913 B |
| `背景图` | 内置壁纸 `builtin_horizontal.jpg`、`builtin_vertical.jpg` | 2 | 627,592 B |
| `字体` | Noto Sans SC（思源黑体）、Smiley Sans（得意黑）、ZCOOL 文艺体 + 各自 LICENSE | 6 | 14,943,426 B |
| `均衡器配置` | AutoEQ 耳机补偿曲线 8 款（纯文本：频率/增益） | 8 | 3,843 B |
| `音效` | 卷积混响脉冲响应 3 个（WAV） | 3 | 405,852 B |
| `格式样本` | 18 种音频格式的最小可播样本 | 18 | 270,522 B |
| `多语言` | 9 种语言的 i18n JSON | 9 | 1,118,386 B |
| `沙箱脚本库` | JS 音源沙箱内置的 6 个库（cheerio/crypto-js/dayjs/he/lodash/qs） | 6 | 636,079 B |
| `native` | 五端原生播放内核（libmpv 动态库） | 5 + 1 | 41,951,736 B |

---

## 关于「格式样本」

`格式样本/` 里的 18 个文件**不是音乐作品**，是用 ffmpeg 生成的**短促测试音**（几百毫秒的
正弦扫频，单文件 2KB~53KB），唯一用途是让自动化测试逐格式验证"这个容器/编码能不能被
播放内核解出声音"：

```
probe.aac  probe.ac3  probe.aiff  probe.amr  probe.au   probe.caf
probe.flac probe.m4a  probe.mka   probe.mp2  probe.mp3  probe.ogg
probe.opus probe.tta  probe.wav   probe.wma  probe.wv   probe_alac.m4a
```

项目里**没有、也不会有**任何版权不明的歌曲。真机播放验证用的是
Ubuntu 测试机 `~/Music/t1.mp3`（《海市蜃楼》/ 王相如 / 3:54 / 9,430,413 B）——
那份文件**不在本归档内**，只在测试机上，属于路径引用。

## 关于「native」

`native/` 是 libmpv 的五端动态库，**已经编译好、可直接分发**：

| 文件 | 平台 | 大小 |
| --- | --- | ---: |
| `libmpv_windows-x86_64.dll` | Windows x64 | 8,068,096 B |
| `libmpv_linux-x86_64.so` | Linux x64 | 8,693,848 B |
| `libmpv_android-arm64-v8a.so` | Android arm64 | 8,019,824 B |
| `libmpv_android-armeabi-v7a.so` | Android arm32 | 8,167,080 B |
| `libmpv_android-x86_64.so` | Android x64（模拟器） | 8,448,688 B |

**使用注意**：

- Windows 侧**必须改名**为 `mpv_audio_kit.dll` 才能被插件加载。
- Linux 侧**必须改名**为 `libmpv_audio_kit.so`，且要手动放进 `bundle/lib/`
  （`flutter build linux` 不会自动装）。
- Android 侧由 `mpv_audio_kit` 的构建钩子按 ABI 自动挑选，无需手动改名。

## 关于「字体」

三个中文字体都是**可自由分发**的开源字体：
Noto Sans SC（SIL OFL 1.1）、Smiley Sans（SIL OFL 1.1）、ZCOOL 文艺体（SIL OFL 1.1）。
各自的 LICENSE 文件已随目录一起归档，分发时不要删。

## 关于「均衡器配置」

8 份 AutoEQ 曲线对应：

```
AKG K371 / Anker Soundcore Life Q30 (ANC off) / Apple AirPods Max /
Bose QuietComfort 45 / Sennheiser HD 560S / HD 600 / HD 650 / Sony WH-1000XM4
```

格式为 AutoEQ 标准文本（`频率(Hz) 增益(dB)`），可直接被播放内核的均衡器滤镜读取。
