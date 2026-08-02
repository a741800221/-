import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/trading_calendar.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../bloc/detail/detail_bloc.dart';
import '../../bloc/detail/detail_event.dart';
import '../../bloc/detail/detail_state.dart';
import '../../bloc/home/home_bloc.dart';
import '../../bloc/home/home_event.dart';
import '../../bloc/home/home_state.dart';
import '../../bloc/holdings/holdings_bloc.dart';
import '../../bloc/holdings/holdings_state.dart';

class FundDetailPage extends StatefulWidget {
  final String code;

  const FundDetailPage({super.key, required this.code});

  @override
  State<FundDetailPage> createState() => _FundDetailPageState();
}

class _FundDetailPageState extends State<FundDetailPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  Timer? _refreshTimer;

  @override
  void initState() {
    super.initState();
    // 默认 Tab：业绩（方案 A）
    _tabController = TabController(length: 3, vsync: this, initialIndex: 0);
    context.read<DetailBloc>().add(DetailLoad(widget.code));
    // 确保自选状态可用
    final home = context.read<HomeBloc>();
    if (home.state.status == HomeStatus.initial) {
      home.add(HomeInit());
    }
    _startAutoRefresh();
  }

  @override
  void dispose() {
    _stopAutoRefresh();
    _tabController.dispose();
    super.dispose();
  }

  void _startAutoRefresh() {
    _refreshTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (!mounted) return;
      if (TradingCalendar.isTradingSession()) {
        context.read<DetailBloc>().add(DetailRefresh(widget.code));
      }
    });
  }

  void _stopAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = null;
  }

  bool _isInWatchlist(HomeState home) {
    return home.watchlist.any((e) => e.code == widget.code);
  }

  void _toggleWatchlist(DetailState detail) {
    final home = context.read<HomeBloc>();
    final name = detail.accurateData?.name ?? widget.code;
    if (_isInWatchlist(home.state)) {
      home.add(HomeRemoveWatchlist(widget.code));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已移出自选'), duration: Duration(seconds: 1)),
      );
    } else {
      home.add(HomeAddWatchlist(widget.code, name));
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('已加入自选'), duration: Duration(seconds: 1)),
      );
    }
  }

  void _showMoreMenu(DetailState detail) {
    final name = detail.accurateData?.name ?? widget.code;
    final elevated = AppTheme.surfaceElevated(context);
    final brand = AppTheme.brandOf(context);
    showModalBottomSheet(
      context: context,
      backgroundColor: elevated,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppTheme.radiusSheet),
        ),
      ),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const SizedBox(height: 8),
            ListTile(
              leading: Icon(Icons.add_circle_outline, color: brand),
              title: const Text('添加/修改持仓'),
              subtitle: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/search');
              },
            ),
            ListTile(
              leading: Icon(Icons.receipt_long_outlined, color: brand),
              title: const Text('交易记录'),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/trades?code=${widget.code}');
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final page = AppTheme.surfacePage(context);
    final elevated = AppTheme.surfaceElevated(context);
    final brand = AppTheme.brandOf(context);
    final secondary = AppTheme.textSecondaryOf(context);

    return Scaffold(
      backgroundColor: page,
      appBar: AppBar(
        backgroundColor: elevated,
        title: BlocBuilder<DetailBloc, DetailState>(
          buildWhen: (prev, curr) =>
              prev.accurateData?.name != curr.accurateData?.name ||
              prev.accurateData?.code != curr.accurateData?.code,
          builder: (context, state) {
            final name = state.accurateData?.name ?? '';
            final code = state.accurateData?.code ?? widget.code;
            return Row(
              children: [
                Flexible(
                  child: Text(
                    name.isNotEmpty ? name : code,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 17,
                      color: AppTheme.textPrimaryOf(context),
                    ),
                  ),
                ),
                if (name.isNotEmpty) ...[
                  const SizedBox(width: 8),
                  Text(
                    code,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppTheme.textMutedOf(context),
                      fontWeight: FontWeight.normal,
                    ),
                  ),
                ],
              ],
            );
          },
        ),
        actions: [
          BlocBuilder<HomeBloc, HomeState>(
            builder: (context, home) {
              final starred = _isInWatchlist(home);
              return IconButton(
                icon: Icon(
                  starred ? Icons.star : Icons.star_border,
                  size: 22,
                  color: starred ? brand : null,
                ),
                tooltip: starred ? '移出自选' : '加自选',
                onPressed: () {
                  final detail = context.read<DetailBloc>().state;
                  _toggleWatchlist(detail);
                },
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.more_horiz, size: 22),
            tooltip: '更多',
            onPressed: () {
              final detail = context.read<DetailBloc>().state;
              _showMoreMenu(detail);
            },
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          labelColor: brand,
          unselectedLabelColor: secondary,
          indicatorColor: brand,
          indicatorWeight: 2.5,
          tabs: const [
            Tab(text: '业绩'),
            Tab(text: '穿透'),
            Tab(text: '我的'),
          ],
        ),
      ),
      body: BlocBuilder<DetailBloc, DetailState>(
        builder: (context, state) {
          if (state.status == DetailStatus.loading) {
            return Center(
              child: CircularProgressIndicator(color: brand),
            );
          }
          if (state.status == DetailStatus.error) {
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    '加载失败: ${state.errorMessage}',
                    style: TextStyle(color: AppTheme.textMutedOf(context)),
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton(
                    onPressed: () =>
                        context.read<DetailBloc>().add(DetailLoad(widget.code)),
                    child: const Text('重试'),
                  ),
                ],
              ),
            );
          }

          // 单滚动体系：顶区固定 + TabBarView 各自滚动
          return Column(
            children: [
              _buildHeaderSummary(state),
              Expanded(
                child: TabBarView(
                  controller: _tabController,
                  children: [
                    _buildPerformanceTab(state),
                    _buildSectorTab(state),
                    _buildMyReturnTab(state),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  // ── 顶区：估算净值 + 涨跌前置 ───────────────────────────────
  Widget _buildHeaderSummary(DetailState state) {
    final data = state.accurateData;
    final estNav = data?.estimate ?? 0;
    final estChg = data?.estimateChange;
    final nav = data?.nav ?? 0;
    final dayChg = data?.dayChange;
    final estTime = data?.estimateTime ?? '';
    final navDate = data?.navDate ?? '';

    final elevated = AppTheme.surfaceElevated(context);
    final border = AppTheme.borderOf(context);
    final muted = AppTheme.textMutedOf(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final secondary = AppTheme.textSecondaryOf(context);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: elevated,
        border: Border(bottom: BorderSide(color: border, width: 0.5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                estNav > 0
                    ? AppTheme.formatNetValue(estNav)
                    : (nav > 0 ? AppTheme.formatNetValue(nav) : '--'),
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: primaryText,
                  fontFeatures: AppTheme.tabularFigures,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                AppTheme.formatPercent(estChg),
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                  color: AppTheme.changeColorOf(context, estChg),
                  fontFeatures: AppTheme.tabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            [
              // 无估值时间即无真估值(源已停服),大字实为最新确认净值
              estTime.isNotEmpty ? '估算' : '最新净值',
              if (estTime.isNotEmpty) estTime,
            ].join(' · '),
            style: TextStyle(fontSize: 11, color: muted),
          ),
          const SizedBox(height: 6),
          Text(
            [
              '净值 ${nav > 0 ? AppTheme.formatNetValue(nav) : '--'}',
              if (dayChg != null) AppTheme.formatPercent(dayChg),
              if (navDate.isNotEmpty) navDate,
            ].where((e) => e.isNotEmpty).join(' · '),
            style: TextStyle(
              fontSize: 12,
              color: secondary,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // Tab：穿透（原关联板块）
  // ═══════════════════════════════════════════════════════════

  Widget _buildSectorTab(DetailState state) {
    return RefreshIndicator(
      color: AppTheme.brandOf(context),
      onRefresh: () async {
        context.read<DetailBloc>().add(DetailRefresh(widget.code));
        await Future.delayed(const Duration(milliseconds: 500));
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTrendCard(state),
            const SizedBox(height: 16),
            _buildIndustryCard(state.industryAllocation),
            const SizedBox(height: 16),
            _buildStockHoldingsCard(state),
          ],
        ),
      ),
    );
  }

  /// 历史净值迷你图：命名「近期走势」（非盘中点不做「当日走势」）
  Widget _buildTrendCard(DetailState state) {
    final d = state.accurateData;
    final estimateChange = d?.estimateChange ?? 0;
    final estimate = d?.estimate ?? 0;
    final navHistory = state.navHistory;
    final card = AppTheme.surfaceCard(context);
    final muted = AppTheme.textMutedOf(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final signal = AppTheme.changeColorOf(context, estimateChange);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '近期走势',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: primaryText,
                ),
              ),
              const Spacer(),
              Text(
                d?.estimateTime ?? '--',
                style: TextStyle(fontSize: 12, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                estimate != 0 ? AppTheme.formatNetValue(estimate) : '--',
                style: TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.bold,
                  color: primaryText,
                  fontFeatures: AppTheme.tabularFigures,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                AppTheme.formatPercent(estimateChange),
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w500,
                  color: signal,
                  fontFeatures: AppTheme.tabularFigures,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (navHistory.isNotEmpty)
            SizedBox(
              height: 60,
              child: LineChart(
                LineChartData(
                  gridData: const FlGridData(show: false),
                  titlesData: const FlTitlesData(show: false),
                  borderData: FlBorderData(show: false),
                  lineBarsData: [
                    LineChartBarData(
                      spots: navHistory.asMap().entries.map((e) {
                        return FlSpot(e.key.toDouble(), e.value.netValue);
                      }).toList(),
                      isCurved: true,
                      color: signal,
                      barWidth: 1.5,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(
                        show: true,
                        color: signal.withValues(alpha: 0.1),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SizedBox(
              height: 60,
              child: Center(
                child: Text(
                  '暂无走势数据',
                  style: TextStyle(fontSize: 12, color: muted),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildIndustryCard(List<IndustryAllocation> industries) {
    if (industries.isEmpty) return const SizedBox.shrink();
    final card = AppTheme.surfaceCard(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final secondary = AppTheme.textSecondaryOf(context);
    final border = AppTheme.borderOf(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '行业分布',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: primaryText,
            ),
          ),
          const SizedBox(height: 12),
          ...industries.map((ind) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Text(ind.name, style: const TextStyle(fontSize: 13)),
                  ),
                  Expanded(
                    flex: 3,
                    child: Container(
                      height: 8,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        color: border,
                      ),
                      child: FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: (ind.percent / 100).clamp(0, 1),
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            color: _parseColor(ind.color ?? '#1989FA'),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 45,
                    child: Text(
                      '${ind.percent.toStringAsFixed(1)}%',
                      style: TextStyle(fontSize: 12, color: secondary),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildStockHoldingsCard(DetailState state) {
    final holdings = state.stockHoldings;
    if (holdings.isEmpty) return const SizedBox.shrink();
    final card = AppTheme.surfaceCard(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final muted = AppTheme.textMutedOf(context);
    final border = AppTheme.borderOf(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '重仓股',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: primaryText,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '(${holdings.length})',
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: Text('股票',
                    style: TextStyle(fontSize: 12, color: muted)),
              ),
              Expanded(
                flex: 1,
                child: Text('持仓占比',
                    style: TextStyle(fontSize: 12, color: muted),
                    textAlign: TextAlign.right),
              ),
              Expanded(
                flex: 1,
                child: Text('涨跌',
                    style: TextStyle(fontSize: 12, color: muted),
                    textAlign: TextAlign.right),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Divider(height: 1, color: border),
          ...holdings.take(10).map((stock) {
            final changePct = stock.changePercent;
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          stock.stockName,
                          style: const TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w500),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          stock.stockCode,
                          style: TextStyle(fontSize: 11, color: muted),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    flex: 1,
                    child: Text(
                      '${stock.holdingRatio.toStringAsFixed(2)}%',
                      style: const TextStyle(fontSize: 13),
                      textAlign: TextAlign.right,
                    ),
                  ),
                  Expanded(
                    flex: 1,
                    child: Text(
                      AppTheme.formatPercent(changePct),
                      style: TextStyle(
                        fontSize: 13,
                        color: AppTheme.changeColorOf(context, changePct),
                      ),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // ═══════════════════════════════════════════════════════════
  // Tab：业绩（默认）
  // ═══════════════════════════════════════════════════════════

  Widget _buildPerformanceTab(DetailState state) {
    final navHistory = state.navHistory;
    final card = AppTheme.surfaceCard(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final muted = AppTheme.textMutedOf(context);
    final brand = AppTheme.brandOf(context);
    final border = AppTheme.borderOf(context);

    return RefreshIndicator(
      color: brand,
      onRefresh: () async {
        context.read<DetailBloc>().add(DetailRefresh(widget.code));
        await Future.delayed(const Duration(milliseconds: 500));
      },
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '净值走势',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: primaryText,
                        ),
                      ),
                      const Spacer(),
                      Flexible(child: _buildNavPeriodSelector(state)),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (navHistory.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _getNavTimeRange(navHistory),
                        style: TextStyle(fontSize: 11, color: muted),
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (navHistory.isEmpty)
                    SizedBox(
                      height: 200,
                      child: Center(
                        child: Text(
                          '暂无净值数据',
                          style: TextStyle(color: muted),
                        ),
                      ),
                    )
                  else
                    SizedBox(
                      height: 220,
                      child: LineChart(
                        LineChartData(
                          gridData: FlGridData(
                            show: true,
                            drawVerticalLine: false,
                            horizontalInterval: _getNavInterval(navHistory),
                            getDrawingHorizontalLine: (value) => FlLine(
                              color: border,
                              strokeWidth: 0.5,
                            ),
                          ),
                          titlesData: FlTitlesData(
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 30,
                                interval: ((navHistory.length - 1) / 4)
                                    .clamp(1, double.infinity),
                                getTitlesWidget: (value, meta) {
                                  final idx = value.toInt();
                                  if (idx < 0 || idx >= navHistory.length) {
                                    return const SizedBox.shrink();
                                  }
                                  return Padding(
                                    padding: const EdgeInsets.only(top: 4),
                                    child: Text(
                                      navHistory[idx].date,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: muted,
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 45,
                                getTitlesWidget: (value, meta) {
                                  return Text(
                                    value.toStringAsFixed(2),
                                    style: TextStyle(
                                      fontSize: 10,
                                      color: muted,
                                    ),
                                  );
                                },
                              ),
                            ),
                            topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                          ),
                          borderData: FlBorderData(show: false),
                          lineBarsData: [
                            LineChartBarData(
                              spots: navHistory.asMap().entries.map((e) {
                                return FlSpot(
                                    e.key.toDouble(), e.value.netValue);
                              }).toList(),
                              isCurved: true,
                              color: brand,
                              barWidth: 2,
                              dotData: const FlDotData(show: false),
                              belowBarData: BarAreaData(
                                show: true,
                                color: brand.withValues(alpha: 0.1),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _buildPeriodReturnsCard(state.periodReturns),
          ],
        ),
      ),
    );
  }

  Widget _buildNavPeriodSelector(DetailState state) {
    final selected = state.selectedNavPeriod;
    const periods = NavPeriod.values;
    final brand = AppTheme.brandOf(context);
    final secondary = AppTheme.textSecondaryOf(context);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: periods.map((period) {
          final isSelected = period == selected;
          return GestureDetector(
            onTap: () {
              final code = state.accurateData?.code ?? widget.code;
              if (code.isNotEmpty) {
                context
                    .read<DetailBloc>()
                    .add(DetailChangeNavPeriod(code, period));
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              margin: const EdgeInsets.only(left: 2),
              decoration: BoxDecoration(
                color: isSelected ? brand : Colors.transparent,
                borderRadius: BorderRadius.circular(AppTheme.radiusSm),
              ),
              child: Text(
                period.label,
                style: TextStyle(
                  fontSize: 11,
                  color: isSelected ? AppTheme.textInverse : secondary,
                  fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPeriodReturnsCard(List<PeriodReturn> periodReturns) {
    if (periodReturns.isEmpty) return const SizedBox.shrink();
    final card = AppTheme.surfaceCard(context);
    final page = AppTheme.surfacePage(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final secondary = AppTheme.textSecondaryOf(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '业绩表现',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: primaryText,
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 12,
            children: periodReturns.map((period) {
              final rate = period.returnRate;
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: page,
                  borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _getPeriodLabel(period),
                      style: TextStyle(fontSize: 13, color: secondary),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      AppTheme.formatPercent(rate),
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                        color: AppTheme.changeColorOf(context, rate),
                        fontFeatures: AppTheme.tabularFigures,
                      ),
                    ),
                  ],
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  String _getPeriodLabel(PeriodReturn period) {
    if (period.label.isNotEmpty) return period.label;
    const map = {'1m': '近1月', '3m': '近3月', '6m': '近6月', '1y': '近1年'};
    return map[period.period] ?? period.period;
  }

  // ═══════════════════════════════════════════════════════════
  // Tab：我的收益（接 HoldingsBloc）
  // ═══════════════════════════════════════════════════════════

  Widget _buildMyReturnTab(DetailState state) {
    final brand = AppTheme.brandOf(context);
    final muted = AppTheme.textMutedOf(context);
    final secondary = AppTheme.textSecondaryOf(context);
    final card = AppTheme.surfaceCard(context);
    final primaryText = AppTheme.textPrimaryOf(context);

    return BlocBuilder<HoldingsBloc, HoldingsState>(
      builder: (context, holdingsState) {
        HoldingWithProfit? mine;
        for (final h in holdingsState.holdings) {
          if (h.code == widget.code) {
            mine = h;
            break;
          }
        }

        if (mine == null) {
          return SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: card,
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
              ),
              child: Column(
                children: [
                  Icon(Icons.account_balance_wallet_outlined,
                      size: 48, color: muted),
                  const SizedBox(height: 12),
                  Text(
                    '暂无该基金持仓',
                    style: TextStyle(fontSize: 14, color: secondary),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '添加持仓后可在此查看市值与收益',
                    style: TextStyle(fontSize: 13, color: muted),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => context.push('/search'),
                    child: const Text('添加持仓'),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () {
                      final detail = context.read<DetailBloc>().state;
                      final home = context.read<HomeBloc>();
                      if (!_isInWatchlist(home.state)) {
                        home.add(HomeAddWatchlist(
                          widget.code,
                          detail.accurateData?.name ?? widget.code,
                        ));
                      }
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('已加入自选'),
                          duration: Duration(seconds: 1),
                        ),
                      );
                    },
                    child: const Text('加自选'),
                  ),
                ],
              ),
            ),
          );
        }

        final h = mine;
        return SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '我的持仓',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: primaryText,
                  ),
                ),
                const SizedBox(height: 16),
                _kv('持仓市值', AppTheme.formatMoney(h.marketValue)),
                _kv(
                  '今日收益',
                  AppTheme.formatSignedMoney(h.todayProfit),
                  valueColor:
                      AppTheme.changeColorOf(context, h.todayProfit),
                ),
                _kv(
                  '持有收益',
                  '${AppTheme.formatSignedMoney(h.profit)} (${h.profitRate.contains('%') ? h.profitRate : AppTheme.formatPercent(double.tryParse(h.profitRate))})',
                  valueColor: AppTheme.changeColorOf(context, h.profit),
                ),
                _kv('持有份额', h.shares.toStringAsFixed(2)),
                _kv('成本净值', AppTheme.formatNetValue(h.buyNetValue)),
                if (h.buyDate.isNotEmpty) _kv('买入日期', h.buyDate),
                const SizedBox(height: 12),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () =>
                        context.push('/trades?code=${widget.code}'),
                    child: Text('查看交易', style: TextStyle(color: brand)),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _kv(String k, String v, {Color? valueColor}) {
    final muted = AppTheme.textMutedOf(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          Text(k, style: TextStyle(fontSize: 13, color: muted)),
          const Spacer(),
          Text(
            v,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: valueColor ?? primaryText,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
        ],
      ),
    );
  }

  String _getNavTimeRange(List<NetValueRecord> navHistory) {
    if (navHistory.isEmpty) return '';
    final first = navHistory.first.date;
    final last = navHistory.last.date;
    return '$first ~ $last';
  }

  double _getNavInterval(List<NetValueRecord> navHistory) {
    if (navHistory.isEmpty) return 0.1;
    final navs = navHistory.map((e) => e.netValue).toList();
    final max = navs.reduce((a, b) => a > b ? a : b);
    final min = navs.reduce((a, b) => a < b ? a : b);
    final diff = max - min;
    if (diff <= 0) return 0.1;
    return (diff / 4).clamp(0.01, double.infinity);
  }

  Color _parseColor(String hex) {
    final code = hex.replaceAll('#', '').toUpperCase();
    try {
      if (code.length == 6) {
        return Color(int.parse('FF$code', radix: 16));
      }
      if (code.length == 8) {
        return Color(int.parse(code, radix: 16));
      }
    } catch (_) {}
    return AppTheme.primary;
  }
}
