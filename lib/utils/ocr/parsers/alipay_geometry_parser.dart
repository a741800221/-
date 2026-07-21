part of '../../ocr_service.dart';

/// 支付宝持仓截图 —— 几何驱动解析器。
///
/// 取代旧的 V8(纯文本锚点，1300+ 行特例)与 V9(坐标矩阵)双路方案。
/// 设计原则：**只信几何，不堆特例**。
///
/// 支付宝持仓页的客观版式（已由 5 张真机样本验证，列位置高度稳定）：
///   名字列  ~22% 宽   市值列 ~58% 宽   收益率/昨收列 ~88% 宽
///   每只基金一行「持仓市值」裸金额，位置最稳、OCR 最可靠（实测 25/25）；
///   基金名可能折成多行（如「东方阿尔法瑞享混」+「合C」），
///   但都落在该基金的垂直区间内、且贴着名字列 X 范围。
///
/// 解析流程（**以市值金额为行锚**，取代旧的收益率锚）：
///   1. 用 block 的中心 X 做一维聚类，自适应求出「名字列」X 上界。
///   2. 收集数据区所有「裸金额」(无 ± 号、无 %、≥10)，取其 cx 中位数
///      定位「市值列」，只认这一列的金额作行锚——每只基金唯一一个。
///      （旧版用收益率 `±X.XX%` 作锚，但收益率 OCR 常缺失/畸变，缺锚的
///        基金会被并进相邻区间，两名拼一条、丢一只——这是主要缺陷。）
///   3. 名字列 block 按「最近的金额锚(Y 距离)」归属，自适应距离阈值挡表头；
///      折行天然靠 Y 邻近拼回。
///   4. 收益率按 Y 就近 attach。交给 FundNameNormalizer 清洗。
class AlipayGeometryParser {
  const AlipayGeometryParser._();

  static AlipayGeometryParseResult parseDetailed(List<OcrBlock> blocks,
      {double imageWidth = 1080}) {
    if (blocks.length < 6) {
      return const AlipayGeometryParseResult(
          holdings: [], nameColRight: 0, rateAnchorCount: 0,
          failureReason: 'too_few_blocks');
    }

    final nameColRight = _detectNameColumnRight(blocks, imageWidth);

    // —— 市值金额候选：数据区内的裸金额（无 ± 号、无 %、≥10）——
    final bareAmounts = blocks.where((b) {
      if (b.centerx <= nameColRight) return false;
      if (b.text.contains('%')) return false;
      final a = _amountFromCell(b.text);
      return a != null && a >= 10;
    }).toList();

    if (bareAmounts.isEmpty) {
      return AlipayGeometryParseResult(
          holdings: const [], nameColRight: nameColRight, rateAnchorCount: 0,
          failureReason: 'no_amount_anchor');
    }

    // 市值列 X：裸金额 cx 的中位数（对少量错列杂散数鲁棒）。只认贴近此列的
    // 金额作行锚，把右侧「昨日收益」丢正负号的散数（如 49.23@88%宽）排除。
    final amountColX =
        _median(bareAmounts.map((b) => b.centerx).toList());
    final colTol = imageWidth * 0.10;
    final anchors = bareAmounts
        .where((b) => (b.centerx - amountColX).abs() < colTol)
        .toList()
      ..sort((a, b) => a.centery.compareTo(b.centery));

    // 去重：同一只基金若被 OCR 拆出两个近 Y 的市值块，只留第一个。
    final rowAnchors = <OcrBlock>[];
    for (final a in anchors) {
      if (rowAnchors.isNotEmpty) {
        final prev = rowAnchors.last;
        final prevH = prev.bottom - prev.top;
        if ((a.centery - prev.centery).abs() < prevH * 0.6) continue;
      }
      rowAnchors.add(a);
    }

    // 名字列候选块：非数字、非结构噪声。
    final nameBlocks = blocks
        .where((b) =>
            b.centerx <= nameColRight &&
            !_isNumericish(b.text) &&
            !_isStructuralNoise(b.text))
        .toList();

    // 收益率锚（用于就近 attach 涨跌幅，不再作行分隔）。
    final rateBlocks = blocks
        .where((b) => _rateAnchorPattern.hasMatch(b.text))
        .toList();

    // 名字归属距离上限：随版式自适应——取相邻行间距中位数的 0.5，
    // 既容纳折行续块（约 1 行高），又挡掉更远的表头/上一行。
    final nameDistCap = _rowSpacingCap(rowAnchors);

    final holdings = <RecognizedHolding>[];
    for (var i = 0; i < rowAnchors.length; i++) {
      final anchor = rowAnchors[i];
      final amount = _amountFromCell(anchor.text)!;

      // 归属本行的名字块：以「最近的金额锚」为准，且距离在上限内。
      final parts = nameBlocks.where((nb) {
        var bestJ = 0;
        var bestD = double.infinity;
        for (var j = 0; j < rowAnchors.length; j++) {
          final d = (nb.centery - rowAnchors[j].centery).abs();
          if (d < bestD) {
            bestD = d;
            bestJ = j;
          }
        }
        return bestJ == i && bestD <= nameDistCap;
      }).toList()
        ..sort((a, b) => a.centery.compareTo(b.centery));
      if (parts.isEmpty) continue;

      // 折行拼接：逐块去掉 `|` 竖线噪声与空白后相连（基金名内绝不含 `|`）。
      final rawName = parts
          .map((b) => b.text.replaceAll(RegExp(r'[|\s]'), ''))
          .join();
      final name = FundNameNormalizer.applyOcrCorrections(
          FundNameNormalizer.cleanV8(rawName));
      if (name.length < 3) continue;

      // 涨跌幅：Y 最近的收益率锚（限本行高度内）。
      final rowH = anchor.bottom - anchor.top;
      double? rate;
      double bestRateD = rowH * 1.6;
      for (final rb in rateBlocks) {
        final d = (rb.centery - anchor.centery).abs();
        if (d <= bestRateD) {
          final m = _rateAnchorPattern.firstMatch(rb.text);
          if (m != null) {
            rate = double.tryParse(m.group(1)!.replaceAll(',', ''));
            bestRateD = d;
          }
        }
      }

      // 去重：同名（前缀近似）只留一条。
      if (holdings.any((h) => OcrService._isDuplicateName(h.name, name))) {
        continue;
      }

      // 行垂直区间：名字块与金额锚的并集,外扩半行高——供 UI 裁原图对照条。
      var top = anchor.top, bottom = anchor.bottom;
      for (final p in parts) {
        if (p.top < top) top = p.top;
        if (p.bottom > bottom) bottom = p.bottom;
      }
      final pad = rowH * 0.5;

      holdings.add(RecognizedHolding(
        code: '',
        name: name,
        amount: amount,
        holdingProfitRate: rate,
        confidence: 0.7,
        needsCodeMatch: true,
        sourceTop: top - pad,
        sourceBottom: bottom + pad,
      ));
    }

    return AlipayGeometryParseResult(
      holdings: holdings,
      nameColRight: nameColRight,
      rateAnchorCount: rowAnchors.length,
      failureReason: holdings.isEmpty ? 'no_holdings_extracted' : null,
    );
  }

  static List<RecognizedHolding> parse(List<OcrBlock> blocks,
          {double imageWidth = 1080}) =>
      parseDetailed(blocks, imageWidth: imageWidth).holdings;

  // ── 几何小工具 ──────────────────────────────────────────────
  /// 中位数（输入非空）。
  static double _median(List<double> xs) {
    final s = xs.toList()..sort();
    final n = s.length;
    return n.isOdd ? s[n ~/ 2] : (s[n ~/ 2 - 1] + s[n ~/ 2]) / 2;
  }

  /// 名字归属距离上限：相邻行锚 Y 间距中位数的 0.5；行数不足时给保守兜底。
  static double _rowSpacingCap(List<OcrBlock> rowAnchors) {
    if (rowAnchors.length < 2) {
      final h =
          rowAnchors.isEmpty ? 60.0 : rowAnchors.first.bottom - rowAnchors.first.top;
      return h * 2.0;
    }
    final diffs = <double>[];
    for (var i = 1; i < rowAnchors.length; i++) {
      diffs.add(rowAnchors[i].centery - rowAnchors[i - 1].centery);
    }
    return _median(diffs) * 0.5;
  }


  // ── 几何：自适应求名字列右边界 ────────────────────────────
  /// 名字列贴左，金额/收益率列在右半区。用中心 X 做一维间隙分割：
  /// 取所有 block 的 cx，找最靠左那簇（名字列）与右侧簇之间的最大间隙，
  /// 名字列右界 = 名字簇最大 X 与该间隙中点的较小者。不硬编码百分比。
  static double _detectNameColumnRight(List<OcrBlock> blocks, double width) {
    final xs = blocks.map((b) => b.centerx).toList()..sort();
    // 默认兜底：宽度 40%（名字列通常在 22% 内，40% 给足冗余）。
    final fallback = width * 0.40;
    if (xs.length < 4) return fallback;

    // 在 [15%,55%] 宽度范围内找最大水平间隙作为“名字列/数据列”分界。
    final lo = width * 0.15, hi = width * 0.55;
    double bestGap = 0, boundary = fallback;
    for (var i = 1; i < xs.length; i++) {
      final a = xs[i - 1], b = xs[i];
      final mid = (a + b) / 2;
      if (mid < lo || mid > hi) continue;
      final gap = b - a;
      if (gap > bestGap) {
        bestGap = gap;
        boundary = mid;
      }
    }
    return boundary;
  }

  // ── 文本判定小工具（纯函数，无单图特例）────────────────────
  static final _rateAnchorPattern = RegExp(r'([+-]?\d[\d,]*\.\d{2})%');

  /// 纯数字/金额/收益样式（不该进名字）。
  static bool _isNumericish(String text) {
    final t = text.replaceAll(RegExp(r'\s'), '');
    if (t.isEmpty) return true;
    if (RegExp(r'^[+-]?\d[\d,]*\.?\d*%?$').hasMatch(t)) return true;
    // 中文字符占比过低（多为数字/符号噪声）。
    final han = RegExp(r'[一-龥]').allMatches(t).length;
    return han == 0;
  }

  /// 结构性噪声：表头、资讯插卡、标签等（复用 OcrService 既有判定）。
  ///
  /// 注意：先剥掉 `|` 竖线再判定。几何法里 `|` 是 block 分隔噪声（如折行续行
  /// `|合指数增强C`），而 OcrService 的资讯标题正则把「`|` + 含‘增/涨/收益’」
  /// 当成广告文案——那是给 V8 原始行设计的，会误杀正常折行名。
  static bool _isStructuralNoise(String text) {
    final t = text.replaceAll('|', '').trim();
    if (t.isEmpty) return true;
    if (_rowLabelNoise.hasMatch(t)) return true;
    return OcrService._isNoiseLine(t) ||
        OcrService._isHeaderLine(t) ||
        OcrService._infoTitlePattern.hasMatch(t);
  }

  /// 支付宝持仓行下方的角标/水印 OCR 残块（「指数基金」「定投」标签的畸变）。
  /// 金额锚法按 Y 邻近收名字，会把这些落在行下方的碎块粘进名字尾部
  /// （如 `广发中证500ETF联接(LOF)C` + `E指教基金@`）。「指数基金」角标 OCR
  /// 常被读成 指数/指教/指妆/散 基金；真基金名绝不出现「指X基金/散基金/指散」，
  /// 据此剔除，不误伤正常名。
  static final _rowLabelNoise =
      RegExp(r'指.基金|散基金|指散|定投|^名系');


  /// 从单个 block 文本里取金额（复用 service 的千分位容错解析）。
  static double? _amountFromCell(String text) {
    final t = text.replaceAll(RegExp(r'\s'), '');
    // 排除带 ± 号的收益数字，只认「裸金额」。
    if (RegExp(r'^[+-]').hasMatch(t)) return null;
    final m = RegExp('^($_kAmountCore)').firstMatch(t);
    if (m == null) return null;
    return OcrService._parseAmount(m.group(1)!);
  }
}

/// 几何解析诊断结果。
class AlipayGeometryParseResult {
  final List<RecognizedHolding> holdings;
  final double nameColRight;
  final int rateAnchorCount;
  final String? failureReason;

  const AlipayGeometryParseResult({
    required this.holdings,
    required this.nameColRight,
    required this.rateAnchorCount,
    this.failureReason,
  });
}
