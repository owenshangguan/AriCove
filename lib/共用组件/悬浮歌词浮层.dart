// 共用组件：悬浮歌词（v0.11.0 合并为"只有一个窗"）。
//
// 第十一批用户反馈原文：
//   "为什么出来了两个悬浮窗，一个是原来应用内的那个带下划线的，另外一个是全局的……
//    有些选项调整的时候就直接默认调成局内那个悬浮歌词了，局外那个悬浮歌词大部分功能都调不了"
//
// 根因有两条：
//   ① 应用内浮层与系统悬浮窗**同时**渲染 → 桌面上一条、应用内又一条，看着像两份；
//   ② 推给系统窗的去重键只看"歌词文本"——改字号/透明度/行数/下划线/位置时文本没变，
//      于是**一次都不推**，用户看到的就是"外面那个怎么调都不动"。
//
// 现在：有悬浮窗权限时只保留系统那一个（应用内不再画第二个）；没有权限时才在应用内
// 画一个"同一份配置"的替代层，并在设置页说明当前是哪种形态。

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../数据层/数据模型/悬浮歌词模型.dart';
import '../数据层/取数仓库/系统权限.dart';
import '../状态层/悬浮歌词状态/悬浮歌词状态.dart';
import '../状态层/播放器状态/播放器状态.dart';
import '../状态层/歌词状态/歌词状态.dart';
import '../核心层/多语言/多语言服务.dart';

/// 一行带时间轴的歌词。
class _TimedLine {
  const _TimedLine(this.at, this.text);
  final Duration at;
  final String text;
}

class FloatingLyricsOverlay extends ConsumerStatefulWidget {
  const FloatingLyricsOverlay({super.key});

  @override
  ConsumerState<FloatingLyricsOverlay> createState() =>
      _FloatingLyricsOverlayState();
}

class _FloatingLyricsOverlayState extends ConsumerState<FloatingLyricsOverlay> {
  /// 上次推给系统悬浮窗的"完整配置签名"（不是只有文本）。
  String? _pushedSignature;

  /// 上次的外观配置签名（不含文本/进度），用来判断走轻量 update 还是重新 start。
  String? _pushedConfigSig;

  /// 系统窗当前是否已成功显示（决定能否走 update 而不是重复 start）。
  bool _overlayShown = false;

  /// 上次推给系统窗的位置（用来判断"是用户改了位置"还是"只是换了字号"）。
  double? _pushedX;
  double? _pushedY;

  /// 是否真的能画系统悬浮窗（权限 + Android）。
  bool _canDrawSystem = false;

  /// 已提示过权限的标记（避免用户每次点都弹系统页）。
  bool _permissionHinted = false;

  @override
  void initState() {
    super.initState();
    _refreshPermission();
    // v0.16.5：系统悬浮窗不再只靠"界面重建"驱动。
    // 用户反馈"唱到这句了悬浮还停在上一句，点一下才刷新"——根因是 App 退后台/
    // 画面静止后 Flutter 不再重建，数据泵停摆。这里用定时器主动推进，
    // 与界面帧解耦；签名去重保证只在真正变化时下发。
    // v0.16.7：100ms 一推，逐字进度才顺；同时不再依赖 Flutter 帧（退后台照常）。
    _syncTimer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (!mounted) return;
      final config = ref.read(floatingLyricsProvider);
      if (!config.enabled) return;
      // 未授权时每 2 秒复查一次，避免每 100ms 一次 MethodChannel 往返。
      final checkedAt = _permissionCheckedAt;
      if (_permissionKnown == false &&
          checkedAt != null &&
          DateTime.now().difference(checkedAt).inSeconds >= 2) {
        _permissionKnown = null;
      }
      _pumpSystemOverlay(config);
    });
  }

  Timer? _syncTimer;

  // ── 悬浮窗推送的缓存状态（避免高频 MethodChannel） ──
  bool? _permissionKnown;
  DateTime? _permissionCheckedAt;

  /// 歌词位置外推用：上次收到的位置 / 时刻 / 歌曲。
  Duration? _lastKnownPosition;
  DateTime? _lastKnownPositionAt;
  String? _lastPositionSong;

  @override
  void dispose() {
    _syncTimer?.cancel();
    super.dispose();
  }

  Future<void> _refreshPermission() async {
    final ok =
        Platform.isAndroid ? await SystemCapability.canDrawOverlay() : false;
    _permissionKnown = ok;
    _permissionCheckedAt = DateTime.now();
    if (!mounted) return;
    if (ok != _canDrawSystem) setState(() => _canDrawSystem = ok);
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(floatingLyricsProvider);

    // 关掉悬浮歌词时，系统悬浮窗也要一起收起（否则会在桌面上留一条"僵尸歌词"）。
    ref.listen<FloatingLyricsConfig>(floatingLyricsProvider, (prev, next) {
      if ((prev?.enabled ?? false) && !next.enabled) {
        _pushedSignature = null;
        _pushedConfigSig = null;
        _overlayShown = false;
        SystemCapability.hideOverlay();
      }
      if (!(prev?.enabled ?? false) && next.enabled) {
        // 刚打开：再查一次权限（用户可能刚在系统页授权完回来）。
        _refreshPermission();
      }
    });

    if (!config.enabled) return const SizedBox.shrink();

    // v0.12 批次修复（"悬浮歌词第一次能开，现在打不开了"的根因）：
    // 有权限分支只 watch 了设置，播放/歌词用的是 read——打开开关那一刻
    // 若没在放歌（或没歌词），数据泵直接跳过；之后开始放歌也不会重建，
    // 窗永远推不出去。现在统一 watch：进度 tick 每秒驱动一次重建，
    // 数据泵靠签名去重，真正变化才下发。
    ref.watch(playerStateProvider);
    ref.watch(lyricsStateProvider);

    // 系统窗在跑时，应用内不再画第二个（这就是"两个悬浮窗"的来源）。
    if (_canDrawSystem) {
      // 但仍然要有"数据泵"：歌词/配置一变就推给系统窗。
      _pumpSystemOverlay(config);
      return const SizedBox.shrink();
    }

    final player = ref.watch(playerStateProvider);
    final lyrics = ref.watch(lyricsStateProvider);
    final raw = lyrics.rawText;
    if (raw == null || raw.trim().isEmpty || player.currentSong == null) {
      return const SizedBox.shrink();
    }

    final lines = _parse(raw);
    if (lines.isEmpty) return const SizedBox.shrink();
    final position = player.position;
    final index = _indexAt(lines, position);
    final wantLines = config.lineCount.clamp(1, 4);
    final visible = <_TimedLine>[
      for (var i = index; i < lines.length && i < index + wantLines; i++) lines[i],
    ];
    if (visible.isEmpty) return const SizedBox.shrink();
    // 当前行已唱比例（用于逐字变色；没有下一行时间轴时按段落比例估）。
    final ratio = _lineProgress(lines, index, position);

    // 没有悬浮窗权限：应用内这一层就是"同一个设置"的替身，同时也负责把歌词
    // 推给系统窗（一旦用户在系统页授权，下一次刷新就切过去）。
    _pumpSystemOverlay(config);

    final size = MediaQuery.of(context).size;
    final maxWidth = size.width * config.maxWidthRatio;
    // 估算浮层高度，把位置夹在屏幕内（用户反馈"歌词能滑到屏幕外"）。
    final boxHeight =
        config.fontSize * 1.4 * visible.length + 16 + (visible.length - 1) * 2;
    final left = ((size.width - maxWidth) * config.positionX)
        .clamp(0.0, (size.width - maxWidth).clamp(0.0, double.infinity));
    final top = ((size.height - boxHeight) * config.positionY)
        .clamp(0.0, (size.height - boxHeight).clamp(0.0, double.infinity));

    final baseColor = Color(config.textColor).withValues(alpha: config.opacity);
    final highlightColor =
        (Color.lerp(Color(config.textColor), Colors.white, 0.55) ?? Colors.white)
            .withValues(alpha: config.opacity);

    final content = Container(
      constraints: BoxConstraints(maxWidth: maxWidth),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.28 * config.opacity),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (var i = 0; i < visible.length; i++)
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 2),
              child: i == 0
                  // 当前行逐字变色：唱到哪儿亮到哪儿。
                  ? _buildHighlightedLine(
                      visible[i].text,
                      ratio,
                      baseColor,
                      highlightColor,
                      config,
                    )
                  : Text(
                      visible[i].text,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: config.fontSize * 0.78,
                        height: 1.3,
                        color: Color(config.textColor)
                            .withValues(alpha: config.opacity * 0.62),
                      ),
                    ),
            ),
        ],
      ),
    );

    final draggable = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onTap: _requestOverlayPermission,
      onPanUpdate: config.locked
          ? null
          : (details) {
              final notifier = ref.read(floatingLyricsProvider.notifier);
              final dx = details.delta.dx / size.width;
              final dy = details.delta.dy /
                  (size.height - boxHeight).clamp(1.0, double.infinity);
              final live = ref.read(floatingLyricsProvider);
              notifier.previewPosition(
                (live.positionX + dx).clamp(0.0, 1.0),
                (live.positionY + dy).clamp(0.0, 1.0),
              );
            },
      onPanEnd: config.locked
          ? null
          : (_) {
              // 拖动结束落盘（拖动过程只改内存，避免高频写盘）。
              ref
                  .read(floatingLyricsProvider.notifier)
                  .update(ref.read(floatingLyricsProvider));
            },
      child: content,
    );

    return Positioned(
      left: left,
      top: top,
      child: IgnorePointer(
        // 点击穿透时整层不吃手势（不打断下方操作）。
        ignoring: config.clickThrough,
        child: draggable,
      ),
    );
  }

  /// 把当前歌词 + 全部外观参数推给系统悬浮窗。
  ///
  /// **去重键包含所有会改变外观的字段**——上一版只比文本，改字号/行数/透明度时
  /// 文本没变就永远不推，系统窗看起来"调不动"。
  void _pumpSystemOverlay(FloatingLyricsConfig config) {
    if (!Platform.isAndroid) return;
    final player = ref.read(playerStateProvider);
    final lyrics = ref.read(lyricsStateProvider);
    final song = player.currentSong;

    // 没在放歌：收起系统窗，避免桌面上留下"上一首的僵尸歌词"。
    if (song == null) {
      if (_pushedSignature != '__none__') {
        _pushedSignature = '__none__';
        _overlayShown = false;
        SystemCapability.hideOverlay();
      }
      return;
    }

    final wantLines = config.lineCount.clamp(1, 4);
    // 关键修复：歌词可能还没加载完（切歌瞬间 rawText 仍是上一首或为空）。
    // 不属于当前歌曲的歌词一律不显示，没有歌词就明确显示「暂无歌词」。
    final belongs = lyrics.songId == null || lyrics.songId == song.songId;
    final lines = belongs ? _parse(lyrics.rawText ?? '') : const <_TimedLine>[];

    var ratio = 0.0;
    final buffer = <String>[];
    // v0.16.7：位置事件大约 200–300ms 一次，直接拿它算逐字进度会"一跳一跳"。
    // 播放中按上次位置更新时刻做线性外推（最多补 400ms），让高亮匀速走。
    var position = player.position;
    if (player.isPlaying) {
      final now = DateTime.now();
      if (_lastPositionSong != song.songId || position != _lastKnownPosition) {
        _lastPositionSong = song.songId;
        _lastKnownPosition = position;
        _lastKnownPositionAt = now;
      } else if (_lastKnownPositionAt != null) {
        final extra =
            now.difference(_lastKnownPositionAt!).inMilliseconds.clamp(0, 400);
        position = position + Duration(milliseconds: extra);
      }
    }
    if (lines.isEmpty) {
      buffer.add(lyrics.status == LyricsLoadStatus.loading
          ? t('歌词加载中…')
          : t('暂无歌词'));
    } else {
      final index = _indexAt(lines, position);
      ratio = _lineProgress(lines, index, position);
      for (var i = index; i < lines.length && i < index + wantLines; i++) {
        buffer.add(lines[i].text);
      }
    }
    final text = buffer.join('\n');
    final highlightColor =
        Color.lerp(Color(config.textColor), Colors.white, 0.55) ?? Colors.white;

    final configSig = <String>[
      config.fontSize.toStringAsFixed(2),
      config.opacity.toStringAsFixed(3),
      '${config.lineCount}',
      '${config.underline}',
      '${config.textColor}',
      config.maxWidthRatio.toStringAsFixed(3),
      '${config.clickThrough}',
      '${config.locked}',
      config.positionX.toStringAsFixed(3),
      config.positionY.toStringAsFixed(3),
    ].join('|');
    // 逐字进度按 0.1% 粒度参与去重：足够平滑，又不会每帧都发通道。
    final signature = '$text|${ratio.toStringAsFixed(3)}|$configSig';
    if (signature == _pushedSignature) return;
    _pushedSignature = signature;
    final configChanged = configSig != _pushedConfigSig;
    _pushedConfigSig = configSig;

    // 位置：只有用户真的改过设置里的位置才下发；否则让原生保留"上次拖到哪儿"。
    final sendX = _pushedX == null ||
            (config.positionX - _pushedX!).abs() > 0.001
        ? config.positionX
        : null;
    final sendY = _pushedY == null ||
            (config.positionY - _pushedY!).abs() > 0.001
        ? config.positionY
        : null;
    // 首次推不强行摆位置（尊重原生记住的拖动位置）。
    final firstPush = _pushedX == null && _pushedY == null;
    _pushedX = config.positionX;
    _pushedY = config.positionY;

    // v0.16.7 关键修复：之前这里用 addPostFrameCallback 才真正调原生。
    // App 退到后台后 Flutter 不再产出新帧 → 回调永远不执行 → 悬浮窗卡在
    // 切后台那一刻的那一句（用户在应用内正常、应用外不刷新就是这个原因）。
    // 现在直接下发，不依赖任何帧。
    unawaited(_dispatchOverlay(
      config: config,
      text: text,
      wantLines: wantLines,
      ratio: ratio,
      highlightColor: highlightColor,
      configChanged: configChanged,
      firstPush: firstPush,
      sendX: sendX,
      sendY: sendY,
    ));
  }

  /// 真正把一次刷新送给原生（不依赖 Flutter 帧）。
  Future<void> _dispatchOverlay({
    required FloatingLyricsConfig config,
    required String text,
    required int wantLines,
    required double ratio,
    required Color highlightColor,
    required bool configChanged,
    required bool firstPush,
    double? sendX,
    double? sendY,
  }) async {
    if (!mounted) return;
    // 权限查询本身是一次 MethodChannel 往返，不能每 100ms 一次：
    // 结果缓存，未授权时每 2 秒复查一次（用户可能刚去系统设置授权）。
    if (_permissionKnown == null) {
      final ok = await SystemCapability.canDrawOverlay();
      if (!mounted) return;
      _permissionKnown = ok;
      if (!ok) _permissionCheckedAt = DateTime.now();
      if (ok) {
        if (!_canDrawSystem) setState(() => _canDrawSystem = true);
        // 授权后强制重推一次（签名没变也要补上）。
        _pushedSignature = null;
      }
    }
    if (_permissionKnown != true) {
      if (_canDrawSystem) setState(() => _canDrawSystem = false);
      return;
    }
    if (!_canDrawSystem) setState(() => _canDrawSystem = true);

    // 纯文本/逐字进度变化走轻量 update（不重复触发前台服务通知与窗口重建）；
    // 只有外观/位置真的变了才重新 start。
    if (_overlayShown && !configChanged && !firstPush) {
      await SystemCapability.updateOverlay(
        text: text,
        colorArgb: config.textColor,
        fontSize: config.fontSize,
        opacity: config.opacity,
        maxLines: wantLines,
        underline: config.underline,
        maxWidthRatio: config.maxWidthRatio,
        clickThrough: config.clickThrough,
        locked: config.locked,
        highlightRatio: ratio,
        highlightColorArgb: highlightColor.toARGB32(),
      );
      return;
    }
    final shown = await SystemCapability.showOverlay(
      text: text,
      colorArgb: config.textColor,
      fontSize: config.fontSize,
      opacity: config.opacity,
      maxLines: wantLines,
      underline: config.underline,
      highlightRatio: ratio,
      highlightColorArgb: highlightColor.toARGB32(),
      xRatio: firstPush ? null : sendX,
      yRatio: firstPush ? null : sendY,
      maxWidthRatio: config.maxWidthRatio,
      clickThrough: config.clickThrough,
      locked: config.locked,
    );
    _overlayShown = shown;
  }

  /// 当前行已唱比例（0..1）：按"本行到下一行"的时间跨度估算。
  double _lineProgress(List<_TimedLine> lines, int index, Duration position) {
    if (index < 0 || index >= lines.length) return 0;
    final start = lines[index].at;
    final end = index + 1 < lines.length
        ? lines[index + 1].at
        : start + const Duration(seconds: 4);
    final span = (end - start).inMilliseconds;
    if (span <= 0) return 0;
    return ((position - start).inMilliseconds / span).clamp(0.0, 1.0);
  }

  /// 当前行逐字变色（唱到的字用亮色，未唱的用常规色）。
  Widget _buildHighlightedLine(
    String text,
    double ratio,
    Color baseColor,
    Color highlightColor,
    FloatingLyricsConfig config,
  ) {
    final chars = text.split('');
    final cut = (chars.length * ratio).round().clamp(0, chars.length);
    final sung = chars.take(cut).join();
    final rest = chars.skip(cut).join();
    final style = TextStyle(
      fontSize: config.fontSize,
      height: 1.3,
      fontWeight: FontWeight.w600,
      color: baseColor,
      decoration: config.underline ? TextDecoration.underline : TextDecoration.none,
      decorationColor: baseColor,
      shadows: const [Shadow(blurRadius: 6, color: Color(0x66000000))],
    );
    return Text.rich(
      TextSpan(style: style, children: [
        if (sung.isNotEmpty)
          TextSpan(text: sung, style: TextStyle(color: highlightColor)),
        if (rest.isNotEmpty) TextSpan(text: rest),
      ]),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 用户点应用内浮层：没系统悬浮窗权限时，自动带他去授权页。
  Future<void> _requestOverlayPermission() async {
    if (!Platform.isAndroid) return;
    if (await SystemCapability.canDrawOverlay()) return;
    if (!mounted) return;
    if (_permissionHinted) return;
    _permissionHinted = true;
    await SystemCapability.openOverlaySettings();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(
        content: Text(t('请打开「显示在其他应用上层 / 悬浮窗」权限，返回后歌词会自动出现在桌面上')),
        duration: Duration(seconds: 5),
      ));
  }

  /// 解析 LRC：只保留带时间轴且有文字的行。
  List<_TimedLine> _parse(String raw) {
    final out = <_TimedLine>[];
    final re = RegExp(r'\[(\d{1,3}):(\d{1,2}(?:\.\d{1,3})?)\](.*)');
    for (final line in raw.split('\n')) {
      final m = re.firstMatch(line);
      if (m == null) continue;
      final minutes = int.parse(m.group(1)!);
      final seconds = double.parse(m.group(2)!);
      final text = m.group(3)!.trim();
      if (text.isEmpty) continue;
      out.add(_TimedLine(
        Duration(milliseconds: (minutes * 60000 + seconds * 1000).round()),
        text,
      ));
    }
    out.sort((a, b) => a.at.compareTo(b.at));
    return out;
  }

  /// 当前应显示的行（最后一个 at <= position 的行）。
  int _indexAt(List<_TimedLine> lines, Duration position) {
    var index = 0;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].at <= position) {
        index = i;
      } else {
        break;
      }
    }
    return index;
  }
}
