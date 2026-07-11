import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/ocr/fund_name_normalizer.dart';
import 'package:fund_app/utils/ocr/ocr_import_service.dart';
import 'package:fund_app/utils/ocr_service.dart';

/// OcrService 解析逻辑的特征测试（characterization test）。
///
/// 目的：在重构/拆分 ocr_service.dart 之前，用真实截图 OCR 样本锁住当前解析行为，
/// 保证后续拆分「不改变输出」。这些断言记录的是**当前实现的实际行为**，
/// 而非理想结果——已知存在的解析瑕疵（见下）也一并锁定，重构时若输出变化即报警。
///
/// 已知待修瑕疵（非本次重构引入，留待后续单独修复）：
/// - 部分折行基金名未完整拼接（如「广发中证500ETF联」缺「接(LOF)C」）
/// - 个别名带支付宝标签噪声（如「金选指数基金...」前缀）
///
/// 已修复：基金名误带 '%' 前缀（上一行涨跌幅 % 粘连）——见下方专门断言。
void main() {
  late List<RecognizedHolding> result;

  setUpAll(() {
    final text =
        File('test/fixtures/ocr/alipay_standard/raw.txt').readAsStringSync();
    result = OcrService.parseHoldingText(text);
  });

  group('支付宝持仓 OCR 解析（特征测试）', () {
    test('解析出 10 条持仓记录', () {
      expect(result.length, 10);
    });

    test('折行的基金名能正确拼接（东方阿尔法瑞享混 + 合C）', () {
      final first = result.first;
      expect(first.name, '东方阿尔法瑞享混合C');
      expect(first.amount, 197.12);
    });

    test('基金名不应残留 % 前缀（% 粘连 bug 回归）', () {
      for (final h in result) {
        expect(h.name.startsWith('%'), isFalse,
            reason: '基金名不应以 % 开头: "${h.name}"');
        expect(h.name.contains('%'), isFalse, reason: '基金名不应包含 %: "${h.name}"');
      }
      // 修复前为 "%广发远见智选混合"，修复后应为 "广发远见智选混合"
      expect(result.any((h) => h.name == '广发远见智选混合'), isTrue);
    });

    test('金额被正确提取为 double', () {
      for (final h in result) {
        expect(h.amount, greaterThan(0), reason: '每条持仓都应解析出正金额: ${h.name}');
      }
    });

    test('支付宝截图无基金代码，全部标记 needsCodeMatch', () {
      for (final h in result) {
        expect(h.code, isEmpty);
        expect(h.needsCodeMatch, isTrue);
      }
    });

    test('fixture 关键持仓必须命中', () {
      final expected = jsonDecode(
        File('test/fixtures/ocr/alipay_standard/expected_key_holdings.json')
            .readAsStringSync(),
      ) as List<dynamic>;

      for (final item in expected.cast<Map<String, dynamic>>()) {
        final matched = result.where((h) => h.name == item['name']).toList();
        expect(matched, isNotEmpty, reason: '应识别关键持仓: ${item['name']}');
        expect(matched.first.amount, item['amount']);
      }
    });

    test('V8 parser 输出锚点诊断信息', () {
      final text =
          File('test/fixtures/ocr/alipay_standard/raw.txt').readAsStringSync();
      final detailed = AlipayTextParser.parseDetailed(
        text.split(RegExp(r'\r?\n')).map((l) => l.trim()).toList(),
      );

      expect(detailed.holdings.length, result.length);
      expect(detailed.anchors, isNotEmpty);
      expect(detailed.fallbackAnchors, isNotEmpty);
      expect(detailed.usedLineIndices, isNotEmpty);
      expect(detailed.skippedLineIndices, isNotEmpty);
      expect(detailed.fallbackReason, isNull);
    });

    test('空文本返回空列表', () {
      expect(OcrService.parseHoldingText(''), isEmpty);
      expect(OcrService.parseHoldingText('   \n  \n'), isEmpty);
    });
  });

  group('OCR 解析择优', () {
    test('V9 少识别明显时回退 V8，避免坐标解析特调单图', () {
      final weakV9 = [
        RecognizedHolding(
          code: '',
          name: '东方阿尔法瑞享混合C',
          amount: 197.12,
          needsCodeMatch: true,
        ),
      ];
      final richerV8 = [
        ...weakV9,
        RecognizedHolding(
          code: '',
          name: '广发远见智选混合',
          amount: 370.38,
          needsCodeMatch: true,
        ),
        RecognizedHolding(
          code: '',
          name: '天弘中证全指通信设备指数A',
          amount: 111.73,
          needsCodeMatch: true,
        ),
      ];

      // 择优后统一过字形纠错（copyWith 重建），所以断言内容而非对象同一性
      final chosen = OcrService.chooseBestParseResult(
        v9Parsed: weakV9,
        v8Parsed: richerV8,
      );
      expect(chosen.map((h) => h.name), richerV8.map((h) => h.name));
      expect(chosen.map((h) => h.amount), richerV8.map((h) => h.amount));
    });

    test('V9 和 V8 条数接近时优先 V9', () {
      final v9 = [
        RecognizedHolding(
          code: '',
          name: '东方阿尔法瑞享混合C',
          amount: 197.12,
          holdingProfitRate: 12.64,
          needsCodeMatch: true,
        ),
        RecognizedHolding(
          code: '',
          name: '广发远见智选混合',
          amount: 370.38,
          holdingProfitRate: 12.59,
          needsCodeMatch: true,
        ),
      ];
      final v8 = [
        RecognizedHolding(
          code: '',
          name: '东方阿尔法瑞享混合C',
          amount: 197.12,
          needsCodeMatch: true,
        ),
        RecognizedHolding(
          code: '',
          name: '广发远见智选混合',
          amount: 370.38,
          needsCodeMatch: true,
        ),
      ];

      final chosen = OcrService.chooseBestParseResult(v9Parsed: v9, v8Parsed: v8);
      expect(chosen.map((h) => h.name), v9.map((h) => h.name));
      expect(chosen.map((h) => h.holdingProfitRate),
          v9.map((h) => h.holdingProfitRate));
    });

    test('最终纠错归一：V8 胜出路径的名字也要过字形纠错', () {
      final corrected = OcrService.applyFinalNameCorrections([
        RecognizedHolding(
          code: '',
          name: '易方这标普生物科技指数(QDII)-LOF)A',
          amount: 1603.48,
          needsCodeMatch: true,
        ),
      ]);
      expect(corrected.first.name, '易方达标普生物科技指数(QDII-LOF)A');
      expect(corrected.first.amount, 1603.48);
    });

    test('名字完整度择优：V9 名字更全时应压过带残名/错拼的 V8（3bb9de 真机场景）', () {
      // 取自 3bb9de 图真机实测：V8 把「光伏产业」错拼成「光伏产业ETF联接(QDII)A」、
      // 「细分化工」截成「细分化T」、公司名字形错（傅道/宏利高端装装备），
      // 而 V9 名字整体更规整完整。旧评分下 V8=462 险胜 V9=456，导致选中错拼的 V8。
      // 名字完整度加分后，V9 应胜出。用能反映差异的核心子集断言。
      List<RecognizedHolding> h(String name, double amt, double rate) =>
          [RecognizedHolding(code: '', name: name, amount: amt, holdingProfitRate: rate, needsCodeMatch: true)];
      final v9 = [
        ...h('广发中证500ETF联接(LOF)C', 509.22, 1.84),
        ...h('天弘中证光伏产业指数C', 110.87, -11.3),
        ...h('博道上证科创板综合指数增强C', 179.1, -1.18),
        ...h('宏利高端装备股票', 216.67, 0.86),
      ];
      final v8 = [
        ...h('广发中证500ETF联接(LOF)C', 509.22, 0),
        ...h('天弘中证光伏产业ETF联接(QDII)A', 110.87, 0), // 错拼:吞了下一只后缀
        ...h('傅道上证科创板综合指数增强C', 179.1, 0), // 字形错
        ...h('宏利高端装装备股票', 216.67, 0), // 字形错
      ];
      final chosen = OcrService.chooseBestParseResult(v9Parsed: v9, v8Parsed: v8);
      expect(chosen.map((e) => e.name).contains('博道上证科创板综合指数增强C'), isTrue,
          reason: '应选中名字更完整规整的 V9');
    });
  });

  group('支付宝 V9 布局解析诊断', () {
    test('block 太少时返回失败原因而不是静默误判', () {
      final detailed = AlipayLayoutParser.parseDetailed([
        OcrBlock(text: '东方阿尔法瑞享混合C', left: 0, top: 0, right: 120, bottom: 20),
      ]);

      expect(detailed.holdings, isEmpty);
      expect(detailed.failureReason, 'too_few_blocks');
      expect(detailed.columns, isEmpty);
      expect(detailed.matrix, isEmpty);
    });
  });

  group('ML Kit 文本行合并', () {
    test('同一行按 X 排序合并，不同行按 Y 分组', () {
      final text = OcrImportService.mergeMlKitBlocks([
        {
          'text': '金额',
          'left': 120.0,
          'top': 10.0,
          'right': 160.0,
          'bottom': 30.0,
        },
        {
          'text': '基金名',
          'left': 10.0,
          'top': 12.0,
          'right': 80.0,
          'bottom': 32.0,
        },
        {
          'text': '下一行',
          'left': 10.0,
          'top': 50.0,
          'right': 80.0,
          'bottom': 70.0,
        },
      ]);

      expect(text, '基金名 金额\n下一行');
    });
  });

  group('基金名清洗', () {
    test('清理收益率粘连和百分号残留', () {
      expect(FundNameNormalizer.cleanV8('+12.59%广发远见智选混合'), '广发远见智选混合');
      expect(FundNameNormalizer.cleanV8('%广发远见智选混合'), '广发远见智选混合');
    });

    test('保留基金名尾部数字和 QDII/LOF 后缀', () {
      expect(FundNameNormalizer.cleanV8('天弘中证500ETF联接(LOF)C136'),
          '天弘中证500ETF联接(LOF)C');
      expect(FundNameNormalizer.cleanV8('易方达标普生物科技指数(QDILA'),
          '易方达标普生物科技指数(QDII)A');
    });

    test('修正常见 OCR 字形误识', () {
      expect(FundNameNormalizer.cleanV8('广发运见智选混合'), '广发远见智选混合');
      expect(FundNameNormalizer.cleanV8('博道上证科创扳综台指数增强C'), '博道上证科创扳综合指数增强C');
      expect(FundNameNormalizer.applyOcrCorrections('傅道上证科创扳综合指数增强C'),
          '博道上证科创板综合指数增强C');
    });

    test('修正真机 E2E 实测暴露的字形误识（2026-07-10 五样本清扫）', () {
      expect(FundNameNormalizer.applyOcrCorrections('广发远见智进混合'), '广发远见智选混合');
      expect(FundNameNormalizer.applyOcrCorrections('博道上证科创坂综合指数增强C'),
          '博道上证科创板综合指数增强C');
      expect(FundNameNormalizer.applyOcrCorrections('天弘中证细分化工产业主题ETF联技C'),
          '天弘中证细分化工产业主题ETF联接C');
      expect(FundNameNormalizer.applyOcrCorrections('华夏中证电网设备主题ETF联按C'),
          '华夏中证电网设备主题ETF联接C');
      expect(FundNameNormalizer.applyOcrCorrections('富国全球科技互联网设票(QDII)C'),
          '富国全球科技互联网股票(QDII)C');
      expect(FundNameNormalizer.applyOcrCorrections('财通科技创新温合'), '财通科技创新混合');
      expect(FundNameNormalizer.applyOcrCorrections('平安中证卫星产业指數C'),
          '平安中证卫星产业指数C');
      expect(FundNameNormalizer.applyOcrCorrections('宏利高端装装备股票'), '宏利高端装备股票');
    });

    test('修正 QDII/LOF 括号后缀的 OCR 变形', () {
      expect(FundNameNormalizer.applyOcrCorrections('易方这标普生物科技指数(QDII)-LOF)A'),
          '易方达标普生物科技指数(QDII-LOF)A');
      expect(FundNameNormalizer.applyOcrCorrections('易方达标普生物科技指数(0Dll-LOF)A'),
          '易方达标普生物科技指数(QDII-LOF)A');
      expect(FundNameNormalizer.applyOcrCorrections('易方达标普生物科技指数(QDl-LOF)A'),
          '易方达标普生物科技指数(QDII-LOF)A');
      expect(FundNameNormalizer.applyOcrCorrections('广发中证500ETF联接(LOFPC'),
          '广发中证500ETF联接(LOF)C');
      expect(FundNameNormalizer.applyOcrCorrections('易方达恒生利技ETF联接(QDll)A'),
          '易方达恒生科技ETF联接(QDII)A');
    });
  });

  group('金额千分位解析', () {
    test('_parseAmount 千分位容错（含 OCR 把逗号误读成点）', () {
      expect(OcrService.parseAmountForTest('364.87'), 364.87);
      expect(OcrService.parseAmountForTest('1,361.25'), 1361.25);
      // 真机 E2E 实测（7-06-2.jpg / 微信样本）：OCR 把 "1,603.48" 读成
      // "1.603.48"，旧逻辑截断成 1.6，导入金额缩水千倍。
      expect(OcrService.parseAmountForTest('1.603.48'), 1603.48);
      expect(OcrService.parseAmountForTest('1.336.90'), 1336.90);
      expect(OcrService.parseAmountForTest('12.27'), 12.27);
    });

    test('V8 全链路：点分隔千分位金额行不丢行、不截断（1.509.22 → 1509.22）', () {
      final text = File('test/fixtures/ocr/alipay_standard/raw.txt')
          .readAsStringSync()
          .replaceAll('509.22', '1.509.22');
      final mutated = OcrService.parseHoldingText(text);

      expect(mutated.length, result.length, reason: '行分类不应因点分隔千分位而丢行');
      expect(mutated.any((h) => h.amount == 1509.22), isTrue,
          reason: '广发中证500ETF联 行金额应为 1509.22，而不是截断的 1.50');
      expect(mutated.any((h) => h.amount == 1.5), isFalse,
          reason: '不允许出现被截断成个位数的假金额');
    });
  });
}
