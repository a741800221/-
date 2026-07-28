import 'dart:async';
import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'ctc.dart';

/// PP-OCR 的图像工作 isolate。
///
/// 主 isolate 只负责 ONNX session.run(platform channel,本身异步不卡 UI);
/// 所有纯 Dart 重活——大图解码、逐像素归一化、DB 后处理(膨胀+BFS)、
/// 行裁剪条 JPEG 编码——都在这里跑,避免识别期间 UI 掉帧。
///
/// 协议:主侧顺序发请求,worker 串行处理,应答按发送顺序返回,
/// 主侧用 FIFO Completer 队列配对。大数组走 TransferableTypedData 零拷贝。
class PpocrWorker {
  PpocrWorker._(this._toWorker, this._fromWorker, this._isolate) {
    _fromWorker.listen((msg) {
      if (_pending.isNotEmpty) {
        _pending.removeFirst().complete(msg as Map<dynamic, dynamic>);
      }
    });
  }

  final SendPort _toWorker;
  final ReceivePort _fromWorker;
  final Isolate _isolate;
  final Queue<Completer<Map<dynamic, dynamic>>> _pending = Queue();

  static Future<PpocrWorker> spawn() async {
    final ready = ReceivePort();
    final isolate = await Isolate.spawn(_workerMain, ready.sendPort);
    final fromWorker = ReceivePort();
    final toWorker = await ready.first as SendPort;
    toWorker.send(fromWorker.sendPort);
    ready.close();
    return PpocrWorker._(toWorker, fromWorker, isolate);
  }

  Future<Map<dynamic, dynamic>> _request(Map<String, dynamic> msg) {
    final c = Completer<Map<dynamic, dynamic>>();
    _pending.add(c);
    _toWorker.send(msg);
    return c.future;
  }

  /// 解码原图并驻留在 worker。返回 (width, height)。
  Future<(int, int)> init(Uint8List bytes) async {
    final r = await _request({
      'cmd': 'init',
      'bytes': TransferableTypedData.fromList([bytes]),
    });
    if (r['ok'] != 1) throw StateError('图片解码失败');
    return (r['w'] as int, r['h'] as int);
  }

  /// det 分块前处理:裁 tile → resize(32 对齐) → 归一化。
  Future<DetPrep> detPrep({
    required int top,
    required int bottom,
    required int detSide,
    required List<double> mean,
    required List<double> std,
  }) async {
    final r = await _request({
      'cmd': 'detPrep',
      'top': top,
      'bottom': bottom,
      'detSide': detSide,
      'mean': mean,
      'std': std,
    });
    return DetPrep(
      input: (r['input'] as TransferableTypedData)
          .materialize()
          .asFloat32List(),
      rw: r['rw'] as int,
      rh: r['rh'] as int,
      tileW: r['tileW'] as int,
      tileH: r['tileH'] as int,
    );
  }

  /// det 后处理:概率图 → 阈值 → 膨胀 → BFS 连通域 → unclip → 原图坐标框。
  Future<List<List<int>>> detPost({
    required Float32List probs,
    required int rw,
    required int rh,
    required int tileW,
    required int tileH,
    required int yOffset,
    required double thresh,
    required double unclip,
  }) async {
    final r = await _request({
      'cmd': 'detPost',
      'probs': TransferableTypedData.fromList([probs]),
      'rw': rw,
      'rh': rh,
      'tileW': tileW,
      'tileH': tileH,
      'yOffset': yOffset,
      'thresh': thresh,
      'unclip': unclip,
    });
    return (r['boxes'] as List)
        .map((b) => (b as List).cast<int>())
        .toList();
  }

  /// rec 批量前处理:每框裁剪 → resize 48×W → 归一化,并直接组装成
  /// 单个填充对齐的批张量 [n,3,recH,wmax](零填充=归一化后的中灰)。
  Future<RecBatchPrep> recPrepBatch({
    required List<List<int>> boxes,
    required int recH,
  }) async {
    final r = await _request({
      'cmd': 'recPrep',
      'boxes': boxes,
      'recH': recH,
    });
    return RecBatchPrep(
      batch: (r['batch'] as TransferableTypedData)
          .materialize()
          .asFloat32List(),
      n: r['n'] as int,
      wmax: r['wmax'] as int,
    );
  }

  /// 批量 CTC 贪心解码(识别管线最重的纯 CPU 段,argmax n×t×c 次)。
  /// 返回每个裁剪条的字典索引序列 + 概率;字符串组装由持有字典的主侧做。
  Future<List<CtcCrop>> ctcDecodeBatch({
    required Float32List flat,
    required int n,
    required int t,
    required int c,
    required int dictLen,
  }) async {
    final r = await _request({
      'cmd': 'ctc',
      'flat': TransferableTypedData.fromList([flat]),
      'n': n,
      't': t,
      'c': c,
      'dictLen': dictLen,
    });
    final idxs = r['idxs'] as List;
    final probs = r['probs'] as List;
    return [
      for (var i = 0; i < idxs.length; i++)
        CtcCrop(
          (idxs[i] as TransferableTypedData).materialize().asInt32List(),
          (probs[i] as TransferableTypedData).materialize().asFloat32List(),
        ),
    ];
  }

  /// 裁「原图对照条」:每个 [top,bottom] 区间全宽裁剪 → 缩放 → JPEG。
  Future<List<Uint8List>> cropStrips({
    required List<List<double>> ranges,
    required int targetWidth,
    required int quality,
  }) async {
    final r = await _request({
      'cmd': 'strips',
      'ranges': ranges,
      'targetWidth': targetWidth,
      'quality': quality,
    });
    return (r['jpegs'] as List)
        .map((t) =>
            Uint8List.fromList((t as TransferableTypedData).materialize().asUint8List()))
        .toList();
  }

  void close() {
    _toWorker.send({'cmd': 'close'});
    _fromWorker.close();
    _isolate.kill(priority: Isolate.beforeNextEvent);
  }

  // ── worker 侧 ─────────────────────────────────────────────

  static void _workerMain(SendPort ready) {
    final inbox = ReceivePort();
    ready.send(inbox.sendPort);
    SendPort? out;
    img.Image? src;

    inbox.listen((msg) {
      if (msg is SendPort) {
        out = msg;
        return;
      }
      final m = msg as Map<dynamic, dynamic>;
      switch (m['cmd'] as String) {
        case 'init':
          final bytes =
              (m['bytes'] as TransferableTypedData).materialize().asUint8List();
          src = img.decodeImage(bytes);
          out!.send(src == null
              ? {'ok': 0}
              : {'ok': 1, 'w': src!.width, 'h': src!.height});
          break;

        case 'detPrep':
          final s = src!;
          final top = m['top'] as int, bottom = m['bottom'] as int;
          final tile = img.copyCrop(s,
              x: 0, y: top, width: s.width, height: bottom - top);
          final detSide = m['detSide'] as int;
          final mean = (m['mean'] as List).cast<double>();
          final std = (m['std'] as List).cast<double>();
          final w = tile.width, h = tile.height;
          final ratio = math.max(detSide / math.min(w, h), 1.0);
          var rw = (((w * ratio) / 32).round()) * 32;
          var rh = (((h * ratio) / 32).round()) * 32;
          rw = math.max(rw, 32);
          rh = math.max(rh, 32);
          final resized = img.copyResize(tile,
              width: rw, height: rh, interpolation: img.Interpolation.linear);
          final input = Float32List(3 * rh * rw);
          final planeC = rh * rw;
          for (var y = 0; y < rh; y++) {
            for (var x = 0; x < rw; x++) {
              final p = resized.getPixel(x, y);
              final idx = y * rw + x;
              input[idx] = (p.r / 255.0 - mean[0]) / std[0];
              input[planeC + idx] = (p.g / 255.0 - mean[1]) / std[1];
              input[2 * planeC + idx] = (p.b / 255.0 - mean[2]) / std[2];
            }
          }
          out!.send({
            'input': TransferableTypedData.fromList([input]),
            'rw': rw,
            'rh': rh,
            'tileW': w,
            'tileH': h,
          });
          break;

        case 'detPost':
          final probs =
              (m['probs'] as TransferableTypedData).materialize().asFloat32List();
          final rw = m['rw'] as int, rh = m['rh'] as int;
          final tileW = m['tileW'] as int, tileH = m['tileH'] as int;
          final yOffset = m['yOffset'] as int;
          final thresh = m['thresh'] as double;
          final unclip = m['unclip'] as double;
          final bin = Uint8List(rh * rw);
          for (var i = 0; i < bin.length; i++) {
            if (probs[i] > thresh) bin[i] = 1;
          }
          final dil = _dilate(bin, rw, rh);
          final comps = _bfsBoxes(dil, rw, rh);
          final sx = tileW / rw, sy = tileH / rh;
          final boxes = <List<int>>[];
          for (final c in comps) {
            final minx = c[0], miny = c[1], maxx = c[2], maxy = c[3], n = c[4];
            if (n < 8) continue;
            final bw = maxx - minx + 1, bh = maxy - miny + 1;
            if (bw < 3 || bh < 3) continue;
            final d = (bw * bh) * unclip / (2 * (bw + bh));
            final x0 = math.max(0, (minx - d)).toDouble();
            final y0 = math.max(0, (miny - d)).toDouble();
            final x1 = (maxx + d).toDouble();
            final y1 = (maxy + d).toDouble();
            boxes.add([
              (x0 * sx).floor(),
              (y0 * sy).floor() + yOffset,
              math.min(tileW, (x1 * sx).ceil()),
              math.min(tileH, (y1 * sy).ceil()) + yOffset,
            ]);
          }
          out!.send({'boxes': boxes});
          break;

        case 'recPrep':
          final s = src!;
          final boxes = (m['boxes'] as List)
              .map((b) => (b as List).cast<int>())
              .toList();
          final recH = m['recH'] as int;
          // 先算每框目标宽,取批内最大作为对齐宽度
          final rws = <int>[];
          var wmax = 16;
          for (final b in boxes) {
            final w = b[2] - b[0], h = b[3] - b[1];
            final rw = math.max(16, math.min(2000, (w * recH / h).round()));
            rws.add(rw);
            if (rw > wmax) wmax = rw;
          }
          final n = boxes.length;
          // 零初始化即填充:归一化 (x/255-0.5)/0.5 下 0 = 中灰,与
          // PaddleOCR 参考实现的批内右侧零填充一致
          final batch = Float32List(n * 3 * recH * wmax);
          final planeC = recH * wmax;
          for (var k = 0; k < n; k++) {
            final b = boxes[k];
            final w = b[2] - b[0], h = b[3] - b[1];
            final crop = img.copyCrop(s, x: b[0], y: b[1], width: w, height: h);
            final rw = rws[k];
            final resized = img.copyResize(crop,
                width: rw, height: recH, interpolation: img.Interpolation.linear);
            final base = k * 3 * planeC;
            for (var y = 0; y < recH; y++) {
              final rowBase = base + y * wmax;
              for (var x = 0; x < rw; x++) {
                final p = resized.getPixel(x, y);
                batch[rowBase + x] = (p.r / 255.0 - 0.5) / 0.5;
                batch[planeC + rowBase + x] = (p.g / 255.0 - 0.5) / 0.5;
                batch[2 * planeC + rowBase + x] = (p.b / 255.0 - 0.5) / 0.5;
              }
            }
          }
          out!.send({
            'batch': TransferableTypedData.fromList([batch]),
            'n': n,
            'wmax': wmax,
          });
          break;

        case 'ctc':
          final flat =
              (m['flat'] as TransferableTypedData).materialize().asFloat32List();
          final crops = ctcGreedyDecodeBatch(
            flat,
            m['n'] as int,
            m['t'] as int,
            m['c'] as int,
            m['dictLen'] as int,
          );
          out!.send({
            'idxs': [
              for (final cr in crops) TransferableTypedData.fromList([cr.indices])
            ],
            'probs': [
              for (final cr in crops) TransferableTypedData.fromList([cr.probs])
            ],
          });
          break;

        case 'strips':
          final s = src!;
          final ranges = (m['ranges'] as List)
              .map((r) => (r as List).cast<double>())
              .toList();
          final targetWidth = m['targetWidth'] as int;
          final quality = m['quality'] as int;
          final jpegs = <TransferableTypedData>[];
          for (final r in ranges) {
            final top = r[0].floor().clamp(0, s.height - 1);
            final bottom = r[1].ceil().clamp(top + 1, s.height);
            var strip = img.copyCrop(s,
                x: 0, y: top, width: s.width, height: bottom - top);
            if (strip.width > targetWidth) {
              strip = img.copyResize(strip,
                  width: targetWidth,
                  interpolation: img.Interpolation.average);
            }
            jpegs.add(TransferableTypedData.fromList(
                [Uint8List.fromList(img.encodeJpg(strip, quality: quality))]));
          }
          out!.send({'jpegs': jpegs});
          break;

        case 'close':
          inbox.close();
          break;
      }
    });
  }

  /// 4 邻域膨胀(近似 use_dilation)。
  static Uint8List _dilate(Uint8List b, int w, int h) {
    final o = Uint8List.fromList(b);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        if (b[y * w + x] == 0) continue;
        if (x > 0) o[y * w + x - 1] = 1;
        if (x < w - 1) o[y * w + x + 1] = 1;
        if (y > 0) o[(y - 1) * w + x] = 1;
        if (y < h - 1) o[(y + 1) * w + x] = 1;
      }
    }
    return o;
  }

  /// BFS 连通域(4 邻域)→ 每域 [minx,miny,maxx,maxy,size]。
  static List<List<int>> _bfsBoxes(Uint8List b, int w, int h) {
    final seen = Uint8List(w * h);
    final out = <List<int>>[];
    final qx = Int32List(w * h);
    final qy = Int32List(w * h);
    for (var sy = 0; sy < h; sy++) {
      for (var sx = 0; sx < w; sx++) {
        if (b[sy * w + sx] == 0 || seen[sy * w + sx] == 1) continue;
        var head = 0, tail = 0;
        qx[tail] = sx;
        qy[tail] = sy;
        tail++;
        seen[sy * w + sx] = 1;
        var minx = sx, maxx = sx, miny = sy, maxy = sy, n = 0;
        while (head < tail) {
          final cx = qx[head], cy = qy[head];
          head++;
          n++;
          if (cx < minx) minx = cx;
          if (cx > maxx) maxx = cx;
          if (cy < miny) miny = cy;
          if (cy > maxy) maxy = cy;
          const dxs = [1, -1, 0, 0];
          const dys = [0, 0, 1, -1];
          for (var k = 0; k < 4; k++) {
            final nx = cx + dxs[k], ny = cy + dys[k];
            if (nx < 0 || nx >= w || ny < 0 || ny >= h) continue;
            final ni = ny * w + nx;
            if (b[ni] == 1 && seen[ni] == 0) {
              seen[ni] = 1;
              qx[tail] = nx;
              qy[tail] = ny;
              tail++;
            }
          }
        }
        out.add([minx, miny, maxx, maxy, n]);
      }
    }
    return out;
  }
}

class DetPrep {
  final Float32List input;
  final int rw, rh, tileW, tileH;
  const DetPrep({
    required this.input,
    required this.rw,
    required this.rh,
    required this.tileW,
    required this.tileH,
  });
}

class RecBatchPrep {
  /// 填充对齐的批张量,布局 [n,3,recH,wmax],右侧零填充
  final Float32List batch;
  final int n;
  final int wmax;
  const RecBatchPrep({required this.batch, required this.n, required this.wmax});
}
