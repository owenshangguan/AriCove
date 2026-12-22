// 功能模块/悬浮歌词：设置页（v0.9.6：系统级悬浮窗权限 + 自选文字颜色）。
//
// 本批整改：
//   · Manifest 补了 SYSTEM_ALERT_WINDOW，系统"悬浮窗"列表里终于能看到本应用；
//   · 打开开关时自动请求悬浮窗权限（跳系统页），返回后自动刷新授权状态；
//   · 文字颜色从"6 个固定色"改成色条 + 饱和度/明度滑杆（保留快捷色）。

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../共用组件/说明段落.dart';
import '../../共用组件/页面空壳.dart';
import '../../数据层/数据模型/悬浮歌词模型.dart';
import '../../数据层/取数仓库/系统权限.dart';
import '../../状态层/悬浮歌词状态/悬浮歌词状态.dart';
import '../../核心层/多语言/多语言服务.dart';

class FloatingLyricsPageStub extends ConsumerStatefulWidget {
  const FloatingLyricsPageStub({super.key});

  @override
  ConsumerState<FloatingLyricsPageStub> createState() =>
      _FloatingLyricsPageStubState();
}

class _FloatingLyricsPageStubState
    extends ConsumerState<FloatingLyricsPageStub> {
  /// 系统悬浮窗权限（null = 正在查询）。
  bool? _canDraw;

  @override
  void initState() {
    super.initState();
    _refreshPermission();
  }

  Future<void> _refreshPermission() async {
    final value = await SystemCapability.canDrawOverlay();
    if (mounted) setState(() => _canDraw = value);
  }

  Future<void> _askPermission() async {
    await SystemCapability.openOverlaySettings();
    if (!mounted) return;
    // 用户从系统页返回后再查一次（授权/拒绝都如实反映）。
    await _refreshPermission();
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(floatingLyricsProvider);
    final notifier = ref.read(floatingLyricsProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final capability = currentFloatingCapability;

    void save(FloatingLyricsConfig next) => notifier.update(next);

    return PageShell(
      title: t('悬浮歌词'),
      showBackButton: true,
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          NoteBlock(
            title: Platform.isAndroid && _canDraw == true
                ? t('当前形态：桌面悬浮窗（切到别的应用也能看到）')
                : t('当前形态：应用内浮层'),
            icon: Icons.picture_in_picture_alt_outlined,
            text: Platform.isAndroid
                ? (_canDraw == true
                    ? t('已获得"显示在其他应用上层"权限：播放时歌词会浮在桌面上，可直接拖动摆放，轻点回到 AriCove。手机上只保留这一个窗——应用内不会再多画一份。')
                    : t('还没有悬浮窗权限，现在只在应用内可见（这就是那份应用内浮层）。点下面的「授予悬浮窗权限」→ 在系统列表里找到 AriCove → 打开开关；授权后应用内那份会自动收起，只留桌面这一个。'))
                : capability.noteForUi,
          ),
          const SizedBox(height: 12),

          // 权限卡（仅 Android）：系统里终于搜得到本应用了。
          if (Platform.isAndroid) ...[
            _Card(
              child: ListTile(
                leading: Icon(
                  _canDraw == true
                      ? Icons.check_circle_rounded
                      : Icons.error_outline_rounded,
                  size: 20,
                  color: _canDraw == true ? scheme.primary : Colors.orange,
                ),
                title: Text(t('系统悬浮窗权限'),
                    style: TextStyle(fontSize: 13.5)),
                subtitle: Text(
                  _canDraw == true
                      ? t('已授权：可以在其他应用之上显示歌词')
                      : (_canDraw == null ? t('正在查询…') : t('未授权：点这里去系统页开启')),
                  style: TextStyle(
                      fontSize: 11.5,
                      color: _canDraw == true
                          ? scheme.primary.withValues(alpha: 0.85)
                          : scheme.onSurface.withValues(alpha: 0.55)),
                ),
                trailing: _canDraw == true
                    ? TextButton(
                        onPressed: _refreshPermission,
                        child: Text(t('刷新'), style: TextStyle(fontSize: 12)),
                      )
                    : FilledButton.tonal(
                        onPressed: _askPermission,
                        child: Text(t('去授权'), style: TextStyle(fontSize: 12)),
                      ),
              ),
            ),
            const SizedBox(height: 12),
          ],

          _Card(
            child: SwitchListTile(
              title: Text(t('启用悬浮歌词'),
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w500)),
              subtitle: Text(
                config.enabled ? t('已开启：播放时显示当前歌词') : t('已关闭'),
                style: TextStyle(
                    fontSize: 11.5, color: scheme.onSurface.withValues(alpha: 0.5)),
              ),
              value: config.enabled,
              onChanged: (v) async {
                if (v && Platform.isAndroid && _canDraw != true) {
                  // 开开关即自动申请权限：用户不必先自己找系统设置。
                  await _askPermission();
                }
                save(config.copyWith(enabled: v));
              },
            ),
          ),
          const SizedBox(height: 12),

          _SliderCard(
            label: t('字号'),
            value: config.fontSize.toStringAsFixed(0),
            value0: config.fontSize,
            min: 12,
            max: 32,
            divisions: 20,
            enabled: config.enabled,
            onChanged: (v) => save(config.copyWith(fontSize: v)),
          ),
          _SliderCard(
            label: t('不透明度'),
            value: '${(config.opacity * 100).toStringAsFixed(0)}%',
            value0: config.opacity,
            min: 0.3,
            max: 1.0,
            divisions: 14,
            enabled: config.enabled,
            onChanged: (v) => save(config.copyWith(opacity: v)),
          ),
          // 调不透明度/字号/颜色时的实时预览（v0.11.0 用户要求"给一个预览窗口"）。
          _LyricPreview(config: config),
          // 显示行数：1–4 行，用户自己定（有人喜欢单行干净，有人要双行看下句）。
          _Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(t('显示行数'),
                      style: TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500)),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final n in const [1, 2, 3, 4]) ...[
                        Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: config.enabled
                                ? () => save(config.copyWith(lineCount: n))
                                : null,
                            child: Container(
                              height: 34,
                              alignment: Alignment.center,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: BoxDecoration(
                                color: config.lineCount == n
                                    ? scheme.primary.withValues(alpha: 0.16)
                                    : scheme.onSurface.withValues(alpha: 0.05),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: config.lineCount == n
                                      ? scheme.primary.withValues(alpha: 0.45)
                                      : scheme.onSurface.withValues(alpha: 0.08),
                                ),
                              ),
                              child: Text(t('{0} 行').replaceAll('{0}', '${n}'),
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: config.lineCount == n
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: config.lineCount == n
                                        ? scheme.primary
                                        : scheme.onSurface
                                            .withValues(alpha: 0.6),
                                  )),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 4),
                  SwitchListTile.adaptive(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(t('下划线'),
                        style: TextStyle(fontSize: 13)),
                    subtitle: Text(
                      t('给歌词加下划线（部分人觉得更有"歌词"的感觉）'),
                      style: TextStyle(
                          fontSize: 11,
                          color: scheme.onSurface.withValues(alpha: 0.5)),
                    ),
                    value: config.underline,
                    onChanged: config.enabled
                        ? (v) => save(config.copyWith(underline: v))
                        : null,
                  ),
                ],
              ),
            ),
          ),
          _SliderCard(
            label: t('最大宽度'),
            value: '${(config.maxWidthRatio * 100).toStringAsFixed(0)}%',
            value0: config.maxWidthRatio,
            min: 0.4,
            max: 1.0,
            divisions: 12,
            enabled: config.enabled,
            onChanged: (v) => save(config.copyWith(maxWidthRatio: v)),
          ),
          // 位置：桌面悬浮窗可直接拖，这里给滑块是给"想精确摆位"和"没授权时"兜底。
          _SliderCard(
            label: t('水平位置'),
            value: '${(config.positionX * 100).toStringAsFixed(0)}%',
            value0: config.positionX,
            min: 0,
            max: 1,
            divisions: 20,
            enabled: config.enabled,
            onChanged: (v) => save(config.copyWith(positionX: v)),
          ),
          _SliderCard(
            label: t('垂直位置'),
            value: '${(config.positionY * 100).toStringAsFixed(0)}%',
            value0: config.positionY,
            min: 0,
            max: 1,
            divisions: 20,
            enabled: config.enabled,
            onChanged: (v) => save(config.copyWith(positionY: v)),
          ),

          // 颜色：色条 + 饱和度/明度，想什么颜色就是什么颜色。
          _Card(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(t('文字颜色'),
                            style: TextStyle(
                                fontSize: 13, fontWeight: FontWeight.w500)),
                      ),
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: Color(config.textColor),
                          shape: BoxShape.circle,
                          border: Border.all(
                              color: scheme.onSurface.withValues(alpha: 0.2)),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  _HueBar(
                    color: Color(config.textColor),
                    enabled: config.enabled,
                    onPicked: (c) =>
                        save(config.copyWith(textColor: c.toARGB32())),
                  ),
                  const SizedBox(height: 4),
                  _ToneSliders(
                    color: Color(config.textColor),
                    enabled: config.enabled,
                    onChanged: (c) =>
                        save(config.copyWith(textColor: c.toARGB32())),
                  ),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final color in const [
                        0xFFFFFFFF,
                        0xFF1B1B1F,
                        0xFFFFD86B,
                        0xFF8AE0FF,
                        0xFFFFA8C8,
                        0xFFB9FF9E,
                      ])
                        GestureDetector(
                          onTap: config.enabled
                              ? () => save(config.copyWith(textColor: color))
                              : null,
                          child: Container(
                            width: 26,
                            height: 26,
                            decoration: BoxDecoration(
                              color: Color(color),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: config.textColor == color
                                    ? scheme.primary
                                    : scheme.onSurface.withValues(alpha: 0.15),
                                width: config.textColor == color ? 3 : 1,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          _Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: Text(t('同时显示下一句'),
                      style: TextStyle(fontSize: 13.5)),
                  value: config.showNextLine,
                  onChanged: config.enabled
                      ? (v) => save(config.copyWith(showNextLine: v))
                      : null,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                SwitchListTile(
                  title: Text(t('锁定位置'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(t('锁定后拖动无效，防误碰'),
                      style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurface.withValues(alpha: 0.5))),
                  value: config.locked,
                  onChanged: config.enabled
                      ? (v) => save(config.copyWith(locked: v))
                      : null,
                ),
                const Divider(height: 1, indent: 16, endIndent: 16),
                SwitchListTile(
                  title: Text(t('点击穿透'),
                      style: TextStyle(fontSize: 13.5)),
                  subtitle: Text(t('触摸穿过歌词层，不打断下方操作（穿透时无法拖动）'),
                      style: TextStyle(
                          fontSize: 11.5,
                          color: scheme.onSurface.withValues(alpha: 0.5))),
                  value: config.clickThrough,
                  onChanged: config.enabled
                      ? (v) => save(config.copyWith(clickThrough: v))
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            t('提示：播放带时间轴歌词的歌时，歌词会浮在界面上方；授权后切到桌面/其他应用也能看到，轻点歌词回到 AriCove。'),
            style: TextStyle(
                fontSize: 11,
                height: 1.5,
                color: scheme.onSurface.withValues(alpha: 0.42)),
          ),
        ],
      ),
    );
  }
}

/// 悬浮歌词预览窗（v0.11.0）：字号 / 不透明度 / 颜色 / 行数 / 下划线 一眼看到。
class _LyricPreview extends StatelessWidget {
  const _LyricPreview({required this.config});

  final FloatingLyricsConfig config;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textColor = Color(config.textColor);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 4),
          child: Row(
            children: [
              Icon(Icons.visibility_outlined,
                  size: 12, color: scheme.onSurface.withValues(alpha: 0.45)),
              const SizedBox(width: 5),
              Text(
                t('预览 · {0} 号字 / {1}% 不透明度').replaceAll('{0}', '${config.fontSize.round()}').replaceAll('{1}', '${(config.opacity * 100).round()}'),
                style: TextStyle(
                    fontSize: 10, color: scheme.onSurface.withValues(alpha: 0.45)),
              ),
            ],
          ),
        ),
        Container(
          height: 108,
          margin: const EdgeInsets.only(bottom: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: scheme.onSurface.withValues(alpha: 0.08)),
            image: const DecorationImage(
              image: AssetImage('assets/backgrounds/builtin_vertical.jpg'),
              fit: BoxFit.cover,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Center(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.28 * config.opacity),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    t('示例歌词 · 正在播放这一句'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: config.fontSize,
                      height: 1.3,
                      fontWeight: FontWeight.w600,
                      color: textColor.withValues(alpha: config.opacity),
                      decoration: config.underline
                          ? TextDecoration.underline
                          : TextDecoration.none,
                      decorationColor: textColor.withValues(alpha: config.opacity),
                      shadows: const [
                        Shadow(blurRadius: 6, color: Color(0x66000000)),
                      ],
                    ),
                  ),
                  if (config.lineCount > 1) ...[
                    const SizedBox(height: 2),
                    Text(
                      t('（下一句会显示在这里）'),
                      style: TextStyle(
                        fontSize: config.fontSize * 0.78,
                        color: textColor.withValues(alpha: config.opacity * 0.62),
                      ),
                    ),
                  ],
                  if (config.lineCount > 2) ...[
                    const SizedBox(height: 2),
                    Text(
                      t('（再下一句）'),
                      style: TextStyle(
                        fontSize: config.fontSize * 0.7,
                        color: textColor.withValues(alpha: config.opacity * 0.45),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 色相条：横向滑动或点击直接选色相。
class _HueBar extends StatelessWidget {
  const _HueBar({
    required this.color,
    required this.onPicked,
    this.enabled = true,
  });

  final Color color;
  final ValueChanged<Color> onPicked;
  final bool enabled;

  void _pick(double ratio) {
    if (!enabled) return;
    final hue = (ratio.clamp(0.0, 1.0) * 360) % 360;
    // 关键修复（v0.16.5）：原来用"当前颜色的饱和度/亮度"再套新色相，
    // 起点若是白色/灰色，选到红色也仍是浅灰——用户看到"色条落在红色，
    // 字体却是别的颜色"。这里固定与色条渐变完全相同的 S/L，
    // 保证"指到哪儿 = 选到什么颜色"；更艳/更亮由下面的饱和度/明度滑杆微调。
    onPicked(HSLColor.fromAHSL(1, hue, 0.85, 0.58).toColor());
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final hsl = HSLColor.fromColor(color);
        return GestureDetector(
          onTapDown: (d) => _pick(d.localPosition.dx / width),
          onHorizontalDragUpdate: (d) => _pick(d.localPosition.dx / width),
          child: SizedBox(
            height: 26,
            child: Stack(
              alignment: Alignment.centerLeft,
              children: [
                Container(
                  height: 18,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(9),
                    gradient: LinearGradient(colors: [
                      // 每 30° 取一档，与 [_pick] 的 S/L 完全一致，指到哪儿就是哪儿。
                      for (var i = 0; i <= 12; i++)
                        HSLColor.fromAHSL(1, (i * 30.0) % 360, 0.85, 0.58)
                            .toColor(),
                    ]),
                  ),
                ),
                Positioned(
                  left: (hsl.hue / 360 * width - 8).clamp(0.0, width - 16),
                  child: Container(
                    width: 16,
                    height: 24,
                    decoration: BoxDecoration(
                      color: color,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: Colors.white, width: 2),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.25),
                          blurRadius: 4,
                        ),
                      ],
                    ),
                  ),
                ),
                if (!enabled)
                  Container(
                    height: 18,
                    decoration: BoxDecoration(
                      color: scheme.surface.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// 饱和度 / 明度微调（色条定色相，这里定"多艳、多亮"）。
class _ToneSliders extends StatelessWidget {
  const _ToneSliders({
    required this.color,
    required this.onChanged,
    this.enabled = true,
  });

  final Color color;
  final ValueChanged<Color> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final hsl = HSLColor.fromColor(color);
    return Column(
      children: [
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(t('饱和'),
                  style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.5))),
            ),
            Expanded(
              child: Slider(
                value: hsl.saturation.clamp(0.0, 1.0),
                min: 0,
                max: 1,
                onChanged: enabled
                    ? (v) => onChanged(hsl.withSaturation(v).toColor())
                    : null,
              ),
            ),
          ],
        ),
        Row(
          children: [
            SizedBox(
              width: 44,
              child: Text(t('明度'),
                  style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context)
                          .colorScheme
                          .onSurface
                          .withValues(alpha: 0.5))),
            ),
            Expanded(
              child: Slider(
                value: hsl.lightness.clamp(0.15, 0.98),
                min: 0.15,
                max: 0.98,
                onChanged: enabled
                    ? (v) => onChanged(hsl.withLightness(v).toColor())
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: scheme.onSurface.withValues(alpha: 0.035),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.onSurface.withValues(alpha: 0.05)),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

class _SliderCard extends StatelessWidget {
  const _SliderCard({
    required this.label,
    required this.value,
    required this.value0,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final String value;
  final double value0;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return _Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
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
                            : scheme.onSurface.withValues(alpha: 0.35))),
              ],
            ),
            Slider(
              value: value0.clamp(min, max).toDouble(),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: enabled ? onChanged : null,
            ),
          ],
        ),
      ),
    );
  }
}
