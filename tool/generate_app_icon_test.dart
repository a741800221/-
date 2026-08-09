import 'dart:io';

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';

/// App 图标生成器(不是常规测试,flutter test 默认不扫 tool/):
///   flutter test tool/generate_app_icon_test.dart
/// 产出 assets/icon/ 下三张 1024×1024 PNG,喂 flutter_launcher_icons:
///   app_icon.png — legacy 全出血合成图(方形,launcher 自行遮罩)
///   icon_bg.png  — adaptive 背景层(蓝渐变)
///   icon_fg.png  — adaptive 前景层(白色雷达+上升折线,透明底)
///
/// 设计:雷达扫描弧 + 上升折线 = FundRadar 的直译;蓝渐变中性通用;
/// 图形收在中央 66% 安全区,adaptive 任意形状裁切不丢内容。
void main() {
  test('generate app icons', () async {
    const size = 1024.0;

    Future<void> savePng(ui.Picture picture, String path) async {
      final img = await picture.toImage(size.toInt(), size.toInt());
      final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      final file = File(path);
      file.parent.createSync(recursive: true);
      file.writeAsBytesSync(Uint8List.view(bytes!.buffer));
      // ignore: avoid_print
      print('wrote $path (${file.lengthSync()} bytes)');
    }

    void paintBackground(ui.Canvas c) {
      const rect = ui.Rect.fromLTWH(0, 0, size, size);
      c.drawRect(
        rect,
        ui.Paint()
          ..shader = ui.Gradient.linear(
            const ui.Offset(0, 0),
            const ui.Offset(size, size),
            [const ui.Color(0xFF4C88FF), const ui.Color(0xFF1F55D6)],
          ),
      );
      // 左上柔光,给平渐变加一点体积感
      c.drawCircle(
        const ui.Offset(300, 240),
        620,
        ui.Paint()
          ..shader = ui.Gradient.radial(
            const ui.Offset(300, 240),
            620,
            [const ui.Color(0x33FFFFFF), const ui.Color(0x00FFFFFF)],
          ),
      );
    }

    void paintForeground(ui.Canvas c) {
      const white = ui.Color(0xFFFFFFFF);

      ui.Paint stroke(double w, double opacity) => ui.Paint()
        ..style = ui.PaintingStyle.stroke
        ..strokeWidth = w
        ..strokeCap = ui.StrokeCap.round
        ..strokeJoin = ui.StrokeJoin.round
        ..color = white.withValues(alpha: opacity);

      // 上升折线:一次回撤再新高,金融人看着才像行情
      const start = ui.Offset(257, 701);
      const end = ui.Offset(682, 421);
      final line = ui.Path()
        ..moveTo(start.dx, start.dy)
        ..lineTo(427, 556)
        ..lineTo(537, 641)
        ..lineTo(end.dx, end.dy);
      c.drawPath(line, stroke(64, 1.0));

      // 起点小圆;终点大圆 + 双圈光晕 = 雷达锁定上涨信号(FundRadar)
      c.drawCircle(start, 44, ui.Paint()..color = white);
      c.drawCircle(end, 58, ui.Paint()..color = white);
      c.drawCircle(end, 102, stroke(18, 0.38));
      c.drawCircle(end, 150, stroke(15, 0.16));
    }

    // 背景层
    var rec = ui.PictureRecorder();
    paintBackground(ui.Canvas(rec));
    await savePng(rec.endRecording(), 'assets/icon/icon_bg.png');

    // 前景层(透明底)
    rec = ui.PictureRecorder();
    paintForeground(ui.Canvas(rec));
    await savePng(rec.endRecording(), 'assets/icon/icon_fg.png');

    // legacy 合成图
    rec = ui.PictureRecorder();
    final c = ui.Canvas(rec);
    paintBackground(c);
    paintForeground(c);
    await savePng(rec.endRecording(), 'assets/icon/app_icon.png');
  });
}
