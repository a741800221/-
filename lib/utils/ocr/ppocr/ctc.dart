import 'dart:typed_data';

/// 单个裁剪条的 CTC 贪心解码结果:字典索引序列 + 各字符概率。
/// 字符串组装留给持有字典的调用方(worker 不需要知道字典内容)。
class CtcCrop {
  final Int32List indices;
  final Float32List probs;
  const CtcCrop(this.indices, this.probs);
}

/// 批量 CTC 贪心解码。
///
/// [flat] 是 rec 模型输出 [n, t, c] 的按行展平;对每个时间步取 argmax,
/// 折叠规则与单块版完全一致:blank(0) 跳过、与前一步重复跳过、
/// 索引越界([dictLen] 之外)跳过但仍更新 prev。
/// 这是识别管线里最重的纯 CPU 段(argmax n×t×c 次),必须跑在 worker。
List<CtcCrop> ctcGreedyDecodeBatch(
  Float32List flat,
  int n,
  int t,
  int c,
  int dictLen,
) {
  final out = <CtcCrop>[];
  for (var k = 0; k < n; k++) {
    final cropBase = k * t * c;
    final idxs = <int>[];
    final probs = <double>[];
    var prev = -1;
    for (var ti = 0; ti < t; ti++) {
      final base = cropBase + ti * c;
      var best = 0;
      var bestV = flat[base];
      for (var ci = 1; ci < c; ci++) {
        final v = flat[base + ci];
        if (v > bestV) {
          bestV = v;
          best = ci;
        }
      }
      if (best != 0 && best != prev && best < dictLen) {
        idxs.add(best);
        probs.add(bestV);
      }
      prev = best;
    }
    out.add(CtcCrop(
      Int32List.fromList(idxs),
      Float32List.fromList(probs),
    ));
  }
  return out;
}
