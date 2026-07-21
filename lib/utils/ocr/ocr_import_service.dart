import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../ocr_service.dart';
import 'ppocr/ppocr_engine.dart';

/// OCR 识别进度回调。
typedef OcrImportProgress = void Function(double progress, String status);

/// 截图 OCR 识别与解析结果。
class OcrImportResult {
  final String text;
  final List<OcrBlock> blocks;
  final double imageWidth;
  final double imageHeight;
  final List<RecognizedHolding> holdings;

  const OcrImportResult({
    required this.text,
    required this.blocks,
    required this.imageWidth,
    required this.imageHeight,
    required this.holdings,
  });
}

/// 截图 OCR 导入服务。
///
/// 只负责“图片 → PP-OCR → 几何解析 → 结构化结果”。
/// 不做基金代码匹配、不操作 UI、不导入持仓。
class OcrImportService {
  const OcrImportService._();

  /// 端侧 PP-OCR 引擎(懒加载,复用同一 session)。
  static final PpocrEngine _ppocr = PpocrEngine();

  static Future<OcrImportResult> recognizeImage(
    String imagePath, {
    OcrImportProgress? onProgress,
  }) async {
    onProgress?.call(0.1, '验证图片...');

    final file = File(imagePath);
    if (!await file.exists()) {
      throw const OcrImportException('图片文件不存在');
    }

    onProgress?.call(0.2, '初始化OCR引擎...');

    final ocrResult = await _recognizeWithPpocr(imagePath, onProgress);
    if (ocrResult.blocks.isEmpty) {
      throw const OcrImportException('PP-OCR 返回空结果');
    }
    final text = ocrResult.text;
    final blocks = ocrResult.blocks;
    final imageWidth = ocrResult.imageWidth;

    debugPrint('[OCR] 引擎=ppocr 文本长度: ${text.length}, blocks: ${blocks.length}');
    await _writeRawTextDump(text);
    debugPrint(
      '[OCR] 前200字: ${text.length > 200 ? text.substring(0, 200) : text}',
    );

    if (text.trim().isEmpty && blocks.isEmpty) {
      return OcrImportResult(
        text: text,
        blocks: blocks,
        imageWidth: imageWidth,
        imageHeight: ocrResult.imageHeight,
        holdings: const [],
      );
    }

    onProgress?.call(0.7, '解析持仓信息...');

    // 几何解析需要 block 坐标；识别结果只给出纯文本无坐标时，
    // 无法做几何分列。这种情况明确返回空 + 保留 text 供调试，
    // 不再退回旧文本解析（宁可让用户重拍，也不静默产出可能错位的数据）。
    if (blocks.isEmpty) {
      debugPrint('[OCR] 无 block 坐标，几何解析不可用，返回空结果');
      return OcrImportResult(
        text: text,
        blocks: blocks,
        imageWidth: imageWidth,
        imageHeight: ocrResult.imageHeight,
        holdings: const [],
      );
    }

    // 几何解析：单一坐标驱动引擎，取代旧 V8 文本锚点 + V9 矩阵双路择优。
    // 名字折行靠垂直区间天然拼回，无单图特例。
    final holdings = OcrService.applyFinalNameCorrections(
      AlipayGeometryParser.parse(blocks, imageWidth: imageWidth),
    );
    debugPrint('[OCR] 几何解析结果: ${holdings.length} 条');

    return OcrImportResult(
      text: text,
      blocks: blocks,
      imageWidth: imageWidth,
      imageHeight: ocrResult.imageHeight,
      holdings: holdings,
    );
  }

  /// 端侧 PP-OCR 识别(flutter_onnxruntime + 自写前后处理)。
  /// 返回 text + blocks + 尺寸，下游几何解析保持不变。
  static Future<_OcrEngineResult> _recognizeWithPpocr(
    String imagePath,
    OcrImportProgress? onProgress,
  ) async {
    onProgress?.call(0.4, '端侧识别中(PP-OCR)...');
    await _ppocr.init();
    final blocks = await _ppocr.recognize(imagePath);
    final imageWidth = _ppocr.lastImageWidth.toDouble();
    final imageHeight = _ppocr.lastImageHeight.toDouble();
    debugPrint(
        '[OCR] PP-OCR 识别 ${blocks.length} 块,平均置信度 ${_ppocr.lastAvgConfidence.toStringAsFixed(2)}');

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
    return _OcrEngineResult(
      text: text,
      blocks: blocks,
      imageWidth: imageWidth,
      imageHeight: imageHeight,
    );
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
          debugPrint('[OCR] 完整文本已保存到 /sdcard/fund_ocr_raw.txt');
        }
      } else {
        final file = File('${dir.path}/fund_ocr_raw.txt');
        await file.writeAsString(text);
        debugPrint('[OCR] 完整文本已保存到 ${dir.path}/fund_ocr_raw.txt');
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

class _OcrEngineResult {
  final String text;
  final List<OcrBlock> blocks;
  final double imageWidth;
  final double imageHeight;

  const _OcrEngineResult({
    required this.text,
    required this.blocks,
    required this.imageWidth,
    required this.imageHeight,
  });
}
