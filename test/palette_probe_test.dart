// 封面取色极端用例实测（一次性验证脚本，不进发布包）。
// 输出：解码耗时 / 量化耗时 / 解码后像素内存 / 进程 RSS 增量 / 兜底结果。
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:local_music_player/核心层/主题/封面取色/取色核心.dart';

Future<Uint8List> _png(int w, int h, void Function(Canvas c, Size s) paint) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()));
  paint(canvas, Size(w.toDouble(), h.toDouble()));
  final pic = rec.endRecording();
  final img = await pic.toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  pic.dispose();
  return data!.buffer.asUint8List();
}

String _hex(int argb) => '#${(argb & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('极端封面取色实测', () async {
    final dir = Directory.systemTemp.createTempSync('palette_probe');
    final cases = <String, Uint8List>{};

    cases['3000x3000_饱和'] = await _png(3000, 3000, (c, s) {
      final paints = [
        Paint()..color = const Color(0xFFE4002B),
        Paint()..color = const Color(0xFF00A86B),
        Paint()..color = const Color(0xFF1E5BD6),
        Paint()..color = const Color(0xFFF5B400),
      ];
      for (var i = 0; i < 4; i++) {
        final dx = (i % 2) * s.width / 2;
        final dy = (i ~/ 2) * s.height / 2;
        c.drawRect(
            Rect.fromLTWH(dx, dy, s.width / 2, s.height / 2), paints[i]);
      }
    });

    cases['3000x3000_全灰'] = await _png(3000, 3000, (c, s) {
      final p = Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(s.width, s.height),
          [const Color(0xFF000000), const Color(0xFFFFFFFF)],
        );
      c.drawRect(Rect.fromLTWH(0, 0, s.width, s.height), p);
    });

    cases['3000x3000_黑底红'] = await _png(3000, 3000, (c, s) {
      c.drawRect(Rect.fromLTWH(0, 0, s.width, s.height),
          Paint()..color = const Color(0xFF000000));
      c.drawRect(
          Rect.fromLTWH(s.width * .25, s.height * .25, s.width * .5,
              s.height * .5),
          Paint()..color = const Color(0xFFFF0033));
    });

    cases['3000x3000_透明'] = await _png(3000, 3000, (c, s) {
      c.drawRect(
        Rect.fromLTWH(
            s.width * .4, s.height * .4, s.width * .2, s.height * .2),
        Paint()..color = const Color(0xFF7B1FA2),
      );
    });

    cases['160x160_小图'] = await _png(160, 160, (c, s) {
      c.drawRect(Rect.fromLTWH(0, 0, s.width, s.height),
          Paint()..color = const Color(0xFF2E7D6F));
    });

    final rss0 = ProcessInfo.currentRss;
    // ignore: avoid_print
    print('BASE_RSS=${(rss0 / 1024 / 1024).toStringAsFixed(1)}MB');

    for (final entry in cases.entries) {
      final f = File('${dir.path}/${entry.key}.png')
        ..writeAsBytesSync(entry.value);
      final rssBefore = ProcessInfo.currentRss;
      final r = await CoverPaletteExtractor.extract(f.path);
      final rssAfter = ProcessInfo.currentRss;
      final m = r.metrics;
      final p = r.palette;
      // ignore: avoid_print
      print('CASE=${entry.key} fileKB=${(entry.value.length / 1024).round()} '
          'decodeMs=${m.decodeMs} quantizeMs=${m.quantizeMs} totalMs=${m.totalMs} '
          'decoded=${m.decodedWidth}x${m.decodedHeight} px=${m.pixels} '
          'rgbaKB=${(m.decodedBytes / 1024).round()} unique=${m.uniqueColors} '
          'avgChroma=${m.averageChroma.toStringAsFixed(2)} gray=${m.gray} '
          'fallback=${m.fallback} seed=${_hex(m.seedArgb)} '
          'rssDeltaMB=${((rssAfter - rssBefore) / 1024 / 1024).toStringAsFixed(1)}');
      final cl =
          CoverPaletteExtractor.contrastOf(p.light.accentText, p.light.surfaceTop)
              .toStringAsFixed(2);
      final cd =
          CoverPaletteExtractor.contrastOf(p.dark.accentText, p.dark.surfaceTop)
              .toStringAsFixed(2);
      // ignore: avoid_print
      print('  light: top=${_hex(p.light.surfaceTop.toARGB32())} '
          'bottom=${_hex(p.light.surfaceBottom.toARGB32())} '
          'secondary=${_hex(p.light.secondary.toARGB32())} '
          'glow=${_hex(p.light.glow.toARGB32())} '
          'accent=${_hex(p.light.accentText.toARGB32())} '
          'scrim=${_hex(p.light.lyricScrim.toARGB32())} contrast=$cl');
      // ignore: avoid_print
      print('  dark : top=${_hex(p.dark.surfaceTop.toARGB32())} '
          'bottom=${_hex(p.dark.surfaceBottom.toARGB32())} '
          'accent=${_hex(p.dark.accentText.toARGB32())} contrast=$cd');

      if (entry.key.contains('全灰')) {
        expect(m.fallback, isTrue, reason: '全灰封面必须走中性兜底');
        expect(p.light.secondary.toARGB32(), isNot(0xFF0000FF));
        expect(m.seedArgb, isNot(CoverPaletteExtractor.materialDefaultBlue),
            reason: '不应是 Material 默认蓝');
      }
    }

    final rssEnd = ProcessInfo.currentRss;
    // ignore: avoid_print
    print('END_RSS=${(rssEnd / 1024 / 1024).toStringAsFixed(1)}MB '
        'TOTAL_DELTA=${((rssEnd - rss0) / 1024 / 1024).toStringAsFixed(1)}MB');

    final sw = Stopwatch()..start();
    final again =
        await CoverPaletteExtractor.extract('${dir.path}/3000x3000_饱和.png');
    sw.stop();
    // ignore: avoid_print
    print('REPEAT=${sw.elapsedMilliseconds}ms decode=${again.metrics.decodeMs}ms');

    dir.deleteSync(recursive: true);
  });
}
