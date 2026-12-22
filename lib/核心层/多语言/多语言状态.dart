// 核心层/多语言：语言设置状态（跟随系统 / 手动选择；运行时可切换）。
//
// 职责：
//   · 持有 [LanguageSetting]（跟随系统开关 + 手动选择的语言）；
//   · 切换时先落盘再更新状态；应用根 watch 本 Provider，
//     状态变化 → MaterialApp 以 ValueKey(language) 重建 → 全部页面文本
//     随 build 重算 I18n.t()，实现"切换即时刷新，不必重启"。
//   · 启动恢复：restore() 在应用根首帧前调用。
//
// 注意：Riverpod import 放状态层文件而不是多语言服务本体，
// 让 I18n 服务保持纯 Dart（测试可脱离 Provider 容器使用）。

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../核心层/本地存储/设置存储.dart';
import '../../核心层/工具/应用日志.dart';
import '多语言服务.dart';

/// 语言设置控制器。
class LanguageController extends Notifier<LanguageSetting> {
  @override
  LanguageSetting build() => const LanguageSetting();

  /// 启动恢复（应用根首帧前调用；同时把 I18n 服务切到生效语言）。
  Future<void> restore() async {
    var setting = const LanguageSetting();
    final store = SettingsStore.instance;
    if (store.isAttached) {
      try {
        final raw = await store.readJson(SettingsKeys.appLanguage);
        setting = LanguageSetting.fromJson(raw);
      } catch (e) {
        AppLog.w('i18n', '语言设置读取失败（用默认跟随系统）', detail: '$e');
      }
    }
    state = setting;
    await I18n.load(setting.effective);
  }

  /// 跟随系统开关。
  Future<void> setFollowSystem(bool follow) async {
    final setting = state.copyWith(followSystem: follow);
    state = setting;
    await _apply(setting);
  }

  /// 手动选择语言（同时退出"跟随系统"）。
  Future<void> setManual(AppLanguage lang) async {
    final setting = LanguageSetting(followSystem: false, manual: lang);
    state = setting;
    await _apply(setting);
  }

  Future<void> _apply(LanguageSetting setting) async {
    final store = SettingsStore.instance;
    if (store.isAttached) {
      try {
        await store.writeJson(
            SettingsKeys.appLanguage, setting.toJson());
      } catch (e) {
        AppLog.w('i18n', '语言设置保存失败', detail: '$e');
      }
    }
    await I18n.load(setting.effective);
  }
}

/// 全局唯一（应用根与多语言页共用）。
final languageSettingProvider =
    NotifierProvider<LanguageController, LanguageSetting>(
        LanguageController.new);
