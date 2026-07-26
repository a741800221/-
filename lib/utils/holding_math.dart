/// 持仓换算的纯函数集合。
///
/// 语义约定(与 HoldingsBloc 的收益公式一致):
///   HoldingRecord.amount      = 成本(本金,CNY)
///   HoldingRecord.shares      = 份额
///   HoldingRecord.buyNetValue = 成本净值 = 成本 / 份额
///   持有收益 = 份额 × 当前净值 − 成本
///
/// 识图导入的历史事故(2026-07 审计):截图给的是「当前市值」,旧代码
/// 直接把市值当份额存(netValue 恒 1.0 兜底),市值被二次乘净值,
/// 全部持仓虚高 nav 倍。此处统一换算,禁止再出现 1.0 兜底。
class HoldingMath {
  const HoldingMath._();

  /// 截图市值 → 真实份额/成本/成本净值。
  ///
  /// [marketValue] 截图上的当前市值;[nav] 当前净值(必须 >0,拿不到就别导);
  /// [holdingProfitRate] 截图上的持有收益率 %(可选)——有它才能还原成本:
  ///   成本 = 市值 / (1 + rate/100);没有则以市值为成本(收益从今天起算)。
  static ({double shares, double cost, double buyNav}) fromMarketValue({
    required double marketValue,
    required double nav,
    double? holdingProfitRate,
  }) {
    assert(nav > 0, '净值必须为正,调用方需先取到真实净值');
    final shares = marketValue / nav;
    double cost = marketValue;
    final r = holdingProfitRate;
    // 收益率理智范围:±0.1%~±999%(0 或缺失都视为无信息)。
    if (r != null && r != 0 && r > -99.9 && r < 999) {
      cost = marketValue / (1 + r / 100);
    }
    final buyNav = shares > 0 ? cost / shares : nav;
    return (shares: shares, cost: cost, buyNav: buyNav);
  }

  /// 加仓:新买入 [addMarketValue](按当前净值 [nav] 成交)并入旧仓。
  /// 新钱的成本就是投入本身;成本净值 = 总成本/总份额。
  static ({double shares, double cost, double buyNav}) addPosition({
    required double oldShares,
    required double oldCost,
    required double addMarketValue,
    required double nav,
  }) {
    assert(nav > 0);
    final shares = oldShares + addMarketValue / nav;
    final cost = oldCost + addMarketValue;
    final buyNav = shares > 0 ? cost / shares : nav;
    return (shares: shares, cost: cost, buyNav: buyNav);
  }

  /// 减仓:按当前净值卖出 [reduceMarketValue] 对应的份额,
  /// 成本按份额比例结转。份额卖穿(≥全部)返回全零 → 调用方删记录。
  static ({double shares, double cost, double buyNav}) reducePosition({
    required double oldShares,
    required double oldCost,
    required double oldBuyNav,
    required double reduceMarketValue,
    required double nav,
  }) {
    assert(nav > 0);
    final sellShares = reduceMarketValue / nav;
    final remain = oldShares - sellShares;
    if (remain <= 0 || oldShares <= 0) {
      return (shares: 0, cost: 0, buyNav: oldBuyNav);
    }
    final ratio = remain / oldShares;
    final cost = oldCost * ratio;
    return (shares: remain, cost: cost, buyNav: cost / remain);
  }
}
