import 'dart:math' as math;
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'ocr/fund_name_normalizer.dart';
import 'ocr/ocr_parse_result_scorer.dart';
import 'ocr_models.dart';
export 'ocr_models.dart';

part 'ocr/parsers/alipay_text_parser.dart';
part 'ocr/parsers/alipay_layout_parser.dart';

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
class _DeferredName {
  final String name; // 不完整基金名（如"嘉实新能源新材料"）
  final double amount; // 已提取的金额
  final int anchorIdx; // 原锚点行索引
  final int? dataLineIdx; // 原数据行索引
  _DeferredName(this.name, this.amount, this.anchorIdx, this.dataLineIdx);
}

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
  // 基金公司名关键词（动态加载 + 离线备份）
  // 启动时从东财API拉取全量公司名，替换硬编码列表
  // API: https://fund.eastmoney.com/js/jjjz_gs.js
  // ============================================================

  // 离线备份：API不可用时使用
  static const List<String> _fallbackCompanyNames = [
    '天弘',
    '华夏',
    '广发',
    '南方',
    '博时',
    '银华',
    '大成',
    '兴业',
    '长城',
    '东方',
    '华商',
    '新华',
    '安信',
    '金鹰',
    '银河',
    '长盛',
    '国金',
    '中海',
    '东吴',
    '华宝',
    '华富',
    '中航',
    '永赢',
    '永贏',
    '博道',
    '同泰',
    '恒越',
    '朱雀',
    '中庚',
    '湘财',
    '南华',
    '江信',
    '易方达',
    '嘉实',
    '招商',
    '中欧',
    '工银',
    '华安',
    '鹏华',
    '汇添富',
    '富国',
    '建信',
    '国泰',
    '平安',
    '景顺长城',
    '万家',
    '国海富兰克林',
    '创金合信',
    '中加',
    '泓德',
    '国投瑞银',
    '浦银安盛',
    '上银',
    '中信保诚',
    '鹏扬',
    '农银汇理',
    '圆信永丰',
    '申万菱信',
    '融通',
    '浙商',
    '民生加银',
    '前海开源',
    '诺安',
    '华泰保兴',
    '宝盈',
    '长安',
    '中融',
    '长信',
    '华泰柏瑞',
    '上投摩根',
    '德邦',
    '国联安',
    '光大保德信',
    '海富通',
    '中信建投',
    '摩根士丹利华鑫',
    '汇安',
    '汇丰晋信',
    '太平',
    '泰达宏利',
    '宏利',
    '英大',
    '兴银',
    '中邮创业',
    '诺德',
    '红土创新',
    '财通',
    '中金',
    '西部利得',
    '北信瑞丰',
    '嘉合',
    '格林',
    '睿远',
    '鑫元',
    '恒生前海',
    '金元顺安',
    '西藏东财',
    '东方阿尔法',
    '摩根',
    '云利',
    '生夏',
    '永嘉',
  ];

  // 动态列表（启动时由 initCompanyNames 从API更新）
  static List<String> _fundCompanyNames = _fallbackCompanyNames;

  /// 从东财API加载全量基金公司名，更新 _fundCompanyNames
  /// 应在App启动时调用，失败时保留离线备份
  static Future<void> initCompanyNames() async {
    try {
      // 直接用 http 包拉取，避免依赖 Dio/injection
      final client = HttpClient();
      final req = await client
          .getUrl(Uri.parse('https://fund.eastmoney.com/js/jjjz_gs.js'));
      req.headers.set('User-Agent', 'Mozilla/5.0');
      req.headers.set('Referer', 'https://fund.eastmoney.com/');
      final resp = await req.close();
      final raw = await resp.transform(utf8.decoder).join();
      client.close();
      if (raw.isEmpty) return;

      // 解析 var gs={op:[["ID","公司名"],...]}
      final namePattern = RegExp(r'"(\d+)","([^"]+)"');
      final matches = namePattern.allMatches(raw);
      if (matches.isEmpty) return;

      final shortNames = <String>{};
      for (final m in matches) {
        var name = m.group(2)!;
        // 去掉常见后缀，提取基金产品名中使用的公司短名
        for (final suffix in [
          '基金管理',
          '基金',
          '资产管理',
          '资管',
          '证券(上海)资管',
          '证券资管',
          '证券',
          '(上海)',
          '(中国)'
        ]) {
          name = name.replaceAll(suffix, '');
        }
        name = name.trim();
        if (name.length >= 2) shortNames.add(name);
      }
      // 保留OCR误识变体
      shortNames.addAll({'云利', '生夏', '永嘉', '永贏'});

      // 按长度降序排列（长名优先匹配）
      final sorted = shortNames.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      _fundCompanyNames = sorted;
      debugPrint('[OCR] 公司名列表已从API更新: ${sorted.length} 个');
    } catch (e) {
      debugPrint('[OCR] 公司名API加载失败，使用离线备份: $e');
    }
  }

  static const List<String> _fundSuffixKeywords = [
    'ETF',
    'LOF',
    'QDII',
    '联接',
    '混合',
    '债券',
    '股票',
    '指数',
    '发起式',
    '证券投资基金',
    '基金',
  ];

  // ============================================================
  // V9 主入口：横向分析法（2D block坐标解析）
  // ============================================================

  /// Block 数据结构（从 ML Kit RecognizedText.blocks 提取）
  /// Block 数据结构（从 ML Kit RecognizedText.blocks 提取）
  /// 调用方在 screenshot_import_page.dart 中构建此列表
  static List<RecognizedHolding> parseHoldingBlocks(
    List<OcrBlock> blocks, {
    double imageWidth = 1080,
  }) {
    return AlipayLayoutParser.parse(blocks, imageWidth: imageWidth);
  }

  // ============================================================
  // V8 主入口：锚点法（纯文本解析，旧版兼容）
  // ============================================================

  /// 在 V9 坐标解析和 V8 文本解析之间择优。
  ///
  /// 关键原则：OCR 导入不能“特调”某一张图。坐标解析对版式更强，但对截图裁切、
  /// 字号、广告插入、ML Kit 行框变化非常敏感；文本锚点解析泛化性更好但字段少。
  /// 所以这里用结果质量评分，而不是固定信任某一路。
  static List<RecognizedHolding> chooseBestParseResult({
    required List<RecognizedHolding> v9Parsed,
    required List<RecognizedHolding> v8Parsed,
  }) {
    return OcrParseResultScorer(
      fundCompanyNames: _fundCompanyNames,
      fundSuffixKeywords: _fundSuffixKeywords,
      noiseKeywords: _noiseKeywords,
      fundMarketKeywords: _fundMarketKeywords,
      infoTitlePattern: _infoTitlePattern,
    ).chooseBest(v9Parsed: v9Parsed, v8Parsed: v8Parsed);
  }

  /// 最终结果的字形纠错归一。V9 在 parser 内已应用（幂等），
  /// V8 胜出或纯文本路径时也不能漏掉这道归一。
  /// 调用方在择优判定（identical 比较）之后再调用，避免破坏引用语义。
  static List<RecognizedHolding> applyFinalNameCorrections(
      List<RecognizedHolding> holdings) {
    return holdings
        .map((h) =>
            h.copyWith(name: FundNameNormalizer.applyOcrCorrections(h.name)))
        .toList();
  }

  static List<RecognizedHolding> parseHoldingText(String text) {
    final rawLines = text.split('\n');
    final lines = <String>[];
    for (final line in rawLines) {
      final normalized = _normalizeOcrLine(line.trim());
      if (normalized.isNotEmpty) lines.add(normalized);
    }
    if (lines.isEmpty) return [];

    final format = _detectFormat(lines);
    List<RecognizedHolding> holdings;
    switch (format) {
      case ScreenshotFormat.alipay:
        holdings = _parseAlipay(lines);
        break;
      case ScreenshotFormat.tiantian:
        holdings = _parseTiantian(lines);
        break;
      case ScreenshotFormat.generic:
        holdings = _parseGeneric(lines);
        break;
    }
    return _deduplicateHoldings(holdings);
  }

  // ============================================================
  // 格式检测
  // ============================================================

  static ScreenshotFormat _detectFormat(List<String> lines) {
    final text = lines.join(' ');
    final percentLineCount = lines
        .where((l) => RegExp(r'^[+-]\d[\d,]*\.\d{2}%').hasMatch(l.trim()))
        .length;

    // 支付宝特征：%收益率行 + 基金公司名
    final hasFundCompany = RegExp(
            r'(天弘|易方达|招商|平安|华夏|广发|南方|嘉实|富国|博时|中欧|工银|华安|鹏华|汇添富|兴全|景顺长城|交银|建信|银华|中银|国泰|华宝|永赢|同泰|诺德|泓德|恒越|新华|东吴|西部利得|万家|华泰柏瑞|长城|金鹰|申万菱信|长信|融通|国投瑞银|光大保德信|民生加银|浦银安盛|摩根|上投摩根)')
        .hasMatch(text);
    if (text.contains('持有收益率排序') ||
        (text.contains('我的持有') && percentLineCount >= 2) ||
        percentLineCount >= 2 && hasFundCompany ||
        percentLineCount >= 3) {
      return ScreenshotFormat.alipay;
    }
    final codeCount = RegExp(r'\b\d{6}\b').allMatches(text).length;
    if (codeCount >= 3 || text.contains('基金代码') || text.contains('基金名称')) {
      return ScreenshotFormat.tiantian;
    }
    return ScreenshotFormat.generic;
  }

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
  static (double?, double?, double?) _extractProfits(
      String anchorLine, String? dataLine) {
    double? yesterdayProfit;
    double? holdingProfit;
    double? holdingProfitRate;

    // holding profit rate from anchor line
    final rateMatch = RegExp(r'([+-]?\d[\d,]*\.\d{2})%').firstMatch(anchorLine);
    if (rateMatch != null) {
      holdingProfitRate =
          double.tryParse(rateMatch.group(1)!.replaceAll(',', ''));
    }

    // holding profit from anchor line (number before %)
    if (rateMatch != null) {
      final beforePct = anchorLine.substring(0, rateMatch.start).trim();
      final hpMatch = RegExp(r'([+-]\d[\d,]*\.\d{2})$').firstMatch(beforePct);
      if (hpMatch != null) {
        holdingProfit = double.tryParse(hpMatch.group(1)!.replaceAll(',', ''));
      }
    }

    // yesterday profit from data line (number after amount)
    if (dataLine != null && dataLine.isNotEmpty) {
      final amtMatch = RegExp(r'(\d[\d,]*\.\d{2})').firstMatch(dataLine);
      final pmMatches =
          RegExp(r'([+-]\d[\d,]*\.\d{2})').allMatches(dataLine).toList();
      if (amtMatch != null && pmMatches.length >= 2) {
        for (final pm in pmMatches) {
          if (pm.start >= amtMatch.end) {
            yesterdayProfit = double.tryParse(pm.group(1)!.replaceAll(',', ''));
            break;
          }
        }
      }
    }

    return (yesterdayProfit, holdingProfit, holdingProfitRate);
  }

  static List<RecognizedHolding> _parseAlipay(List<String> lines) {
    return AlipayTextParser.parse(lines);
  }

  // V8: 清理基金名
  // ⚠️ 不 strip 尾部数字！因为基金名可能以字母+数字结尾
  static String _v8Clean(String name) => FundNameNormalizer.cleanV8(name);

  // V8: 验证基金名有效性
  // ★ V8.1: 增加乱码/拼接垃圾检测
  static bool _v8IsValidName(String name) {
    if (name.length < 4) return false;
    if (!RegExp(r'[\u4e00-\u9fa5]').hasMatch(name)) return false;
    // 公司名检查 — 如果没有公司名，但名称够长且含类型后缀，仍然通过
    // (OCR 可能将公司名识别错，如 "博道"→"傅道")
    if (!_fundCompanyNames.any((c) => name.contains(c))) {
      const typeSuffixes = ['混合', '指数', '股票', '债券', 'ETF', 'LOF', 'QDII', '联接'];
      final hasTypeSuffix = typeSuffixes.any((s) => name.contains(s));
      if (!(name.length >= 8 && hasTypeSuffix)) return false;
    }
    // 完整后缀关键词
    if (RegExp(r'^(混合|指数|股票|债券|ETF|LOF|QDII|联接)[A-C]?$').hasMatch(name)) {
      return false;
    }
    // 单字符纯类别后缀：混/指/股/债/联 + 可选字母/数字后缀
    if (RegExp(r'^[混合指数股票债券ETFLOFQDII联接]+[A-C0-9]?$').hasMatch(name)) {
      return false;
    }
    // ★ V8.1: 检测日文乱码 — 含假名字符的名称无效
    if (RegExp(r'[\u3040-\u309F\u30A0-\u30FF]').hasMatch(name)) return false;
    // ★ V8.1: 检测拼接垃圾 — 含"指数教基金國"等非基金名词性组合
    if (RegExp(r'(指数|指教)教').hasMatch(name)) return false;
    // ★ V8.1: 资讯标题渗入 — 含"利好事件""投资锦囊"等
    if (_infoTitlePattern.hasMatch(name)) return false;
    // ★ V8.1: 份额数字混入 — 类型后缀后紧跟3位以上数字（如"C136"）
    if (RegExp(r'[A-C]\d{3,}').hasMatch(name)) return false;
    return true;
  }

  // ============================================================
  // 天天基金解析器
  // ============================================================

  static List<RecognizedHolding> _parseTiantian(List<String> lines) {
    final holdings = <RecognizedHolding>[];
    final usedIndices = <int>{};

    for (int i = 0; i < lines.length; i++) {
      if (usedIndices.contains(i)) continue;
      final line = lines[i].trim();
      if (line.isEmpty) continue;

      final codeMatch = RegExp(r'\b(\d{6})\b').firstMatch(line);
      if (codeMatch == null) continue;
      final code = codeMatch.group(1)!;
      if (!_isValidFundCode(code)) continue;

      double? amount = _extractAmountFromLine(line);
      String name = '';
      final nameMatch = RegExp(r'([\u4e00-\u9fa5][\u4e00-\u9fa5A-Za-z0-9]{2,})')
          .firstMatch(line);
      if (nameMatch != null) name = _cleanFundName(nameMatch.group(1)!);

      if (amount == null || amount < 1) {
        for (int j = i + 1; j < lines.length && j <= i + 3; j++) {
          final a = _extractAmountFromLine(lines[j].trim());
          if (a != null && a >= 1) {
            amount = a;
            usedIndices.add(j);
            break;
          }
        }
      }

      if (amount != null && amount >= 1) {
        holdings.add(RecognizedHolding(
          code: code,
          name: name,
          amount: amount,
          yesterdayProfit: null,
          holdingProfit: null,
          holdingProfitRate: null,
          confidence: 0.8,
          needsCodeMatch: name.isEmpty,
        ));
      }
    }

    if (holdings.isEmpty) return _parseGeneric(lines);

    return holdings;
  }

  // ============================================================
  // 通用兜底
  // ============================================================

  static List<RecognizedHolding> _parseGeneric(List<String> lines) {
    final holdings = <RecognizedHolding>[];
    for (final line in lines) {
      final holding = _parseSingleLine(line);
      if (holding != null && holding.amount > 0) holdings.add(holding);
    }
    if (holdings.isEmpty) {
      for (final line in lines) {
        final amount = _extractAmountFromLine(line);
        if (amount != null && amount >= 100) {
          final nameMatch = RegExp(r'([\u4e00-\u9fa5]{4,})').firstMatch(line);
          if (nameMatch != null) {
            final name = _cleanFundName(nameMatch.group(1)!);
            if (name.length >= 4) {
              holdings.add(RecognizedHolding(
                code: '',
                name: name,
                amount: amount,
                yesterdayProfit: null,
                holdingProfit: null,
                holdingProfitRate: null,
                confidence: 0.3,
                needsCodeMatch: true,
              ));
            }
          }
        }
      }
    }

    return holdings;
  }

  // ============================================================
  // 单行解析
  // ============================================================

  static RecognizedHolding? _parseSingleLine(String line) {
    if (line.isEmpty) return null;
    if (_isNoiseLine(line)) return null;
    if (_isHeaderLine(line)) return null;

    final amount = _extractAmountFromLine(line);
    if (amount == null || amount < 10) return null;

    final nameMatch = RegExp(r'([\u4e00-\u9fa5]{4,})').firstMatch(line);
    final name = nameMatch != null ? _cleanFundName(nameMatch.group(1)!) : '';
    if (name.length < 4) return null;

    String code = '';
    final codeMatch = RegExp(r'\b(\d{6})\b').firstMatch(line);
    if (codeMatch != null && _isValidFundCode(codeMatch.group(1)!)) {
      code = codeMatch.group(1)!;
    }

    return RecognizedHolding(
      code: code,
      name: name,
      amount: amount,
      confidence: code.isNotEmpty ? 0.8 : 0.4,
      needsCodeMatch: code.isEmpty,
    );
  }

  // ============================================================
  // 去重
  // ============================================================

  static List<RecognizedHolding> _deduplicateHoldings(
      List<RecognizedHolding> holdings) {
    final result = <RecognizedHolding>[];
    for (final h in holdings) {
      final isDup = result.any((r) => _isDuplicateName(r.name, h.name));
      if (!isDup) result.add(h);
    }
    return result;
  }

  // ============================================================
  // 辅助方法
  // ============================================================

  /// 归一化
  static String _normalizeOcrLine(String line) {
    var s = line.trim();
    if (s.isEmpty) return '';
    s = s.replaceAll('，', ',').replaceAll('。', '.').replaceAll('：', ':');
    s = s.replaceAll(RegExp(r'\s+'), ' ').trim();
    return s;
  }

  /// 昨日收益行
  /// ★ 修复: 有中文的行不是纯收益行（如"混合C14.40-3.80"）
  static bool _isPureProfitLine(String line) {
    final trimmed = line.trim();
    // 有中文的可能是基金名行，不是纯收益行
    if (RegExp(r'[\u4e00-\u9fa5]').hasMatch(trimmed)) return false;
    return RegExp(r'^[+-]\d[\d,]*\.\d{2}$').hasMatch(trimmed);
  }

  /// 纯金额行（无符号数字）
  static bool _isPureAmountLine(String line) {
    return RegExp(r'^\d[\d,]*\.\d{2}$').hasMatch(line.trim());
  }

  /// 分类后缀行
  static bool _isClassSuffix(String line) {
    final l = line.trim();
    if (l.length > 15) {
      return false;
    }
    if (_isPureProfitLine(l) || _isPureAmountLine(l)) {
      return false;
    }
    if (_isNoiseLine(l)) {
      return false;
    }
    // 单字母
    if (RegExp(r'^[A-Za-z]$').hasMatch(l)) {
      return true;
    }
    // 短行含分类词
    if (l.length <= 8 &&
        RegExp(r'[合联接指数股票债券混合ETF]').hasMatch(l) &&
        RegExp(r'[A-Ca-c]').hasMatch(l)) {
      return true;
    }
    if (_fundSuffixKeywords.any((kw) => l.contains(kw)) && l.length <= 12) {
      return true;
    }
    return false;
  }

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
  static bool _isSuffixLine(String line) {
    if (line.isEmpty || _isNoiseLine(line) || _isHeaderLine(line)) return false;
    if (line.contains('%')) return false;
    if (_fundCompanyNames.any((c) => line.contains(c))) return false;
    if (line.length > 20) return false;
    if (!RegExp(r'[+-]\d[\d,]*\.?\d*').hasMatch(line)) return false;
    return true;
  }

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
  static String _cleanFundName(String name) =>
      FundNameNormalizer.cleanFundName(name);

  /// 从行中提取金额 — 取行中所有数字里第一个 ≥10 的非纯收益/非%数字
  static double? _extractAmountFromLine(String line) {
    final trimmed = line.trim();
    // 纯收益行（无中文的开头±数字）→ 不取
    if (RegExp(r'^[+-]' + _kAmountCore + r'$').hasMatch(trimmed)) return null;

    // ¥ 前缀 → 优先
    final yenMatch = RegExp(r'[¥￥]\s*([\d,]+\.\d{2})').firstMatch(line);
    if (yenMatch != null) return _parseAmount(yenMatch.group(1)!);

    // 千分位格式 (1,234.56 / OCR 误读点分隔 1.234.56) → 优先
    final commaMatch =
        RegExp(r'\b(\d{1,3}(?:[.,]\d{3})+\.\d{2})\b').firstMatch(line);
    if (commaMatch != null) return _parseAmount(commaMatch.group(1)!);

    // 通用: 找到所有 XXXX.XX 模式，取第一个 ≥10 且不在%后的
    for (final m in RegExp('($_kAmountCore)').allMatches(line)) {
      // 跳过%后面的数字（那是收益率，不是金额）
      final end = m.end;
      if (end < line.length && line[end] == '%') continue;
      // 跳过紧跟+-号的负向看（数字后紧跟的 -XXX.XX 是昨日收益）
      final start = m.start;
      if (start > 0) {
        final prev = line[start - 1];
        if (prev == '-' || prev == '+') {
          // 检查是否是 "字母-金额" 模式（如 C-129.33）→ 前面是字母则有效
          if (start < 2 || !RegExp(r'[A-Za-z]').hasMatch(line[start - 2])) {
            continue;
          }
        }
      }
      final parsed = _parseAmount(m.group(1)!);
      if (parsed >= 10) return parsed;
    }
    return null;
  }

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
  static bool _isValidFundCode(String code) {
    if (code.length != 6) return false;
    if (!RegExp(r'^\d{6}$').hasMatch(code)) return false;
    if (code.startsWith('20')) {
      final month = int.tryParse(code.substring(2, 4));
      if (month != null && month >= 1 && month <= 12) return false;
    }
    if (RegExp(r'^[012]\d[0-5]\d[0-5]\d$').hasMatch(code)) return false;
    return true;
  }

  /// 基金名重复判断 — 只按前6字前缀比较，不用 contains() 防误杀
  static bool _isDuplicateName(String a, String b) {
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    final len = a.length < b.length ? a.length : b.length;
    final cmpLen = len > 6 ? 6 : len;
    return a.substring(0, cmpLen) == b.substring(0, cmpLen);
  }
}
