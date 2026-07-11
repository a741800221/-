import 'package:flutter/foundation.dart';
import '../ocr_models.dart';

/// OCR 多路解析结果择优。
///
/// 这里不做具体平台解析，只判断“哪一路结果更可信”。
/// 保持独立，避免页面层或 parser 层继续堆特调逻辑。
class OcrParseResultScorer {
  const OcrParseResultScorer({
    required this.fundCompanyNames,
    required this.fundSuffixKeywords,
    required this.noiseKeywords,
    required this.fundMarketKeywords,
    required this.infoTitlePattern,
  });

  final List<String> fundCompanyNames;
  final List<String> fundSuffixKeywords;
  final List<String> noiseKeywords;
  final List<String> fundMarketKeywords;
  final RegExp infoTitlePattern;

  /// 名字「正常收尾」判定：以完整类型后缀 + 可选份额字母/闭括号结束。
  /// 例：`…混合C`、`…(LOF)C`、`…指数A`、`…ETF联接C`、`…增强C`、`…股票`。
  /// 这是客观的完整信号，命中即加分，不会误伤正常名。
  static final _wellFormedTail = RegExp(
      r'(混合|指数|股票|债券|联接|增强|优选|量化|精选|甄选|智选|'
      r'ETF|LOF|QDII|货币|纯债|产业)[\)）]?[A-Ea-e]?[\)）]?$');

  /// 名字「断裂收尾」判定：以类型词的**残片单字**结束，说明折行后缀没接上。
  /// 例：`…500ETF联`(缺 接(LOF)C)、`…细分化工`(缺 产业主题ETF联接C)、
  /// `…光伏产业`(缺 指数C)。这些单字本身不是合法收尾，命中即轻微扣分。
  static final _brokenTail = RegExp(r'(联|工|业|化|设|通|信|材|证)$');

  int nameCompletenessScore(String name) {
    if (_wellFormedTail.hasMatch(name)) return 3;
    if (_brokenTail.hasMatch(name)) return -3;
    return 0;
  }

  List<RecognizedHolding> chooseBest({
    required List<RecognizedHolding> v9Parsed,
    required List<RecognizedHolding> v8Parsed,
  }) {
    final v9Score = score(v9Parsed);
    final v8Score = score(v8Parsed);
    debugPrint('[OCR] Parse score: V9=$v9Score, V8=$v8Score');

    if (v9Parsed.isEmpty) return v8Parsed;
    if (v8Parsed.isEmpty) return v9Parsed;

    // V9 少识别太多时，通常是列切分/行聚类被当前样例“特调”限制住了。
    // 允许 V9 少 1 条以内，因为它可能字段质量更高；再少就回退 V8。
    if (v9Parsed.length + 1 < v8Parsed.length) {
      debugPrint('[OCR] V9条数明显少于V8，选择V8');
      return v8Parsed;
    }

    // 分数接近时优先 V9：它保留坐标语义，通常收益率列更准。
    return v9Score + 1 >= v8Score ? v9Parsed : v8Parsed;
  }

  int score(List<RecognizedHolding> result) {
    var score = result.length * 12;
    final seenNames = <String>{};
    for (final h in result) {
      final name = h.name.trim();
      if (name.isEmpty) {
        score -= 20;
        continue;
      }
      if (!seenNames.add(name)) score -= 15;
      if (h.amount > 0) score += 4;
      if (h.holdingProfitRate != null) score += 2;
      if (fundCompanyNames.any((c) => name.contains(c))) score += 3;
      if (fundSuffixKeywords.any((s) => name.contains(s))) score += 2;
      // 名字完整度：正常收尾加分、折行断裂扣分。让"名字拼得更全"的一路胜出，
      // 这是通用信号（不针对任何单张图），修的是"V9 名字更完整却因总分微差落选"。
      score += nameCompletenessScore(name);
      if (infoTitlePattern.hasMatch(name) ||
          noiseKeywords.any((kw) => name.contains(kw)) ||
          fundMarketKeywords.any((kw) => name.contains(kw))) {
        score -= 8;
      }
      if (RegExp(r'^[\d,.+\-()%\s]+$').hasMatch(name)) score -= 20;
      if (name.length < 4) score -= 8;
    }
    return score;
  }
}
