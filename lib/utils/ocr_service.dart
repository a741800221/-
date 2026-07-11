import 'package:flutter/foundation.dart';
import 'ocr/fund_name_normalizer.dart';
import 'ocr_models.dart';
export 'ocr_models.dart';

part 'ocr/parsers/alipay_geometry_parser.dart';

/// 金额 token 核心模式（自带非捕获组，供各 parser 拼接使用）。
/// 优先匹配千分位分组形态——分隔符可能是逗号，也可能被 OCR 把逗号误读成点
/// （如 "1,603.48" 被识别成 "1.603.48"）；再退回普通 XXXX.XX。
const String _kAmountCore =
    r'(?:\d{1,3}(?:[.,]\d{3})+\.\d{2}|\d[\d,]*\.\d{2})';
// OCR 文本解析服务
// V8: 锚点法（纯文本解析）— 旧版，保留兼容
// V9: 横向分析法（2D block坐标解析）— 新版，推荐
// 架构V9：X聚类分列 → Y聚类分行 → 行×列矩阵 → 直接提取字段

/// V8-4.5 推迟的不完整名记录

class OcrService {
  // ============================================================
  // 关键词列表
  // ============================================================

  // 噪声关键词 — ⚠️ 只放纯广告/文案碎片，不放任何基金后缀/类别词
  // 后缀词（合C/混合C/指数C等）是 OCR 真实输出，放这里会导致数据静默丢失
  static const List<String> _noiseKeywords = [
    '金选指数基金',
    '市场解读',
    '去买入',
    '更多产品',
    '基金经理说',
    '能源替代',
    '清洁能源',
    '油转电',
    '撤退还是加仓',
    '去看看',
    '基金销售服务',
    '化工集体涨停',
    '科创盈利确定性',
  ];

  // ★ V8.1: 资讯标题行过滤 — 支付宝持仓页混入的新闻/资讯文本
  // 特征：含"利好事件""投资锦囊""基金经理说"等前缀，或含|分隔的资讯标题
  static final _infoTitlePattern = RegExp(
    r'(?:^|[|｜])' // 行首或竖线分隔
    r'(?:利好事件|投资锦囊|基金经理说|市场解读|热门资讯|基金排行'
    r'|近\d年|跑赢|高增实|大增\d|增速破|涨幅榜|跌幅榜)'
    r'|→$' // 以箭头结尾
    r'|\|.*?(?:投资|收益|涨|跌|增|跑赢|破\d)', // 含投资关键词的|分隔内容
  );

  // 锚点行过滤：包含这些关键词的 %行 视为噪声（广告/解读文案混入）
  static const List<String> _fundMarketKeywords = [
    '市场解读',
    '基金经理说',
    '地缘扰动',
    '算力',
    '能源替代',
    '油转电',
    '化工集体涨停',
    '科创盈利',
    '撤退还是加仓',
    '需求进一步',
    '涨停',
    '确定性强',
    '业绩披露',
    '基金销售服务',
    '更多产品',
  ];

  // ============================================================
  // 几何解析入口
  // ============================================================

  /// 支付宝持仓截图解析（几何驱动，取代旧 V8/V9）。
  static List<RecognizedHolding> parseHoldingBlocks(
    List<OcrBlock> blocks, {
    double imageWidth = 1080,
  }) {
    return AlipayGeometryParser.parse(blocks, imageWidth: imageWidth);
  }

  /// 最终结果的字形纠错归一（几何解析器已应用一次，这里对外统一入口，幂等）。
  static List<RecognizedHolding> applyFinalNameCorrections(
      List<RecognizedHolding> holdings) {
    return holdings
        .map((h) =>
            h.copyWith(name: FundNameNormalizer.applyOcrCorrections(h.name)))
        .toList();
  }

  // ============================================================
  // 格式检测
  // ============================================================


  // ============================================================
  // 支付宝解析器（锚点法 V2 - 真实 OCR 数据驱动）
  //
  // 真实 OCR 规律（4行/基金）：
  //   [0] 基金名主体（可能被分类后缀拆分）
  //   [1] 持有金额（如 "370.38"）
  //   [2] 昨日收益（如 "+41.42"）
  //   [3] %收益率行（如 "+12.59%天弘中证全指通信"）
  //
  // 锚点：%收益率行（^[+-]\d[\d,]*\.\d{2}%）
  // 策略：向前搜索（锚点行之前），找基金名和金额
  // ============================================================

  /// Extract yesterday profit and holding profit from anchor context


  // V8: 清理基金名
  // ⚠️ 不 strip 尾部数字！因为基金名可能以字母+数字结尾

  // ============================================================
  // 天天基金解析器
  // ============================================================


  // ============================================================
  // 通用兜底
  // ============================================================


  // ============================================================
  // 单行解析
  // ============================================================


  // ============================================================
  // 去重
  // ============================================================


  // ============================================================
  // 辅助方法
  // ============================================================

  /// 归一化

  /// 昨日收益行
  /// ★ 修复: 有中文的行不是纯收益行（如"混合C14.40-3.80"）

  /// 纯金额行（无符号数字）

  /// 分类后缀行

  /// 检测行中是否包含金额数字
  static bool _hasAmount(String line) {
    return RegExp(r'\d[\d,]*\.\d{2}').hasMatch(line);
  }

  /// 噪声行
  /// ★ 修复: 含金额的行不可能是噪声（噪声关键词是用来过滤纯文本碎片的）
  /// ★ V8.1: 增加资讯标题行过滤
  static bool _isNoiseLine(String line) {
    // 含金额的行一定是有效数据行，跳过噪声检测
    if (_hasAmount(line)) return false;

    for (final kw in _noiseKeywords) {
      if (line.contains(kw)) return true;
    }
    for (final kw in _fundMarketKeywords) {
      if (line.contains(kw)) return true;
    }
    // ★ V8.1: 资讯标题行过滤
    if (_infoTitlePattern.hasMatch(line)) return true;
    return false;
  }

  /// 后缀行检测 — 无公司名、有±数字、无%、短行、非噪声

  /// 头部导航行
  static bool _isHeaderLine(String line) {
    const navWords = ['全部', '偏股', '偏债', '名称', '排序'];
    if (navWords.contains(line)) return true;
    if (line.contains('持有收益率排序')) return true;
    if (line.contains('我的持有')) return true;
    if (line.contains('基金销售服务')) return true;
    return false;
  }

  /// 清理基金名（去噪声前缀、货币符号、空格）

  /// 仅测试可见：金额解析（含千分位容错）。
  @visibleForTesting
  static double parseAmountForTest(String s) => _parseAmount(s);

  /// 解析金额。容忍千分位逗号（"1,361.25"），以及逗号被 OCR 误读成点的
  /// 千分位形态（"1.603.48" → 1603.48，只保留最后一个点作小数点）。
  static double _parseAmount(String s) {
    var t = s.replaceAll(',', '');
    final lastDot = t.lastIndexOf('.');
    if (lastDot >= 0 && t.indexOf('.') != lastDot) {
      t = t.substring(0, lastDot).replaceAll('.', '') + t.substring(lastDot);
    }
    return double.tryParse(t) ?? 0;
  }

  /// 有效基金代码

  /// 基金名重复判断 — 只按前6字前缀比较，不用 contains() 防误杀
  static bool _isDuplicateName(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    final len = a.length < b.length ? a.length : b.length;
    final cmpLen = len > 6 ? 6 : len;
    return a.substring(0, cmpLen) == b.substring(0, cmpLen);
  }
}
