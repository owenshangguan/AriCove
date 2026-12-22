// 功能模块/动效视效：防烧屏（静置微漂）设置页 —— 规格十二·补 D11。
//
// 本轮整改：参数从"只读展示"改为**真实滑杆**（静置时长 / 幅度 / 周期 / 反色间隔），
// 说明文字统一走 NoteBlock/NoteBullet（统一字号、行高、段间距、浅底卡片），
// 不再出现大段裸文字压在背景上。
//
// 分层纪律：
//   · 页面只 watch 状态层、只调 notifier，不碰数据库/SharedPreferences；
//   · 开关与参数唯一真源 = SettingsData.burnInGuard（页面不自存副本）。

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/页面空壳.dart';
import '../../共用组件/说明段落.dart';
import '../../数据层/数据模型/动效视效模型.dart';
import '../../状态层/设置状态/设置状态.dart';
import '../../核心层/多语言/多语言服务.dart';

/// 防烧屏设置页（BurnInGuardPage）。
class BurnInGuardPage extends ConsumerWidget {
  const BurnInGuardPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(settingsProvider).burnInGuard;
    final notifier = ref.read(settingsProvider.notifier);

    void save(BurnInGuardConfig next) => notifier.updateBurnInGuard(next);

    return PageShell(
      title: t('防烧屏'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          NoteBlock(
            title: t('为什么默认开启'),
            icon: Icons.info_outline_rounded,
            text: t('OLED 屏幕长时间显示同一画面，固定位置的像素会老化得更快，留下淡淡的残影（烧屏）。开启后，屏幕静置一段时间，常驻元素会极缓慢地小幅漂移，让像素老化更均匀。'),
          ),
          const SizedBox(height: 12),

          // ── 开关组 ──
          _CardGroup(children: [
            SwitchListTile(
              title: _TileTitle(t('防烧屏微漂')),
              subtitle: _TileSub(config.enabled
                  ? t('已开启：静置 {0}后开始微漂').replaceAll('{0}', '${_idleText(config.idleTriggerSeconds)}')
                  : t('已关闭：长时间静态画面可能留下残影（LCD 屏可关，省电）')),
              value: config.enabled,
              onChanged: (v) => notifier.setBurnInGuardEnabled(v),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              title: _TileTitle(t('动效关闭时仍保留微漂')),
              subtitle: _TileSub(t('防烧屏是护屏行为，不是装饰动画：即使关闭全部动效也建议保留。')),
              value: config.keepWhenMotionOff,
              onChanged: config.enabled
                  ? (v) => notifier.setBurnInKeepWhenMotionOff(v)
                  : null,
            ),
            const Divider(height: 1, indent: 16, endIndent: 16),
            SwitchListTile(
              title: _TileTitle(t('反色轮换辅助防残影')),
              subtitle: _TileSub(config.invertRotationEnabled
                  ? t('已开启：每 {0} 分钟反相显示一次').replaceAll('{0}', '${config.invertRotationMinutes}')
                  : t('已关闭：仅靠微漂打散残影')),
              value: config.invertRotationEnabled,
              onChanged: config.enabled
                  ? (v) => save(config.copyWith(invertRotationEnabled: v))
                  : null,
            ),
          ]),

          const SizedBox(height: 20),
          _GroupLabel(t('参数调节')),
          _ParamSlider(
            label: t('静置触发时长'),
            value: t('{0} 秒').replaceAll('{0}', '${config.idleTriggerSeconds}'),
            hint: t('调小更早开始漂（更护屏）；调大只在真正挂机时才漂'),
            value0: config.idleTriggerSeconds.toDouble(),
            min: BurnInGuardConfig.minIdleSeconds.toDouble(),
            max: BurnInGuardConfig.maxIdleSeconds.toDouble(),
            divisions: ((BurnInGuardConfig.maxIdleSeconds -
                        BurnInGuardConfig.minIdleSeconds) ~/
                    30)
                .clamp(1, 200),
            enabled: config.enabled,
            onChanged: (v) => save(
              config.copyWith(idleTriggerSeconds: v.round()),
            ),
          ),
          _ParamSlider(
            label: t('微漂幅度'),
            value: '±${config.driftAmplitudePx.toStringAsFixed(1)} px',
            hint: t('1–3px 肉眼几乎无感；超过 4px 会被看出"画面在动"'),
            value0: config.driftAmplitudePx,
            min: BurnInGuardConfig.minAmplitudePx,
            max: BurnInGuardConfig.maxAmplitudePx,
            divisions: ((BurnInGuardConfig.maxAmplitudePx -
                        BurnInGuardConfig.minAmplitudePx) *
                    2)
                .round()
                .clamp(1, 20),
            enabled: config.enabled,
            onChanged: (v) => save(
              config.copyWith(driftAmplitudePx: double.parse(v.toStringAsFixed(1))),
            ),
          ),
          _ParamSlider(
            label: t('漂移周期'),
            value: t('{0} 秒 / 圈').replaceAll('{0}', '${config.driftPeriodSeconds}'),
            hint: t('45–90 秒最自然；低于 20 秒会像抖动'),
            value0: config.driftPeriodSeconds.toDouble(),
            min: BurnInGuardConfig.minPeriodSeconds.toDouble(),
            max: BurnInGuardConfig.maxPeriodSeconds.toDouble(),
            divisions: (BurnInGuardConfig.maxPeriodSeconds -
                    BurnInGuardConfig.minPeriodSeconds)
                .clamp(1, 200),
            enabled: config.enabled,
            onChanged: (v) => save(
              config.copyWith(driftPeriodSeconds: v.round()),
            ),
          ),
          _ParamSlider(
            label: t('反色轮换间隔'),
            value: t('{0} 分钟').replaceAll('{0}', '${config.invertRotationMinutes}'),
            hint: t('反色时保证文字与控件对比度不低于 4.5:1（WCAG AA）'),
            value0: config.invertRotationMinutes.toDouble(),
            min: 5,
            max: 120,
            divisions: 23,
            enabled: config.enabled && config.invertRotationEnabled,
            onChanged: (v) => save(
              config.copyWith(invertRotationMinutes: v.round()),
            ),
          ),

          const SizedBox(height: 16),
          _GroupLabel(t('生效范围')),
          NoteBullet(t('常驻元素：底部导航图标、迷你播放条、歌词控件、封面卡片基准位')),
          NoteBullet(t('不参与：列表滚动内容、正在输入的文本框、弹窗内容')),
          NoteBullet(t('只改绘制偏移，不改布局：不遮挡内容、不影响点击热区')),
          NoteBullet(t('页面不可见 / 应用退到后台时停止计算（不耗电）')),

          const SizedBox(height: 16),
          _CardGroup(children: [
            ListTile(
              leading: const Icon(Icons.restart_alt_rounded, size: 20),
              title: _TileTitle(t('恢复默认参数')),
              subtitle: _TileSub(t('开启微漂 · 静置 10 分钟 · ±2px · 45 秒/圈 · 反色 30 分钟')),
              onTap: () => save(const BurnInGuardConfig()),
            ),
          ]),
        ],
      ),
    );
  }

  /// 把秒数转成易读文案（60 的整数倍显示"X 分钟"，否则显示"X 秒"）。
  String _idleText(int seconds) {
    if (seconds % 60 == 0) return t('{0} 分钟').replaceAll('{0}', '${seconds ~/ 60}');
    return t('{0} 秒').replaceAll('{0}', '${seconds}');
  }
}

/// 圆角卡片分组（设置页统一的容器外观）。
class _CardGroup extends StatelessWidget {
  const _CardGroup({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
      ),
      clipBehavior: Clip.antiAlias,
      // 透明 Material：ListTile 的水波纹要画在 Material 上，隔着带底色的
      // DecoratedBox 会被遮住（新版 Flutter debug 断言）。
      child: Material(
        type: MaterialType.transparency,
        child: Column(children: children),
      ),
    );
  }
}

class _GroupLabel extends StatelessWidget {
  const _GroupLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 4, bottom: 8),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: scheme.onSurface.withValues(alpha: 0.45),
        ),
      ),
    );
  }
}

class _TileTitle extends StatelessWidget {
  const _TileTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Text(text,
      style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500));
}

class _TileSub extends StatelessWidget {
  const _TileSub(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Text(
      text,
      style: TextStyle(
        fontSize: 11.5,
        height: 1.45,
        color: scheme.onSurface.withValues(alpha: 0.5),
      ),
    );
  }
}

/// 参数滑杆（名称 + 当前值 + 滑杆 + 影响说明，统一一套排版）。
class _ParamSlider extends StatelessWidget {
  const _ParamSlider({
    required this.label,
    required this.value,
    required this.hint,
    required this.value0,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String value;
  final String hint;
  final double value0;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final clamped = value0.clamp(min, max).toDouble();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label,
                    style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w500)),
              ),
              Text(value,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: enabled
                        ? scheme.primary
                        : scheme.onSurface.withValues(alpha: 0.35),
                  )),
            ],
          ),
          Slider(
            value: clamped,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: enabled ? onChanged : null,
          ),
          Text(
            hint,
            style: TextStyle(
              fontSize: 11,
              height: 1.4,
              color: scheme.onSurface.withValues(alpha: 0.42),
            ),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}
