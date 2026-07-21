import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/ocr/fund_name_normalizer.dart';
import 'package:fund_app/utils/ocr/ocr_import_service.dart';
import 'package:fund_app/utils/ocr_service.dart';

/// OcrService 及其纯函数辅助（normalizer / 金额解析 / ML Kit 行合并）的单元测试。
///
/// 端到端解析行为已由 `geometry_parser_test.dart` 用 5 张真机 block fixture 覆盖。
/// 这里只测与解析器无关的纯函数。
void main() {
  group('OCR 文本行合并', () {
    test('同一行按 X 排序合并，不同行按 Y 分组', () {
      final text = OcrImportService.mergeOcrBlocks([
        {
          'text': '金额',
          'left': 120.0,
          'top': 10.0,
          'right': 160.0,
          'bottom': 30.0
        },
        {
          'text': '基金名',
          'left': 10.0,
          'top': 12.0,
          'right': 80.0,
          'bottom': 32.0
        },
        {
          'text': '下一行',
          'left': 10.0,
          'top': 50.0,
          'right': 80.0,
          'bottom': 70.0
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
      expect(
          FundNameNormalizer.applyOcrCorrections('平安中证卫星产业指數C'), '平安中证卫星产业指数C');
      expect(FundNameNormalizer.applyOcrCorrections('宏利高端装装备股票'), '宏利高端装备股票');
      expect(FundNameNormalizer.applyOcrCorrections('名称博道上证科创板综合指数增强C'),
          '博道上证科创板综合指数增强C');
      expect(FundNameNormalizer.applyOcrCorrections('广发中证500ETF联接(LOF)C金选'),
          '广发中证500ETF联接(LOF)C');
      expect(FundNameNormalizer.applyOcrCorrections('银华海外数字经济量化选股混合...'),
          '银华海外数字经济量化选股混合');
      expect(FundNameNormalizer.applyOcrCorrections('广发全球精选股票产品提醒7月2日起'),
          '广发全球精选股票');
      expect(FundNameNormalizer.applyOcrCorrections('富国全球科技互联网股票（QDII）C'),
          '富国全球科技互联网股票(QDII)C');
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

    test('纠错不得腐蚀正常名（旧页面映射 技指数→指数 曾把科技指数改成科指数）', () {
      // 回归守卫：真机日志曾出现 "易方达标普生物科指数"——旧页面本地映射
      // '技指数'→'指数' 对含"科技指数"的正常名做了破坏性替换。已统一到
      // normalizer 并废除该条目，这里锁死正常名不被改动。
      expect(FundNameNormalizer.applyOcrCorrections('易方达标普生物科技指数(QDII-LOF)A'),
          '易方达标普生物科技指数(QDII-LOF)A');
      expect(FundNameNormalizer.applyOcrCorrections('华夏中证电网设备主题ETF联接C'),
          '华夏中证电网设备主题ETF联接C');
      // 页面迁移来的唯一安全条目
      expect(FundNameNormalizer.applyOcrCorrections('西部利得专精特新量化达股混合C'),
          '西部利得专精特新量化选股混合C');
    });
  });

  group('金额千分位解析', () {
    test('_parseAmount 千分位容错（含 OCR 把逗号误读成点）', () {
      expect(OcrService.parseAmountForTest('364.87'), 364.87);
      expect(OcrService.parseAmountForTest('1,361.25'), 1361.25);
      // 真机实测：OCR 把 "1,603.48" 读成 "1.603.48"，旧逻辑截断成 1.6，金额缩水千倍。
      expect(OcrService.parseAmountForTest('1.603.48'), 1603.48);
      expect(OcrService.parseAmountForTest('1.336.90'), 1336.90);
      expect(OcrService.parseAmountForTest('12.27'), 12.27);
    });
  });
}
