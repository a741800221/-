import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';

import '../ocr_service.dart';

/// OCR 识别进度回调。
typedef OcrImportProgress = void Function(double progress, String status);

enum OcrChosenParser { v9, v8, textOnly }

/// 截图 OCR 识别与解析结果。
class OcrImportResult {
  final String text;
  final List<OcrBlock> blocks;
  final double imageWidth;
  final double imageHeight;
  final List<RecognizedHolding> v9Parsed;
  final List<RecognizedHolding> v8Parsed;
  final List<RecognizedHolding> holdings;
  final OcrChosenParser chosenParser;

  const OcrImportResult({
    required this.text,
    required this.blocks,
    required this.imageWidth,
    required this.imageHeight,
    required this.v9Parsed,
    required this.v8Parsed,
    required this.holdings,
    required this.chosenParser,
  });
}

/// 截图 OCR 导入服务。
///
/// 只负责“图片 → ML Kit OCR → V8/V9 解析择优 → 结构化结果”。
/// 不做基金代码匹配、不操作 UI、不导入持仓。
class OcrImportService {
  const OcrImportService._();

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

    final ocrResult = await _recognizeWithMlKit(imagePath, onProgress);
    final text = ocrResult.text;
    final blocks = ocrResult.blocks;
    final imageWidth = ocrResult.imageWidth;

    debugPrint('[OCR] 识别文本长度: ${text.length}, blocks: ${blocks.length}');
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
        v9Parsed: const [],
        v8Parsed: const [],
        holdings: const [],
        chosenParser: OcrChosenParser.textOnly,
      );
    }

    onProgress?.call(0.7, '解析持仓信息...');

    if (blocks.isEmpty) {
      final parsed =
          OcrService.applyFinalNameCorrections(OcrService.parseHoldingText(text));
      debugPrint('[OCR] 解析结果: ${parsed.length} 条');
      return OcrImportResult(
        text: text,
        blocks: blocks,
        imageWidth: imageWidth,
        imageHeight: ocrResult.imageHeight,
        v9Parsed: const [],
        v8Parsed: parsed,
        holdings: parsed,
        chosenParser: OcrChosenParser.textOnly,
      );
    }

    // V9 用坐标，V8 用文本。不要只在 V9 为空时回退：
    // 坐标聚类一旦把列/行切错，常见结果是“识别出少量但错误的数据”，
    // 这比空结果更危险，会造成换图失灵。这里双路解析后按质量评分择优。
    final v9Parsed =
        OcrService.parseHoldingBlocks(blocks, imageWidth: imageWidth);
    final v8Parsed = OcrService.parseHoldingText(text);
    final chosenRaw = OcrService.chooseBestParseResult(
      v9Parsed: v9Parsed,
      v8Parsed: v8Parsed,
    );
    final chosenParser =
        identical(chosenRaw, v9Parsed) ? OcrChosenParser.v9 : OcrChosenParser.v8;
    // 择优判定后再做最终字形纠错（V8 胜出路径也统一归一）
    final parsed = OcrService.applyFinalNameCorrections(chosenRaw);

    debugPrint(
      '[OCR] 解析择优: V9=${v9Parsed.length}条, V8=${v8Parsed.length}条, '
      'chosen=${chosenParser == OcrChosenParser.v9 ? "V9" : "V8"}',
    );
    debugPrint('[OCR] 解析结果: ${parsed.length} 条');

    return OcrImportResult(
      text: text,
      blocks: blocks,
      imageWidth: imageWidth,
      imageHeight: ocrResult.imageHeight,
      v9Parsed: v9Parsed,
      v8Parsed: v8Parsed,
      holdings: parsed,
      chosenParser: chosenParser,
    );
  }

  /// ML Kit 识别（返回 line 级坐标 + 文本，用于横向解析）。
  ///
  /// 关键点：不要使用 recognizedText.blocks 作为解析单元，block 可能包含多行，
  /// 支付宝持仓页必须用 line 级别坐标才能稳定分组。
  static Future<_MlKitOcrResult> _recognizeWithMlKit(
    String imagePath,
    OcrImportProgress? onProgress,
  ) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.chinese);
    try {
      onProgress?.call(0.4, '识别文字中...');

      double imageWidth = 1080.0;
      double imageHeight = 0.0;
      try {
        final bytes = await File(imagePath).readAsBytes();
        final codec = await ui.instantiateImageCodec(bytes);
        final frame = await codec.getNextFrame();
        imageWidth = frame.image.width.toDouble();
        imageHeight = frame.image.height.toDouble();
        frame.image.dispose();
      } catch (e) {
        debugPrint('[OCR] 读取图片尺寸失败，使用坐标估算: $e');
      }

      final inputImage = InputImage.fromFilePath(imagePath);
      final recognizedText = await recognizer.processImage(inputImage);

      final blocks = <OcrBlock>[];
      for (final block in recognizedText.blocks) {
        for (final line in block.lines) {
          final text = line.text.trim();
          if (text.isEmpty) continue;
          final rect = line.boundingBox;
          blocks.add(OcrBlock(
            text: text,
            left: rect.left,
            top: rect.top,
            right: rect.right,
            bottom: rect.bottom,
          ));
          if (rect.right > imageWidth) imageWidth = rect.right;
        }
      }

      // 极少数机型 line 为空时，退回 block 级数据，避免直接崩掉。
      if (blocks.isEmpty) {
        for (final block in recognizedText.blocks) {
          final text = block.text.trim();
          if (text.isEmpty) continue;
          final rect = block.boundingBox;
          blocks.add(OcrBlock(
            text: text,
            left: rect.left,
            top: rect.top,
            right: rect.right,
            bottom: rect.bottom,
          ));
          if (rect.right > imageWidth) imageWidth = rect.right;
        }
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
      final text = mergeMlKitBlocks(blockMaps);

      await _writeBlocksDump(
        imageWidth: imageWidth,
        imageHeight: imageHeight,
        blockMaps: blockMaps,
      );

      return _MlKitOcrResult(
        text: text,
        blocks: blocks,
        imageWidth: imageWidth,
        imageHeight: imageHeight,
      );
    } finally {
      await recognizer.close();
    }
  }

  /// 合并 MLKit blocks（同行合并）。
  @visibleForTesting
  static String mergeMlKitBlocks(List<Map<String, dynamic>> blocks) {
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

class _MlKitOcrResult {
  final String text;
  final List<OcrBlock> blocks;
  final double imageWidth;
  final double imageHeight;

  const _MlKitOcrResult({
    required this.text,
    required this.blocks,
    required this.imageWidth,
    required this.imageHeight,
  });
}
