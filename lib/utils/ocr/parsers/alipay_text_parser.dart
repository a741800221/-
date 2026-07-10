part of '../../ocr_service.dart';

/// 支付宝文本解析诊断结果。
///
/// 用于后续 debug 面板和样本回归，避免“只知道结果错，不知道错在哪”。
class AlipayTextParseResult {
  final List<RecognizedHolding> holdings;
  final List<int> anchors;
  final List<int> fallbackAnchors;
  final List<int> usedLineIndices;
  final List<int> skippedLineIndices;
  final String? fallbackReason;

  const AlipayTextParseResult({
    required this.holdings,
    required this.anchors,
    required this.fallbackAnchors,
    required this.usedLineIndices,
    required this.skippedLineIndices,
    this.fallbackReason,
  });
}

/// 支付宝 OCR 纯文本锚点解析器（V8）。
///
/// 仍运行在 `ocr_service.dart` 同一 library 内，保留对现有私有 helper 的访问。
/// 这一步只搬迁解析主体，不改解析行为；后续再逐步把 helper 下沉到 parser。
class AlipayTextParser {
  const AlipayTextParser._();

  static List<RecognizedHolding> parse(List<String> lines) {
    return parseDetailed(lines).holdings;
  }

  static AlipayTextParseResult parseDetailed(List<String> lines) {
    debugPrint('[OCR-V8] _parseAlipay called with ${lines.length} lines');
    final holdings = <RecognizedHolding>[];
    final usedIndices = <int>{};
    final deferredHolding = <_DeferredName>[]; // V8-4.5 推迟的不完整名
    final suffixFragments =
        <({String name, double amount, int anchorIdx})>[]; // V8.3 后缀碎片

    // V8: 找所有锚点行（含%收益率）
    final anchorIndices = <int>[];
    for (int i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      // 标准: ±数字.XX% (如 +22.25%, -9.36%)
      if (RegExp(r'[+-]?\d[\d,]*\.\d{2}%').hasMatch(line)) {
        anchorIndices.add(i);
        continue;
      }
      // ★ 增强: 数字 ±数字.XX% (如 3.35 -9.36%)
      // 两个数字，第二个带%号 — 是持有收益+日收益率混合行
      if (RegExp('^$_kAmountCore' r'[+-]\d[\d,]*\.\d{2}%').hasMatch(line)) {
        anchorIndices.add(i);
        continue;
      }
    }

    // ★ 新增: 降级锚点检测 — OCR截断导致%丢失的行（如 "C-1.44+" 或 "指数C-2.096" 或 "+4.39 +1"）
    // 匹配：±数字（含2-3位小数），不以%结尾，前面紧跟中文或)C，或纯数字行
    final fallbackAnchorIndices = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (anchorIndices.contains(i)) continue;
      final line = lines[i].trim();
      // 匹配: 中文/)/]/C 后紧跟 ±数字.XX（2或3位小数）不以%结尾
      // 例如: "混合C-1.44+", "指数C-2.096" — OCR截断%符号
      // ★ 修复: 前缀长度<=5才视为锚点；长前缀（如"平安高端装备混合-129.33"）是数据行，不是锚点
      final m = RegExp(r'(?:[\u4e00-\u9fa5\))\]]|C)[+-]\d[\d,]*\.\d{2,3}(?!%)')
          .firstMatch(line);
      if (m != null && line.substring(0, m.start).trim().length <= 5) {
        fallbackAnchorIndices.add(i);
        continue;
      }
      // ★ 新增: 纯数字行也作为降级锚点（OCR截断%符号）
      // 例如: "+4.39 +1" — 两个±数字，无中文，无%
      if (!RegExp(r'[\u4e00-\u9fa5]').hasMatch(line) &&
          !line.contains('%') &&
          RegExp(r'^[+-]?' + _kAmountCore + r'([+-]' + _kAmountCore + r')?$')
              .hasMatch(line)) {
        fallbackAnchorIndices.add(i);
        continue;
      }
      // ★ 新增: OCR乱码%行（如 "合0 -2.11 占759%" — OCR把"+7.59%"识为"占759%"）
      // 包含 ±数字.XX 且行尾有%号的乱码行
      if (line.contains('%') &&
          RegExp(r'[+-]\d[\d,]*\.\d{2,3}').hasMatch(line) &&
          RegExp(r'[\u4e00-\u9fa5]').hasMatch(line)) {
        fallbackAnchorIndices.add(i);
        continue;
      }
    }

    if (anchorIndices.isEmpty && fallbackAnchorIndices.isEmpty) {
      final genericHoldings = OcrService._parseGeneric(lines);
      return AlipayTextParseResult(
        holdings: genericHoldings,
        anchors: const [],
        fallbackAnchors: const [],
        usedLineIndices: const [],
        skippedLineIndices: List<int>.generate(lines.length, (i) => i),
        fallbackReason: 'no_alipay_anchor_detected',
      );
    }

    // 合并锚点列表（降级锚点排在后面）
    final allAnchors = <int>[...anchorIndices, ...fallbackAnchorIndices];
    // 降级锚点去重
    allAnchors.sort();

    debugPrint(
        '[OCR-V8] allAnchors: $allAnchors (std=$anchorIndices fallback=$fallbackAnchorIndices)');
    for (int idx = 0; idx < allAnchors.length; idx++) {
      final anchorIdx = allAnchors[idx];
      if (usedIndices.contains(anchorIdx)) continue;

      final anchorLine = lines[anchorIdx].trim();
      debugPrint(
          '[OCR-V8] Anchor idx=$anchorIdx line="$anchorLine" isFallback=${fallbackAnchorIndices.contains(anchorIdx)}');
      final prevAnchor = idx > 0 ? allAnchors[idx - 1] : -1;
      final isFallback = fallbackAnchorIndices.contains(anchorIdx);

      // V8-1: 解析锚点行 — 提取后缀（基金类型后缀 + 剩余名称片段）
      String suffix = '';
      RegExpMatch? rateMatch;
      if (isFallback) {
        // 降级锚点: 如 "C-1.44+" 或 "指数C-2.096"，无%，但有完整±数字
        // 提取第一个±数字之前的文本作为后缀
        final pmMatch = RegExp(r'[+-]\d[\d,]*\.\d{2,3}').firstMatch(anchorLine);
        if (pmMatch != null) {
          var rawSuffix = anchorLine.substring(0, pmMatch.start).trim();
          rawSuffix = rawSuffix.replaceAll(RegExp(r'[,，)）\]]+$'), '');
          suffix = rawSuffix.toUpperCase();
        }
      } else {
        // 正常锚点: 含%
        rateMatch = RegExp(r'([+-]?\d[\d,]*\.\d{2})%').firstMatch(anchorLine);
        if (rateMatch == null) {
          // ★ 兜底: 匹配 '数字 ±数字.XX%' 混合格式（如 3.35 -9.36%）
          final mixedMatch = RegExp(_kAmountCore + r'([+-]\d[\d,]*\.\d{2})%')
              .firstMatch(anchorLine);
          if (mixedMatch != null) {
            rateMatch = mixedMatch;
          } else {
            usedIndices.add(anchorIdx);
            continue;
          }
        }
        final beforePercent = anchorLine.substring(0, rateMatch.start);
        // 后缀：%前第一个±数字之前的文本
        final beforeClean = beforePercent.replaceAll(RegExp(r'[+-]+$'), '');
        final firstPm = RegExp(r'[+-]\d').firstMatch(beforeClean);
        if (firstPm != null) {
          suffix = beforeClean.substring(0, firstPm.start).trim();
        } else if (beforeClean.trim().isNotEmpty) {
          suffix = beforeClean.trim();
        }
        suffix = suffix.replaceAll(RegExp(r'[,，)）\]]+$'), '');
        suffix = suffix.toUpperCase();
        // 混合格式: '3.35 -9.36%' -> suffix 应为空（3.35是持有收益）
        if (RegExp('^$_kAmountCore\$').hasMatch(suffix)) {
          suffix = '';
        }
      }

      // ★ V8-1.5: 噪声锚点处理
      // 如果锚点行 afterPercent 不含任何基金公司名，这是纯噪声锚点
      // 直接反向搜索属于此锚点的基金，跳过 V8-2/V8-3 的常规数据行搜索
      if (!isFallback && rateMatch != null) {
        final afterPercent = anchorLine.substring(rateMatch.end).trim();
        if (afterPercent.isNotEmpty &&
            !OcrService._fundCompanyNames
                .any((c) => afterPercent.contains(c))) {
          // 纯噪声锚点：收集锚点前所有候选行（从远→近的顺序）
          final candidates = <String>[];
          final candIdxs = <int>[];
          for (int k = anchorIdx - 1;
              k > prevAnchor && k >= anchorIdx - 12;
              k--) {
            if (usedIndices.contains(k) || anchorIndices.contains(k)) continue;
            final nl = lines[k].trim();
            if (nl.isEmpty ||
                OcrService._isNoiseLine(nl) ||
                OcrService._isHeaderLine(nl)) {
              continue;
            }
            candidates.insert(0, nl);
            candIdxs.insert(0, k);
          }

          // 分拣基金名（最后一个含公司名的中文行）
          String noiseFund = '';
          int fundCi = -1;
          for (int ci = 0; ci < candidates.length; ci++) {
            if (noiseFund.isEmpty &&
                OcrService._fundCompanyNames
                    .any((c) => candidates[ci].contains(c)) &&
                RegExp(r'[\u4e00-\u9fa5]').hasMatch(candidates[ci])) {
              noiseFund = candidates[ci];
              fundCi = ci;
              usedIndices.add(candIdxs[ci]);
            }
          }

          // 分拣金额
          double noiseAmt = 0;
          for (int ci = 0; ci < candidates.length; ci++) {
            if (ci == fundCi) continue;
            final a = OcrService._extractAmountFromLine(candidates[ci]);
            if (a != null && a >= 10) {
              noiseAmt = a;
              usedIndices.add(candIdxs[ci]);
              break;
            }
          }

          // 后缀：基金名行之后的所有 class suffix 行
          final noiseSuffixes = <String>[];
          if (fundCi >= 0 && noiseAmt >= 10) {
            for (int ci = fundCi + 1; ci < candidates.length; ci++) {
              if (OcrService._isClassSuffix(candidates[ci]) &&
                  !OcrService._isNoiseLine(candidates[ci])) {
                noiseSuffixes.add(candidates[ci]);
                usedIndices.add(candIdxs[ci]);
              }
            }
          }

          if (noiseFund.isNotEmpty && noiseAmt >= 10) {
            final clean = OcrService._v8Clean(
                noiseFund.replaceAll(RegExp(r'[\-+]\d{1,3}\.\d{2}'), '') +
                    noiseSuffixes.join());
            if (OcrService._v8IsValidName(clean) &&
                !holdings
                    .any((h) => OcrService._isDuplicateName(h.name, clean))) {
              final (yp, hp, hpr) =
                  OcrService._extractProfits(anchorLine, lines[anchorIdx]);
              holdings.add(RecognizedHolding(
                  code: '',
                  name: clean,
                  amount: noiseAmt,
                  yesterdayProfit: yp,
                  holdingProfit: hp,
                  holdingProfitRate: hpr,
                  confidence: 0.5,
                  needsCodeMatch: true));
            }
          }
          usedIndices.add(anchorIdx);
          continue;
        }
      }

      // V8-2: 搜索数据行（锚点前最多5行）
      int? dataLineIdx;
      String fundPrefix = '';
      String nameFrom3Row = '';
      double amount = 0;

      for (int k = anchorIdx - 1; k > prevAnchor && k >= anchorIdx - 5; k--) {
        if (usedIndices.contains(k) || anchorIndices.contains(k)) continue;
        final line = lines[k].trim();
        if (line.isEmpty ||
            OcrService._isNoiseLine(line) ||
            OcrService._isHeaderLine(line)) {
          continue;
        }
        if (OcrService._isPureProfitLine(line)) continue;

        // ★ 修复: 处理负数金额如 "混合C-129.33" → 匹配 129.33
        // 排除紧跟在 -+ 或 数字 后面的匹配（防止部分数字被误匹配）
        // ★ 修复: 匹配金额（含负数），取绝对值判断
        final amountMatch = RegExp(r'[-]?(' + _kAmountCore + r')').firstMatch(line);
        if (amountMatch != null) {
          final parsed = OcrService._parseAmount(amountMatch.group(1)!).abs();
          if (parsed >= 10) {
            dataLineIdx = k;
            // ★ 修复: 去掉 fundPrefix 末尾的 -+ 符号，防止拼接 suffix 时出现 "混合Cc"
            var fp = line.substring(0, amountMatch.start).trim();
            fp = fp.replaceAll(RegExp(r'[+]+$'), '');
            fp = fp.replaceAll(RegExp(r'c$'), 'C'); // 统一小写c
            fundPrefix = fp;
            amount = parsed;
            break;
          }
        }
      }

      // V8-2b: 兜底搜索（数据行搜索失败 或 fundPrefix为空时）
      // ★ 已删除 V8-2b-1（向下搜）— 支付宝截图基金名永远在锚点上方，向下搜会偷下一个基金的行
      if (dataLineIdx == null || fundPrefix.isEmpty) {
        // V8-2b-1b: 向前找基金名（锚点上方，正常方向）
        {
          for (int k = anchorIdx - 1;
              k > prevAnchor && k >= anchorIdx - 6;
              k--) {
            if (usedIndices.contains(k) || anchorIndices.contains(k)) continue;
            final line = lines[k].trim();
            if (line.isEmpty ||
                OcrService._isNoiseLine(line) ||
                OcrService._isHeaderLine(line)) {
              continue;
            }
            if (OcrService._fundCompanyNames.any((c) => line.contains(c))) {
              // 提取基金名：去掉行内金额（如"广发远见智选混合 656.20"→"广发远见智选混合"）
              final amountMatch =
                  RegExp(r'[-]?(' + _kAmountCore + r')').firstMatch(line);
              if (amountMatch != null) {
                nameFrom3Row = line.substring(0, amountMatch.start).trim();
                final parsed =
                    OcrService._parseAmount(amountMatch.group(1)!).abs();
                if (parsed >= 10) {
                  amount = parsed;
                  dataLineIdx = k;
                }
              } else {
                nameFrom3Row = line; // 纯名称行，无金额
              }
              break;
            }
          }
        }
        // V8-2b-2: 向前找金额或持有收益（用于估算）
        int? amountOnlyIdx;
        for (int k = anchorIdx - 1; k > prevAnchor && k >= anchorIdx - 6; k--) {
          if (usedIndices.contains(k) || anchorIndices.contains(k)) continue;
          if (k == dataLineIdx) continue; // 跳过已处理的基金名行
          final line = lines[k].trim();
          if (line.isEmpty ||
              OcrService._isNoiseLine(line) ||
              OcrService._isHeaderLine(line)) {
            continue;
          }
          final m = RegExp(
                  r'^([+-]?' + _kAmountCore + r')([+-]' + _kAmountCore + r')?$')
              .firstMatch(line);
          if (m != null) {
            final val = OcrService._parseAmount(m.group(1)!).abs();
            if (val >= 10) {
              amountOnlyIdx = k;
              dataLineIdx = k;
              amount = val.abs(); // 取绝对值（持有收益可能是负数）
              break;
            }
          }
        }
        // V8-2b-3: 如果没有单独金额，尝试从锚点行提取持有收益
        if (amount < 10 && nameFrom3Row.isNotEmpty && rateMatch != null) {
          final afterPercent = anchorLine.substring(rateMatch.end).trim();
          final hpMatch =
              RegExp(r'([+-]?' + _kAmountCore + r')').firstMatch(afterPercent);
          if (hpMatch != null) {
            amount = OcrService._parseAmount(hpMatch.group(1)!).abs();
          }
        }
        // V8-2b-4: 如果找到了基金名，且有金额或持有收益
        if (nameFrom3Row.isNotEmpty && amount >= 10) {
          String raw = nameFrom3Row + suffix;
          final cleanName = OcrService._v8Clean(raw);
          // ★ 不完整名检查：缺类别后缀→推迟到 Phase 1.5/2.5 拼接
          final hasTypeSuffix =
              RegExp(r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强)[A-C]?$')
                  .hasMatch(cleanName);
          if (OcrService._v8IsValidName(cleanName) && hasTypeSuffix) {
            final isDup = holdings
                .any((h) => OcrService._isDuplicateName(h.name, cleanName));
            if (!isDup) {
              final (yp, hp, hpr) = OcrService._extractProfits(
                  anchorLine, dataLineIdx != null ? lines[dataLineIdx] : null);
              holdings.add(RecognizedHolding(
                code: '', name: cleanName, amount: amount,
                yesterdayProfit: yp, holdingProfit: hp, holdingProfitRate: hpr,
                confidence: amount >= 100 ? 0.7 : 0.5, // 低金额降低置信度
                needsCodeMatch: true,
              ));
            }
            usedIndices.add(anchorIdx);
            if (amountOnlyIdx != null) usedIndices.add(amountOnlyIdx);
            continue; // 已处理，跳到下一个锚点
          }
          // 名字不完整（缺后缀），跳过此锚点，留给 Phase 1.5/2.5
          debugPrint(
              '[OCR-V8] V8-2b-4: incomplete name "$cleanName", deferring to Phase 1.5/2.5');
        }
        // ★ V8-2c: fallback anchor 最终兜底
        debugPrint(
            '[OCR-V8] V8-2c check: isFallback=$isFallback amount=$amount nameFrom3Row="$nameFrom3Row" dataLineIdx=$dataLineIdx');
        if (isFallback && amount < 10 && nameFrom3Row.isEmpty) {
          final selfAmt = OcrService._parseAmount(
                  anchorLine.replaceAll(RegExp(r'[^\d\.-]'), ''))
              .abs();
          debugPrint(
              '[OCR-V8] V8-2c: selfAmt=$selfAmt, searching range ${(prevAnchor > anchorIdx - 8 ? prevAnchor : anchorIdx - 8)}..${anchorIdx - 1}');
          if (selfAmt >= 10) {
            for (int k = anchorIdx - 1;
                k > prevAnchor && k >= anchorIdx - 8;
                k--) {
              if (usedIndices.contains(k) ||
                  anchorIndices.contains(k) ||
                  fallbackAnchorIndices.contains(k)) {
                debugPrint(
                    '[OCR-V8] V8-2c: skip idx=$k (used/anchor/fallback)');
                continue;
              }
              final line = lines[k].trim();
              debugPrint('[OCR-V8] V8-2c: inspect idx=$k line="$line"');
              if (line.isEmpty ||
                  OcrService._isNoiseLine(line) ||
                  OcrService._isHeaderLine(line)) {
                continue;
              }
              final hasCompany =
                  OcrService._fundCompanyNames.any((c) => line.contains(c));
              final hasChinese = RegExp(r'[\u4e00-\u9fa5]{4,}').hasMatch(line);
              debugPrint(
                  '[OCR-V8] V8-2c: idx=$k hasCompany=$hasCompany hasChinese=$hasChinese');
              if (hasCompany && hasChinese) {
                final clean = OcrService._v8Clean(line + suffix);
                final hasTypeSuffix =
                    RegExp(r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强)[A-C]?$')
                        .hasMatch(clean);
                if (OcrService._v8IsValidName(clean) &&
                    hasTypeSuffix &&
                    !holdings.any(
                        (h) => OcrService._isDuplicateName(h.name, clean))) {
                  final (yp, hp, hpr) =
                      OcrService._extractProfits(anchorLine, null);
                  holdings.add(RecognizedHolding(
                    code: '',
                    name: clean,
                    amount: selfAmt,
                    yesterdayProfit: yp,
                    holdingProfit: hp,
                    holdingProfitRate: hpr,
                    confidence: 0.5,
                    needsCodeMatch: true,
                  ));
                  debugPrint(
                      '[OCR-V8] V8-2c fallback rescue: "$clean" amt=$selfAmt from anchor idx=$anchorIdx');
                  usedIndices.add(anchorIdx);
                  usedIndices.add(k);
                  break;
                } else if (OcrService._v8IsValidName(clean)) {
                  // 有公司名但缺类型后缀 → 存入 deferredHolding 交给 Phase 2.6 补全
                  debugPrint(
                      '[OCR-V8] V8-2c deferred (no suffix): "$clean" amt=$selfAmt from anchor idx=$anchorIdx');
                  deferredHolding
                      .add(_DeferredName(clean, selfAmt, anchorIdx, k));
                  usedIndices.add(anchorIdx);
                  usedIndices.add(k);
                  break;
                }
              } else if (hasChinese && !hasCompany && line.length >= 6) {
                // ★ Unicode 变体导致公司名匹配失败（如 永贏 vs 永赢）
                // 仍有足够中文内容 → 存入 deferredHolding 交给 Phase 2.6
                final clean = OcrService._v8Clean(line + suffix);
                if (OcrService._v8IsValidName(clean) &&
                    !holdings.any(
                        (h) => OcrService._isDuplicateName(h.name, clean))) {
                  debugPrint(
                      '[OCR-V8] V8-2c deferred (unicode variant): "$clean" amt=$selfAmt from anchor idx=$anchorIdx');
                  deferredHolding
                      .add(_DeferredName(clean, selfAmt, anchorIdx, k));
                  usedIndices.add(anchorIdx);
                  usedIndices.add(k);
                  break;
                }
              }
            }
            continue; // 无论是否成功都跳过（防止重复）
          }
        }

        // 纯金额行兜底也没找到，跳过此锚点
        usedIndices.add(anchorIdx);
        continue;
      }

      debugPrint(
          '[OCR-V8] V8-2 result: dataLineIdx=$dataLineIdx fundPrefix="$fundPrefix" amount=$amount nameFrom3Row="$nameFrom3Row"');
      // V8-3: fundPrefix为空时的多策略补全
      if (fundPrefix.isEmpty) {
        // V8-3a: 直接在锚点上方搜含公司名的行（优先，处理"金额行"+"基金名"+"锚点"格式）
        if (nameFrom3Row.isEmpty) {
          for (int k = anchorIdx - 1;
              k > prevAnchor && k >= anchorIdx - 5;
              k--) {
            if (usedIndices.contains(k) || anchorIndices.contains(k)) continue;
            final line = lines[k].trim();
            if (line.isEmpty ||
                OcrService._isNoiseLine(line) ||
                OcrService._isHeaderLine(line)) {
              continue;
            }
            if (OcrService._fundCompanyNames.any((c) => line.contains(c))) {
              nameFrom3Row = line;
              debugPrint('[OCR-V8] V8-3a found company line at $k: "$line"');
              break;
            }
          }
        }
        // V8-3b: 纯数字行格式（原逻辑）
        if (nameFrom3Row.isEmpty) {
          int? pureNumIdx;
          for (int k = anchorIdx - 1;
              k > prevAnchor && k >= anchorIdx - 6;
              k--) {
            if (usedIndices.contains(k) || anchorIndices.contains(k)) continue;
            final line = lines[k].trim();
            if (line.isEmpty ||
                OcrService._isNoiseLine(line) ||
                OcrService._isHeaderLine(line)) {
              continue;
            }
            if (RegExp(r'^[\d.+-]+$').hasMatch(line)) {
              pureNumIdx = k;
              break;
            }
          }
          if (pureNumIdx != null) {
            bool found = false;
            for (int k = pureNumIdx - 1;
                k > prevAnchor && k >= pureNumIdx - 2;
                k--) {
              if (usedIndices.contains(k) || anchorIndices.contains(k)) {
                continue;
              }
              final line = lines[k].trim();
              if (line.isEmpty ||
                  OcrService._isNoiseLine(line) ||
                  OcrService._isHeaderLine(line)) {
                continue;
              }
              if (OcrService._fundCompanyNames.any((c) => line.contains(c))) {
                nameFrom3Row = line;
                found = true;
                break;
              }
            }
            if (!found) {
              for (int k = pureNumIdx + 1;
                  k < lines.length && k <= pureNumIdx + 2;
                  k++) {
                if (usedIndices.contains(k) || anchorIndices.contains(k)) {
                  continue;
                }
                final line = lines[k].trim();
                if (line.isEmpty ||
                    OcrService._isNoiseLine(line) ||
                    OcrService._isHeaderLine(line)) {
                  continue;
                }
                if (OcrService._fundCompanyNames.any((c) => line.contains(c))) {
                  nameFrom3Row = line;
                  break;
                }
              }
            }
          }
        }
      }

      // V8-4: 组装基金名
      String raw = fundPrefix + suffix;
      debugPrint('[OCR-V8] V8-4: suffix="$suffix" raw="$raw"');
      if (!OcrService._v8IsValidName(OcrService._v8Clean(raw)) &&
          nameFrom3Row.isNotEmpty) {
        raw = nameFrom3Row + suffix;
      }
      final cleanName = OcrService._v8Clean(raw);

      // V8-4.5: 名字缺少类别后缀 → 推迟到 Phase 2.5 拼接
      // 支付宝 OCR 经常把基金名拆成两行（如"嘉实新能源新材料"+"混合C"）
      // 不完整名不应该进入 V8-6，否则 Phase 2.5 找不到可用行
      // ★ 正则需包容 OCR 误识（指教→指数）和括号内容（联接(LOF)C、指数(QDI-LOF)A）
      final hasTypeSuffix = RegExp(
              r'(混合|混台|指数|指教|股票|债券|ETF|LOF|QDII|QDI|联接|增强|优选)(\([^)]*\))?[A-C]?$')
          .hasMatch(cleanName);
      if (!hasTypeSuffix) {
        debugPrint(
            '[OCR-V8] V8-4.5: "$cleanName" missing type suffix, deferring to Phase 2.5');
        usedIndices.add(anchorIdx);
        usedIndices.add(dataLineIdx); // ★ 标 used 防 Phase 1.5 垃圾
        // 存入延迟列表，供 Phase 2.6 补全
        deferredHolding
            .add((_DeferredName(cleanName, amount, anchorIdx, dataLineIdx)));
        continue; // 跳到下一个锚点
      }

      // V8-5: 验证
      if (!OcrService._v8IsValidName(cleanName)) {
        // ★ V8.3: 后缀碎片（无公司前缀但有类型词）→ 存入 suffixFragments 待合并
        // 但如果名字含公司前缀，说明是完整基金名缺A/C后缀，不应当碎片
        final hasCompanyPrefix =
            OcrService._fundCompanyNames.any((c) => cleanName.startsWith(c));
        if (!hasCompanyPrefix &&
            RegExp(r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强|优选|量化)(\([^)]*\))?[A-Ca-c]?$')
                .hasMatch(cleanName)) {
          suffixFragments
              .add((name: cleanName, amount: amount, anchorIdx: anchorIdx));
          debugPrint(
              '[OCR-V8] V8-5: suffix fragment "$cleanName" amt=$amount saved for merge');
        } else if (hasCompanyPrefix) {
          // 有公司名但验证失败（通常缺A/C后缀），保留为holding + needsCodeMatch
          debugPrint(
              '[OCR-V8] V8-5: valid company name but incomplete "$cleanName" amt=$amount, keeping with needsCodeMatch');
          holdings.add(RecognizedHolding(
            code: '',
            name: cleanName,
            amount: amount,
            confidence: 0.5,
            needsCodeMatch: true,
          ));
        }
        usedIndices.add(anchorIdx);
        continue;
      }
      if (amount < 10) {
        usedIndices.add(anchorIdx);
        continue;
      }

      // ★ V8.2: 缺 A/C 后缀 → 尝试向下 1-2 行找独立的 C/A 字母
      var finalName = cleanName;
      if (RegExp(r'(混合|指数|指教|股票|债券|ETF|LOF|QDII|联接|增强|优选|混台)[A-Ca-c]?$')
              .hasMatch(cleanName) &&
          !RegExp(r'(混合|指数|指教|股票|债券|ETF|LOF|QDII|联接|增强|优选|混台)[A-C]$')
              .hasMatch(cleanName)) {
        for (int k = anchorIdx + 1;
            k < lines.length && k <= anchorIdx + 3;
            k++) {
          if (usedIndices.contains(k)) continue;
          final nextL = lines[k].trim();
          if (RegExp(r'^[A-Ca-c]$').hasMatch(nextL)) {
            finalName = cleanName + nextL.toUpperCase();
            debugPrint(
                '[OCR-V8] V8-5: appended suffix "$nextL" → "$finalName"');
            break;
          }
        }
      }

      // V8-6: 去重 & 添加
      final isDup =
          holdings.any((h) => OcrService._isDuplicateName(h.name, finalName));
      if (!isDup) {
        final dataLineText = lines[dataLineIdx];
        final (yp, hp, hpr) =
            OcrService._extractProfits(anchorLine, dataLineText);
        holdings.add(RecognizedHolding(
          code: '',
          name: finalName,
          amount: amount,
          yesterdayProfit: yp,
          holdingProfit: hp,
          holdingProfitRate: hpr,
          confidence: 0.7,
          needsCodeMatch: true,
        ));
      }

      usedIndices.add(anchorIdx);
      usedIndices.add(dataLineIdx);
    }

    debugPrint('[OCR-V8] Entering Phase 1.5 (inter-anchor recovery)...');
    // ===== Phase 1.5: 锚点间遗漏基金恢复 =====
    // 处理位于两个锚点之间、无专属锚点的基金
    // 如 "嘉实新能源新材料" 夹在噪声锚点与有效锚点之间，其数据行被上一锚点占用
    for (int i = 0; i < lines.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lines[i].trim();
      if (line.isEmpty ||
          OcrService._isNoiseLine(line) ||
          OcrService._isHeaderLine(line)) {
        continue;
      }
      if (!OcrService._fundCompanyNames.any((c) => line.contains(c))) continue;
      // ★ V8.1: 资讯标题含公司名但不是基金名（如"南方电网一季度投资大增49.5%"）
      if (OcrService._infoTitlePattern.hasMatch(line)) continue;
      if (OcrService._isPureAmountLine(line) ||
          OcrService._isPureProfitLine(line)) {
        continue;
      }

      double? amt;
      final suffixes = <String>[];
      // 先向下搜索后缀和金额
      for (int j = i + 1; j < lines.length && j <= i + 12; j++) {
        final nl = lines[j].trim();
        if (OcrService._isNoiseLine(nl) || OcrService._isHeaderLine(nl)) break;
        // 锚点行或另一基金名行 → 停止搜索
        if (RegExp(r'^[+-]\d[\d,]*\.\d{2}%').hasMatch(nl)) break;
        if (OcrService._fundCompanyNames.any((c) => nl.contains(c))) break;
        // 金额行
        if (amt == null) {
          final a = OcrService._extractAmountFromLine(nl);
          if (a != null && a >= 10) {
            amt = a;
            continue;
          }
        }
        // 后缀行（先strip | 前缀）
        final nlClean = nl.replaceFirst(RegExp(r'^[|\\s]+'), '');
        // ★ V8.2: 跳过含乱码的后缀行（日文假名/龐國@等）
        if (RegExp(r'[\u3040-\u309F\u30A0-\u30FF龜國@]{1,}').hasMatch(nlClean)) {
          continue;
        }
        // ★ V8.2: 跳过含“指数教基金國”等拼接垃圾的后缀
        if (RegExp(r'(指数|指教)教|基金國|基金区').hasMatch(nlClean)) continue;
        if (OcrService._isClassSuffix(nlClean)) {
          suffixes.add(nlClean);
          continue;
        }
        // 纯数字收益行
        if (RegExp(r'^[+-]?' + _kAmountCore + r'$').hasMatch(nl)) continue;
        // 找到金额后的非预期行 → 结束
        if (amt != null) break;
      }
      // 向上搜索金额（处理金额行在基金名上方的情况）
      if (amt == null) {
        for (int j = i - 1; j >= 0 && j >= i - 5; j--) {
          if (usedIndices.contains(j)) continue;
          final nl = lines[j].trim();
          if (nl.isEmpty ||
              OcrService._isNoiseLine(nl) ||
              OcrService._isHeaderLine(nl)) {
            continue;
          }
          final a = OcrService._extractAmountFromLine(nl);
          if (a != null && a >= 10) {
            amt = a;
            break;
          }
          if (OcrService._fundCompanyNames.any((c) => nl.contains(c))) break;
        }
      }

      if (amt != null && amt >= 10) {
        // 清洗名字：去掉行内金额（\d+\.\d{2}）和带符号收益（±\d+.\d{2}）
        final nameOnly =
            line.replaceAll(RegExp(r'[\-+]?' + _kAmountCore), '').trim();
        // ★ V8.3: 放宽后缀验证 — 改用「拼接后整体验证」方式
        // 之前逐个后缀白名单匹配太严，"设备指数A"等被拒
        final validSuffixes = <String>[];
        for (final suf in suffixes) {
          final sufClean = OcrService._v8Clean(suf);
          // 跳过乱码/垃圾
          if (RegExp(r'[\u3040-\u309F\u30A0-\u30FF龜國@]').hasMatch(sufClean)) {
            continue;
          }
          if (RegExp(r'(指数|指教)教|基金國|基金区').hasMatch(sufClean)) continue;
          // 方法：拼接后看整体是否含类型词+份额后缀
          final trial = OcrService._v8Clean(nameOnly + sufClean);
          if (RegExp(
                  r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强|优选|量化)(\([^)]*\))?[A-Ca-c]?$')
              .hasMatch(trial)) {
            validSuffixes.add(sufClean);
          }
        }
        final clean = OcrService._v8Clean(nameOnly + validSuffixes.join());
        debugPrint(
            '[OCR-V8] Phase 1.5 found: "$clean" amt=$amt suffixes=$suffixes validSuffixes=$validSuffixes');
        if (OcrService._v8IsValidName(clean) &&
            !holdings.any((h) => OcrService._isDuplicateName(h.name, clean))) {
          final (yp, hp, hpr) = OcrService._extractProfits(lines[i], null);
          // ★ V8.2: 缺 A/C 后缀时，尝试向下1-2行找独立 A/C
          var finalName = clean;
          if (RegExp(r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强)[A-Ca-c]?$')
                  .hasMatch(clean) &&
              !RegExp(r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强)[A-C]$')
                  .hasMatch(clean)) {
            // 名字以类型词结尾但缺 A/C
            for (int jj = i + 1; jj < lines.length && jj <= i + 3; jj++) {
              if (usedIndices.contains(jj)) continue;
              final nextL = lines[jj].trim();
              if (RegExp(r'^[A-Ca-c]$').hasMatch(nextL)) {
                finalName = clean + nextL.toUpperCase();
                debugPrint(
                    '[OCR-V8] Phase 1.5: appended suffix "$nextL" → "$finalName"');
                break;
              }
            }
          }
          // ★ 缺类型后缀时存入 deferredHolding 交给 Phase 2.6 补全
          final hasTypeSuffix =
              RegExp(r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强)[A-C]?$')
                  .hasMatch(finalName);
          if (!hasTypeSuffix) {
            debugPrint(
                '[OCR-V8] Phase 1.5: deferring "$finalName" (no type suffix) to Phase 2.6');
            deferredHolding.add(_DeferredName(finalName, amt, i, i));
          } else {
            holdings.add(RecognizedHolding(
                code: '',
                name: finalName,
                amount: amt,
                yesterdayProfit: yp,
                holdingProfit: hp,
                holdingProfitRate: hpr,
                confidence: 0.5,
                needsCodeMatch: true));
          }
        } else if (OcrService._v8IsValidName(clean) == false &&
            validSuffixes.isEmpty &&
            RegExp(r'[\u4e00-\u9fa5]{4,}').hasMatch(clean)) {
          // ★ V8.2: 即使名字不完整（缺后缀），只要有4+汉字且含公司名，也加入 needsCodeMatch
          // 这样后端基金代码匹配可以补全名字
          final baseClean = OcrService._v8Clean(nameOnly);
          if (OcrService._v8IsValidName(baseClean) ||
              (OcrService._fundCompanyNames.any((c) => baseClean.contains(c)) &&
                  baseClean.length >= 6)) {
            debugPrint(
                '[OCR-V8] Phase 1.5: incomplete but salvageable "$baseClean", deferring to Phase 2.6');
            deferredHolding.add(_DeferredName(baseClean, amt, i, i));
          }
        }
        usedIndices.add(i);
      }
    }

    // ===== Phase 1.6: 纯数字行锚点兜底 =====
    // 处理支付宝底部基金的纯数字锚点（如 "+0.96"），在锚点前向上搜索基金名+金额
    for (int i = 0; i < lines.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lines[i].trim();
      // 纯数字行（非锚点格式：非 ±数字% 也非 ±数字±数字%）
      if (RegExp(r'[\u4e00-\u9fa5]').hasMatch(line)) continue;
      if (line.contains('%')) continue;
      if (!RegExp(r'^[+-]?' + _kAmountCore + r'(?:[+-]' + _kAmountCore + r')?$')
          .hasMatch(line)) {
        continue;
      }

      // 向前搜索基金名+金额
      String? fundName;
      double? amt;
      for (int k = i - 1; k >= 0 && k >= i - 12; k--) {
        if (usedIndices.contains(k)) continue;
        final nl = lines[k].trim();
        if (nl.isEmpty ||
            OcrService._isNoiseLine(nl) ||
            OcrService._isHeaderLine(nl)) {
          continue;
        }
        if (RegExp(r'^[+-]\d[\d,]*\.\d{2}%').hasMatch(nl)) break;
        if (OcrService._fundCompanyNames.any((c) => nl.contains(c)) &&
            !OcrService._isPureAmountLine(nl) &&
            !OcrService._isPureProfitLine(nl)) {
          fundName ??= nl;
          final a = OcrService._extractAmountFromLine(nl);
          if (a != null && a >= 10 && amt == null) amt = a;
          continue;
        }
        final a = OcrService._extractAmountFromLine(nl);
        if (a != null && a >= 10 && amt == null) {
          amt = a;
          if (fundName == null) {
            for (int pk = k - 1; pk >= 0 && pk >= k - 4; pk--) {
              final pn = lines[pk].trim();
              if (OcrService._fundCompanyNames.any((c) => pn.contains(c)) &&
                  !OcrService._isPureAmountLine(pn) &&
                  !OcrService._isPureProfitLine(pn)) {
                fundName = pn;
                break;
              }
            }
          }
        }
      }

      if (fundName != null && amt != null && amt >= 10) {
        final clean = OcrService._v8Clean(fundName);
        if (OcrService._v8IsValidName(clean) &&
            !holdings.any((h) => OcrService._isDuplicateName(h.name, clean))) {
          final (yp, hp, hpr) = OcrService._extractProfits(line, null);
          holdings.add(RecognizedHolding(
              code: '',
              name: clean,
              amount: amt,
              yesterdayProfit: yp,
              holdingProfit: hp,
              holdingProfitRate: hpr,
              confidence: 0.5,
              needsCodeMatch: true));
        }
        usedIndices.add(i);
      }
    }

    // ===== Phase 2: 后缀行兜底 =====
    // 处理 OCR 右列极端截断导致 % 完全丢失的情况
    // 例如: "广发远见智选混合646.75+117.79" 后跟 "C-1.44+"
    for (int i = 0; i < lines.length - 1; i++) {
      if (usedIndices.contains(i)) continue;
      final dl = lines[i].trim();
      if (dl.isEmpty ||
          OcrService._isNoiseLine(dl) ||
          OcrService._isHeaderLine(dl)) {
        continue;
      }
      final amt = OcrService._extractAmountFromLine(dl);
      if (amt == null || amt < 10) continue;
      if (!OcrService._fundCompanyNames.any((c) => dl.contains(c))) continue;

      final nextLine = (i + 1 < lines.length) ? lines[i + 1].trim() : '';
      if (!OcrService._isSuffixLine(nextLine) &&
          !RegExp(r'^(?:ETF联接|QDII|LOF)[A-C]?(?:\([A-Z]+\))?[A-C]?$')
              .hasMatch(nextLine)) {
        continue;
      }

      // 提取数据行前缀（金额之前的部分）
      final amountMatch = RegExp(r'[-]?(' + _kAmountCore + r')').firstMatch(dl);
      if (amountMatch == null) continue;
      final prefix = dl.substring(0, amountMatch.start).trim();

      // 提取后缀文本（第一个±数字之前）
      final pmMatch = RegExp(r'[+-]\d').firstMatch(nextLine);
      var suffix = pmMatch != null
          ? nextLine.substring(0, pmMatch.start).trim()
          : nextLine;
      suffix = suffix.replaceAll(RegExp(r'[,，)）\]]+$'), '');

      final rawName = prefix + suffix;
      final cleanName = OcrService._v8Clean(rawName);

      if (OcrService._v8IsValidName(cleanName) && amt >= 10) {
        final (yp, hp, hpr) = OcrService._extractProfits(lines[i], dl);
        holdings.add(RecognizedHolding(
          code: '',
          name: cleanName,
          amount: amt,
          yesterdayProfit: yp,
          holdingProfit: hp,
          holdingProfitRate: hpr,
          confidence: 0.5,
          needsCodeMatch: true,
        ));
        usedIndices.add(i);
        usedIndices.add(i + 1);
      }
    }

    debugPrint('[OCR-V8] Entering Phase 2.5 (cross-line name join)...');
    // ===== Phase 2.5: 跨行基金名后缀拼接兜底 =====
    // 处理 MLKit 将基金名拆成两行的情况
    // 例如: "博道上证科创板综" + "合指数增强C 332.81"
    for (int i = 0; i < lines.length - 1; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lines[i].trim();
      if (line.isEmpty ||
          OcrService._isNoiseLine(line) ||
          OcrService._isHeaderLine(line)) {
        continue;
      }
      if (!OcrService._fundCompanyNames.any((c) => line.contains(c))) continue;
      // 检查当前行是否以不完整词结尾（如"综"、"装"、"健"）
      final incompleteEndings = [
        '综',
        '装',
        '健',
        '联',
        '连',
        '增',
        '成',
        '新',
        '造',
        '技',
        '选',
        '工',
        '资',
        '先',
        '料',
        '赢'
      ];
      if (!incompleteEndings.any((e) => line.endsWith(e))) continue;

      // 向后搜索拼接行
      for (int j = i + 1; j < lines.length && j <= i + 3; j++) {
        if (usedIndices.contains(j)) continue;
        final nl = lines[j].trim();
        if (nl.isEmpty ||
            OcrService._isNoiseLine(nl) ||
            OcrService._isHeaderLine(nl)) {
          break;
        }
        // ★ V8.1: 含日文乱码的行不应作为拼接源
        if (RegExp(r'[\u3040-\u309F\u30A0-\u30FF龜國@]{2,}').hasMatch(nl)) break;

        // 检查下一行是否以基金类型词开头（先去掉行首|等噪声）
        final nlClean = nl.replaceFirst(RegExp(r'^[|\\s]+'), '');
        final typeWords = [
          '合',
          '台',
          '指数',
          '主题',
          '混合',
          'ETF',
          '债券',
          '股票',
          '联接',
          '量化',
          '増强',
          '增强',
          '先锋',
          '健康',
          '优选',
          '制造'
        ];
        if (!typeWords.any((w) => nlClean.startsWith(w))) break;

        // 拼接基金名（用清理后的行）
        final combinedName = line +
            nlClean.replaceAll(RegExp(r'[+-]?\d[\d,]*\.\d{2}.*'), '').trim();
        final clean = OcrService._v8Clean(combinedName);

        // 从拼接行或再下一行提取金额
        double? amt;
        final amtFromNext = OcrService._extractAmountFromLine(nl);
        if (amtFromNext != null && amtFromNext >= 10) {
          amt = amtFromNext;
        } else if (j + 1 < lines.length) {
          final amtFromBelow =
              OcrService._extractAmountFromLine(lines[j + 1].trim());
          if (amtFromBelow != null && amtFromBelow >= 10) {
            amt = amtFromBelow;
            usedIndices.add(j + 1);
          }
        }
        // 向上搜索金额（处理金额行在基金名上方的情况）
        if (amt == null) {
          for (int k = i - 1; k >= 0 && k >= i - 5; k--) {
            if (usedIndices.contains(k)) continue;
            final aboveLine = lines[k].trim();
            if (aboveLine.isEmpty ||
                OcrService._isNoiseLine(aboveLine) ||
                OcrService._isHeaderLine(aboveLine)) {
              continue;
            }
            final a = OcrService._extractAmountFromLine(aboveLine);
            if (a != null && a >= 10) {
              amt = a;
              break;
            }
            if (OcrService._fundCompanyNames
                .any((c) => aboveLine.contains(c))) {
              break;
            }
          }
        }

        if (amt != null && amt >= 10 && OcrService._v8IsValidName(clean)) {
          final isDup =
              holdings.any((h) => OcrService._isDuplicateName(h.name, clean));
          if (!isDup) {
            final (yp, hp, hpr) = OcrService._extractProfits(lines[i], null);
            holdings.add(RecognizedHolding(
              code: '',
              name: clean,
              amount: amt,
              yesterdayProfit: yp,
              holdingProfit: hp,
              holdingProfitRate: hpr,
              confidence: 0.5,
              needsCodeMatch: true,
            ));
            usedIndices.add(i);
            usedIndices.add(j);
          }
        }
        break; // 只看第一行拼接候选
      }
    }

    // ===== Phase 2.6: 补全 V8-4.5 推迟的不完整名 =====
    // 从锚点后搜索后缀行（如"锋混合C"、"产业主题ETF联接C"），拼回完整名
    for (final d in deferredHolding) {
      // 跳过明显非基金名的推迟项（如纯数字 "-1.8"）
      if (!OcrService._fundCompanyNames.any((c) => d.name.contains(c)) &&
          !RegExp(r'[\u4e00-\u9fff]{2,}').hasMatch(d.name)) {
        continue;
      }

      // 从锚点行向下搜索最多8行，找含基金类型词的行
      for (int j = d.anchorIdx + 1;
          j < lines.length && j <= d.anchorIdx + 8;
          j++) {
        if (usedIndices.contains(j)) continue;
        final nextLine = lines[j].trim().replaceFirst(RegExp(r'^[|\\s]+'), '');
        if (nextLine.isEmpty) continue;
        // ★ V8.1: 资讯标题行跳过
        if (OcrService._isNoiseLine(nextLine)) continue;
        // 后缀行含基金类型词（用 contains 比 startsWith 更灵活，OCR后缀行可能不以类型词开头）
        final typeWords = [
          '混合',
          '混台',
          '指数',
          '指教',
          'ETF',
          '联接',
          '股票',
          '债券',
          '量化',
          '増强',
          '增强',
          '先锋',
          '优选',
          '制造',
          '主题',
          '产业',
          '金属',
          '锋',
          '康',
          '合',
          '台'
        ];
        if (!typeWords.any((w) => nextLine.contains(w))) continue;
        // 后缀行不应是另一个完整基金名（含公司名+类型词+ABCS后缀）
        final isFullFundName =
            OcrService._fundCompanyNames.any((c) => nextLine.contains(c)) &&
                RegExp(r'(混合|指数|ETF|股票|债券|联接)[ABC]?$').hasMatch(
                    nextLine.replaceAll(RegExp(r'[+-]?\d[\d,]*\.\d{2}.*'), ''));
        if (isFullFundName) continue;
        // 拼接：从后缀行提取纯名称部分（去掉金额和收益数据）
        var suffixPart = nextLine
            .replaceAll(RegExp(r'[+-]?\d[\d,]*\.\d{2}.*'), '') // 去金额/收益
            .replaceAll(RegExp(r'^\d+[,.]\d+.*'), '') // 去纯数字行残余
            .trim();
        // 如果后缀行去金额后为空，尝试保留到第一个数字之前的部分
        if (suffixPart.isEmpty) {
          final beforeNum = RegExp(r'^(.*?)[+-]?\d').firstMatch(nextLine);
          if (beforeNum != null) suffixPart = beforeNum.group(1)!.trim();
        }
        // ★ V8.1: 后缀行乱码检测 — 含日文假名/特殊符号的行是垃圾拼接源
        if (RegExp(r'[\u3040-\u309F\u30A0-\u30FF龜國@]{2,}').hasMatch(nextLine)) {
          debugPrint(
              '[OCR-V8] Phase 2.6: skip garbage suffix line $j: "$nextLine"');
          continue; // 不用 break，继续看下一行
        }
        if (suffixPart.isEmpty) continue;
        // ★ V8.1: 后缀行纯数字检测 — 防止份额数字混入（如 "136"）
        if (RegExp(r'^\d{3,}$').hasMatch(suffixPart)) continue;
        // ★ OCR 变体规范化: 台→合, 指教→指数, (QDI1→(QDII
        var normSuffix = suffixPart
            .replaceAll('台', '合')
            .replaceAll('指教', '指数')
            .replaceAll('(QDI1', '(QDII')
            .replaceAll(')-LOF)', '-LOF)');
        // ★ 重叠检测: 基名尾与后缀头有重叠字符时去重
        // 如 "科技" + "技指数" → 重叠 "技" → "科技指数"
        var baseName = d.name;
        for (int overlap = 1;
            overlap <= 3 &&
                overlap < normSuffix.length &&
                overlap < baseName.length;
            overlap++) {
          if (baseName.endsWith(normSuffix.substring(0, overlap))) {
            baseName = baseName.substring(0, baseName.length - overlap);
            debugPrint(
                '[OCR-V8] Phase 2.6: overlap detected, trimmed base to "$baseName"');
            break;
          }
        }
        final combinedName = baseName + normSuffix;
        final clean = OcrService._v8Clean(combinedName);
        debugPrint(
            '[OCR-V8] Phase 2.6 try: "${d.name}" + "$suffixPart" → "$clean" (line $j: "$nextLine")');
        if (OcrService._v8IsValidName(clean)) {
          final isDup =
              holdings.any((h) => OcrService._isDuplicateName(h.name, clean));
          if (!isDup) {
            holdings.add(RecognizedHolding(
              code: '',
              name: clean,
              amount: d.amount,
              yesterdayProfit: null,
              holdingProfit: null,
              holdingProfitRate: null,
              confidence: 0.5,
              needsCodeMatch: true,
            ));
            usedIndices.add(j);
            debugPrint(
                '[OCR-V8] Phase 2.6: completed "${d.name}" → "$clean" using line $j');
          } else {
            debugPrint('[OCR-V8] Phase 2.6: skip duplicate "$clean"');
          }
        }
        break; // 只看第一个含 typeWord 的行
      }
    }

    // ★ Phase 2.6 fallback: 对 Phase 2.6 未能补全的 deferred 项，仍以不完整名加入 holdings
    // 后端基金代码匹配可以补全名字（如"天弘中证细分化工" → 匹配到完整名）
    final completedNames = holdings.map((h) => h.name).toSet();
    for (final d in deferredHolding) {
      if (completedNames.contains(d.name)) continue; // 已被 Phase 2.6 补全
      if (holdings.any((h) => OcrService._isDuplicateName(h.name, d.name))) {
        continue;
      }
      if (!OcrService._fundCompanyNames.any((c) => d.name.contains(c)) &&
          !RegExp(r'[\u4e00-\u9fa5]{4,}').hasMatch(d.name)) {
        continue;
      }
      debugPrint(
          '[OCR-V8] Phase 2.6 fallback: adding incomplete "${d.name}" amt=${d.amount} with needsCodeMatch');
      holdings.add(RecognizedHolding(
        code: '',
        name: d.name,
        amount: d.amount,
        yesterdayProfit: null,
        holdingProfit: null,
        holdingProfitRate: null,
        confidence: 0.3,
        needsCodeMatch: true,
      ));
    }

    debugPrint('[OCR-V8] Total holdings found: ${holdings.length}');
    // ★ V8.2: 后处理 — 小写 c→C 归一化 + 后缀碎片合并
    for (int i = 0; i < holdings.length; i++) {
      final h = holdings[i];
      // 类型词后的小写 a/b/c → 大写
      var name = h.name.replaceAllMapped(
        RegExp(r'(混合|指数|指教|股票|债券|ETF|LOF|QDII|联接|增强|优选|混台)([abc])$'),
        (m) => '${m[1]}${m[2]!.toUpperCase()}',
      );
      holdings[i] = RecognizedHolding(
        code: h.code,
        name: name,
        amount: h.amount,
        yesterdayProfit: h.yesterdayProfit,
        holdingProfit: h.holdingProfit,
        holdingProfitRate: h.holdingProfitRate,
        confidence: h.confidence,
        needsCodeMatch: h.needsCodeMatch,
      );
    }
    // ★ V8.2: 后缀碎片合并 — 同金额的「不完整名 + 后缀碎片名」→ 合并
    // 如 "天弘中证I业有色"(amt=222.38) + "金属主题ETF联接C"(amt=222.38)
    //   → "天弘中证工业有色金属主题ETF联接C"
    final merged = <int>{}; // indices to remove
    for (int i = 0; i < holdings.length; i++) {
      if (merged.contains(i)) continue;
      final hi = holdings[i];
      for (int j = i + 1; j < holdings.length; j++) {
        if (merged.contains(j)) continue;
        final hj = holdings[j];
        // 同金额（允许微小误差）且名字可拼接
        if ((hi.amount - hj.amount).abs() < 0.1) {
          final nameI = hi.name;
          final nameJ = hj.name;
          // 检测哪个是前缀碎片、哪个是后缀碎片
          final suffixPattern = RegExp(
              r'^(金属|主题|产业|科技|先锋|制造|装备|新能源|低碳|有色|化工|光伏|电网|通信|细分|瑞享)(.*)(ETF|LOF|联接|混合|指数|股票|债券|增强|优选)(\\([^)]*\\))?[A-C]?$');
          String? mergedName;
          if (suffixPattern.hasMatch(nameJ) && !suffixPattern.hasMatch(nameI)) {
            // j 是后缀碎片，i 是前缀碎片
            mergedName = OcrService._v8Clean(nameI + nameJ);
          } else if (suffixPattern.hasMatch(nameI) &&
              !suffixPattern.hasMatch(nameJ)) {
            // i 是后缀碎片，j 是前缀碎片
            mergedName = OcrService._v8Clean(nameJ + nameI);
          }
          if (mergedName != null && OcrService._v8IsValidName(mergedName)) {
            debugPrint(
                '[OCR-V8] V8.2 merge: "$nameI" + "$nameJ" → "$mergedName"');
            holdings[i] = RecognizedHolding(
              code: hi.code,
              name: mergedName,
              amount: hi.amount,
              yesterdayProfit: hi.yesterdayProfit,
              holdingProfit: hi.holdingProfit,
              holdingProfitRate: hi.holdingProfitRate,
              confidence: 0.7,
              needsCodeMatch: true,
            );
            merged.add(j);
          }
        }
      }
    }
    if (merged.isNotEmpty) {
      final mergedList = <RecognizedHolding>[];
      for (int i = 0; i < holdings.length; i++) {
        if (!merged.contains(i)) mergedList.add(holdings[i]);
      }
      holdings.clear();
      holdings.addAll(mergedList);
    }
    // ★ V8.3: suffixFragments 合并 — 后缀碎片（无公司前缀）+ 前缀碎片（无类型后缀）→ 按金额匹配
    for (final sf in suffixFragments) {
      bool matched = false;
      for (int i = 0; i < holdings.length; i++) {
        final h = holdings[i];
        // 同金额 + 前缀碎片缺类型词
        if ((h.amount - sf.amount).abs() < 0.1) {
          final hasTypeSuffix = RegExp(
                  r'(混合|指数|股票|债券|ETF|LOF|QDII|联接|增强|优选|量化)(\\([^)]*\\))?[A-Ca-c]?$')
              .hasMatch(h.name);
          if (!hasTypeSuffix) {
            // h 是前缀碎片，sf 是后缀碎片 → 拼接
            final trialName = OcrService._v8Clean(h.name + sf.name);
            if (OcrService._v8IsValidName(trialName)) {
              debugPrint(
                  '[OCR-V8] V8.3 suffix merge: "${h.name}" + "${sf.name}" → "$trialName"');
              holdings[i] = RecognizedHolding(
                code: h.code,
                name: trialName,
                amount: h.amount,
                yesterdayProfit: h.yesterdayProfit,
                holdingProfit: h.holdingProfit,
                holdingProfitRate: h.holdingProfitRate,
                confidence: 0.7,
                needsCodeMatch: true,
              );
              matched = true;
              break;
            }
          }
        }
      }
      if (!matched) {
        // 后缀碎片没匹配到，单独加入（needsCodeMatch=true）
        debugPrint(
            '[OCR-V8] V8.3 suffix fragment unmatched: "${sf.name}" amt=${sf.amount}');
      }
    }
    for (int i = 0; i < holdings.length; i++) {
      debugPrint(
          '[OCR-V8]   #$i: ${holdings[i].name} amt=${holdings[i].amount}');
    }
    final skippedLineIndices = <int>[];
    for (int i = 0; i < lines.length; i++) {
      if (!usedIndices.contains(i) && lines[i].trim().isNotEmpty) {
        skippedLineIndices.add(i);
      }
    }

    return AlipayTextParseResult(
      holdings: holdings,
      anchors: List<int>.unmodifiable(anchorIndices),
      fallbackAnchors: List<int>.unmodifiable(fallbackAnchorIndices),
      usedLineIndices: List<int>.unmodifiable(usedIndices.toList()..sort()),
      skippedLineIndices: List<int>.unmodifiable(skippedLineIndices),
    );
  }
}
