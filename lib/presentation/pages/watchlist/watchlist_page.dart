import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/di/injection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../bloc/home/home_bloc.dart';
import '../../bloc/home/home_event.dart';
import '../../bloc/home/home_state.dart';
import '../../bloc/search/search_bloc.dart';
import '../../widgets/fund_card_skeleton.dart';
import '../../widgets/fund_search_sheet.dart';
import '../../widgets/state_views.dart';

/// 自选页面 - 只显示用户关注的基金列表
class WatchlistPage extends StatefulWidget {
  const WatchlistPage({super.key});

  @override
  State<WatchlistPage> createState() => _WatchlistPageState();
}

class _WatchlistPageState extends State<WatchlistPage> {
  // 表头与数据行共用的列宽，保证纵向对齐
  static const double _valueColWidth = 72;
  static const double _changeColWidth = 80;
  static const double _colGap = 12;

  @override
  void initState() {
    super.initState();
    context.read<HomeBloc>().add(HomeInit());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('自选'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add),
            tooltip: '添加基金',
            onPressed: () => _showSearchSheet(context),
          ),
          IconButton(
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
            onPressed: () => context.read<HomeBloc>().add(HomeRefresh()),
          ),
        ],
      ),
      body: BlocBuilder<HomeBloc, HomeState>(
        builder: (context, state) {
          if (state.status == HomeStatus.loading && state.watchlist.isEmpty) {
            return const FundCardSkeleton();
          }

          if (state.status == HomeStatus.error) {
            return _buildErrorState(state.errorMessage ?? '加载失败');
          }

          if (state.watchlist.isEmpty) {
            return _buildEmptyState(context);
          }

          return Column(
            children: [
              _buildWatchlistHeader(state),
              Expanded(
                child: RefreshIndicator(
                  onRefresh: () async =>
                      context.read<HomeBloc>().add(HomeRefresh()),
                  child: ListView.builder(
                    padding: const EdgeInsets.only(top: 6, bottom: 12),
                    itemCount: state.sortedWatchlist.length,
                    itemBuilder: (context, index) {
                      return _buildWatchlistItem(
                          context, state.sortedWatchlist[index]);
                    },
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildErrorState(String msg) {
    return ErrorStateView(
      message: msg,
      onRetry: () => context.read<HomeBloc>().add(HomeInit()),
    );
  }

  Widget _buildEmptyState(BuildContext context) {
    return EmptyStateView(
      icon: Icons.star_border_rounded,
      title: '暂无自选基金',
      subtitle: '点击右上角 + 添加关注的基金',
      primaryLabel: '添加基金',
      primaryIcon: Icons.add,
      onPrimary: () => _showSearchSheet(context),
    );
  }

  /// 时间感知的涨跌幅列标签
  String _changeColumnLabel(HomeState state) {
    final now = DateTime.now();
    final h = now.hour;
    final m = now.minute;
    final weekday = now.weekday;
    final isWeekend = weekday == 6 || weekday == 7;
    if (isWeekend) return '上日涨跌';
    if (h < 9 || (h == 9 && m < 30)) return '昨日涨跌';
    return '今日涨跌';
  }

  Widget _buildWatchlistHeader(HomeState state) {
    final changeLabel = _changeColumnLabel(state);
    final muted = AppTheme.textMutedOf(context);
    final hasMeta = state.lastRefreshTime.isNotEmpty || state.isRefreshing;
    return Container(
      color: AppTheme.surfaceTableHeader(context),
      padding: const EdgeInsets.fromLTRB(24, 7, 24, 7),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          // 更新时间并入表头右上角，避免单独占一整行
          if (hasMeta) ...[
            Row(
              children: [
                const Spacer(),
                if (state.lastRefreshTime.isNotEmpty)
                  Text(
                    '更新于 ${state.lastRefreshTime}',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                if (state.isRefreshing) ...[
                  const SizedBox(width: 6),
                  SizedBox(
                    width: 11,
                    height: 11,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.6,
                      color: muted,
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 5),
          ],
          Row(
            children: [
              Expanded(
                child: _buildSortHeader(
                    '基金名称', WatchlistSortField.name, state,
                    alignEnd: false),
              ),
              _buildSortHeader(
                  '估算净值', WatchlistSortField.estimateValue, state,
                  width: _valueColWidth),
              const SizedBox(width: _colGap),
              _buildSortHeader(
                  changeLabel, WatchlistSortField.estimateChange, state,
                  width: _changeColWidth),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSortHeader(
    String label,
    WatchlistSortField field,
    HomeState state, {
    double? width,
    bool alignEnd = true,
  }) {
    final isActive = state.sortField == field;
    final brand = AppTheme.brandOf(context);
    final row = Row(
      mainAxisAlignment:
          alignEnd ? MainAxisAlignment.end : MainAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12,
              color: isActive ? brand : AppTheme.textMutedOf(context),
              fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
            ),
          ),
        ),
        if (isActive)
          Icon(
            state.sortAsc ? Icons.arrow_drop_up : Icons.arrow_drop_down,
            size: 15,
            color: brand,
          ),
      ],
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => context.read<HomeBloc>().add(HomeChangeWatchlistSort(field)),
      child: width != null ? SizedBox(width: width, child: row) : row,
    );
  }

  Widget _buildWatchlistItem(BuildContext context, WatchlistItem item) {
    final change = double.tryParse(item.estimateChange ?? '');
    final navValue = double.tryParse(item.estimateValue ?? '');
    // <=0 / null 一律回退为 '--'（盘前估值未生成时不再显示 0.0000）
    final displayValue = AppTheme.formatNetValue(navValue);
    final hasValue = displayValue != '--';
    final muted = AppTheme.textMutedOf(context);

    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(
          color: AppTheme.borderLightOf(context),
          width: 0.5,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => context.push('/detail/${item.code}'),
          onLongPress: () => _showItemOptions(context, item),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: Row(
              children: [
                // 名称 + 代码/估值时间
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        item.name.isEmpty ? item.code : item.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textPrimaryOf(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _codeSubtitle(item),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, color: muted),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: _colGap),
                // 估算净值
                SizedBox(
                  width: _valueColWidth,
                  child: Text(
                    displayValue,
                    textAlign: TextAlign.right,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: hasValue
                          ? AppTheme.changeColorOf(context, change)
                          : muted,
                      fontFeatures: AppTheme.tabularFigures,
                    ),
                  ),
                ),
                const SizedBox(width: _colGap),
                // 涨跌：有估值走 pill；无估值只显示静音 '--'
                SizedBox(
                  width: _changeColWidth,
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: hasValue
                        ? ChangePill(value: change, fontSize: 11.5)
                        : Text(
                            '--',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: muted,
                              fontFeatures: AppTheme.tabularFigures,
                            ),
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  String _codeSubtitle(WatchlistItem item) {
    final t = item.estimateTime;
    if (t == null || t.isEmpty) return item.code;
    final time = AppTheme.formatTime(t);
    if (time.isEmpty || time == '--') return item.code;
    return '${item.code} · $time';
  }

  void _showItemOptions(BuildContext context, WatchlistItem item) {
    showModalBottomSheet(
      context: context,
      builder: (ctx) => Container(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              item.name.isEmpty ? item.code : item.name,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 16),
            ListTile(
              leading: const Icon(Icons.show_chart),
              title: const Text('查看详情'),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/detail/${item.code}');
              },
            ),
            ListTile(
              leading: const Icon(Icons.add_circle_outline),
              title: const Text('添加到持仓'),
              onTap: () {
                Navigator.pop(ctx);
                // 路由仅注册 /trades（复数）；/trade 会 404
                context.push('/trades?code=${item.code}');
              },
            ),

            ListTile(
              leading: const Icon(Icons.delete_outline, color: Colors.red),
              title: const Text('删除自选', style: TextStyle(color: Colors.red)),
              onTap: () {
                context.read<HomeBloc>().add(HomeRemoveWatchlist(item.code));
                Navigator.pop(ctx);
              },
            ),
          ],
        ),
      ),
    );
  }

  void _showSearchSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => BlocProvider(
        create: (_) => getIt<SearchBloc>(),
        child: const FundSearchSheet(),
      ),
    );
  }
}
