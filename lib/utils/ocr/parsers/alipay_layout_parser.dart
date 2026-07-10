part of '../../ocr_service.dart';

/// 支付宝 V9 布局解析诊断结果。
class AlipayLayoutParseResult {
  final List<RecognizedHolding> holdings;
  final List<({double left, double right, double centroid})> columns;
  final int rowCount;
  final List<List<String>> matrix;
  final String? failureReason;

  const AlipayLayoutParseResult({
    required this.holdings,
    required this.columns,
    required this.rowCount,
    required this.matrix,
    this.failureReason,
  });
}

/// 支付宝 OCR 坐标布局解析器（V9）。
///
/// 仍运行在 `ocr_service.dart` 同一 library 内，保留对现有私有 helper 的访问。
/// 当前阶段只搬迁布局解析主体，不改变解析行为。
class AlipayLayoutParser {
  const AlipayLayoutParser._();

  /// 调用方在 screenshot_import_page.dart 中构建此列表
  static List<RecognizedHolding> parse(
    List<OcrBlock> blocks, {
    double imageWidth = 1080,
  }) {
    return parseDetailed(blocks, imageWidth: imageWidth).holdings;
  }

  /// 调用方在 screenshot_import_page.dart 中构建此列表
  static AlipayLayoutParseResult parseDetailed(
    List<OcrBlock> blocks, {
    double imageWidth = 1080,
  }) {
    if (blocks.length < 4) {
      return const AlipayLayoutParseResult(
        holdings: [],
        columns: [],
        rowCount: 0,
        matrix: [],
        failureReason: 'too_few_blocks',
      );
    }

    debugPrint('[OCR-V9] 输入 ${blocks.length} 个 blocks, imageWidth=$imageWidth');
    // 调试：打印block坐标范围
    if (blocks.isNotEmpty) {
      final maxRight = blocks.map((b) => b.right).reduce(math.max);
      final minLeft = blocks.map((b) => b.left).reduce(math.min);
      debugPrint('[OCR-V9] Block X范围: left=$minLeft ~ right=$maxRight');
      // 打印前10个block的centerX和text
      for (int i = 0; i < blocks.length && i < 10; i++) {
        debugPrint(
            '[OCR-V9]   block[$i] cx=${blocks[i].centerx.toInt()} text="${blocks[i].text.substring(0, blocks[i].text.length > 20 ? 20 : blocks[i].text.length)}"');
      }
    }

    // Step 1: X聚类 → 识别列
    final columns = _v9DetectColumns(blocks, imageWidth);
    if (columns == null || columns.length < 3) {
      debugPrint('[OCR-V9] 列检测失败（${columns?.length ?? 0}列），回退到V8文本解析');
      return AlipayLayoutParseResult(
        holdings: const [],
        columns: columns
                ?.map(
                    (c) => (left: c.left, right: c.right, centroid: c.centroid))
                .toList() ??
            const <({double left, double right, double centroid})>[],
        rowCount: 0,
        matrix: const [],
        failureReason: 'column_detection_failed',
      );
    }
    debugPrint('[OCR-V9] 检测到 ${columns.length} 列: '
        '${columns.map((c) => '[${c.left.toStringAsFixed(0)}-${c.right.toStringAsFixed(0)}]').join(' ')}');

    // Step 2: Y聚类 → 识别行
    final rows = _v9DetectRows(blocks);
    debugPrint('[OCR-V9] 检测到 ${rows.length} 行');

    // Step 3: 构建行×列矩阵
    final matrix = _v9BuildMatrix(blocks, rows, columns);

    // Step 4: 从矩阵提取持仓
    final holdings = _v9ExtractHoldings(matrix, rows, columns);

    debugPrint('[OCR-V9] 提取到 ${holdings.length} 条持仓');
    for (int i = 0; i < holdings.length; i++) {
      final h = holdings[i];
      debugPrint(
          '[OCR-V9]   #$i: "${h.name}" amt=${h.amount} yp=${h.yesterdayProfit} hpr=${h.holdingProfitRate}');
    }

    return AlipayLayoutParseResult(
      holdings: OcrService._deduplicateHoldings(holdings),
      columns: columns
          .map((c) => (left: c.left, right: c.right, centroid: c.centroid))
          .toList(),
      rowCount: rows.length,
      matrix: matrix.map((row) => List<String>.unmodifiable(row)).toList(),
    );
  }

  static List<_V9Column>? _v9DetectColumns(
      List<OcrBlock> blocks, double imageWidth) {
    if (blocks.isEmpty) return null;

    // ===== 直方图法列检测 =====
    // 将X轴分成小bin，统计每个bin的block数量，找到空白间隔作为列分割线
    const binWidth = 20.0;
    final numBins = (imageWidth / binWidth).ceil() + 1;
    final histogram = List.filled(numBins, 0);
    for (final b in blocks) {
      final binIdx = (b.centerx / binWidth).floor();
      if (binIdx >= 0 && binIdx < numBins) histogram[binIdx]++;
    }

    // 找gap区域（低密度区间）
    final maxCount = histogram.reduce(math.max);
    final threshold = (maxCount * 0.1).floor(); // 低于10%峰值视为gap
    final gaps = <Map<String, double>>[];
    bool inGap = false;
    int gapStart = 0;

    for (int i = 0; i < numBins; i++) {
      if (histogram[i] <= threshold) {
        if (!inGap) {
          gapStart = i;
          inGap = true;
        }
      } else {
        if (inGap) {
          final gapMidX = ((gapStart + i) / 2) * binWidth;
          final gapWidth = (i - gapStart) * binWidth;
          gaps.add({'midX': gapMidX, 'width': gapWidth});
          inGap = false;
        }
      }
    }
    if (inGap) {
      final gapMidX = ((gapStart + numBins) / 2) * binWidth;
      final gapWidth = (numBins - gapStart) * binWidth;
      gaps.add({'midX': gapMidX, 'width': gapWidth});
    }

    // 取最宽的3个gap作为4列的分割线
    const targetCols = 4;
    gaps.sort((a, b) => (b['width']! - a['width']!).toInt());
    final selectedGaps = gaps.take(targetCols - 1).toList();
    selectedGaps.sort((a, b) => a['midX']!.compareTo(b['midX']!));
    final splitLines = selectedGaps.map((g) => g['midX']!).toList();

    debugPrint('[OCR-V9] Split lines: $splitLines');

    // 用分割线严格划分列
    final boundaries = <double>[0, ...splitLines, imageWidth];
    final columns = <_V9Column>[];
    for (int i = 0; i < boundaries.length - 1; i++) {
      final colLeft = boundaries[i];
      final colRight = boundaries[i + 1];
      // 收集属于此列的blocks（centerX在[left, right)范围内，最后一列含右边界）
      final members = blocks.where((b) {
        if (i == boundaries.length - 2) {
          return b.centerx >= colLeft && b.centerx <= colRight;
        }
        return b.centerx >= colLeft && b.centerx < colRight;
      }).toList();
      if (members.isEmpty) continue;
      final centroid = members.map((b) => b.centerx).reduce((a, b) => a + b) /
          members.length;
      columns.add(_V9Column(
        index: i,
        left: colLeft,
        right: colRight,
        centroid: centroid,
      ));
    }

    // 按left排序并重新编号
    columns.sort((a, b) => a.left.compareTo(b.left));
    for (int i = 0; i < columns.length; i++) {
      // 重新赋值index
    }

    debugPrint(
        '[OCR-V9] Columns: ${columns.map((c) => "Col${c.index}: ${c.left.toInt()}-${c.right.toInt()} centroid=${c.centroid.toInt()}").join(" | ")}');

    // 至少3列才有效
    if (columns.length < 3) return null;
    return columns;
  }

  /// Y聚类：检测逻辑行
  /// 使用层次聚类（单链接），阈值基于中位行高
  static List<_V9Row> _v9DetectRows(List<OcrBlock> blocks) {
    if (blocks.isEmpty) return [];

    // 计算所有block的高度
    final heights = blocks.map((b) => b.bottom - b.top).toList();
    heights.sort();
    final medianHeight =
        heights.isNotEmpty ? heights[heights.length ~/ 2] : 30.0;
    // 行间距阈值：中位行高的60%（比V8合并的40%更宽松）
    final rowThreshold = medianHeight * 0.6;

    // 按centerY排序
    final sorted = List<OcrBlock>.from(blocks);
    sorted.sort((a, b) => a.centery.compareTo(b.centery));

    // 层次聚类（单链接）：如果与最近行的centerY差值<=threshold则合并
    final rows = <_V9Row>[];
    _V9Row? currentRow;

    for (final block in sorted) {
      if (currentRow == null ||
          (block.centery - currentRow.centery).abs() > rowThreshold) {
        currentRow = _V9Row(blocks: [], centery: block.centery);
        rows.add(currentRow);
      }
      currentRow.blocks.add(block);
      // 更新行的centerY为平均（加权）
      currentRow.centery =
          currentRow.blocks.map((b) => b.centery).reduce((a, b) => a + b) /
              currentRow.blocks.length;
    }

    return rows;
  }

  /// 构建行×列矩阵
  /// 每个cell包含落入该行该列X范围内的所有block文本
  static List<List<String>> _v9BuildMatrix(
    List<OcrBlock> blocks,
    List<_V9Row> rows,
    List<_V9Column> columns,
  ) {
    final matrix = List.generate(
      rows.length,
      (_) => List.generate(columns.length, (_) => ''),
    );

    for (final block in blocks) {
      // 找到所属行
      int? rowIndex;
      for (int r = 0; r < rows.length; r++) {
        if (rows[r].blocks.contains(block)) {
          rowIndex = r;
          break;
        }
      }
      if (rowIndex == null) continue;

      // 找到所属列（block中心点落在哪列范围内）
      int? colIndex;
      for (int c = 0; c < columns.length; c++) {
        if (block.centerx >= columns[c].left &&
            block.centerx <= columns[c].right) {
          colIndex = c;
          break;
        }
      }
      if (colIndex == null) continue;

      // 追加文本到对应cell
      if (matrix[rowIndex][colIndex].isNotEmpty) {
        matrix[rowIndex][colIndex] += ' ${block.text}';
      } else {
        matrix[rowIndex][colIndex] = block.text;
      }
    }

    // 调试输出矩阵
    for (int r = 0; r < rows.length; r++) {
      debugPrint('[OCR-V9] Row$r: ${matrix[r].map((c) => '["$c"]').join(' ')}');
    }

    return matrix;
  }

  /// 检测噪声文本（广告、推广、UI元素等）
  static bool _v9IsNoiseText(String text) {
    const noiseKeywords = [
      '基金经理',
      '看好',
      '赛道',
      '稳健理财',
      '灵活申赎',
      '推荐',
      '热门',
      '新发',
      '理财',
      '申赎'
    ];
    for (final kw in noiseKeywords) {
      if (text.contains(kw)) return true;
    }
    // 纯数字+标点（总资产等）
    if (RegExp(r'^[\d,.+\-()\s%]+$').hasMatch(text)) return true;
    // 太长且无中文
    if (text.length > 20 && !RegExp(r'[\u4e00-\u9fff]').hasMatch(text)) {
      return true;
    }
    return false;
  }

  /// 清理基金名中可能的噪声前缀
  static String _v9CleanFundName(String name) {
    const noiseKeywords = ['基金经理', '看好', '赛道', '稳健理财', '灵活申赎', '推荐', '热门'];
    for (final kw in noiseKeywords) {
      final idx = name.indexOf(kw);
      if (idx >= 0) {
        final after = name.substring(idx + kw.length);
        if (after.isNotEmpty && RegExp(r'[\u4e00-\u9fff]').hasMatch(after)) {
          name = after;
        } else {
          name = name.substring(0, idx);
        }
      }
    }
    // 去除前导数字/标点（如'12,649.05'混入）
    name = name.replaceFirst(RegExp(r'^[\d,.+\-()%\s]+'), '');
    return name.trim();
  }

  /// 从矩阵提取持仓记录
  /// 策略：逐行扫描，识别数据行（含金额+收益率），向上关联基金名
  /// 从 OCR 乱码率值中提取数值（处理 "占759%" → 7.59, "4,42/" → 4.42 等）
  static double? _extractRateValue(String text) {
    // 去掉 % 符号
    var t = text.replaceAll('%', '').trim();
    // 处理占XXX% → OCR把数字/%读成"占"
    if (t.startsWith('占')) {
      final after = t.substring(1);
      // "占.629" → OCR把"5"读成"占"，小数点还在，parse原值
      if (after.contains('.')) {
        final n = double.tryParse(after.replaceAll(',', ''));
        if (n != null) return n;
      }
      // "占759" → OCR把"7."读成"占"，数字挤一起，÷100恢复
      final n = double.tryParse(after.replaceAll(',', ''));
      if (n != null) return n / 100;
    }
    // 处理 4,42/ → 4.42 (/ = 数字中的逗号)
    if (t.endsWith('/')) {
      t = t.substring(0, t.length - 1);
    }
    // 统一逗号为点
    t = t.replaceAll(',', '.');
    return double.tryParse(t);
  }

  static List<RecognizedHolding> _v9ExtractHoldings(
    List<List<String>> matrix,
    List<_V9Row> rows,
    List<_V9Column> columns,
  ) {
    final holdings = <RecognizedHolding>[];
    final usedRows = <int>{};
    const nameCol = 0;

    // ===== 列语义识别 =====
    // 找 rate 列（含有 % 的列）
    int rateCol = -1;
    for (int c = columns.length - 1; c >= 0; c--) {
      final colText = <String>[];
      for (int r = 0; r < matrix.length; r++) {
        if (matrix[r][c].isNotEmpty) colText.add(matrix[r][c]);
      }
      if (RegExp(r'%').hasMatch(colText.join(' '))) {
        rateCol = c;
        break;
      }
    }

    // ML Kit 有时把收益率列中的 % 读成 / 或 “占”，不能只认 %。
    if (rateCol < 0) {
      for (int c = columns.length - 1; c >= 0; c--) {
        final joined = List.generate(matrix.length, (r) => matrix[r][c])
            .where((t) => t.isNotEmpty)
            .join(' ');
        final fuzzyRateCount =
            RegExp(r'(?:[+-]?\d[\d,.]*\d|占\d+)[%/占]').allMatches(joined).length;
        if (fuzzyRateCount >= 2) {
          rateCol = c;
          break;
        }
      }
    }

    if (rateCol < 0) {
      debugPrint('[OCR-V9] 未找到 rate 列，回退');
      return [];
    }

    // 区分 3 列布局 vs 4+ 列布局
    // 3 列：[name | amount+profit | rate（含holding_profit和rate）]
    // 4 列：[name | amount | profit | rate]
    final bool is3ColLayout = columns.length == 3;

    // 4+ 列时动态检测 amountCol
    int amountCol = -1;
    if (!is3ColLayout) {
      for (int c = rateCol - 1; c >= 1; c--) {
        final sample = <String>[];
        for (int r = 0; r < matrix.length; r++) {
          if (matrix[r][c].isNotEmpty) sample.add(matrix[r][c]);
        }
        final joined = sample.join(' ');
        final plainCount =
            RegExp(r'(?<![+-])\d[\d,]*\.\d{2}').allMatches(joined).length;
        final signedCount =
            RegExp(r'[+-]\d[\d,]*\.\d{2}').allMatches(joined).length;
        if (plainCount > signedCount) {
          amountCol = c;
          break;
        }
      }
      if (amountCol < 0) amountCol = 1; // fallback
    }

    debugPrint(
        '[OCR-V9] 布局: ${is3ColLayout ? "3列" : "${columns.length}列"}, rateCol=$rateCol, amountCol=$amountCol');

    // ===== 逐行扫描：找 rate 行（含有 % 的行）=====
    for (int r = 0; r < matrix.length; r++) {
      if (usedRows.contains(r)) continue;

      final rateCell = matrix[r][rateCol].trim();
      // rate 行必须包含 %（或 OCR 乱码如 /、占），纯数字不算
      if (!RegExp(r'[%/占]').hasMatch(rateCell)) continue;
      final rateValue = _extractRateValue(rateCell);
      if (rateValue == null) continue;

      // ===== 提取 amount =====
      double? amount;

      if (is3ColLayout) {
        // 3 列：amount 在 row-1（同一基金的上一行，rateCol-1 = amount+profit 混合列）
        final aboveRow = r - 1;
        if (aboveRow >= 0 && !usedRows.contains(aboveRow)) {
          final mixedCol =
              matrix[aboveRow][rateCol - 1].trim().replaceAll(',', '');
          // 混合列包含 amount（纯正数开头） + profit（±号开头）
          // 取第一个未带 ± 号的数字作为 amount
          final amtMatch =
              RegExp('^($_kAmountCore)').firstMatch(mixedCol);
          if (amtMatch != null) {
            amount = OcrService._parseAmount(amtMatch.group(1)!);
          }
        }
      } else {
        // 4+ 列：amount 在同一行
        if (amountCol >= 0 && amountCol < matrix[r].length) {
          final amtCell = matrix[r][amountCol].trim();
          final amtMatch =
              RegExp('($_kAmountCore)').firstMatch(amtCell);
          if (amtMatch != null) {
            amount = OcrService._parseAmount(amtMatch.group(1)!);
          }
        }
      }

      // 3 列 fallback：amount 可能未在 row-1 找到，尝试从 name 列合并字段提取
      if ((amount == null || amount < 1) && is3ColLayout && r > 0) {
        final aboveName = matrix[r - 1][nameCol].trim();
        final merged =
            RegExp(r'^(.+?)\s+(' + _kAmountCore + r')$').firstMatch(aboveName);
        if (merged != null) {
          amount = OcrService._parseAmount(merged.group(2)!);
        }
      }
      // 3 列：也尝试从 row-1 rateCol-1 提取
      if ((amount == null || amount < 1) && is3ColLayout && r > 0) {
        final mixedCol = matrix[r - 1][rateCol - 1].trim();
        final amtMatch = RegExp('($_kAmountCore)')
            .firstMatch(mixedCol.replaceAll(',', ''));
        if (amtMatch != null) {
          amount = OcrService._parseAmount(amtMatch.group(1)!);
        }
      }
      if (amount == null || amount < 1) continue;

      // ===== 提取基金名（多行拼接）=====
      // 3 列：name_prefix 在 row-1，name_suffix 在 row r
      // 4 列：向上搜索 name 列
      String fundName = '';
      final nameParts = <String>[];

      if (is3ColLayout) {
        // row-1: name_prefix + amount
        final aboveRow = r - 1;
        if (aboveRow >= 0) {
          var aboveNameCell = matrix[aboveRow][nameCol].trim();
          // 检查是否 name+amount 合并
          if (aboveNameCell.isNotEmpty) {
            final merged = RegExp(r'^(.+?)\s+(' + _kAmountCore + r')$')
                .firstMatch(aboveNameCell);
            if (merged != null) {
              aboveNameCell = merged.group(1)!;
            }
            if (!_v9IsNoiseText(aboveNameCell)) {
              nameParts.add(aboveNameCell);
            }
          }
        }
        // row r: name_suffix（在 rate 行同一行）
        var currentNameCell = matrix[r][nameCol].trim();
        if (currentNameCell.isNotEmpty) {
          // 去掉前缀符号（如 "台" → "台"，有时有 "|"）
          currentNameCell =
              currentNameCell.replaceFirst(RegExp(r'^\|'), '').trim();
          if (!_v9IsNoiseText(currentNameCell)) {
            nameParts.add(currentNameCell);
          }
        }
      } else {
        // 向上搜索（4列布局）
        for (int nr = r - 1; nr >= 0; nr--) {
          if (usedRows.contains(nr)) break;
          final nameCell = matrix[nr][nameCol].trim();
          if (nameCell.isEmpty) break;
          // 停止：遇到另一个 rate 行
          final nrRate = matrix[nr][rateCol].trim();
          if (RegExp(r'\d[\d,]*\.\d{2}%').hasMatch(nrRate)) break;
          if (_v9IsNoiseText(nameCell)) break;
          if (nameParts.length >= 4) break;
          nameParts.insert(0, nameCell);
        }
        // 当前行的 name 列
        final currentName = matrix[r][nameCol].trim();
        if (currentName.isNotEmpty && nameParts.isEmpty) {
          nameParts.add(currentName.replaceFirst(RegExp(r'^\|'), '').trim());
        }
      }

      fundName = nameParts.join('').replaceAll(RegExp(r'\s+'), '');
      fundName = _v9CleanFundName(fundName);
      fundName = OcrService._v8Clean(fundName);

      // 应用 OCR 字形纠错（如果调用方有）
      fundName = _applyOcrCorrections(fundName);

      if (!OcrService._v8IsValidName(fundName)) {
        if (OcrService._fundCompanyNames.any((c) => fundName.contains(c)) &&
            fundName.length >= 4) {
          debugPrint('[OCR-V9] 宽松通过: "$fundName"');
        } else {
          debugPrint('[OCR-V9] 无效名称跳过: "$fundName" (row $r)');
          continue;
        }
      }

      // 去重
      final isDup =
          holdings.any((h) => OcrService._isDuplicateName(h.name, fundName));
      if (isDup) {
        debugPrint('[OCR-V9] 去重跳过: "$fundName"');
        continue;
      }

      holdings.add(RecognizedHolding(
        code: '',
        name: fundName,
        amount: amount,
        yesterdayProfit: null,
        holdingProfit: null,
        holdingProfitRate: rateValue,
        confidence: 0.8,
        needsCodeMatch: true,
      ));
      debugPrint(
          '[OCR-V9] 提取: "$fundName" amt=$amount rate=${rateValue.toStringAsFixed(2)}%');

      // 标记已使用的行
      if (is3ColLayout && r > 0) usedRows.add(r - 1);
      usedRows.add(r);
    }

    debugPrint('[OCR-V9] 共提取 ${holdings.length} 条持仓');
    return holdings;
  }

  /// 应用 OCR 字形纠错（V9 名提取后的最后一道防线）
  static String _applyOcrCorrections(String name) =>
      FundNameNormalizer.applyOcrCorrections(name);
}

/// V9列定义
class _V9Column {
  final int index;
  final double left;
  final double right;
  final double centroid;
  _V9Column({
    required this.index,
    required this.left,
    required this.right,
    required this.centroid,
  });
}

/// V9行定义
class _V9Row {
  final List<OcrBlock> blocks;
  double centery;
  _V9Row({required this.blocks, required this.centery});
}
