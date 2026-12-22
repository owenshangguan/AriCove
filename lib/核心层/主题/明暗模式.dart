// 主题：明暗模式结构。
// 三选一：浅色 / 深色 / 跟随系统，默认跟随系统；选择存本地，重启保留。
// 浅色、深色各预留一整套基础配色，模式切换整套联动（具体配色 UI 适配阶段再填）。

import 'package:flutter/material.dart';

/// 明暗模式三选一：浅色 / 深色 / 跟随系统。
enum BrightnessMode { light, dark, followSystem }

/// 明暗模式配置：全局唯一一份，真源在设置状态层（SettingsState）。
class BrightnessModeConfig {
  /// 预设置暗色（第十四批：用户可自行更换）。
  const BrightnessModeConfig({this.mode = BrightnessMode.dark});

  final BrightnessMode mode;

  BrightnessModeConfig copyWithMode(BrightnessMode newMode) =>
      BrightnessModeConfig(mode: newMode);

  /// 把用户选择翻译为 MaterialApp 的 ThemeMode。
  ThemeMode toThemeMode() {
    switch (mode) {
      case BrightnessMode.light:
        return ThemeMode.light;
      case BrightnessMode.dark:
        return ThemeMode.dark;
      case BrightnessMode.followSystem:
        return ThemeMode.system;
    }
  }

  /// 根据当前平台亮度解析出实际生效的亮暗（供取色、对比色计算等使用）。
  /// 跟随系统时随设备设置自动切换。
  Brightness resolve(Brightness platformBrightness) {
    switch (mode) {
      case BrightnessMode.light:
        return Brightness.light;
      case BrightnessMode.dark:
        return Brightness.dark;
      case BrightnessMode.followSystem:
        return platformBrightness;
    }
  }
}

/// 把明暗模式枚举映射到 ThemeMode（供应用根使用）。
ThemeMode brightnessModeToThemeMode(BrightnessMode mode) =>
    BrightnessModeConfig(mode: mode).toThemeMode();

// TODO(后期)：动态取色需根据当前明暗模式分别取适配色调——后期实现。
