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
  // 批张量宽度预算:n×wmax ≤ 此值。宽度排序后同批宽度相近,但超宽名字行
  // (rw 可到 2000)若与窄数字块同批,padding 无效卷积 + [n,T,6625] 输出
  // 会把内存与耗时一起撑爆——预算把宽块自动挤成小批。
  static const _recWidthBudget = 3840;

  OrtSession? _det;
  OrtSession? _rec;
  List<String>? _dict;
  String _detIn = 'x';
  String _recIn = 'x';

  PpocrWorker? _worker;
  bool _cancelled = false;

  /// rec 模型是否接受动态 batch(n>1)。首次失败即回退逐条并不再尝试。
  bool _recBatchRunSupported = true;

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
    final totalWatch = Stopwatch()..start();
    final bytes = await File(imagePath).readAsBytes();
    final (w, h) = await worker.init(bytes);
    lastImageWidth = w;
    lastImageHeight = h;
    onStage?.call('decode', 1, 1);
    final decodeMs = totalWatch.elapsedMilliseconds;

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
    final detMs = totalWatch.elapsedMilliseconds - decodeMs;

    // ── rec:宽度排序 → 自适应分批 → [n,3,48,wmax] 批量推理 → CTC 在 worker ──
    // 旧版逐块 session.run + 3 路伪并发(插件串行化,并发没赚到时间)、
    // CTC argmax(每块 ~T×6625 次比较)全在主 isolate。现在:
    // 批张量一次推理砍掉逐块调度开销,argmax/CTC 全部移入 worker。
    onStage?.call('rec', 0, deduped.length);
    final blocks = <OcrBlock>[];
    final confs = <double>[];
    var done = 0;
    final recWatch = Stopwatch()..start();

    int predW(List<int> b) {
      final w = b[2] - b[0], h = b[3] - b[1];
      return math.max(16, math.min(2000, (w * _recH / h).round()));
    }

    // 按预估宽度排序,同批宽度相近 → padding 最少
    final order = List<int>.generate(deduped.length, (i) => i)
      ..sort((a, b) => predW(deduped[a]).compareTo(predW(deduped[b])));

    // 自适应分批:条数 ≤ _recBatch 且 n×wmax ≤ 预算
    final batchIdx = <List<int>>[];
    {
      var cur = <int>[];
      var curMax = 0;
      for (final oi in order) {
        final pw = math.max(curMax, predW(deduped[oi]));
        if (cur.isNotEmpty &&
            (cur.length >= _recBatch ||
                (cur.length + 1) * pw > _recWidthBudget)) {
          batchIdx.add(cur);
          cur = <int>[];
          curMax = 0;
        }
        cur.add(oi);
        curMax = math.max(curMax, predW(deduped[oi]));
      }
      if (cur.isNotEmpty) batchIdx.add(cur);
    }

    final texts = List<String?>.filled(deduped.length, null);
    final cropConfs = Float64List(deduped.length);

    Future<RecBatchPrep>? recPrepF = batchIdx.isEmpty
        ? null
        : worker.recPrepBatch(
            boxes: [for (final i in batchIdx[0]) deduped[i]], recH: _recH);
    for (var bi = 0; bi < batchIdx.length; bi++) {
      _checkCancel();
      final cur = await recPrepF!;
      recPrepF = bi + 1 < batchIdx.length
          ? worker.recPrepBatch(
              boxes: [for (final i in batchIdx[bi + 1]) deduped[i]],
              recH: _recH)
          : null;

      final (flat, t, c) = await _runRecBatch(cur);
      if (t == 0 || c == 0) continue;
      final decoded = await worker.ctcDecodeBatch(
        flat: flat,
        n: cur.n,
        t: t,
        c: c,
        dictLen: _dict!.length,
      );
      final dict = _dict!;
      for (var k = 0; k < cur.n; k++) {
        final orig = batchIdx[bi][k];
        final cr = decoded[k];
        final sb = StringBuffer();
        for (final ci in cr.indices) {
          sb.write(dict[ci]);
        }
        texts[orig] = sb.toString();
        cropConfs[orig] = cr.probs.isEmpty
            ? 0
            : cr.probs.reduce((a, b) => a + b) / cr.probs.length;
      }
      done += cur.n;
      onStage?.call('rec', done, deduped.length);
    }

    // 按原框顺序组装(排序只影响推理批次,不影响输出顺序)
    for (var i = 0; i < deduped.length; i++) {
      final text = (texts[i] ?? '').trim();
      if (text.isEmpty) continue;
      confs.add(cropConfs[i]);
      final b = deduped[i];
      blocks.add(OcrBlock(
        text: text,
        left: b[0].toDouble(),
        top: b[1].toDouble(),
        right: b[2].toDouble(),
        bottom: b[3].toDouble(),
      ));
    }
    recWatch.stop();

    lastAvgConfidence =
        confs.isEmpty ? 0 : confs.reduce((a, b) => a + b) / confs.length;
    debugPrint(
        '[OCR] PP-OCR 识别 ${blocks.length} 块,平均置信度 ${lastAvgConfidence.toStringAsFixed(2)},'
        '耗时 decode ${decodeMs}ms + det ${detMs}ms + rec ${recWatch.elapsedMilliseconds}ms'
        '/${batchIdx.length}批(批量推理=${_recBatchRunSupported ? "开" : "回退逐条"})');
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

  /// 跑一批 [n,3,recH,wmax]。批量推理可用时单次 session.run;
  /// rec 模型不接受动态 batch 时回退逐条(切同一填充缓冲,输出拼接),
  /// 两条路径产物一致:展平的 [n,T,C] 概率 + (T, C)。
  Future<(Float32List, int, int)> _runRecBatch(RecBatchPrep prep) async {
    final perCrop = 3 * _recH * prep.wmax;

    if (_recBatchRunSupported && prep.n > 1) {
      try {
        final inVal = await OrtValue.fromList(
            prep.batch, [prep.n, 3, _recH, prep.wmax]);
        try {
          final out = await _rec!.run({_recIn: inVal});
          try {
            final ov = out.values.first;
            final shape = ov.shape; // [n, T, C]
            final flat = _asFloat32(await ov.asFlattenedList());
            return (flat, shape[1], shape[2]);
          } finally {
            for (final value in out.values) {
              await value.dispose();
            }
          }
        } finally {
          await inVal.dispose();
        }
      } catch (e) {
        _recBatchRunSupported = false;
        debugPrint('[OCR] rec 批量推理不可用,回退逐条: $e');
      }
    }

    // 逐条回退:同一填充缓冲切片,wmax 相同 → 各条输出 T 相同,可拼接
    Float32List? all;
    var t = 0, c = 0;
    for (var k = 0; k < prep.n; k++) {
      final slice = prep.batch.sublist(k * perCrop, (k + 1) * perCrop);
      final inVal = await OrtValue.fromList(slice, [1, 3, _recH, prep.wmax]);
      try {
        final out = await _rec!.run({_recIn: inVal});
        try {
          final ov = out.values.first;
          final shape = ov.shape; // [1, T, C]
          final flat = _asFloat32(await ov.asFlattenedList());
          if (all == null) {
            t = shape[1];
            c = shape[2];
            all = Float32List(prep.n * t * c);
          }
          all.setRange(k * t * c, (k + 1) * t * c, flat);
        } finally {
          for (final value in out.values) {
            await value.dispose();
          }
        }
      } finally {
        await inVal.dispose();
      }
    }
    return (all ?? Float32List(0), t, c);
  }

  /// asFlattenedList 的返回可能是原生透传的 Float32List(零转换),
  /// 也可能是装箱 List<num>(逐元素转);两种都归一到 Float32List。
  static Float32List _asFloat32(List<dynamic> flat) {
    if (flat is Float32List) return flat;
    final out = Float32List(flat.length);
    for (var i = 0; i < out.length; i++) {
      out[i] = (flat[i] as num).toDouble();
    }
    return out;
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
