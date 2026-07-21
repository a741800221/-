import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

import '../ocr_service.dart';
import 'ppocr/ppocr_engine.dart';

export 'ppocr/ppocr_engine.dart' show PpocrCancelled;

/// OCR 识别进度回调。
typedef OcrImportProgress = void Function(double progress, String status);

/// 截图 OCR 识别与解析结果。
class OcrImportResult {
  final String text;
  final List<OcrBlock> blocks;
  final double imageWidth;
  final double imageHeight;
  final List<RecognizedHolding> holdings;

  /// 与 [holdings] 对齐的「原图行对照条」JPEG(可能为 null:无坐标时)。
  final List<Uint8List?> strips;

  const OcrImportResult({
    required this.text,
    required this.blocks,
    required this.imageWidth,
    required this.imageHeight,
    required this.holdings,
    this.strips = const [],
  });
}

/// 截图 OCR 导入服务。
///
/// 只负责“图片 → PP-OCR → 几何解析 → 结构化结果 + 行对照条”。
/// 不做基金代码匹配、不操作 UI、不导入持仓。
class OcrImportService {
  const OcrImportService._();

  /// 端侧 PP-OCR 引擎(懒加载,复用同一 session)。
  static final PpocrEngine _ppocr = PpocrEngine();

  /// 请求取消当前识别(recognizeImage 将抛 [PpocrCancelled])。
  static void cancel() => _ppocr.cancel();

  static Future<OcrImportResult> recognizeImage(
    String imagePath, {
    OcrImportProgress? onProgress,
  }) async {
    final file = File(imagePath);
    if (!await file.exists()) {
      throw const OcrImportException('图片文件不存在');
    }

    onProgress?.call(0.02, '初始化OCR引擎...');
    await _ppocr.init();

    try {
      // ── 端侧识别:阶段进度 decode 2%→10%,det 10%→45%,rec 45%→85% ──
      final blocks = await _ppocr.recognize(
        imagePath,
        onStage: (stage, done, total) {
          if (onProgress == null || total == 0) return;
          switch (stage) {
            case 'decode':
              onProgress(0.04 + 0.06 * done / total, '解码图片...');
              break;
            case 'det':
              onProgress(
                  0.10 + 0.35 * done / total, '定位文字区域 $done/$total...');
              break;
            case 'rec':
              onProgress(0.45 + 0.40 * done / total, '识别文字 $done/$total...');
              break;
          }
        },
      );
      final imageWidth = _ppocr.lastImageWidth.toDouble();
      final imageHeight = _ppocr.lastImageHeight.toDouble();

      if (blocks.isEmpty) {
        throw const OcrImportException('PP-OCR 返回空结果');
      }

      final blockMaps = blocks
          .map((b) => <String, dynamic>{
                'text': b.text,
                'left': b.left,
                'top': b.top,
                'right': b.right,
                'bottom': b.bottom,
                'cx': b.centerx,
                'cy': b.centery,
              })
          .toList();
      final text = mergeOcrBlocks(blockMaps);
      await _writeBlocksDump(
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        blockMaps: blockMaps,
      );
      debugPrint(
          '[OCR] 引擎=ppocr 文本长度: ${text.length}, blocks: ${blocks.length}');
      await _writeRawTextDump(text);

      onProgress?.call(0.88, '解析持仓信息...');

      // 几何解析：单一坐标驱动引擎。名字折行靠垂直区间天然拼回,无单图特例。
      final holdings = OcrService.applyFinalNameCorrections(
        AlipayGeometryParser.parse(blocks, imageWidth: imageWidth),
      );
      debugPrint('[OCR] 几何解析结果: ${holdings.length} 条');

      // ── 行对照条:从 worker 驻留原图裁每行区间,供 UI 人工核对 ──
      var strips = List<Uint8List?>.filled(holdings.length, null);
      final ranges = <List<double>>[];
      final rangeIdx = <int>[];
      for (var i = 0; i < holdings.length; i++) {
        final h = holdings[i];
        if (h.sourceTop != null && h.sourceBottom != null) {
          ranges.add([h.sourceTop!, h.sourceBottom!]);
          rangeIdx.add(i);
        }
      }
      if (ranges.isNotEmpty) {
        onProgress?.call(0.94, '生成对照图...');
        try {
          final jpegs = await _ppocr.cropStrips(ranges);
          for (var k = 0; k < jpegs.length && k < rangeIdx.length; k++) {
            strips[rangeIdx[k]] = jpegs[k];
          }
        } catch (e) {
          debugPrint('[OCR] 对照条生成失败(忽略): $e');
        }
      }

      onProgress?.call(1.0, '完成');
      return OcrImportResult(
        text: text,
        blocks: blocks,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        holdings: holdings,
        strips: strips,
      );
    } finally {
      // 释放 worker 与驻留原图(取消/异常同样走到)。
      _ppocr.endSession();
    }
  }

  /// 将同一行的 OCR 文本块按横坐标合并。
  @visibleForTesting
  static String mergeOcrBlocks(List<Map<String, dynamic>> blocks) {
    if (blocks.isEmpty) return '';

    final heights = blocks
        .map((b) => (b['bottom'] as double) - (b['top'] as double))
        .toList();
    heights.sort();
    final medianHeight =
        heights.isNotEmpty ? heights[heights.length ~/ 2] : 20.0;
    final fixedThreshold = (medianHeight * 0.4).clamp(10.0, 25.0);

    blocks.sort((a, b) {
      final ca = ((a['top'] as double) + (a['bottom'] as double)) / 2;
      final cb = ((b['top'] as double) + (b['bottom'] as double)) / 2;
      return ca.compareTo(cb);
    });

    final lines = <List<Map<String, dynamic>>>[];
    double? lastCenterY;

    for (final block in blocks) {
      final centerY =
          ((block['top'] as double) + (block['bottom'] as double)) / 2;

      if (lastCenterY == null ||
          (centerY - lastCenterY).abs() > fixedThreshold) {
        lines.add([block]);
        lastCenterY = centerY;
      } else {
        lines.last.add(block);
        lines.last.sort(
          (a, b) => (a['left'] as double).compareTo(b['left'] as double),
        );
      }
    }

    return lines
        .map((line) => line.map((b) => b['text'] as String).join(' '))
        .join('\n');
  }

  static Future<void> _writeRawTextDump(String text) async {
    try {
      final dir = Directory(r'/data/data/com.example.fund_app/files');
      if (!await dir.exists()) {
        final extDir = Directory(r'/sdcard');
        if (await extDir.exists()) {
          final file = File(r'/sdcard/fund_ocr_raw.txt');
          await file.writeAsString(text);
        }
      } else {
        final file = File('${dir.path}/fund_ocr_raw.txt');
        await file.writeAsString(text);
      }
    } catch (e) {
      debugPrint('[OCR] 保存失败: $e');
    }
  }

  static Future<void> _writeBlocksDump({
    required double imageWidth,
    required double imageHeight,
    required List<Map<String, dynamic>> blockMaps,
  }) async {
    try {
      final dir = Directory(r'/data/data/com.example.fund_app/files');
      if (await dir.exists()) {
        final file = File('${dir.path}/fund_ocr_blocks.json');
        await file.writeAsString(jsonEncode({
          'imageWidth': imageWidth,
          'imageHeight': imageHeight,
          'lines': blockMaps,
        }));
      }
    } catch (e) {
      debugPrint('[OCR] 保存blocks失败: $e');
    }
  }
}

class OcrImportException implements Exception {
  final String message;

  const OcrImportException(this.message);

  @override
  String toString() => message;
}
