// 数据层/取数仓库/音效：AutoEq 耳机校正（v0.13.0）。
//
// 数据来源：jaakkopasanen/AutoEq（MIT 许可）的 ParametricEQ.txt——
// 打包进 assets/autoeq/ 的只有几 KB 的参数文本（频点/增益/Q），不含任何
// 测量 WAV；来源与许可登记在 THIRD_PARTY_NOTICES.md 与"关于"页。
//
// 解析口径（AutoEq 的 ParametricEQ 文本格式）：
//   Preamp: -6.1 dB
//   Filter 1: ON LSC Fc 105 Hz Gain 6.4 dB Q 0.70
//   Filter 2: ON PK Fc 8800 Hz Gain 5.1 dB Q 1.42
//   · LSC = 低架（low shelf）→ mpv bass（lowshelf）；
//   · HSC = 高架（high shelf）→ mpv treble（highshelf）；
//   · PK  = 峰谷（peaking）→ mpv equalizer。
//
// 使用方式：选中某型号后，把曲线翻译成 AudioEffect 列表，由音效引擎
// 挂在整链**最前面**（先校正耳机频响，再进用户 EQ/音效）。

import '../../../核心层/工具/应用日志.dart';
import 'package:mpv_audio_kit/mpv_audio_kit.dart';

/// 单条校正滤波（AutoEqFilter）。
class AutoEqFilter {
  const AutoEqFilter({
    required this.kind,
    required this.frequencyHz,
    required this.gainDb,
    required this.q,
  });

  /// LSC（低架）/ PK（峰谷）/ HSC（高架）。
  final String kind;
  final double frequencyHz;
  final double gainDb;
  final double q;
}

/// 一副耳机的完整校正曲线（AutoEqCurve）。
class AutoEqCurve {
  const AutoEqCurve({required this.model, this.preampDb = 0, required this.filters});

  final String model;
  final double preampDb;
  final List<AutoEqFilter> filters;

  /// 解析 ParametricEQ.txt 文本；解析不出任何滤波时返回 null（坏数据不崩）。
  static AutoEqCurve? parse(String model, String text) {
    double? preamp;
    final filters = <AutoEqFilter>[];
    for (final rawLine in text.split('\n')) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.toLowerCase().startsWith('preamp:')) {
        final v = double.tryParse(
            line.replaceAll(RegExp('[^0-9.+-]'), ' ').trim().split(' ').first);
        if (v != null) preamp = v;
        continue;
      }
      final m = RegExp(
        r'Filter\s*\d+:\s*ON\s+(PK|LSC|HSC)\s+Fc\s+([\d.]+)\s*Hz\s+Gain\s+([-\d.]+)\s*dB\s+Q\s+([\d.]+)',
        caseSensitive: false,
      ).firstMatch(line);
      if (m == null) continue;
      filters.add(AutoEqFilter(
        kind: m.group(1)!.toUpperCase(),
        frequencyHz: double.tryParse(m.group(2)!) ?? 0,
        gainDb: double.tryParse(m.group(3)!) ?? 0,
        q: double.tryParse(m.group(4)!) ?? 1.0,
      ));
    }
    if (filters.isEmpty) {
      AppLog.w('autoeq', '曲线解析失败（无有效滤波）', detail: model);
      return null;
    }
    return AutoEqCurve(
        model: model, preampDb: preamp ?? 0, filters: filters);
  }

  /// 翻译成 mpv 滤镜（挂在链首；预增益由调用方合并进 volume-gain）。
  List<AudioEffect> toEffects() {
    return <AudioEffect>[
      for (final f in filters)
        switch (f.kind) {
          'LSC' => BassEffect(
              frequency: f.frequencyHz,
              gain: f.gainDb,
              // 架式滤波的 Q → 倍频程宽度近似（AutoEq 常用 0.7 ≈ 1.0 oct）。
              width: f.q <= 0.9 ? 1.0 : 0.7,
            ),
          'HSC' => TrebleEffect(
              frequency: f.frequencyHz,
              gain: f.gainDb,
              width: f.q <= 0.9 ? 1.0 : 0.7,
            ),
          _ => EqualizerEffect(
              frequency: f.frequencyHz,
              gain: f.gainDb,
              width: f.q,
            ),
        },
    ];
  }
}

/// 内置 AutoEq 型号清单（与 assets/autoeq/*.txt 一一对应；加载在 UI 层做）。
const List<String> kAutoEqModels = <String>[
  'Sennheiser HD 650',
  'Sennheiser HD 600',
  'Sennheiser HD 560S',
  'AKG K371',
  'Sony WH-1000XM4',
  'Bose QuietComfort 45',
  'Apple AirPods Max',
  'Anker Soundcore Life Q30 (ANC off)',
];
