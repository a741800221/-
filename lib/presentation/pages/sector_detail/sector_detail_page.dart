import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../widgets/state_views.dart';
import '../../../core/di/injection.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../../domain/repositories/fund_repository.dart';
import '../../bloc/sector_detail/sector_detail_bloc.dart';
import '../../bloc/sector_detail/sector_detail_event.dart';
import '../../bloc/sector_detail/sector_detail_state.dart';

class SectorDetailPage extends StatelessWidget {
  final String code;
  final SectorRankItem? sector;

  const SectorDetailPage({super.key, required this.code, this.sector});

  @override
  Widget build(BuildContext context) {
    return BlocProvider(
      create: (_) => SectorDetailBloc(
        getIt<FundRepository>(),
      )..add(SectorDetailLoad(
          code: code,
          name: sector?.name ?? '',
          price: sector?.price ?? 0,
          changePercent: sector?.changePercent ?? 0,
          change: sector?.change ?? 0,
        )),
      child: const _SectorDetailView(),
    );
  }
}

class _SectorDetailView extends StatefulWidget {
  const _SectorDetailView();

  @override
  State<_SectorDetailView> createState() => _SectorDetailViewState();
}

class _SectorDetailViewState extends State<_SectorDetailView> {
  bool _stocksExpanded = false; // 成分股默认折叠

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<SectorDetailBloc, SectorDetailState>(
      builder: (context, state) {
        return Scaffold(

          appBar: AppBar(

            title: Text(
              state.sectorName.isNotEmpty ? state.sectorName : '板块详情',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
            ),
          ),
          body: _buildBody(context, state),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, SectorDetailState state) {
    if (state.status == SectorDetailStatus.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state.status == SectorDetailStatus.error) {
      return ErrorStateView(
        message: state.errorMessage ?? '请稍后重试',
        onRetry: () => context.read<SectorDetailBloc>().add(SectorDetailLoad(
              code: state.sectorCode,
              name: state.sectorName,
              price: state.sectorPrice,
              changePercent: state.sectorChangePercent,
              change: state.sectorChange,
            )),
      );
    }

    return ListView(
      children: [
        // ── 顶部概览卡片 ──
        _buildHeaderCard(state),
        const SizedBox(height: 20),
        // ── 成分股区域（可折叠） ──
        _buildCollapsibleStocksSection(state),
        const SizedBox(height: 24),
        // ── 相关基金区域 ──
        if (state.funds.isNotEmpty) ...[
          _buildSectionHeader(
            title: '相关基金',
            count: state.funds.length,
            icon: Icons.account_balance_wallet_outlined,
            subtitle: state.funds.where((f) => f.hasEstimate).isNotEmpty
                ? '${state.funds.where((f) => f.hasEstimate).length} 只有涨跌数据'
                : null,
            sortBar: _buildEstimateSortToggle(context, state),
          ),
          const SizedBox(height: 8),
          ..._buildFundList(context, state),
        ],
        const SizedBox(height: 80),
      ],
    );
  }

  // ── 可折叠成分股区域 ──
  Widget _buildCollapsibleStocksSection(SectorDetailState state) {
    return Column(
      children: [
        // 点击展开/收起
        InkWell(
          onTap: () => setState(() => _stocksExpanded = !_stocksExpanded),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: Row(
              children: [
                Icon(Icons.bar_chart_outlined,
                    size: 16, color: AppTheme.brandOf(context)),
                const SizedBox(width: 6),
                const Text('成分股',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: AppTheme.brandOf(context).withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                  ),
                  child: Text('${state.stocks.length}',
                      style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.brandOf(context),
                          fontWeight: FontWeight.w600)),
                ),
                const Spacer(),
                AnimatedRotation(
                  turns: _stocksExpanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: Icon(Icons.keyboard_arrow_down,
                      size: 20, color: AppTheme.textMutedOf(context)),
                ),
              ],
            ),
          ),
        ),
        // 展开内容
        AnimatedCrossFade(
          firstChild: const SizedBox.shrink(),
          secondChild: Column(
            children: [
              const SizedBox(height: 8),
              _buildConstituentHeader(),
              ..._buildConstituentList(state),
            ],
          ),
          crossFadeState: _stocksExpanded
              ? CrossFadeState.showSecond
              : CrossFadeState.showFirst,
          duration: const Duration(milliseconds: 250),
        ),
      ],
    );
  }

  // ── 通用区块标题 ──
  Widget _buildSectionHeader({
    required String title,
    required int count,
    required IconData icon,
    String? subtitle,
    Widget? sortBar,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Icon(icon, size: 16, color: AppTheme.brandOf(context)),
          const SizedBox(width: 6),
          Text(title,
              style:
                  const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: AppTheme.brandOf(context).withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(AppTheme.radiusMd),
            ),
            child: Text('$count',
                style: TextStyle(
                    fontSize: 11,
                    color: AppTheme.brandOf(context),
                    fontWeight: FontWeight.w600)),
          ),
          if (subtitle != null) ...[
            const SizedBox(width: 6),
            Text(subtitle,
                style:
                    TextStyle(fontSize: 11, color: AppTheme.textMutedOf(context))),
          ],
          const Spacer(),
          if (sortBar != null) sortBar,
        ],
      ),
    );
  }

  // ── 顶部概览卡片 ──
  Widget _buildHeaderCard(SectorDetailState state) {
    final color = AppTheme.changeColorOf(context, state.sectorChangePercent);
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: AppTheme.surfaceElevated(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: AppTheme.borderOf(context)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Text(state.sectorName,
                  style: const TextStyle(
                      fontSize: 20, fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppTheme.textMutedOf(context).withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(state.sectorCode,
                    style: TextStyle(
                        fontSize: 11, color: AppTheme.textMutedOf(context))),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Text(
                state.sectorPrice > 0
                    ? state.sectorPrice.toStringAsFixed(2)
                    : '--',
                style: TextStyle(
                    fontSize: 32,
                    fontWeight: FontWeight.bold,
                    color: color,
                    fontFeatures: AppTheme.tabularFigures),
              ),
              const SizedBox(width: 12),
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${state.sectorChangePercent >= 0 ? '+' : ''}${state.sectorChangePercent.toStringAsFixed(2)}%',
                      style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: color,
                          fontFeatures: AppTheme.tabularFigures),
                    ),
                    Text(
                      '${state.sectorChange >= 0 ? '+' : ''}${state.sectorChange.toStringAsFixed(2)}',
                      style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondaryOf(context),
                          fontFeatures: AppTheme.tabularFigures),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // ── 成分股表头 ──
  Widget _buildConstituentHeader() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surfaceTableHeader(context),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          SizedBox(
              width: 28,
              child: Text('#',
                  style: TextStyle(fontSize: 11, color: AppTheme.textMutedOf(context)))),
          Expanded(
              flex: 3,
              child: Text('名称/代码',
                  style: TextStyle(fontSize: 11, color: AppTheme.textMutedOf(context)))),
          Expanded(
              flex: 2,
              child: Text('现价',
                  style: TextStyle(fontSize: 11, color: AppTheme.textMutedOf(context)),
                  textAlign: TextAlign.right)),
          Expanded(
              flex: 2,
              child: Text('涨跌幅',
                  style: TextStyle(fontSize: 11, color: AppTheme.textMutedOf(context)),
                  textAlign: TextAlign.right)),
        ],
      ),
    );
  }

  // ── 成分股列表 ──
  List<Widget> _buildConstituentList(SectorDetailState state) {
    if (state.stocks.isEmpty) {
      return [
        Padding(
          padding: const EdgeInsets.all(40),
          child: Center(
            child: Text('暂无成分股数据',
                style: TextStyle(fontSize: 13, color: AppTheme.textMutedOf(context))),
          ),
        ),
      ];
    }

    final sorted = List<SectorConstituentItem>.from(state.stocks)
      ..sort((a, b) => b.changePercent.compareTo(a.changePercent));

    return sorted.asMap().entries.map((entry) {
      final idx = entry.key;
      final stock = entry.value;

      return Container(
        margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        decoration: BoxDecoration(
          color: AppTheme.surfaceElevated(context),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 28,
              child: Text('${idx + 1}',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: idx < 3 ? AppTheme.brandOf(context) : AppTheme.textMutedOf(context),
                  )),
            ),
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stock.name,
                      style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w500),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 2),
                  Text(stock.code,
                      style: TextStyle(
                          fontSize: 11, color: AppTheme.textMutedOf(context))),
                ],
              ),
            ),
            Expanded(
              flex: 2,
              child: Text(stock.price.toStringAsFixed(2),
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      fontFeatures: AppTheme.tabularFigures)),
            ),
            Expanded(
              flex: 2,
              child: Align(
                alignment: Alignment.centerRight,
                child: ChangePill(value: stock.changePercent),
              ),
            ),
          ],
        ),
      );
    }).toList();
  }

  // ── 涨跌幅排序切换 ──
  Widget _buildEstimateSortToggle(
      BuildContext context, SectorDetailState state) {
    final bloc = context.read<SectorDetailBloc>();
    final isActive = state.fundsSortField == SectorFundSortField.estimateChange;
    return InkWell(
      onTap: () =>
          bloc.add(const SectorDetailSortFunds(SectorFundSortField.estimateChange)),
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '涨跌幅',
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
                color: isActive ? AppTheme.brandOf(context) : AppTheme.textMutedOf(context),
              ),
            ),
            Icon(
              state.fundsSortAscending
                  ? Icons.arrow_upward
                  : Icons.arrow_downward,
              size: 14,
              color: isActive ? AppTheme.brandOf(context) : AppTheme.textMutedOf(context),
            ),
          ],
        ),
      ),
    );
  }

  // ── 基金列表（可点击跳转详情） ──
  List<Widget> _buildFundList(BuildContext context, SectorDetailState state) {
    return state.funds.asMap().entries.map((entry) {
      final idx = entry.key;
      final fund = entry.value;

      return InkWell(
        onTap: () => context.push('/detail/${fund.code}'),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 3),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated(context),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              // 排名
              SizedBox(
                width: 28,
                child: Text('${idx + 1}',
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: idx < 3 ? AppTheme.brandOf(context) : AppTheme.textMutedOf(context),
                    )),
              ),
              // 名称 + 代码 + 类型标签
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(fund.name,
                              style: const TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w500),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ),
                      ],
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        Text(fund.code,
                            style: TextStyle(
                                fontSize: 11, color: AppTheme.textMutedOf(context))),
                        if (fund.type.isNotEmpty) ...[
                          const SizedBox(width: 4),
                          _buildTypeTag(fund.type),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              // 净值
              Expanded(
                flex: 2,
                child: Text(
                  fund.netValue > 0 ? fund.netValue.toStringAsFixed(4) : '--',
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                    color: fund.netValue > 0
                        ? AppTheme.textPrimaryOf(context)
                        : AppTheme.textMutedOf(context),
                    fontFeatures: AppTheme.tabularFigures,
                  ),
                ),
              ),
              // 估算涨跌幅
              Expanded(
                flex: 2,
                child: Align(
                  alignment: Alignment.centerRight,
                  child: fund.hasEstimate
                      ? ChangePill(value: fund.estimateChange)
                      : Text(
                          '暂无',
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMutedOf(context),
                          ),
                        ),
                ),
              ),
              // 跳转箭头
              const SizedBox(width: 4),
              Icon(Icons.chevron_right,
                  size: 16, color: AppTheme.textMutedOf(context)),
            ],
          ),
        ),
      );
    }).toList();
  }

  // ── 基金类型标签 ──
  Widget _buildTypeTag(String type) {
    String label;
    if (type.contains('指数')) {
      label = '指数';
    } else if (type.contains('混合')) {
      label = '混合';
    } else if (type.contains('QDII') || type.contains('海外')) {
      label = 'QDII';
    } else if (type.contains('债券') || type.contains('债')) {
      label = '债券';
    } else if (type.contains('股票')) {
      label = '股票';
    } else if (type.contains('FOF')) {
      label = 'FOF';
    } else {
      label = type.length > 4 ? type.substring(0, 4) : type;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: AppTheme.borderLightOf(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 9,
              color: AppTheme.textSecondaryOf(context),
              fontWeight: FontWeight.w500)),
    );
  }
}
