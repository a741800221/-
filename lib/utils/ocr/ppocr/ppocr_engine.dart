import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_onnxruntime/flutter_onnxruntime.dart';

import '../../ocr_service.dart' show OcrBlock;
import 'ppocr_worker.dart';

/// 识别阶段进度:stage ∈ decode / det / rec。
typedef PpocrStageProgress = void Function(String stage, int done, int total);

/// 用户取消识别。
class PpocrCancelled implements Exception {
  const PpocrCancelled();
  @override
  String toString() => '识别已取消';
}

/// 端侧 PP-OCR 引擎(flutter_onnxruntime + 自写前后处理)。
///
/// 移植自 `tools/ppocr_reference_pipeline.py`(已对拍 RapidOCR 验证):
///   det: resize(短边=736,32 倍数) + 归一化 → sigmoid 概率图
///        → 阈值 0.3 + 膨胀 + BFS 连通域 + DB unclip → 轴对齐框
///   rec: 裁剪 → resize 48×W + (/255-0.5)/0.5 → softmax → CTC 贪心 + 字典
/// 产出 `OcrBlock`(text + 坐标),下游几何解析器直接吃;每块带识别置信度。
///
/// 调度(2026-07-21 改造):
///   - 所有纯 Dart 图像重活跑在 [PpocrWorker] isolate,主线程零掉帧;
///   - det:worker 预处理下一块与 ONNX 推理当前块流水线并行;
///   - rec:worker 批量预处理(12/批) + 3 路并发推理;
///   - 支持 [cancel];识别后可用 [cropStrips] 从驻留原图裁行对照条。
class PpocrEngine {
  static const _detAsset = 'assets/models/ppocr/det.onnx';
  static const _recAsset = 'assets/models/ppocr/rec.onnx';
  static const _dictAsset = 'assets/models/ppocr/ppocr_keys.txt';

  // det 归一化(ImageNet mean/std)
  static const _mean = [0.485, 0.456, 0.406];
  static const _std = [0.229, 0.224, 0.225];
  static const _detSide = 736; // limit_side_len, limit_type=min
  static const _detThresh = 0.3;
  static const _unclip = 1.6;
  static const _recH = 48;
  static const _detTileHeight = 1024;
  static const _detTileOverlap = 96;
  static const _recBatch = 12;
  static const _recConcurrency = 3;

  OrtSession? _det;
  OrtSession? _rec;
  List<String>? _dict;
  String _detIn = 'x';
  String _recIn = 'x';

  PpocrWorker? _worker;
  bool _cancelled = false;

  bool get ready => _det != null && _rec != null && _dict != null;

  /// 平均识别置信度(最近一次 recognize),供上层参考。
  double lastAvgConfidence = 0;

  /// 最近一次识别图像的像素尺寸(几何解析需要 imageWidth)。
  int lastImageWidth = 0;
  int lastImageHeight = 0;

  Future<void> init() async {
    if (ready) return;
    final ort = OnnxRuntime();
    // 不设线程数时 ORT 移动端默认近似单线程,是识别耗时的第一大头。
    final opts = OrtSessionOptions(intraOpNumThreads: 4);
    _det = await ort.createSessionFromAsset(_detAsset, options: opts);
    _rec = await ort.createSessionFromAsset(_recAsset, options: opts);
    _detIn = _det!.inputNames.first;
    _recIn = _rec!.inputNames.first;
    final raw = await rootBundle.loadString(_dictAsset);
    // 字典文件是 CRLF 行尾:split('\n') 后每个字符条目会带尾部 '\r',
    // CTC 拼出的每个字都携带它 → UI 渲染成豆腐块、搜索 key 被污染。
    final chars = raw.split('\n').map((c) => c.replaceAll('\r', '')).toList();
    while (chars.isNotEmpty && chars.last.isEmpty) {
      chars.removeLast();
    }
    // PP-OCR CTC:idx0=blank,1..N=chars,末尾+空格
    _dict = [' ', ...chars, ' '];
  }

  Future<void> dispose() async {
    endSession();
    await _det?.close();
    await _rec?.close();
    _det = null;
    _rec = null;
  }

  /// 请求取消当前识别(在阶段边界生效,抛 [PpocrCancelled])。
  void cancel() => _cancelled = true;

  /// 释放 worker(及驻留原图)。识别 + [cropStrips] 用完后调用。
  void endSession() {
    _worker?.close();
    _worker = null;
  }

  /// 识别整张图 → OcrBlock 列表(text + 坐标)。
  Future<List<OcrBlock>> recognize(
    String imagePath, {
    PpocrStageProgress? onStage,
  }) async {
    if (!ready) await init();
    _cancelled = false;
    endSession();
    final worker = _worker = await PpocrWorker.spawn();

    onStage?.call('decode', 0, 1);
    final bytes = await File(imagePath).readAsBytes();
    final (w, h) = await worker.init(bytes);
    lastImageWidth = w;
    lastImageHeight = h;
    onStage?.call('decode', 1, 1);

    // ── det:分块流水线(worker 预处理下一块 ∥ ONNX 推理当前块)──
    final ranges = <List<int>>[];
    var top = 0;
    while (top < h) {
      final bottom = math.min(top + _detTileHeight, h);
      ranges.add([top, bottom]);
      if (bottom == h) break;
      top = bottom - _detTileOverlap;
    }
    onStage?.call('det', 0, ranges.length);

    final boxes = <List<int>>[];
    Future<DetPrep>? prepF = worker.detPrep(
      top: ranges[0][0],
      bottom: ranges[0][1],
      detSide: _detSide,
      mean: _mean,
      std: _std,
    );
    for (var i = 0; i < ranges.length; i++) {
      _checkCancel();
      final prep = await prepF!;
      prepF = i + 1 < ranges.length
          ? worker.detPrep(
              top: ranges[i + 1][0],
              bottom: ranges[i + 1][1],
              detSide: _detSide,
              mean: _mean,
              std: _std,
            )
          : null;

      final inVal =
          await OrtValue.fromList(prep.input, [1, 3, prep.rh, prep.rw]);
      try {
        final out = await _det!.run({_detIn: inVal});
        try {
          final probList = await out.values.first.asFlattenedList();
          final probs = Float32List(probList.length);
          for (var k = 0; k < probs.length; k++) {
            probs[k] = (probList[k] as num).toDouble();
          }
          final tileBoxes = await worker.detPost(
            probs: probs,
            rw: prep.rw,
            rh: prep.rh,
            tileW: prep.tileW,
            tileH: prep.tileH,
            yOffset: ranges[i][0],
            thresh: _detThresh,
            unclip: _unclip,
          );
          boxes.addAll(tileBoxes);
        } finally {
          for (final value in out.values) {
            await value.dispose();
          }
        }
      } finally {
        await inVal.dispose();
      }
      onStage?.call('det', i + 1, ranges.length);
    }

    final deduped = _deduplicateBoxes(boxes)
        .where((b) => b[2] - b[0] >= 4 && b[3] - b[1] >= 4)
        .toList();

    // ── rec:批量预处理 + 有限并发推理 ──
    onStage?.call('rec', 0, deduped.length);
    final blocks = <OcrBlock>[];
    final confs = <double>[];
    var done = 0;

    Future<List<RecPrep>>? recPrepF = deduped.isEmpty
        ? null
        : worker.recPrepBatch(
            boxes: deduped.sublist(0, math.min(_recBatch, deduped.length)),
            recH: _recH,
          );
    for (var s = 0; s < deduped.length; s += _recBatch) {
      _checkCancel();
      final cur = await recPrepF!;
      final nextStart = s + _recBatch;
      recPrepF = nextStart < deduped.length
          ? worker.recPrepBatch(
              boxes: deduped.sublist(
                  nextStart, math.min(nextStart + _recBatch, deduped.length)),
              recH: _recH,
            )
          : null;

      final slice = deduped.sublist(s, math.min(nextStart, deduped.length));
      final results = List<(String, double)?>.filled(cur.length, null);
      var idx = 0;
      Future<void> pump() async {
        while (true) {
          final k = idx++;
          if (k >= cur.length) return;
          results[k] = await _runRec(cur[k]);
          done++;
          onStage?.call('rec', done, deduped.length);
        }
      }

      await Future.wait(
          List.generate(_recConcurrency, (_) => pump(), growable: false));

      for (var k = 0; k < cur.length; k++) {
        final r = results[k];
        if (r == null) continue;
        final text = r.$1.trim();
        if (text.isEmpty) continue;
        confs.add(r.$2);
        final b = slice[k];
        blocks.add(OcrBlock(
          text: text,
          left: b[0].toDouble(),
          top: b[1].toDouble(),
          right: b[2].toDouble(),
          bottom: b[3].toDouble(),
        ));
      }
    }

    lastAvgConfidence =
        confs.isEmpty ? 0 : confs.reduce((a, b) => a + b) / confs.length;
    debugPrint(
        '[OCR] PP-OCR 识别 ${blocks.length} 块,平均置信度 ${lastAvgConfidence.toStringAsFixed(2)}');
    return blocks;
  }

  /// 从驻留原图裁「行对照条」(识别之后、endSession 之前调用)。
  Future<List<Uint8List>> cropStrips(
    List<List<double>> ranges, {
    int targetWidth = 720,
    int quality = 75,
  }) async {
    final worker = _worker;
    if (worker == null || ranges.isEmpty) return const [];
    return worker.cropStrips(
        ranges: ranges, targetWidth: targetWidth, quality: quality);
  }

  void _checkCancel() {
    if (_cancelled) {
      endSession();
      throw const PpocrCancelled();
    }
  }

  Future<(String, double)> _runRec(RecPrep prep) async {
    final inVal =
        await OrtValue.fromList(prep.input, [1, 3, _recH, prep.width]);
    try {
      final out = await _rec!.run({_recIn: inVal});
      try {
        final ov = out.values.first;
        final shape = ov.shape; // [1, T, C]
        final t = shape[1], c = shape[2];
        final flat = await ov.asFlattenedList();
        final dict = _dict!;
        final sb = StringBuffer();
        final probs = <double>[];
        var prev = -1;
        for (var ti = 0; ti < t; ti++) {
          final base = ti * c;
          var best = 0;
          var bestV = flat[base] as num;
          for (var ci = 1; ci < c; ci++) {
            final v = flat[base + ci] as num;
            if (v > bestV) {
              bestV = v;
              best = ci;
            }
          }
          if (best != 0 && best != prev && best < dict.length) {
            sb.write(dict[best]);
            probs.add(bestV.toDouble());
          }
          prev = best;
        }
        final conf =
            probs.isEmpty ? 0.0 : probs.reduce((a, b) => a + b) / probs.length;
        return (sb.toString(), conf);
      } finally {
        for (final value in out.values) {
          await value.dispose();
        }
      }
    } finally {
      await inVal.dispose();
    }
  }

  List<List<int>> _deduplicateBoxes(List<List<int>> boxes) {
    boxes.sort((a, b) {
      final y = a[1].compareTo(b[1]);
      return y != 0 ? y : a[0].compareTo(b[0]);
    });
    final kept = <List<int>>[];
    for (final candidate in boxes) {
      final duplicate = kept.any(
        (existing) => _intersectionOverMinArea(existing, candidate) >= 0.6,
      );
      if (!duplicate) kept.add(candidate);
    }
    return kept;
  }

  double _intersectionOverMinArea(List<int> a, List<int> b) {
    final left = math.max(a[0], b[0]);
    final top = math.max(a[1], b[1]);
    final right = math.min(a[2], b[2]);
    final bottom = math.min(a[3], b[3]);
    if (right <= left || bottom <= top) return 0;
    final intersection = (right - left) * (bottom - top);
    final areaA = (a[2] - a[0]) * (a[3] - a[1]);
    final areaB = (b[2] - b[0]) * (b[3] - b[1]);
    final minArea = math.min(areaA, areaB);
    return minArea <= 0 ? 0 : intersection / minArea;
  }
}
