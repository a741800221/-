import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../core/theme/app_theme.dart';
import '../../widgets/state_views.dart';
import '../../bloc/holdings/holdings_bloc.dart';
import '../../bloc/holdings/holdings_event.dart';
import '../../bloc/holdings/holdings_state.dart';
import '../../../domain/entities/fund_entity.dart';

/// 安全解析收益率字符串（可能含 % + - 符号）
double _parseProfitRate(String? raw) {
  if (raw == null || raw.isEmpty) return 0;
  final cleaned = raw.replaceAll('%', '').replaceAll('+', '').trim();
  return double.tryParse(cleaned) ?? 0;
}

class AnalysisPage extends StatelessWidget {
  const AnalysisPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(

      appBar: AppBar(
        title: const Text('收益分析'),

        actions: [
          IconButton(
            icon: const Icon(Icons.trending_up),
            onPressed: () {},
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          context.read<HoldingsBloc>().add(HoldingsRefresh());
        },
        child: BlocBuilder<HoldingsBloc, HoldingsState>(
          builder: (ctx, state) {
            if (state.status == HoldingsStatus.loading) {
              return const Center(child: CircularProgressIndicator());
            }

            if (state.holdings.isEmpty) {
              return _buildEmpty(context);
            }

            final summary = state.summary;
            final holdings = state.holdings;

            // 按收益率排序
            final sortedByProfit = List.of(holdings)
              ..sort((a, b) {
                final pa = _parseProfitRate(a.profitRate);
                final pb = _parseProfitRate(b.profitRate);
                return pb.compareTo(pa);
              });

            // 按金额排序
            final sortedByAmount = List.of(holdings)
              ..sort((a, b) => b.marketValue.compareTo(a.marketValue));

            // 按类型分组
            final typeMap = <String, double>{};
            for (final h in holdings) {
              final type = h.fundType ?? '混合型';
              typeMap[type] = (typeMap[type] ?? 0) + h.marketValue;
            }
            final sortedTypes = typeMap.entries.toList()
              ..sort((a, b) => b.value.compareTo(a.value));

            final upCount = holdings
                .where((h) => _parseProfitRate(h.profitRate) >= 0)
                .length;

            return SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 总览卡片
                  _buildOverviewCard(context, summary, upCount, holdings.length),
                  const SizedBox(height: 20),

                  // 收益率排行
                  _buildSectionTitle(context, '收益排行'),
                  const SizedBox(height: 10),
                  _buildProfitLeaderboard(context, sortedByProfit.take(5).toList()),
                  const SizedBox(height: 20),

                  // 持仓分布
                  _buildSectionTitle(context, '持仓分布'),
                  const SizedBox(height: 10),
                  _buildTypeDistribution(context, sortedTypes),
                  const SizedBox(height: 20),

                  // 持仓明细（按金额排序）
                  _buildSectionTitle(context, '持仓明细（按金额）'),
                  const SizedBox(height: 10),
                  _buildHoldingsDetail(context, sortedByAmount, holdings),
                  const SizedBox(height: 80),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    return const EmptyStateView(
      icon: Icons.analytics_outlined,
      title: '暂无持仓数据',
      subtitle: '添加基金后查看收益分析',
    );
  }

  Widget _buildOverviewCard(
      BuildContext context, HoldingSummary s, int upCount, int totalCount) {
    final profitColor = AppTheme.changeColorOf(context, s.totalProfit);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        boxShadow: AppTheme.cardShadow(Theme.of(context).brightness),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('持仓总览',
                  style: TextStyle(
                      fontSize: 14,
                      color: AppTheme.textSecondaryOf(context))),
              const Spacer(),
              ChangePill(value: s.totalProfitRate * 100),
            ],
          ),
          const SizedBox(height: 16),
          Text('总收益',
              style: TextStyle(
                  fontSize: 13, color: AppTheme.textSecondaryOf(context))),
          const SizedBox(height: 4),
          Text(
            '${s.totalProfit >= 0 ? '+' : ''}¥${s.totalProfit.toStringAsFixed(2)}',
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.bold,
              color: profitColor,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              _statPill(context, '总市值', '¥${s.totalValue.toStringAsFixed(0)}'),
              const SizedBox(width: 8),
              _statPill(context, '总成本', '¥${s.totalCost.toStringAsFixed(0)}'),
              const SizedBox(width: 8),
              _statPill(context, '盈利', '$upCount/$totalCount只'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _statPill(BuildContext context, String label, String value) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: AppTheme.surfacePage(context),
          borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        ),
        child: Column(
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 11, color: AppTheme.textSecondaryOf(context))),
            const SizedBox(height: 2),
            Text(value,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppTheme.textPrimaryOf(context),
                    fontFeatures: AppTheme.tabularFigures)),
          ],
        ),
      ),
    );
  }

  Widget _buildSectionTitle(BuildContext context, String title) {
    return Text(title,
        style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppTheme.textPrimaryOf(context)));
  }

  Widget _buildProfitLeaderboard(BuildContext context, List holdings) {
    return Column(
      children: holdings.asMap().entries.map((e) {
        final idx = e.key;
        final h = e.value;
        final rate = _parseProfitRate(h.profitRate);
        final isUp = rate >= 0;
        final changeColor = AppTheme.changeColorOf(context, rate);
        final isTop = idx == 0;
        final isMedal = idx < 3;

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated(context),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            border: isTop
                ? Border.all(
                    color: AppTheme.statusWarning.withValues(alpha: 0.3),
                    width: 1)
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: isMedal
                      ? AppTheme.statusWarning.withValues(alpha: 0.12)
                      : AppTheme.surfacePage(context),
                  borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                ),
                child: Center(
                  child: Text('${idx + 1}',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          fontFeatures: AppTheme.tabularFigures,
                          color: isMedal
                              ? AppTheme.statusWarning
                              : AppTheme.textMutedOf(context))),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(h.name,
                        style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppTheme.textPrimaryOf(context)),
                        overflow: TextOverflow.ellipsis),
                    Text(h.code,
                        style: TextStyle(
                            fontSize: 11,
                            fontFeatures: AppTheme.tabularFigures,
                            color: AppTheme.textSecondaryOf(context))),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    '${isUp ? '+' : ''}${rate.toStringAsFixed(2)}%',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        fontFeatures: AppTheme.tabularFigures,
                        color: changeColor),
                  ),
                  Text(
                    '${isUp ? '+' : ''}¥${h.profit.toStringAsFixed(2)}',
                    style: TextStyle(
                        fontSize: 11,
                        fontFeatures: AppTheme.tabularFigures,
                        color: changeColor.withValues(alpha: 0.8)),
                  ),
                ],
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildTypeDistribution(BuildContext context, List<MapEntry<String, double>> types) {
    final total = types.fold<double>(0, (sum, e) => sum + e.value);
    if (total == 0) return const SizedBox.shrink();

    // 中性分类色板：品牌蓝 + 状态琥珀 + 灰阶，暗色安全，避开涨跌红绿。
    final categoryColors = <Color>[
      AppTheme.brandOf(context),
      AppTheme.statusWarning,
      AppTheme.textSecondaryOf(context),
      AppTheme.textMutedOf(context),
      AppTheme.brandOf(context).withValues(alpha: 0.5),
      AppTheme.textDisabledOf(context),
    ];

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        children: [
          // 水平条
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTheme.radiusSm),
            child: Row(
              children: types.asMap().entries.map((e) {
                final ratio = e.value.value / total;
                return Expanded(
                  flex: (ratio * 100).round().clamp(1, 100),
                  child: Container(
                    height: 10,
                    color: categoryColors[e.key % categoryColors.length],
                  ),
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),
          // 图例
          ...types.asMap().entries.map((e) {
            final ratio = e.value.value / total;
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Container(
                    width: 12,
                    height: 12,
                    decoration: BoxDecoration(
                      color: categoryColors[e.key % categoryColors.length],
                      borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(e.value.key,
                      style: TextStyle(
                          fontSize: 13, color: AppTheme.textPrimaryOf(context))),
                  const Spacer(),
                  Text('¥${e.value.value.toStringAsFixed(0)}',
                      style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimaryOf(context),
                          fontFeatures: AppTheme.tabularFigures)),
                  const SizedBox(width: 8),
                  Text('${(ratio * 100).toStringAsFixed(1)}%',
                      style: TextStyle(
                          fontSize: 12,
                          fontFeatures: AppTheme.tabularFigures,
                          color: AppTheme.textSecondaryOf(context))),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildHoldingsDetail(BuildContext context, List holdings, List allHoldings) {
    final total = allHoldings.fold<double>(0.0, (s, x) => s + x.marketValue);
    return Column(
      children: holdings.map((h) {
        final rate = _parseProfitRate(h.profitRate);
        final isUp = rate >= 0;
        final ratio = total > 0 ? h.marketValue / total : 0.0;
        final changeColor = AppTheme.changeColorOf(context, rate);

        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated(context),
            borderRadius: BorderRadius.circular(AppTheme.radiusMd),
          ),
          child: Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(h.name,
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: AppTheme.textPrimaryOf(context)),
                            overflow: TextOverflow.ellipsis),
                        Text(
                            '${h.code} · ${(ratio * 100).toStringAsFixed(1)}% 仓位',
                            style: TextStyle(
                                fontSize: 11,
                                fontFeatures: AppTheme.tabularFigures,
                                color: AppTheme.textSecondaryOf(context))),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text('¥${h.marketValue.toStringAsFixed(2)}',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimaryOf(context),
                              fontFeatures: AppTheme.tabularFigures)),
                      Text('${isUp ? '+' : ''}¥${h.profit.toStringAsFixed(2)}',
                          style: TextStyle(
                              fontSize: 12,
                              fontFeatures: AppTheme.tabularFigures,
                              color: changeColor)),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 8),
              // 简单柱状图表示占比（中性品牌色，占比非涨跌信号）
              ClipRRect(
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                child: LinearProgressIndicator(
                  value: ratio.clamp(0.0, 1.0),
                  backgroundColor: AppTheme.borderLightOf(context),
                  valueColor:
                      AlwaysStoppedAnimation(AppTheme.brandOf(context)),
                  minHeight: 4,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}
