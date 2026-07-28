import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/ocr/ppocr/ctc.dart';

/// 构造 [n,t,c] 概率张量:spec[n][t] = (argmax索引, 概率),其余槽位填极小值。
Float32List _probs(List<List<(int, double)>> spec, int c) {
  final n = spec.length, t = spec[0].length;
  final flat = Float32List(n * t * c); // 默认 0
  for (var k = 0; k < n; k++) {
    for (var ti = 0; ti < t; ti++) {
      final (idx, p) = spec[k][ti];
      // 其他槽位设为 -1,保证指定槽位必是 argmax(包括 blank=0 的场景)
      final base = k * t * c + ti * c;
      for (var ci = 0; ci < c; ci++) {
        flat[base + ci] = -1;
      }
      flat[base + idx] = p;
    }
  }
  return flat;
}

void main() {
  group('ctcGreedyDecodeBatch', () {
    test('基本折叠:blank 跳过、连续重复合并', () {
      // 时序: 5 5 0 5 3 3 → "5 5 3"?不对:5,5 折叠成一个 5;0 是 blank;
      // 0 之后的 5 与 prev(0) 不同 → 再发一个 5;3,3 折叠 → 一个 3
      final flat = _probs([
        [(5, .9), (5, .8), (0, .9), (5, .7), (3, .6), (3, .5)],
      ], 10);
      final r = ctcGreedyDecodeBatch(flat, 1, 6, 10, 10);
      expect(r, hasLength(1));
      expect(r[0].indices, [5, 5, 3]);
      expect(r[0].probs, hasLength(3));
      expect(r[0].probs[0], closeTo(.9, 1e-6));
      expect(r[0].probs[1], closeTo(.7, 1e-6));
      expect(r[0].probs[2], closeTo(.6, 1e-6));
    });

    test('全 blank → 空输出', () {
      final flat = _probs([
        [(0, .9), (0, .9), (0, .9)],
      ], 4);
      final r = ctcGreedyDecodeBatch(flat, 1, 3, 4, 4);
      expect(r[0].indices, isEmpty);
      expect(r[0].probs, isEmpty);
    });

    test('索引越界 dictLen 之外:跳过但仍更新 prev(与单块版语义一致)', () {
      // dictLen=6,时序: 7 7 5 → 7 越界跳过;5 与 prev(7) 不同 → 发 5
      final flat = _probs([
        [(7, .9), (7, .9), (5, .8)],
      ], 10);
      final r = ctcGreedyDecodeBatch(flat, 1, 3, 10, 6);
      expect(r[0].indices, [5]);
    });

    test('多裁剪条批量:各条独立解码,偏移不串位', () {
      final flat = _probs([
        [(1, .9), (0, .9), (2, .8)],
        [(3, .7), (3, .6), (0, .9)],
        [(0, .9), (4, .5), (4, .4)],
      ], 6);
      final r = ctcGreedyDecodeBatch(flat, 3, 3, 6, 6);
      expect(r[0].indices, [1, 2]);
      expect(r[1].indices, [3]);
      expect(r[1].probs[0], closeTo(.7, 1e-6)); // 取首次出现的概率
      expect(r[2].indices, [4]);
    });

    test('相邻重复被 blank 隔开时各发一次(CTC 语义)', () {
      final flat = _probs([
        [(2, .9), (0, .9), (2, .8), (0, .9), (2, .7)],
      ], 4);
      final r = ctcGreedyDecodeBatch(flat, 1, 5, 4, 4);
      expect(r[0].indices, [2, 2, 2]);
    });
  });
}
