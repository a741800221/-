/// 基金名 OCR 清洗与字形纠错。
///
/// 只负责纯字符串归一化，不依赖 OCR block、页面结构或解析状态。
/// Parser 层只调用这里，避免继续在解析流程里散落特调 replace。
class FundNameNormalizer {
  const FundNameNormalizer._();

  static final _nameNoisePrefix = RegExp(r'^[！？?;；:：\s]+');

  /// V8 文本解析使用的基金名清理。
  ///
  /// ⚠️ 不 strip 尾部数字：基金名可能以字母+数字结尾。
  static String cleanV8(String name) {
    var s = name.trim();
    s = s.replaceAll(RegExp(r'[\-+]\d{1,3}\.\d{2}'), ''); // 混入的昨日收益
    // 去除上一行涨跌幅末尾粘连的 % 及其残留（如 "+12.59%广发..." → 数字已被上一步清掉，剩 "%广发..."）
    s = s.replaceAll(RegExp(r'^[%\s]+'), '');
    s = s.replaceAll(RegExp(r'^[|!?;:，、\s]+'), ''); // | is OCR noise
    s = s.replaceAll(RegExp(r'[!?;:，、\s]+$'), '');
    // ❌ 不做：s.replaceAll(RegExp(r'\d+$'), '') — 会错误清除基金名尾部数字
    s = s.replaceAll(',', ''); // Y坐标合并逗号噪声
    s = s.replaceAll(RegExp(r'\s+'), '');

    // 繁体→简体归一化（OCR常见误识）
    s = s
        .replaceAll('運', '运')
        .replaceAll('見', '见')
        .replaceAll('選', '选')
        .replaceAll('題', '题')
        .replaceAll('聯', '联')
        .replaceAll('產', '产')
        .replaceAll('業', '业')
        .replaceAll('備', '备')
        .replaceAll('裝', '装')
        .replaceAll('質', '质')
        .replaceAll('網', '网')
        .replaceAll('電', '电')
        .replaceAll('設', '设')
        .replaceAll('備', '备')
        .replaceAll('債', '债')
        .replaceAll('贏', '赢')
        .replaceAll('數', '数')
        .replaceAll('増', '增');

    // 去除日文乱码片段（ル、キ、國、龜、@ 等不应出现在基金名中）
    s = s.replaceAll(
        RegExp(r'[\u3040-\u309F\u30A0-\u30FF\uFF65-\uFF9F@龜國]+'), '');

    // OCR 常见单字误识修正
    s = s.replaceAll('I业', '工业'); // 大写 I 被误识为 工
    s = s.replaceAll('高瑞', '高端'); // 瑞/端 形近
    s = s.replaceAll('同奉', '同泰'); // 奉/泰 形近
    s = s.replaceAll('运见', '远见'); // 运/远 形近（广发远见智选混合）
    s = s.replaceAll('在题', '主题'); // 在/主 形近
    s = s.replaceAll('FTF', 'ETF'); // F/E 形近
    s = s.replaceAll('综台', '综合'); // 台/合 形近
    s = s.replaceAll('瑞亨', '瑞享'); // 亨/享 形近
    s = s.replaceAll('利技', '科技'); // 利/科 形近
    s = s.replaceAllMapped(
      RegExp(r'标普生物料'),
      (m) => '标普生物科技',
    );

    // 去掉末尾重复字母（如 "混合Cc" → "混合C"）
    s = s.replaceAll(RegExp(r'([A-Za-z])\1+$'), r'$1');

    // OCR把类别后缀后的小写c误识为数字0（如 "混合0" → "混合C"）
    s = s.replaceAllMapped(
      RegExp(r'(混合|指数|指教|股票|债券|ETF|LOF|QDII|联接|增强|混台|优选)(\([^)]*\))?0$'),
      (m) => '${m[1]}${m[2] ?? ''}C',
    );

    // 去除拼接进来的纯数字/份额（如 "C136" → "C"，"(LOF)C136" → "(LOF)C"）
    s = s.replaceAllMapped(
      RegExp(r'([A-C])[0-9]{3,}$'),
      (m) => m[1]!,
    );

    // QDII 编码容错（QDIl/QDILA/QDIL/QDIIA 等OCR误识 → QDII）
    // ⚠️ A/B 是份额类别后缀，不属于 QDII 误识，必须保留。
    // ⚠️ 如果有开括号但无闭括号，补上闭括号。
    s = s.replaceAllMapped(
      RegExp(r'QDI[LlI1]*(\)|）)?([A-C])?'),
      (m) {
        final hasOpenParen =
            m.start > 0 && RegExp(r'[\(（]').hasMatch(s[m.start - 1]);
        final closeParen = m[1] ?? (hasOpenParen ? ')' : '');
        final suffix = m[2] ?? '';
        return 'QDII$closeParen$suffix';
      },
    );

    // 去掉"指数教基金國"等拼接垃圾（连续3个以上非基金名词性的汉字组合）
    s = s.replaceAll(RegExp(r'(指数|指教)(教|基金)(國|区|园)?$'), '');
    return s.trim();
  }

  /// 通用基金名清理（去噪声前缀、货币符号、空格）。
  static String cleanFundName(String name) {
    var s = name.trim();
    s = s.replaceAll(_nameNoisePrefix, '');
    s = s.replaceAll(RegExp(r'[¥￥]\s*[\d,]+\.\d{2}'), '');
    s = s.replaceAll(RegExp(r'\s+'), '');
    return s.trim();
  }

  /// V9 名提取后的最后一道 OCR 字形纠错。
  static String applyOcrCorrections(String name) {
    var normalized = cleanFundName(name);
    normalized = normalized.replaceFirst(RegExp(r'^名称'), '');
    normalized = normalized.replaceAll('（', '(').replaceAll('）', ')');
    // 末尾省略号是截图截断标记，不属于基金名称。
    normalized = normalized.replaceFirst(RegExp(r'(?:[.．…]{2,})$'), '');
    // 支付宝列表标签/提示文字不属于基金正式名称。
    normalized = normalized.replaceFirst(RegExp(r'金选$'), '');
    normalized = normalized.replaceFirstMapped(
      RegExp(r'(股票|混合|指数|联接|LOF|QDII|增强|C|A|B)产品提醒.*$'),
      (match) => match.group(1)!,
    );
    name = normalized;
    const corrections = {
      '永嘉': '永赢',
      '生夏': '华夏',
      '指教': '指数',
      '指數': '指数',
      '混台': '混合',
      '混含': '混合',
      '温合': '混合',
      '傅道': '博道',
      '科创扳': '科创板',
      '科创坂': '科创板',
      '运见': '远见',
      '智进混合': '智选混合',
      '易方这': '易方达',
      '联技': '联接',
      '联按': '联接',
      '设票': '股票',
      '利技': '科技',
      '装装备': '装备',
      '量化达股': '量化选股',
      'QDIl': 'QDII',
      'QDI-': 'QDII-',
      'QDI)': 'QDII)',
      '(QDII)-LOF)': '(QDII-LOF)',
      '(LOFPC': '(LOF)C',
    };
    for (final entry in corrections.entries) {
      if (name.contains(entry.key)) {
        name = name.replaceAll(entry.key, entry.value);
      }
    }

    // QDII 被 OCR 误识成 QDl/0Dll/QDll 等（Q↔0、I↔l↔1）→ 统一归一。
    // 只在后面紧跟 -、) 时才改写，避免误伤正常字母序列。
    name = name.replaceAllMapped(
      RegExp(r'[Q0]D[IlL1i]{1,4}(?=[-)）])'),
      (m) => 'QDII',
    );

    // OCR 经常把 "C" 识别为 "0"：修复后缀 "混合0/联接0/股票0/指数0/选0" → "XXC"
    final suffixFix = RegExp(r'^(.*)(混合|联接|股票|指数|选)(\d)$');
    final fixMatch = suffixFix.firstMatch(name);
    if (fixMatch != null) {
      name = '${fixMatch.group(1)}${fixMatch.group(2)}C';
    }

    // OCR 多余字符清理："在ETF" → "ETF"，"科技技" → "科技"
    name = name.replaceAll('在ETF', 'ETF');
    name = name.replaceAll('科技技', '科技');
    name = name.replaceAll('E联接', 'ETF联接');
    name = name.replaceAll('E 联接', 'ETF联接');

    // OCR 把 "(" 识为 ")"：修复 QDII 格式
    name = name.replaceAll(')LOF)', '(LOF)');
    name = name.replaceAll(')QDII)', '(QDII)');
    return name;
  }
}
