import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/ocr_service.dart';

/// 几何解析器验收测试。
///
/// 用 5 张真机截图的 ML Kit block 原始数据（test/fixtures/ocr/blocks/*.json）
/// 喂新解析器，对照 expected_key_holdings_by_image.json 的关键持仓断言。
/// 这是取代 V8/V9 的新解析器的安全网：换图/改逻辑若名字或金额回退即报警。
void main() {
  final expected = jsonDecode(
    File('test/fixtures/ocr/source_images/expected_key_holdings_by_image.json')
        .readAsStringSync(),
  ) as Map<String, dynamic>;

  List<OcrBlock> loadBlocks(String fixture) {
    final d = jsonDecode(
      File('test/fixtures/ocr/blocks/$fixture.json').readAsStringSync(),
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

  double imageWidthOf(String fixture) {
    final d = jsonDecode(
      File('test/fixtures/ocr/blocks/$fixture.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    return (d['imageWidth'] as num).toDouble();
  }

  // fixture 文件名 → expected 清单里的图片键
  const fixtureToKey = {
    '08_163_25': '08_163_25.jpg',
    '3bb9de': '3bb9de3ae13f15e4255b8325a7eefd7f.jpg',
    '7-06-2': '7-06-2.jpg',
    '7-06': '7-06.jpg',
    'wechat': 'wechat_20260521103815_195_25.jpg',
  };

  group('几何解析器 · 真机 block fixture', () {
    for (final entry in fixtureToKey.entries) {
      final fixture = entry.key;
      final key = entry.value;

      test('$fixture: 解析出合理数量的持仓且无空名', () {
        final holdings = AlipayGeometryParser.parse(loadBlocks(fixture),
            imageWidth: imageWidthOf(fixture));
        // 每张图都是 18~22 只基金。金额锚法（2026-07-14）修掉了收益率锚缺失
        // 导致的相邻基金合并丢失，实测各图捞到 21~24 只；下限设 20 作护栏，
        // 若退回收益率锚的合并 bug（会掉到 ~17）即报警。
        expect(holdings.length, greaterThanOrEqualTo(20),
            reason: '$fixture 识别条数过少（疑似相邻基金合并丢失）: ${holdings.length}');
        for (final h in holdings) {
          expect(h.name.trim(), isNotEmpty);
          expect(h.name.contains('%'), isFalse, reason: '名字不应含%: ${h.name}');
          expect(h.amount, greaterThan(0), reason: '金额应为正: ${h.name}');
        }
      });

      test('$fixture: 关键持仓命中（名字完整 + 金额正确）', () {
        final holdings = AlipayGeometryParser.parse(loadBlocks(fixture),
            imageWidth: imageWidthOf(fixture));
        final keyHoldings =
            (expected[key]['key_holdings'] as List).cast<Map<String, dynamic>>();

        var hit = 0;
        final misses = <String>[];
        for (final kh in keyHoldings) {
          final name = kh['name'] as String;
          final amount = (kh['amount'] as num).toDouble();
          final match = holdings.where((h) => h.name == name).toList();
          if (match.isNotEmpty && (match.first.amount - amount).abs() < 0.01) {
            hit++;
          } else {
            final near = holdings
                .where((h) => (h.amount - amount).abs() < 0.01)
                .map((h) => '"${h.name}"')
                .join('/');
            misses.add('期望"$name"@$amount，实际金额匹配到:[$near]');
          }
        }
        // 关键持仓 5 只，几何法目标：≥4 只完整命中（名字+金额都对）。
        expect(hit, greaterThanOrEqualTo(4),
            reason: '$fixture 关键持仓命中 $hit/5\n  ${misses.join("\n  ")}');
      });
    }
  });
}
