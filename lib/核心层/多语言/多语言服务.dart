// 核心层/多语言：i18n 基础设施（v0.14.0 第十四批）。
//
// 设计裁决（如实记录）：
//   · **键源语言 = 简体中文**。界面文案抽成键后，代码里出现的中文字符串是
//     "查找键"而不是展示文案；zh-Hans.json 键值恒等，其他语言是 中文→译文 映射表。
//   · 文件格式：JSON（assets/i18n/{code}.json），9 门语言全程一致。
//   · 缺键回退链：当前语言表 → 英语表 → 键本身（键即中文，天然兜底）——
//     任何情况下都不会白屏或把键名露给用户。
//   · 运行时切换：语言设置变化 → 应用根以 ValueKey(language) 重建 MaterialApp，
//     全部页面文本随 build 重算 t()，无需重启应用。
//   · RTL 预留：本批不做阿拉伯语/印地语，但 [AppLanguage.isRtl]、
//     [I18n.textDirection] 接口已就位；界面布局统一走 Flutter Directionality
//     派发，没有写死从左到右的假设（EdgeInsets 用对称/默认，未依赖方向）。
//
// 取数纪律：UI 一律调 [I18n.t]，禁止在页面里直接写死展示文案。

import 'dart:async';
import 'dart:convert' show jsonDecode;
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kReleaseMode;
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../工具/应用日志.dart';

/// 支持的语言（本批内置 9 门）。
enum AppLanguage {
  zhHans('zh-Hans', '简体中文'),
  en('en', 'English'),
  de('de', 'Deutsch'),
  fr('fr', 'Français'),
  ja('ja', '日本語'),
  ko('ko', '한국어'),
  ru('ru', 'Русский'),
  es('es', 'Español'),
  ptBR('pt-BR', 'Português (Brasil)');

  const AppLanguage(this.code, this.displayName);

  /// 语言文件名与持久化代码（BCP-47 风格）。
  final String code;

  /// 语言自称（语言选择页直接展示这一份，无需翻译）。
  final String displayName;

  /// 是否从右向左书写（本批全部 false；将来加阿拉伯语/希伯来语等在这里改）。
  bool get isRtl => false;

  Locale toLocale() {
    final parts = code.split('-');
    if (parts.length >= 2) {
      return Locale.fromSubtags(
          languageCode: parts[0], scriptCode: null, countryCode: parts[1]);
    }
    return Locale(parts[0]);
  }

  /// 从系统 locale 解析（跟随系统模式用）。
  static AppLanguage fromSystemLocale(String localeName) {
    final lang = localeName.split('_').first.split('-').first.toLowerCase();
    switch (lang) {
      case 'en':
        return AppLanguage.en;
      case 'de':
        return AppLanguage.de;
      case 'fr':
        return AppLanguage.fr;
      case 'ja':
        return AppLanguage.ja;
      case 'ko':
        return AppLanguage.ko;
      case 'ru':
        return AppLanguage.ru;
      case 'es':
        return AppLanguage.es;
      case 'pt':
        return AppLanguage.ptBR;
      case 'zh':
      default:
        return AppLanguage.zhHans; // 中文与其余未知语言都回简体中文
    }
  }
}

/// 翻译简写：全部界面文案用 `t('中文原文')` 取数。
String t(String key) => I18n.t(key);

/// 多语言运行时（全局单份表 + 查询函数）。
class I18n {
  I18n._();

  static Map<String, String> _current = const <String, String>{};
  static Map<String, String> _english = const <String, String>{};
  static AppLanguage _language = AppLanguage.zhHans;
  static bool _loaded = false;

  /// 当前生效语言。
  static AppLanguage get language => _language;

  /// 当前语言的书写方向（RTL 预留接口；本批恒 LTR）。
  static TextDirection get textDirection =>
      _language.isRtl ? TextDirection.rtl : TextDirection.ltr;

  /// 翻译查询：当前语言 → 英语回退 → 键本身（键源为中文，不白屏、不露键名）。
  static String t(String key) {
    if (_language == AppLanguage.zhHans) return key; // 键源语言恒等
    return _current[key] ?? _english[key] ?? key;
  }

  /// 加载语言表（英语回退表只加载一次；切换语言只换当前表）。
  static Future<void> load(AppLanguage lang) async {
    try {
      if (!_loaded) {
        _english = await _readTable(AppLanguage.en);
        _loaded = true;
      }
      _current = lang == AppLanguage.zhHans || lang == AppLanguage.en
          ? _english
          : await _readTable(lang);
      _language = lang;
    } catch (e) {
      AppLog.w('i18n', '语言表加载失败（回退键源中文）', detail: '$e');
      _current = const <String, String>{};
      _language = lang;
    }
  }

  static Future<Map<String, String>> _readTable(AppLanguage lang) async {
    // 本地 asset 读取很快，几乎不会卡；5 秒超时仅在 release 生效。
    // 之所以用 kReleaseMode 守卫：widget_test 跑在 fake_async 下，若建了
    // 超时 Timer 却没推进到 5 秒就结束，会残留 pending Timer，触发
    // "A Timer is still pending even after the widget tree was disposed" 断言。
    final load = rootBundle.loadString('assets/i18n/${lang.code}.json');
    final raw =
        await (kReleaseMode ? load.timeout(const Duration(seconds: 5)) : load);
    final decoded = jsonDecode(raw);
    final table = <String, String>{};
    if (decoded is Map) {
      decoded.forEach((k, v) {
        if (v is String) table[k.toString()] = v;
      });
    }
    return table;
  }

  /// 系统语言（跟随系统模式的生效值）。
  static AppLanguage get systemLanguage {
    try {
      return AppLanguage.fromSystemLocale(Platform.localeName);
    } catch (_) {
      return AppLanguage.zhHans;
    }
  }
}

/// 语言设置（跟随系统 / 手动选择）。
class LanguageSetting {
  const LanguageSetting({this.followSystem = true, this.manual});

  final bool followSystem;

  /// 手动选择的语言（followSystem = true 时忽略）。
  final AppLanguage? manual;

  /// 实际生效语言。
  AppLanguage get effective =>
      followSystem ? I18n.systemLanguage : (manual ?? AppLanguage.zhHans);

  LanguageSetting copyWith({bool? followSystem, AppLanguage? manual}) =>
      LanguageSetting(
        followSystem: followSystem ?? this.followSystem,
        manual: manual ?? this.manual,
      );

  Map<String, Object?> toJson() => <String, Object?>{
        'followSystem': followSystem,
        'code': manual?.code,
      };

  static LanguageSetting fromJson(Object? raw) {
    if (raw is! Map) return const LanguageSetting();
    final follow = raw['followSystem'];
    final code = raw['code'];
    AppLanguage? manual;
    for (final l in AppLanguage.values) {
      if (l.code == code) manual = l;
    }
    return LanguageSetting(
      followSystem: follow is bool ? follow : true,
      manual: manual,
    );
  }
}
