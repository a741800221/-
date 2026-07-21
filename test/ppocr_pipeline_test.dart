import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/ocr_service.dart';

/// PP-OCR 端侧管线回归测试。
///
/// `test/fixtures/ocr/blocks_myref/*.json` 是**自写 Dart 前后处理算法**
/// (膨胀+DB unclip+BFS 连通域+CTC,见 tools/ppocr_reference_pipeline.py)
/// 在 5 张真机源图上的 det+rec 输出,喂几何解析器。
///
/// 锁死:PP-OCR 路径质量不得回退——0 真乱码名、关键持仓命中≥4/5、捞取≥20。
/// 与 ML Kit 基线(test/geometry_parser_test.dart 用 blocks/)对照:PP-OCR
/// 消除了 ML Kit 的整行乱码(华夏电网±颗FTE於体?。 等 3 条 → 0 条)。
void main() {
  final expected = jsonDecode(
    File('test/fixtures/ocr/source_images/expected_key_holdings_by_image.json')
        .readAsStringSync(),
  ) as Map<String, dynamic>;

  List<OcrBlock> loadBlocks(String fixture) {
    final d = jsonDecode(
      File('test/fixtures/ocr/blocks_myref/$fixture.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    return (d['lines'] as List)
        .map((e) => OcrBlock(
              text: e['text'] as String,
              left: (e['left'] as num).toDouble(),
              top: (e['top'] as num).toDouble(),
              right: (e['right'] as num).toDouble(),
              bottom: (e['bottom'] as num).toDouble(),
            ))
        .toList();
  }

  double widthOf(String fixture) => ((jsonDecode(
          File('test/fixtures/ocr/blocks_myref/$fixture.json').readAsStringSync())
      as Map<String, dynamic>)['imageWidth'] as num).toDouble();

  const fixtureToKey = {
    '08_163_25': '08_163_25.jpg',
    '3bb9de': '3bb9de3ae13f15e4255b8325a7eefd7f.jpg',
    '7-06-2': '7-06-2.jpg',
    '7-06': '7-06.jpg',
    'wechat': 'wechat_20260521103815_195_25.jpg',
  };

  // 真基金名绝不出现的乱码字符(ML Kit 整行乱码的指纹)
  final junk = RegExp(r'[±?。？！於颗圍皇菜垒眉黎動教乐箱体]');

  group('PP-OCR 端侧管线 · 几何解析', () {
    for (final entry in fixtureToKey.entries) {
      final fixture = entry.key;
      final key = entry.value;

      test('$fixture: 捞取≥20 且无真乱码', () {
        final holdings = OcrService.applyFinalNameCorrections(
          AlipayGeometryParser.parse(loadBlocks(fixture),
              imageWidth: widthOf(fixture)),
        );
        expect(holdings.length, greaterThanOrEqualTo(20),
            reason: '$fixture 捞取过少: ${holdings.length}');
        for (final h in holdings) {
          expect(junk.hasMatch(h.name), isFalse,
              reason: '$fixture 出现真乱码名: ${h.name}');
        }
      });

      test('$fixture: 关键持仓命中≥4/5', () {
        final holdings = OcrService.applyFinalNameCorrections(
          AlipayGeometryParser.parse(loadBlocks(fixture),
              imageWidth: widthOf(fixture)),
        );
        final keyHoldings =
            (expected[key]['key_holdings'] as List).cast<Map<String, dynamic>>();
        var hit = 0;
        for (final kh in keyHoldings) {
          final name = kh['name'] as String;
          final amount = (kh['amount'] as num).toDouble();
          if (holdings
              .any((h) => h.name == name && (h.amount - amount).abs() < 0.01)) {
            hit++;
          }
        }
        expect(hit, greaterThanOrEqualTo(4),
            reason: '$fixture 关键命中 $hit/5');
      });
    }
  });
}
