part of '../../ocr_service.dart';

/// 支付宝持仓截图 —— 几何驱动解析器。
///
/// 取代旧的 V8(纯文本锚点，1300+ 行特例)与 V9(坐标矩阵)双路方案。
/// 设计原则：**只信几何，不堆特例**。
///
/// 支付宝持仓页的客观版式（已由 5 张真机样本验证，列位置高度稳定）：
///   名字列  ~22% 宽   金额列 ~60% 宽   收益率/昨收列 ~88% 宽
///   每只基金以一行 `±X.XX%` 收益率作为“行锚”，唯一且可靠；
///   基金名可能折成多行（如「东方阿尔法瑞享混」+「合C」），
///   但都落在该基金的垂直区间内、且贴着名字列 X 范围。
///
/// 解析流程：
///   1. 用 block 的中心 X 做一维聚类，自适应求出「名字列」的 X 上界
///      （不硬编码 22%，换字号/机型也不崩）。
///   2. 找所有「收益率锚」block（文本匹配 `±X.XX%`），按 Y 排序，
///      每个锚 = 一只基金的底边界。
///   3. 对每只基金，取「上一个锚之下、本锚之上」的垂直区间：
///        名字 = 落在名字列、且不是纯数字/噪声的 block，按 Y 拼接；
///        金额 = 该区间内金额列的第一个合法数字。
///   4. 交给 FundNameNormalizer 清洗、_parseAmount 解析金额。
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

    // 收益率锚：文本形如 ±X.XX%（允许行内前有其它字符，取行尾的 %）。
    final anchors = blocks
        .where((b) => _rateAnchorPattern.hasMatch(b.text))
        .toList()
      ..sort((a, b) => a.centery.compareTo(b.centery));

    if (anchors.isEmpty) {
      return AlipayGeometryParseResult(
          holdings: const [], nameColRight: nameColRight, rateAnchorCount: 0,
          failureReason: 'no_rate_anchor');
    }

    // 所有 block 按 Y 排序，便于按区间切片。
    final byY = blocks.toList()..sort((a, b) => a.centery.compareTo(b.centery));

    final holdings = <RecognizedHolding>[];
    double prevAnchorBottom = 0; // 上一只基金锚的下边界，作为本只的区间上界
    for (final anchor in anchors) {
      final top = prevAnchorBottom;
      final bottom = anchor.bottom;
      prevAnchorBottom = anchor.bottom;

      // 收集本基金垂直区间内的 block（含锚行本身的同行内容）。
      final segment = byY
          .where((b) => b.centery > top && b.centery <= bottom + 1)
          .toList();
      if (segment.isEmpty) continue;

      // —— 金额：金额列内的第一个合法金额（≥10，排除收益率/带±号的收益）——
      // 先定位金额，它同时用来锚定名字的垂直范围（名字紧贴金额，表头远在其上）。
      OcrBlock? amountBlock;
      for (final b in segment) {
        if (b.centerx <= nameColRight) continue; // 跳过名字列
        if (b.text.contains('%')) continue; // 跳过收益率
        final a = _amountFromCell(b.text);
        if (a != null && a >= 10) {
          amountBlock = b;
          break;
        }
      }
      if (amountBlock == null) continue;
      final amount = _amountFromCell(amountBlock.text)!;

      // —— 名字：名字列内、非数字/非噪声的 block，按 Y 从上到下拼接 ——
      // 关键：名字与金额行在版式上贴合。只取“金额行上方约 1.5 行高之内 ~ 锚”之间的
      // 名字块，把远在上方的表头/筛选栏（基金/全部/偏股/名称…）自然排除。
      final rowH = amountBlock.bottom - amountBlock.top;
      final nameTopLimit = amountBlock.top - rowH * 1.8;
      final nameParts = segment
          .where((b) =>
              b.centerx <= nameColRight &&
              b.centery >= nameTopLimit &&
              !_isNumericish(b.text) &&
              !_isStructuralNoise(b.text))
          .toList()
        ..sort((a, b) => a.centery.compareTo(b.centery));
      if (nameParts.isEmpty) continue;

      // 折行拼接：逐块去掉 `|` 竖线噪声与空白后相连（基金名内绝不含 `|`）。
      final rawName = nameParts
          .map((b) => b.text.replaceAll(RegExp(r'[|\s]'), ''))
          .join();
      final name = FundNameNormalizer.applyOcrCorrections(
          FundNameNormalizer.cleanV8(rawName));
      if (name.length < 3) continue;

      // —— 收益率：锚文本里的 ±X.XX% ——
      final rateMatch = _rateAnchorPattern.firstMatch(anchor.text);
      final rate = rateMatch != null
          ? double.tryParse(rateMatch.group(1)!.replaceAll(',', ''))
          : null;

      // 去重：同名（前缀近似）只留一条。
      if (holdings.any((h) => OcrService._isDuplicateName(h.name, name))) {
        continue;
      }

      holdings.add(RecognizedHolding(
        code: '',
        name: name,
        amount: amount,
        holdingProfitRate: rate,
        confidence: 0.7,
        needsCodeMatch: true,
      ));
    }

    return AlipayGeometryParseResult(
      holdings: holdings,
      nameColRight: nameColRight,
      rateAnchorCount: anchors.length,
      failureReason: holdings.isEmpty ? 'no_holdings_extracted' : null,
    );
  }

  static List<RecognizedHolding> parse(List<OcrBlock> blocks,
          {double imageWidth = 1080}) =>
      parseDetailed(blocks, imageWidth: imageWidth).holdings;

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
    return OcrService._isNoiseLine(t) ||
        OcrService._isHeaderLine(t) ||
        OcrService._infoTitlePattern.hasMatch(t);
  }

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
