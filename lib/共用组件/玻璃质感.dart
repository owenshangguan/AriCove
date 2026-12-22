// 共用组件：表面质感面板（第二次修正·整改12"质感材质必须落地" / v0.9.5 重做）。
//
// 性能与效果权衡（整改11"模糊层只铺一次共用"）：
//   · 卡片玻璃是"模拟玻璃"：背景层本身就是平滑中性渐变 + 光斑，
//     在平滑背景上做半透明 + 高光描边即可，省掉每卡片一次屏幕采样
//     （每卡一次模糊会让横滑切屏严重掉帧）。
//   · 全 App 真实的 BackdropFilter 只铺两处：光斑层（雾化光晕）与
//     沉浸式歌词层（背景雾化）。其余质感由本组件的纯装饰层完成。
//
// v0.9.5 关键整改（用户反馈"卡片颜色只有一半"）：
//   上一版的「液态玻璃」靠整卡对角渐变做镜面，「纸质」靠整卡对角染色渐变，
//   两者在真机上叠在取色光晕上，看起来就是"卡片一半有色一半没有"。
//   本版：
//     ① 删除这两个材质，新增陶瓷 / 石墨 / 霓虹边（表面全部**单色铺满**）；
//     ② 卡片底色**永远**用同一个颜色（Color.alphaBlend 算出的均匀色），
//        不再有任何覆盖整张卡片的渐变；
//     ③ 「取封面颜色全局染色」改为**左上角一小片光**：RadialGradient 以
//        左上角为圆心，主色在角上最实、向外明度与饱和度一起衰减到透明。
//        这才是用户要的"从左上角开始渐弱"，而不是把颜色铺满卡片。

import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '氛围粒子层.dart';

import '../数据层/数据模型/外观自定义模型.dart' show TextureKind, TextureParams;
import '../状态层/外观状态/外观状态.dart';
import '../状态层/取色状态/取色状态.dart';
import '设计令牌.dart' show AppRadii;
import '毛玻璃控制.dart';
import '桌面适配.dart';

/// 表面质感面板：按当前材质 + 透明度渲染卡片 / 按钮 / 弹窗表面。
class GlassPanel extends ConsumerWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = AppRadii.card,
    this.borderRadius,
    this.padding,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTapAt,
    this.color,
    this.borderColor,
    this.enabledBlur = false,
  });

  final Widget child;
  final double radius;

  /// 自定义圆角（例如"只圆上面两个角"的底部托盘）。null = 四角都按 [radius]。
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// 桌面右键（带光标坐标）：宽屏下用它弹右键菜单，手机端不传。
  final ValueChanged<Offset>? onSecondaryTapAt;
  final Color? color;
  final Color? borderColor;

  /// 是否启用真实背景模糊（仅光斑层/沉浸层等单处调用；卡片一律 false）。
  final bool enabledBlur;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(appearanceStateProvider).settings;
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = ref.watch(accentColorProvider).valueOrNull ?? scheme.primary;
    final kind = appearance.texture;
    final params = appearance.textureParams;

    // 材质决定的基底透明度（卡片透明度再乘一次，见下）。
    final textureAlpha = switch (kind) {
      TextureKind.plain => 1.0,
      TextureKind.frostedGlass => dark ? 0.74 : 0.68,
      // 其余都是"实感材质"，基底基本不透（纹理画在装饰层）。
      TextureKind.leather => dark ? 0.96 : 0.95,
      TextureKind.silk => dark ? 0.94 : 0.92,
      TextureKind.ceramicMatte => dark ? 0.95 : 0.95,
      TextureKind.ceramicGlaze => dark ? 0.96 : 0.96,
    };
    final cardOpacity = appearance.cardOpacity.clamp(0.30, 1.0);
    // 桌面：成熟播放器式实心卡片。不做封面染色、不半透压在底图上——
    // 截图里那种"发蓝的玻璃块"就是这两件事叠出来的，MoeKoe / YesPlayMusic
    // 的卡片都是接近纯色 surface + 1px 描边。
    final desktop = AppLayout.isDesktopPlatform;
    final baseAlpha =
        desktop ? 1.0 : (textureAlpha * cardOpacity).clamp(0.0, 1.0);
    final shape = borderRadius ?? BorderRadius.circular(radius);
    // 卡片底色：用户自选了颜色就用它打底（外观 → 卡片层颜色），
    // 否则跟随主题 surface。材质纹理与左上角取色光都叠在它上面。
    final cardArgb = appearance.cardColorArgb;
    final baseSurface =
        cardArgb == null ? scheme.surface : Color(cardArgb);
    final base = color ??
        (desktop
            ? (dark ? const Color(0xFF17181C) : const Color(0xFFFFFFFF))
            : baseSurface.withValues(alpha: baseAlpha));

    // 整卡一张均匀色（不再做对角渐变）：把主色按参数压进基底。
    //
    // v0.9.8 关键修复：`tintOpacity` 的默认值是 **0.0**（老配置里也是 0），
    // 于是 `tintAlpha = 0` —— 卡片其实一直**完全没有**被封面染色，
    // 这就是用户反复说"动态取色还是没成功"的真正原因（左上角那点光太淡，
    // 在浅色/粉色壁纸上几乎看不出来）。
    // 现在改成：总开关打开就有基础染色（0.10），滑杆在此之上叠加；
    // 关掉开关才真正归零（开关必须真的能关）。
    final sliderTint = (params.tintOpacity * 0.60).clamp(0.0, 0.28);
    final tintAlpha = desktop
        ? 0.0
        : (appearance.useDynamicTintOnCard
            ? (0.14 + sliderTint).clamp(0.0, 0.38)
            : 0.0);
    final surfaceColor = Color.alphaBlend(
      accent.withValues(alpha: tintAlpha),
      base,
    );

    // ── v1.0.5 第二轮：卡片真模糊（BackdropFilter）──
    // 用户要求：不新造容器、不改布局，只把模糊材质做到现有卡片上。
    // 开启时卡片底色降到 0.62（看得见背后被糊的色块），再叠 ≤0.14 的白；
    // 关闭 / 降级 / 手势冻结时完全回到上一版的实心卡片。
    final glassDepth = ref.watch(glassDepthProvider);
    final wantGlass =
        appearance.glassBlurEnabled && glassDepth != GlassDepth.solid;
    final wantBlur =
        appearance.glassBlurEnabled && glassDepth == GlassDepth.blur;
    // 注意：这里**必须保留 alpha**。
    // Color.alphaBlend 返回的是不透明色 —— 上一轮直接拿它当卡片底色，
    // 整块玻璃就等于实心，BackdropFilter 糊了也完全看不见（本轮实测发现）。
    // 正确做法：底色只给 fillAlpha 的透明度，白层单独叠一层（见下面 Stack 第 2 项）。
    final glassFill = wantGlass
        ? surfaceColor.withValues(alpha: GlassBlurController.fillAlpha)
        : surfaceColor;

    // 材质各自的"边"（全部是描边/细纹，绝不覆盖整卡）。
    Color edgeColor() {
      if (borderColor != null) return borderColor!;
      if (AppLayout.isDesktopPlatform) {
        return (dark ? Colors.white : Colors.black)
            .withValues(alpha: dark ? 0.08 : 0.06);
      }
      switch (kind) {
        case TextureKind.ceramicGlaze:
        case TextureKind.ceramicMatte:
          return (dark ? Colors.white : Colors.black)
              .withValues(alpha: dark ? 0.10 : 0.07);
        case TextureKind.leather:
          return (dark ? Colors.white : Colors.black)
              .withValues(alpha: dark ? 0.13 : 0.12);
        case TextureKind.silk:
          return (dark ? Colors.white : Colors.black)
              .withValues(alpha: dark ? 0.11 : 0.08);
        default:
          return dark
              ? Colors.white.withValues(alpha: 0.08)
              : Colors.black.withValues(alpha: 0.06);
      }
    }

    // 卡片内部再挂一层透明 Material：ListTile 等组件把点击水波纹画到最近的
    // Material 上；若中间隔着带底色的 DecoratedBox，水波纹会被挡住（新版
    // Flutter 在 debug 下直接断言报错）。
    final content =
        padding == null ? child : Padding(padding: padding!, child: child);
    Widget surface = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        color: glassFill,
        border: Border.all(color: edgeColor(), width: 1),
      ),
      child: Material(type: MaterialType.transparency, child: content),
    );

    // 真模糊：ClipRRect 裁圆角 → BackdropFilter 糊背后 → 白层/噪点/亮边叠在里面。
    // 外面再套一层 RepaintBoundary：采样与卡内重绘互不牵连（每卡隔离）。
    if (wantGlass) {
      surface = RepaintBoundary(
        child: ClipRRect(
          borderRadius: shape,
          clipBehavior: Clip.antiAlias,
          child: BackdropFilter(
            // 非模糊档（手势冻结 / 掉帧降档）用 0.01 而不是 0：
            // ImageFilter.blur 不接受 0，保留最小采样层，结构完全一致。
            filter: ImageFilter.blur(
              sigmaX: wantBlur ? GlassBlurController.sigma : 0.01,
              sigmaY: wantBlur ? GlassBlurController.sigma : 0.01,
            ),
            child: Stack(
              fit: StackFit.passthrough,
              children: [
                // 玻璃下的粒子雾化替身（见 氛围粒子层.dart 头注释）：
                // 粒子画在所有页面之上，BackdropFilter 采样不到它们，
                // 所以卡内自己重画一份“糊开的粒子”。必须压在底色之下，
                // 让 fillAlpha=0.62 的底色像真玻璃一样盖在光斑上面。
                // 雾斑不再画在这一层：卡片圆角裁切会把 18px 羽化带切掉，
                // 而且这里只有 wantBlur 档才存在。登记器改挂在卡片最外层。
                surface,
                // 玻璃的"雾"：单独一层半透明白，不能和底色 alphaBlend 到一起，
                // 否则整块变实心、背后内容一点都透不出来。
                Positioned.fill(
                  child: IgnorePointer(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(
                          alpha: dark
                              ? GlassBlurController.whiteAlphaDark
                              : GlassBlurController.whiteAlphaLight,
                        ),
                      ),
                    ),
                  ),
                ),
                // 细噪点（固定 seed 的缓存图，每帧只 drawImage）。
                Positioned.fill(
                  child: IgnorePointer(
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: GlassNoisePainter(
                          opacity: GlassBlurController.noiseOpacity,
                          light: !dark,
                        ),
                      ),
                    ),
                  ),
                ),
                // 1px 顶部亮边高光。
                Positioned(
                  top: 0,
                  left: 12,
                  right: 12,
                  height: 1,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: dark ? 0.20 : 0.50),
                          Colors.white.withValues(alpha: 0.06),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (wantGlass) {
      // 柔和投影（1px 亮边在上、投影在下）：玻璃卡需要一点分离度，
      // 否则同色背景上完全看不出边界。
      surface = DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: shape,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.34 : 0.16),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: surface,
      );
    }

    // 材质装饰层：毛玻璃雾丝 / 皮革荔枝纹 / 丝绸光带 / 陶瓷哑光噪点 /
    // 亮光釉釉边。全部画在 IgnorePointer 的装饰层里，不响应触摸、不占卡片语义。
    if (TextureArtPainter.handles(kind)) {
      surface = Stack(
        fit: StackFit.passthrough,
        children: [
          surface,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: shape,
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: TextureArtPainter(
                      kind: kind,
                      params: params,
                      dark: dark,
                      accent: accent,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    // 封面染色：左上角一小片光（明度/饱和度向外衰减到透明）。
    if (appearance.useDynamicTintOnCard && appearance.tintCornerStrength > 0) {
      final strength =
          (0.42 * appearance.tintCornerStrength).clamp(0.04, 0.46).toDouble();
      surface = Stack(
        fit: StackFit.passthrough,
        children: [
          surface,
          Positioned.fill(
            child: IgnorePointer(
              child: ClipRRect(
                borderRadius: shape,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    // 用户要求（v0.16.5）：从**左上角 → 右下角**方向染色，
                    // 最多只覆盖卡片面积的 50%（沿对角线的中点正好把正方形
                    // 分成两半），左上最深、向中点逐渐变浅，之后完全透明。
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        accent.withValues(alpha: strength),
                        accent.withValues(alpha: strength * 0.42),
                        accent.withValues(alpha: 0),
                      ],
                      stops: const [0.0, 0.30, 0.50],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    // 真实模糊仅在显式允许时启用（enabledBlur，见类注释）。
    // 桌面端一律不做 BackdropFilter：实测 release 桌面首页切屏时
    // avgRaster=104ms（36 帧样本），每张玻璃卡一次 BackdropFilter 叠加
    // 是主要开销；桌面改用半透明底色即可，视觉差异很小、帧率差别很大。
    if (enabledBlur &&
        !wantGlass &&
        kind != TextureKind.plain &&
        !AppLayout.isDesktopPlatform) {
      surface = ClipRRect(
        borderRadius: shape,
        child: BackdropFilter(
          filter: ImageFilter.blur(
            sigmaX: params.blurSigma.clamp(2.0, 30.0),
            sigmaY: params.blurSigma.clamp(2.0, 30.0),
          ),
          child: surface,
        ),
      );
    }

    // 桌面：卡片内容单独成层——列表滚动时只平移这一层缓存，
    // 卡里的文字/纹理不用每帧重画。
    final cardBody = AppLayout.isDesktopPlatform || wantGlass
        ? RepaintBoundary(child: surface)
        : surface;
    final panel = Material(
      color: Colors.transparent,
      borderRadius: shape,
      child: InkWell(
        onTap: onTap,
        onLongPress: onLongPress,
        onSecondaryTapDown: onSecondaryTapAt == null
            ? null
            : (details) => onSecondaryTapAt!(details.globalPosition),
        borderRadius: shape,
        child: cardBody,
      ),
    );
    // 桌面：鼠标悬停提亮（"这里能点"的反馈）+ 可点击光标；手机端原样返回。
    return HoverRegion(
      enabled: onTap != null || onLongPress != null || onSecondaryTapAt != null,
      radius: radius,
      // 卡片矩形登记器：**任何画质档都挂**（blur / translucent / solid）。
      // 粒子层靠它判断"这一点是不是在卡片上"，缺了它粒子就只会在卡上画成
      // 清晰小点，或者（旧版）在卡附近被淡成 0。
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          panel,
          const Positioned.fill(
            child: IgnorePointer(child: GlassFogBackdrop()),
          ),
        ],
      ),
    );
  }
}

/// 材质装饰画笔（v0.9.7 收敛为 6 种材质后保留的 5 种装饰）。
///
/// 效果全部是"低透明度的线 / 点 / 窄光带"装饰，保持本文件的老规矩
/// （表面单色铺满，绝不整卡铺渐变），叠加在取色光晕上不会出现
/// "半张卡有色"的老问题：
///
/// | 材质 | 画什么 | 受哪个参数影响 |
/// |---|---|---|
/// | 皮革 | 荔枝纹点环 + 3 团低频明暗 | 颗粒强度 |
/// | 丝绸 | 3 条柔和高光带 + 细经纬纹 | 高光 / 纹理走向 |
/// | 陶瓷哑光 | 细噪点 | 颗粒强度 |
/// | 亮光釉 | 内圈釉边 + 一条窄高光带 | 高光 / 纹理走向 |
/// | 毛玻璃 | 沿走向的细雾丝纹 | 颗粒强度 / 纹理走向 |
///
/// 伪随机用固定种子哈希（同一索引永远同一值）：重绘稳定、不闪烁、无随机数。
class TextureArtPainter extends CustomPainter {
  const TextureArtPainter({
    required this.kind,
    required this.params,
    required this.dark,
    required this.accent,
  });

  final TextureKind kind;
  final TextureParams params;
  final bool dark;
  final Color accent;

  /// 哪些材质需要这层装饰（纯色不需要）。
  static bool handles(TextureKind kind) => switch (kind) {
        TextureKind.leather ||
        TextureKind.silk ||
        TextureKind.ceramicMatte ||
        TextureKind.ceramicGlaze ||
        TextureKind.frostedGlass =>
          true,
        _ => false,
      };

  /// 确定性伪随机（0–1）。
  static double _rnd(int i) {
    final x = math.sin(i * 127.1 + 311.7) * 43758.5453;
    return x - x.floor();
  }

  // ── 纹理栅格缓存（第 9 轮性能修复）──
  // 之前这张纹理是**逐帧实时画**的：皮革/哑光按 7px 网格逐点 drawCircle，
  // 一张 1000×600 的卡片一帧就是两三万次绘制，设置页 5 大张卡叠起来十万级。
  // 实测（真机 1700×1050、真实滚轮滚动）单帧 raster 平均 89–93ms、p90 ≈ 97ms，
  // 2 秒只出 12–28 帧 ≈ 6–14fps，就是"滚一下卡一下"。
  // 纹理本身是静态的，改成"按尺寸/材质录一次 Picture → toImageSync 缓存 →
  // 每帧只 drawImage 一次"，视觉完全不变，绘制量降三个数量级。
  static final Map<String, ui.Image> _textureCache = <String, ui.Image>{};
  static const int _textureCacheLimit = 10;

  /// 排查开关：存在 E:\sdcard\aricove_notexture 时整层纹理不画（A/B 实测用）。
  static final bool _textureOff = Platform.isWindows &&
      File(r'E:\sdcard\aricove_notexture').existsSync();

  @override
  void paint(Canvas canvas, Size size) {
    if (_textureOff || size.width < 1 || size.height < 1) return;
    final key = '${kind.index}|${size.width.round()}x${size.height.round()}|'
        '${dark ? 1 : 0}|${(accent.a * 255).round()},'
        '${(accent.r * 255).round()},${(accent.g * 255).round()},'
        '${(accent.b * 255).round()}|${params.grainDirection}|'
        '${params.grainIntensity}|${params.specularOpacity}';
    final cached = _textureCache[key];
    if (cached != null) {
      canvas.drawImage(cached, Offset.zero, Paint());
      return;
    }
    ui.Image? image;
    final recorder = ui.PictureRecorder();
    _paintTexture(Canvas(recorder), size);
    final picture = recorder.endRecording();
    try {
      image = picture.toImageSync(
          size.width.ceil().clamp(1, 4096), size.height.ceil().clamp(1, 4096));
    } catch (_) {
      image = null;
    }
    picture.dispose();
    if (image == null) {
      // 极端情况下（尺寸过大等）退回实时绘制，不影响正确性。
      _paintTexture(canvas, size);
      return;
    }
    if (_textureCache.length >= _textureCacheLimit) {
      final oldest = _textureCache.keys.first;
      _textureCache.remove(oldest)?.dispose();
    }
    _textureCache[key] = image;
    canvas.drawImage(image, Offset.zero, Paint());
  }

  void _paintTexture(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final diag = math.sqrt(w * w + h * h);
    final angle = params.grainDirectionRad;
    final grain = params.grainIntensity.clamp(0.0, 1.0);
    final spec = params.specularOpacity.clamp(0.0, 1.0);
    const light = Colors.white;
    const shadow = Colors.black;

    // ── A 组：跟"纹理走向"一起旋转的纹理（丝纹 / 光带）──
    // 把画布转到卡片中心并按走向角旋转；旋转坐标系里画对角线长度的
    // 正方形区域即可保证任何角度下都铺满整卡。
    canvas.save();
    canvas.translate(w / 2, h / 2);
    canvas.rotate(angle);
    final rw = diag;
    final rh = diag;
    switch (kind) {
      case TextureKind.silk:
        // 三条柔和高光带：沿走向的宽渐变带（高光参数控制浓度）。
        for (var i = 0; i < 3; i++) {
          final k = (i - 1) * rh * 0.34 + (_rnd(i * 13) - 0.5) * 40;
          final bandH = rh * (0.16 + _rnd(i * 13 + 1) * 0.14);
          final rect =
              Rect.fromCenter(center: Offset(0, k), width: rw, height: bandH);
          canvas.drawRect(
            rect,
            Paint()
              ..shader = LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  light.withValues(alpha: 0),
                  light.withValues(alpha: spec * 0.17),
                  light.withValues(alpha: 0),
                ],
              ).createShader(rect),
          );
        }
        // 细经纬纹：与高光带垂直的极细线，低透明度，模拟织物经线。
        final warp = Paint()
          ..strokeWidth = 0.4
          ..color = (dark ? light : shadow).withValues(alpha: 0.03);
        for (double k = -rw / 2; k < rw / 2; k += 4) {
          canvas.drawLine(Offset(k, -rh / 2), Offset(k, rh / 2), warp);
        }
      case TextureKind.ceramicGlaze:
        // 亮光釉：一条窄高光带斜挂在中上方（比丝绸窄、更亮，像釉面反光）。
        final rect = Rect.fromCenter(
          center: Offset(0, -rh * 0.16),
          width: rw,
          height: rh * 0.14,
        );
        canvas.drawRect(
          rect,
          Paint()
            ..shader = LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                light.withValues(alpha: 0),
                light.withValues(alpha: 0.06 + spec * 0.26),
                light.withValues(alpha: 0),
              ],
            ).createShader(rect),
        );
      case TextureKind.frostedGlass:
        // v0.16.6：毛玻璃的横向丝纹用户嫌弃像"扫描线"，换成
        // 细密噪点（陶瓷哑光同款颗粒，密度更密、透明度更低）。
        // 噪点沿随机偏移铺，避免规则网格感。
        final grainDot = Paint()
          ..color = (dark ? light : shadow)
              .withValues(alpha: 0.022 + grain * 0.04);
        final step = 4.0;
        for (var y = 2.0; y < rh / 2; y += step) {
          final jitter = _rnd(y.toInt()) * step;
          for (var x = -rw / 2; x < rw / 2; x += step) {
            if (_rnd((x + y).toInt() * 7) > 0.55) continue;
            canvas.drawCircle(Offset(x + jitter, y), 0.7, grainDot);
            canvas.drawCircle(Offset(-x - jitter, -y), 0.7, grainDot);
          }
        }
      default:
        break;
    }
    canvas.restore();

    // ── B 组：不随走向旋转的纹理（皮革颗粒 / 哑光噪点 / 釉边）──
    switch (kind) {
      case TextureKind.leather:
        // 荔枝纹：暗点 + 外圈亮环（皮革毛孔的明暗双影）+ 3 团低频明暗。
        final pit = Paint()
          ..color = shadow.withValues(alpha: dark ? 0.05 : 0.04 + grain * 0.02);
        final rim = Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.6
          ..color = light.withValues(alpha: dark ? 0.04 : 0.05);
        for (var y = 4.0; y < h; y += 7) {
          final off = ((y ~/ 7).isEven) ? 0.0 : 3.5;
          for (var x = 4.0 + off; x < w; x += 7) {
            canvas.drawCircle(Offset(x, y), 1.0, pit);
            canvas.drawCircle(Offset(x, y), 1.8, rim);
          }
        }
        final patch = Paint();
        for (var i = 0; i < 3; i++) {
          final rect = Rect.fromCenter(
            center: Offset(_rnd(i * 19) * w, _rnd(i * 19 + 1) * h),
            width: w * 0.7,
            height: h * 1.1,
          );
          patch.shader = RadialGradient(colors: [
            shadow.withValues(alpha: 0.035),
            shadow.withValues(alpha: 0),
          ]).createShader(rect);
          canvas.drawRect(rect, patch);
        }
      case TextureKind.ceramicMatte:
        // 陶瓷哑光：细噪点（同磨砂但更淡、更密）。
        final dot = Paint()
          ..color = (dark ? light : shadow)
              .withValues(alpha: 0.028 + grain * 0.035);
        for (var y = 3.0; y < h; y += 5) {
          final off = ((y ~/ 5).isEven) ? 0.0 : 2.5;
          for (var x = 3.0 + off; x < w; x += 5) {
            canvas.drawCircle(Offset(x, y), 0.55, dot);
          }
        }
      case TextureKind.ceramicGlaze:
        // 亮光釉：内圈一圈亮釉边（specular 控制浓度）。
        final edge = RRect.fromRectAndRadius(
          Rect.fromLTWH(1.5, 1.5, w - 3, h - 3),
          const Radius.circular(18),
        );
        canvas.drawRRect(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6
            ..color = light.withValues(
                alpha: (dark ? 0.08 : 0.32) + spec * (dark ? 0.22 : 0.35)),
        );
      default:
        break;
    }
  }

  @override
  bool shouldRepaint(covariant TextureArtPainter oldDelegate) =>
      oldDelegate.kind != kind ||
      oldDelegate.dark != dark ||
      oldDelegate.accent != accent ||
      oldDelegate.params.grainDirection != params.grainDirection ||
      oldDelegate.params.grainIntensity != params.grainIntensity ||
      oldDelegate.params.specularOpacity != params.specularOpacity;
}

/// 卡片玻璃的细噪点（固定 seed 20261219 + 缓存图，每帧只 drawImage）。
/// 直接逐帧画随机点在大卡上会成万次 drawRect，滚动时明显拖帧；
/// 噪点是静态的，录一次 toImageSync 缓存即可。
class GlassNoisePainter extends CustomPainter {
  const GlassNoisePainter({required this.opacity, required this.light});

  final double opacity;
  final bool light;

  static final Map<String, ui.Image> _cache = <String, ui.Image>{};
  static const int _limit = 8;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width < 1 || size.height < 1) return;
    final key = '${size.width.round()}x${size.height.round()}|'
        '${light ? 1 : 0}|$opacity';
    final cached = _cache[key];
    if (cached != null) {
      canvas.drawImage(cached, Offset.zero, Paint());
      return;
    }
    final recorder = ui.PictureRecorder();
    _paintNoise(Canvas(recorder), size);
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = picture.toImageSync(size.width.ceil().clamp(1, 4096),
          size.height.ceil().clamp(1, 4096));
    } catch (_) {
      image = null;
    }
    picture.dispose();
    if (image == null) {
      _paintNoise(canvas, size);
      return;
    }
    if (_cache.length >= _limit) {
      final oldest = _cache.keys.first;
      _cache.remove(oldest)?.dispose();
    }
    _cache[key] = image;
    canvas.drawImage(image, Offset.zero, Paint());
  }

  void _paintNoise(Canvas canvas, Size size) {
    final rnd = math.Random(20261219);
    final paint = Paint()
      ..color = (light ? Colors.black : Colors.white)
          .withValues(alpha: opacity);
    final count =
        (size.width * size.height / 700).round().clamp(24, 1600);
    for (var i = 0; i < count; i++) {
      final dx = rnd.nextDouble() * size.width;
      final dy = rnd.nextDouble() * size.height;
      canvas.drawRect(Rect.fromLTWH(dx, dy, 1, 1), paint);
    }
  }

  @override
  bool shouldRepaint(covariant GlassNoisePainter old) =>
      old.opacity != opacity || old.light != light;
}
