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
