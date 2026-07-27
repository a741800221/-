import 'internal_models.dart';

/// 单只基金「最新确认日涨幅」缓存条目
class DayChangeEntry {
  /// 该涨幅对应的净值日期（yyyy-MM-dd）
  final String navDate;

  /// 最新确认日涨幅（%），netWorthTrend 末点 equityReturn
  final double dayChange;

  /// pingzhongdata 的 fS_name（GZ 路径 name 兜底）
  final String? name;

  /// 基金经理名（FundAccurateData.manager 兜底）
  final String? manager;

  const DayChangeEntry({
    required this.navDate,
    required this.dayChange,
    this.name,
    this.manager,
  });
}

/// 昨日涨幅缓存：按「净值日期」而非 TTL 判新鲜。
///
/// dayChange 每天最多变一次（净值发布时 jzrq 推进），GZ 的 jzrq 就是免费的
/// 新鲜度信号——jzrq 没变就不该重拉几百 KB 的 pingzhongdata。
/// 盘中 jzrq 恒为上一交易日 → 首次填充后全天零 PZ 流量。
/// 晚间 jzrq 推进 → 缓存失效重拉一次；若 PZ 侧净值尚未跟上（末点日期 < jzrq），
/// 存 PZ 自己的日期使下次仍判失效，重试频率被 PZ 的 5 分钟 TTL 自然限住，
/// 最坏退化为改造前的流量，不会更差。
class DayChangeCache {
  final Map<String, DayChangeEntry> _entries = {};

  DayChangeEntry? get(String code) => _entries[code];

  /// 缓存值是否仍匹配 GZ 给出的净值日期（yyyy-MM-dd）
  bool isFresh(String code, String jzrq) {
    if (jzrq.isEmpty) return false;
    return _entries[code]?.navDate == jzrq;
  }

  /// 与 [jzrq] 严格配对的涨幅;日期不匹配返回 null(调用方按「无数据」处理)。
  /// 晚间 GZ 先于 PZ 更新的窗口里,缓存里是昨天的涨幅——拿它当今天的
  /// 会把「昨日涨幅 × 今日净值」算成今日收益,宁缺毋错。
  double? freshDayChange(String code, String jzrq) {
    final entry = _entries[code];
    if (entry == null || jzrq.isEmpty || entry.navDate != jzrq) return null;
    return entry.dayChange;
  }

  /// 从 pingzhongdata 提取末点涨幅并入缓存。
  /// [fallbackNavDate] 供 netWorthTrend 为空（货币基金等）时占位，
  /// 避免每个 tick 反复重拉——jzrq 推进时自然失效重试。
  DayChangeEntry ingestPz(String code, PzData pz, String fallbackNavDate) {
    final entry = extractFromPz(pz, fallbackNavDate);
    _entries[code] = entry;
    return entry;
  }

  void clear() => _entries.clear();

  /// 纯提取逻辑：netWorthTrend 末点 → (日期, equityReturn)
  static DayChangeEntry extractFromPz(PzData pz, String fallbackNavDate) {
    String navDate = fallbackNavDate;
    double dayChange = 0.0;

    if (pz.netWorthTrend.isNotEmpty) {
      final last = pz.netWorthTrend.last;
      if (last is Map) {
        dayChange = ((last['equityReturn'] ?? 0) as num).toDouble();
        final x = last['x'];
        if (x is int) navDate = formatEpochMs(x);
      }
    }

    return DayChangeEntry(
      navDate: navDate,
      dayChange: dayChange,
      name: pz.fSName,
      manager: pz.managers.isNotEmpty
          ? (pz.managers[0] as Map)['name']?.toString()
          : null,
    );
  }

  /// epoch 毫秒 → yyyy-MM-dd（与 GZ jzrq 同格式）
  static String formatEpochMs(int ms) {
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
  }
}
