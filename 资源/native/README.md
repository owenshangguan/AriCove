# libmpv 离线二进制（mpv_audio_kit 构建钩子用）

来源：https://github.com/ales-drnz/mpv_audio_kit/releases/tag/libmpv-r27
（mpv_audio_kit 0.8.0 的 hook/build.dart 内置同一份 SHA-256 清单）

## 已校验（v0.15.0 重新下载，SHA 与官方清单一致）

| 文件 | 大小 | SHA-256 |
| --- | --- | --- |
| libmpv_android-arm64-v8a.so | 8,019,824 | 70a9d58cf2a56dd0fd389385efcbf719278cae796a5ee250c51a22ce740ee7e6 |
| libmpv_android-armeabi-v7a.so | 8,167,080 | ba427db72afbfa4e7cc70e1cba84d58d23fa6871e4a71e4ecdface18f393f10b |
| libmpv_android-x86_64.so | 8,448,688 | c1d64c62e58cd9451b5885a97b871b81166693cad0c7f98fa890f87b2fde09e6 |

## 重要教训（v0.13 → v0.15）

v0.13.0 的这三个文件是**下载截断的残缺文件**（arm64 只有 3.9MB），
dlopen 报 `.dynamic section header was not found`，播放内核完全起不来，
表现为"能扫到歌、点播放没声音"。**替换任何 .so 后必须校验 SHA-256**，
并在构建后从 APK 内解包复验（`unzip -p app-release.apk lib/arm64-v8a/libmpv_audio_kit.so | sha256sum`）。

| libmpv_linux-x86_64.so | 8,693,848 | 5b974ea687640a545f4c43e89be168bca49a3eda29e2dfd85baf551c34ee4b35 |
| libmpv_windows-x86_64.dll | 8,068,096 | 1b3d4a9711d03bb1e02c4db784acd1b56caec0512282ef8ab50f9a33638c0f66 |

linux-x86_64 是宿主侧 native assets 构建必须存在的文件（`flutter build apk`
也会做一次宿主目标解析，缺了会报 "Building native assets failed"）。
