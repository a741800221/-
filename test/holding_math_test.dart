import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/holding_math.dart';

/// 持仓换算回归。
///
/// 背景事故:识图导入曾把截图市值直接当份额存(netValue 1.0 兜底),
/// 市值被二次乘净值 → 全部持仓虚高 nav 倍(¥8,747 的组合显示 ¥35,158)。
/// 这里锁死「市值 → 份额/成本」的换算语义。
void main() {
  group('HoldingMath.fromMarketValue', () {
    test('有持有收益率:成本 = 市值/(1+r),买入净值 = 成本/份额', () {
      // 市值 1682.08,净值 2.0,持有收益 +27.43%
      final m = HoldingMath.fromMarketValue(
          marketValue: 1682.08, nav: 2.0, holdingProfitRate: 27.43);
      expect(m.shares, closeTo(841.04, 0.01));
      expect(m.cost, closeTo(1682.08 / 1.2743, 0.01)); // ≈1320.00
      expect(m.buyNav, closeTo(m.cost / m.shares, 1e-9));
      // 收益还原:份额×净值 − 成本 ≈ 市值 − 成本
      final profit = m.shares * 2.0 - m.cost;
      expect(profit, closeTo(1682.08 - 1682.08 / 1.2743, 0.01));
    });

    test('无收益率:成本=市值(收益从今天起算),份额=市值/净值', () {
      final m = HoldingMath.fromMarketValue(marketValue: 1000, nav: 2.5);
      expect(m.shares, closeTo(400, 1e-9));
      expect(m.cost, 1000);
      expect(m.buyNav, closeTo(2.5, 1e-9));
      expect(m.shares * 2.5 - m.cost, closeTo(0, 1e-9)); // 当下收益为 0
    });

    test('负收益率:成本高于市值', () {
      final m = HoldingMath.fromMarketValue(
          marketValue: 900, nav: 0.9, holdingProfitRate: -10);
      expect(m.cost, closeTo(1000, 0.01));
      expect(m.shares, closeTo(1000, 0.01));
      expect(m.shares * 0.9 - m.cost, closeTo(-100, 0.01));
    });

    test('收益率为 0 视为无信息', () {
      final m = HoldingMath.fromMarketValue(
          marketValue: 500, nav: 1.25, holdingProfitRate: 0);
      expect(m.cost, 500);
    });

    test('市值虚高回归:份额绝不等于市值(除非净值恰为 1)', () {
      final m = HoldingMath.fromMarketValue(marketValue: 10000, nav: 3.0);
      expect(m.shares, closeTo(3333.33, 0.01));
      // 市值重算 = 份额×净值 = 原市值,不是 3 万
      expect(m.shares * 3.0, closeTo(10000, 0.01));
    });
  });

  group('HoldingMath.addPosition', () {
    test('加仓:新钱按现价买入,成本线性累加', () {
      // 旧仓 1000 份、成本 ¥800;加仓 ¥600(净值 2.0 → 300 份)
      final m = HoldingMath.addPosition(
          oldShares: 1000, oldCost: 800, addMarketValue: 600, nav: 2.0);
      expect(m.shares, closeTo(1300, 1e-9));
      expect(m.cost, closeTo(1400, 1e-9));
      expect(m.buyNav, closeTo(1400 / 1300, 1e-9));
    });
  });

  group('HoldingMath.reducePosition', () {
    test('部分减仓:份额按卖出市值折算,成本按比例结转', () {
      // 1000 份、成本 ¥800;卖出市值 ¥500(净值 2.0 → 250 份)
      final m = HoldingMath.reducePosition(
          oldShares: 1000,
          oldCost: 800,
          oldBuyNav: 0.8,
          reduceMarketValue: 500,
          nav: 2.0);
      expect(m.shares, closeTo(750, 1e-9));
      expect(m.cost, closeTo(600, 1e-9)); // 800 × 750/1000
      expect(m.buyNav, closeTo(0.8, 1e-9)); // 成本净值不因减仓漂移
    });

    test('卖穿:返回全零信号,调用方删记录', () {
      final m = HoldingMath.reducePosition(
          oldShares: 100,
          oldCost: 80,
          oldBuyNav: 0.8,
          reduceMarketValue: 500,
          nav: 2.0);
      expect(m.shares, 0);
      expect(m.cost, 0);
    });
  });
}
