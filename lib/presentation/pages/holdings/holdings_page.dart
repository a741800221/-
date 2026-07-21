import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../bloc/holdings/holdings_bloc.dart';
import '../../bloc/holdings/holdings_event.dart';
import '../../bloc/holdings/holdings_state.dart';

class HoldingsPage extends StatefulWidget {
  const HoldingsPage({super.key});

  @override
  State<HoldingsPage> createState() => _HoldingsPageState();
}

class _HoldingsPageState extends State<HoldingsPage>
    with WidgetsBindingObserver {
  final ScrollController _headerScrollCtrl = ScrollController();
  final List<ScrollController> _rowScrollCtrls = [];
  bool _syncing = false;

  late final HoldingsBloc _bloc;
  bool _hideMoney = false;

  /// 列表密度：0 紧凑 / 1 标准 / 2 舒适
  int _density = 1;
  double get _rowVPad => const [8.0, 12.0, 16.0][_density];
  double get _rowVMargin => const [3.0, 5.0, 7.0][_density];
  double get _nameFont => const [13.0, 14.0, 15.0][_density];
  IconData get _densityIcon => const [
        Icons.density_small,
        Icons.density_medium,
        Icons.density_large,
      ][_density];
  String get _densityLabel => const ['紧凑', '标准', '舒适'][_density];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _bloc = context.read<HoldingsBloc>();
    if (_bloc.state.status == HoldingsStatus.initial) {
      _bloc.add(HoldingsLoad());
    } else if (_bloc.state.status == HoldingsStatus.loaded) {
      _bloc.add(HoldingsSilentRefresh());
    }
    _bloc.startAutoRefresh();
    _headerScrollCtrl.addListener(_syncToRows);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _bloc.add(HoldingsSilentRefresh());
      _bloc.startAutoRefresh();
    } else if (state == AppLifecycleState.paused) {
      _bloc.stopAutoRefresh();
    }
  }

  void _syncToRows() {
    if (_syncing) return;
    _syncing = true;
    final offset = _headerScrollCtrl.offset;
    for (final ctrl in _rowScrollCtrls) {
      if (ctrl.hasClients && ctrl.offset != offset) {
        ctrl.jumpTo(offset);
      }
    }
    _syncing = false;
  }

  void _ensureRowControllers(int count) {
    while (_rowScrollCtrls.length < count) {
      final ctrl = ScrollController();
      ctrl.addListener(() => _syncFromRow(ctrl));
      _rowScrollCtrls.add(ctrl);
    }
    while (_rowScrollCtrls.length > count) {
      _rowScrollCtrls.removeLast().dispose();
    }
  }

  void _syncFromRow(ScrollController source) {
    if (_syncing || !source.hasClients) return;
    _syncing = true;
    final offset = source.offset;
    if (_headerScrollCtrl.hasClients && _headerScrollCtrl.offset != offset) {
      _headerScrollCtrl.jumpTo(offset);
    }
    for (final ctrl in _rowScrollCtrls) {
      if (ctrl != source && ctrl.hasClients && ctrl.offset != offset) {
        ctrl.jumpTo(offset);
      }
    }
    _syncing = false;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _bloc.stopAutoRefresh();
    _headerScrollCtrl.removeListener(_syncToRows);
    _headerScrollCtrl.dispose();
    for (final ctrl in _rowScrollCtrls) {
      ctrl.dispose();
    }
    super.dispose();
  }

  // 设计标注：名列 128 / 数据列 80 / 水平边距 12
  static const double _nameW = 128.0;
  /// 数值列宽：容纳「昨估/昨净」+ 可选排序箭头 + 百分比
  static const double _colW = 76.0;
  static const double _padH = 12.0;

  @override
  Widget build(BuildContext context) {
    final brand = AppTheme.brandOf(context);
    final elevated = AppTheme.surfaceElevated(context);
    final page = AppTheme.surfacePage(context);
    final textPrimary = AppTheme.textPrimaryOf(context);

    return Scaffold(
      backgroundColor: page,
      appBar: AppBar(
        backgroundColor: elevated,
        elevation: 0,
        centerTitle: true,
        title: Text(
          '我的持仓',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: textPrimary,
          ),
        ),
        actions: [
          IconButton(
            icon: Icon(
              _hideMoney ? Icons.visibility_off_outlined : Icons.visibility_outlined,
              color: brand,
            ),
            tooltip: _hideMoney ? '显示金额' : '隐藏金额',
            onPressed: () => setState(() => _hideMoney = !_hideMoney),
          ),
          // 识图导入是差异化能力：淡 brand 底强调，与其余同权图标区分
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Material(
              color: brand.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
                onTap: () => context.push('/import'),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.document_scanner_outlined,
                          size: 18, color: brand),
                      const SizedBox(width: 4),
                      Text(
                        '识图',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: brand,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.add_circle_outline, color: brand),
            tooltip: '添加持仓',
            onPressed: () => context.push('/search'),
          ),
          IconButton(
            icon: Icon(Icons.settings_outlined, color: AppTheme.textSecondaryOf(context)),
            tooltip: '设置',
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: BlocBuilder<HoldingsBloc, HoldingsState>(
        builder: (context, state) {
          if (state.status == HoldingsStatus.loading) {
            return _buildSkeleton();
          }
          if (state.status == HoldingsStatus.error) {
            return _buildError(state.errorMessage ?? '加载失败');
          }
          _ensureRowControllers(state.holdings.length);
          return Column(
            children: [
              _buildSummaryBar(state),
              if (state.holdings.isNotEmpty) ...[
                _buildTableHeader(state),
                Expanded(child: _buildTableBody(state)),
              ] else
                Expanded(child: _buildEmpty()),
              _buildBottomLinks(state),
            ],
          );
        },
      ),
    );
  }

  // ── 顶部汇总 ───────────────────────────────────────────────
  Widget _buildSummaryBar(HoldingsState state) {
    final s = state.summary;
    final firstHolding =
        state.holdings.isNotEmpty ? state.holdings.first : null;
    final changeUpdateTime = firstHolding?.changeUpdateTime ?? '';
    final estLabel = _estimateFullLabel(state);
    final navLabel = _navFullLabel(state);
    final timeContext = '估算=$estLabel · 净值=$navLabel';
    final refreshHint = _formatRefreshTime(state.lastRefreshTime);

    final elevated = AppTheme.surfaceElevated(context);
    final muted = AppTheme.textMutedOf(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final border = AppTheme.borderLightOf(context);
    final brand = AppTheme.brandOf(context);
    final isDark = AppTheme.isDark(context);

    final holdRate = s.totalProfitRate;
    final todayRate = s.totalValue > 0 ? (s.todayProfit / s.totalValue) * 100 : 0.0;

    final totalText = _hideMoney ? '****' : AppTheme.formatMoney(s.totalValue);
    final todayMoney =
        _hideMoney ? '****' : AppTheme.formatSignedMoney(s.todayProfit);
    final holdMoney =
        _hideMoney ? '****' : AppTheme.formatSignedMoney(s.totalProfit);

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: elevated,
        border: Border(bottom: BorderSide(color: border, width: 0.5)),
        gradient: isDark
            ? null
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  brand.withValues(alpha: 0.06),
                  elevated,
                ],
              ),
      ),
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('总资产', style: TextStyle(fontSize: 12, color: muted, height: 1.2)),
          const SizedBox(height: 6),
          Text(
            totalText,
            style: TextStyle(
              fontSize: 30,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.6,
              height: 1.1,
              color: primaryText,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _sumMetricCard(
                  label: '今日收益',
                  money: todayMoney,
                  rate: _hideMoney ? null : todayRate,
                  value: s.todayProfit,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _sumMetricCard(
                  label: '持有收益',
                  money: holdMoney,
                  rate: _hideMoney ? null : holdRate,
                  value: s.totalProfit,
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(
              [
                timeContext,
                if (changeUpdateTime.isNotEmpty) changeUpdateTime,
                if (refreshHint != null) refreshHint,
              ].join(' · '),
              style: TextStyle(fontSize: 11, color: muted, height: 1.3),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sumMetricCard({
    required String label,
    required String money,
    required double? rate,
    required double value,
  }) {
    final muted = AppTheme.textMutedOf(context);
    final color = AppTheme.changeColorOf(context, value);
    final bg = AppTheme.changeBgColorOf(context, value);
    final border = AppTheme.borderLightOf(context);

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(color: border.withValues(alpha: 0.8), width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 11, color: muted)),
          const SizedBox(height: 4),
          Text(
            money,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w700,
              color: color,
              fontFeatures: AppTheme.tabularFigures,
            ),
          ),
          if (rate != null) ...[
            const SizedBox(height: 6),
            _changePill(rate),
          ],
        ],
      ),
    );
  }

  Widget _changePill(double value) {
    final fg = AppTheme.changeColorOf(context, value);
    final bg = AppTheme.changeBgColorOf(context, value);
    final arrow = value > 0 ? '▲' : value < 0 ? '▼' : '–';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Text(
        '$arrow ${AppTheme.formatPercent(value)}',
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: AppTheme.tabularFigures,
          height: 1.2,
        ),
      ),
    );
  }

  String? _formatRefreshTime(DateTime? time) {
    if (time == null) return null;
    final now = DateTime.now();
    final diff = now.difference(time);
    if (diff.inSeconds < 10) return '刚刚更新';
    if (diff.inMinutes < 1) return '${diff.inSeconds}秒前更新';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前更新';
    return '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}更新';
  }

  /// 表头用短文案（窄屏横滑首屏也能读全）；汇总条仍用完整「昨日估算」等
  String _estimateColumnLabel(HoldingsState state) {
    final now = DateTime.now();
    final h = now.hour;
    final m = now.minute;
    final weekday = now.weekday;
    final isWeekend = weekday == 6 || weekday == 7;
    if (isWeekend) return '上日估';
    if (h < 9 || (h == 9 && m < 30)) return '昨估';
    return '今估';
  }

  String _navColumnLabel(HoldingsState state) {
    if (state.holdings.isNotEmpty && state.holdings.first.navUpdated) {
      return '今净';
    }
    return '昨净';
  }

  String _estimateFullLabel(HoldingsState state) {
    final now = DateTime.now();
    final h = now.hour;
    final m = now.minute;
    final weekday = now.weekday;
    final isWeekend = weekday == 6 || weekday == 7;
    if (isWeekend) return '上日估算';
    if (h < 9 || (h == 9 && m < 30)) return '昨日估算';
    return '今日估算';
  }

  String _navFullLabel(HoldingsState state) {
    if (state.holdings.isNotEmpty && state.holdings.first.navUpdated) {
      return '今日净值';
    }
    return '昨日净值';
  }

  Widget _buildTableHeader(HoldingsState state) {
    final estLabel = _estimateColumnLabel(state);
    final navLabel = _navColumnLabel(state);
    return Container(
      color: AppTheme.surfaceTableHeader(context),
      padding: const EdgeInsets.symmetric(horizontal: _padH, vertical: 10),
      child: Row(
        children: [
          _sortHeader('基金名称', _nameW, HoldingsSortField.name, state,
              alignEnd: false),
          Expanded(
            child: SingleChildScrollView(
              controller: _headerScrollCtrl,
              scrollDirection: Axis.horizontal,
              physics: const ClampingScrollPhysics(),
              child: Row(
                children: [
                  _sortHeader(
                      '持仓市值', _colW, HoldingsSortField.marketValue, state),
                  _sortHeader(
                      estLabel, _colW, HoldingsSortField.estimateChange, state),
                  _sortHeader(
                      navLabel, _colW, HoldingsSortField.netValueChange, state),
                  _sortHeader(
                      '今日收益', _colW, HoldingsSortField.todayProfit, state),
                  _sortHeader(
                      '持有收益', _colW, HoldingsSortField.totalProfit, state),
                ],
              ),
            ),
          ),
          // 密度切换：紧凑/标准/舒适，就近放列表视图控件
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _density = (_density + 1) % 3),
            child: Tooltip(
              message: '密度：$_densityLabel',
              child: Padding(
                padding: const EdgeInsets.only(left: 6),
                child: Icon(
                  _densityIcon,
                  size: 18,
                  color: AppTheme.textMutedOf(context),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sortHeader(
    String label,
    double width,
    HoldingsSortField field,
    HoldingsState state, {
    bool alignEnd = true,
  }) {
    final isActive = state.sortField == field;
    final brand = AppTheme.brandOf(context);
    final muted = AppTheme.textMutedOf(context);
    final style = TextStyle(
      fontSize: 11,
      height: 1.1,
      color: isActive ? brand : muted,
      fontWeight: isActive ? FontWeight.w600 : FontWeight.normal,
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _bloc.add(HoldingsChangeSort(field)),
      child: SizedBox(
        width: width,
        height: 28,
        child: alignEnd
            ? Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (isActive)
                    Icon(
                      state.sortAsc
                          ? Icons.arrow_drop_up
                          : Icons.arrow_drop_down,
                      size: 14,
                      color: brand,
                    ),
                  Text(label, style: style, maxLines: 1, softWrap: false),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: Text(
                      label,
                      style: style,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (isActive)
                    Icon(
                      state.sortAsc
                          ? Icons.arrow_drop_up
                          : Icons.arrow_drop_down,
                      size: 14,
                      color: brand,
                    ),
                ],
              ),
      ),
    );
  }

  Widget _buildTableBody(HoldingsState state) {
    return RefreshIndicator(
      color: AppTheme.brandOf(context),
      displacement: 40,
      onRefresh: () async {
        _bloc.add(HoldingsRefresh());
        await _bloc.stream.firstWhere(
          (s) => !s.isRefreshing,
          orElse: () => state,
        );
      },
      child: ListView.builder(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.only(top: 4, bottom: 4),
        itemCount: state.sortedHoldings.length,
        itemBuilder: (ctx, i) => _buildRow(state.sortedHoldings[i], i),
      ),
    );
  }

  Widget _buildRow(HoldingWithProfit h, int idx) {
    final dayPct = double.tryParse(h.todayChange) ?? 0;
    final profitVal = double.tryParse(h.profitRate) ?? 0;
    final estChange = h.estimateChange ?? 0;
    final hasEst =
        h.estimateTime?.isNotEmpty == true || estChange.abs() > 0.001;

    final card = AppTheme.surfaceCard(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final muted = AppTheme.textMutedOf(context);
    final brightness = Theme.of(context).brightness;

    return GestureDetector(
      onTap: () => context.push('/detail/${h.code}'),
      onLongPress: () => _showActionMenu(h),
      child: Container(
        margin: EdgeInsets.symmetric(horizontal: _padH, vertical: _rowVMargin),
        padding: EdgeInsets.symmetric(vertical: _rowVPad, horizontal: 6),
        decoration: BoxDecoration(
          color: card,
          borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          boxShadow: AppTheme.cardShadow(brightness),
        ),
        child: Row(
          children: [
            SizedBox(
              width: _nameW,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    h.name.isEmpty ? h.code : h.name,
                    style: TextStyle(
                      fontSize: _nameFont,
                      fontWeight: FontWeight.w600,
                      height: 1.2,
                      color: primaryText,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                  const SizedBox(height: 3),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        h.code,
                        style: TextStyle(
                          fontSize: 11,
                          color: muted,
                          fontFeatures: AppTheme.tabularFigures,
                        ),
                      ),
                      if (hasEst) ...[
                        const SizedBox(width: 6),
                        _miniEstChip(estChange),
                      ],
                      if (h.hasError) ...[
                        const SizedBox(width: 4),
                        _statusChip('失败', isWarning: true),
                      ],
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                controller: _rowScrollCtrls[idx],
                scrollDirection: Axis.horizontal,
                physics: const ClampingScrollPhysics(),
                child: Row(
                  children: [
                    _dCell(
                      _hideMoney
                          ? '****'
                          : (h.marketValue > 0
                              ? h.marketValue.toStringAsFixed(2)
                              : '--'),
                      primaryText,
                      _colW,
                    ),
                    _pctCell(
                      hasEst ? estChange : null,
                      _colW,
                    ),
                    _pctCell(dayPct, _colW),
                    _dCell(
                      _hideMoney
                          ? '****'
                          : AppTheme.formatSignedMoney(h.todayProfit),
                      AppTheme.changeColorOf(context, h.todayProfit),
                      _colW,
                    ),
                    _dCell(
                      _hideMoney
                          ? '****'
                          : AppTheme.formatSignedMoney(h.profit),
                      AppTheme.changeColorOf(context, profitVal),
                      _colW,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statusChip(String label, {bool isWarning = false}) {
    final bg =
        isWarning ? AppTheme.statusWarningSoft : AppTheme.statusSuccessSoft;
    final fg =
        isWarning ? AppTheme.statusWarning : AppTheme.statusSuccess;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          color: fg,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }

  Widget _miniEstChip(double estChange) {
    final fg = AppTheme.changeColorOf(context, estChange);
    final bg = AppTheme.changeBgColorOf(context, estChange);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Text(
        '估${AppTheme.formatPercent(estChange)}',
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: AppTheme.tabularFigures,
        ),
      ),
    );
  }

  Widget _pctCell(double? value, double w) {
    final muted = AppTheme.textMutedOf(context);
    if (value == null) {
      return SizedBox(
        width: w,
        child: Text(
          '--',
          textAlign: TextAlign.right,
          style: TextStyle(fontSize: 12, color: muted),
        ),
      );
    }
    return SizedBox(
      width: w,
      child: Align(
        alignment: Alignment.centerRight,
        child: _changePill(value),
      ),
    );
  }

  Widget _dCell(String t, Color c, double w) {
    return SizedBox(
      width: w,
      child: Text(
        t,
        textAlign: TextAlign.right,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: c,
          fontFeatures: AppTheme.tabularFigures,
        ),
        overflow: TextOverflow.ellipsis,
      ),
    );
  }

  Widget _buildError(String msg) {
    final muted = AppTheme.textMutedOf(context);
    final disabled = AppTheme.textDisabledOf(context);
    final brand = AppTheme.brandOf(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off, size: 48, color: disabled),
          const SizedBox(height: 12),
          Text('加载失败', style: TextStyle(fontSize: 14, color: muted)),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text(
              msg,
              style: TextStyle(fontSize: 11, color: disabled),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: () => _bloc.add(HoldingsLoad()),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: brand,
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              ),
              child: const Text(
                '重试',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.textInverse,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    final muted = AppTheme.textMutedOf(context);
    final disabled = AppTheme.textDisabledOf(context);
    final brand = AppTheme.brandOf(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.account_balance_wallet_outlined,
              size: 48, color: disabled),
          const SizedBox(height: 12),
          Text('暂无持仓', style: TextStyle(fontSize: 14, color: muted)),
          const SizedBox(height: 16),
          GestureDetector(
            onTap: () => context.push('/search'),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
              decoration: BoxDecoration(
                color: brand,
                borderRadius: BorderRadius.circular(AppTheme.radiusPill),
              ),
              child: const Text(
                '添加持仓',
                style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.textInverse,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          GestureDetector(
            onTap: () => context.push('/import'),
            child: Text(
              '截图导入',
              style: TextStyle(
                fontSize: 13,
                color: brand,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSkeleton() {
    final elevated = AppTheme.surfaceElevated(context);
    final border = AppTheme.borderOf(context);
    final sk = AppTheme.borderLightOf(context);

    Widget skBox(double w, double h) => Container(
          width: w,
          height: h,
          decoration: BoxDecoration(
            color: sk,
            borderRadius: BorderRadius.circular(3),
          ),
        );

    return Column(
      children: [
        Container(
          width: double.infinity,
          color: elevated,
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              skBox(48, 12),
              const SizedBox(height: 8),
              skBox(140, 24),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: skBox(80, 28)),
                  Expanded(child: skBox(80, 28)),
                ],
              ),
            ],
          ),
        ),
        Container(
          color: AppTheme.surfaceTableHeader(context),
          padding:
              const EdgeInsets.symmetric(horizontal: _padH, vertical: 10),
          child: Row(
            children: [
              SizedBox(width: _nameW, child: skBox(56, 12)),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const NeverScrollableScrollPhysics(),
                  child: Row(
                    children: List.generate(
                      5,
                      (_) => Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: SizedBox(width: _colW - 8, child: skBox(52, 12)),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.only(top: 4, bottom: 4),
            itemCount: 4,
            itemBuilder: (_, __) => Container(
              margin:
                  const EdgeInsets.symmetric(horizontal: _padH, vertical: 4),
              padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
              decoration: BoxDecoration(
                color: elevated,
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                border: Border.all(color: border, width: 0.5),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: _nameW,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        skBox(90, 13),
                        const SizedBox(height: 6),
                        skBox(44, 11),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: List.generate(
                        3,
                        (_) => Padding(
                          padding: const EdgeInsets.only(left: 12),
                          child: skBox(48, 12),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ── 底部：刷新状态 + 真实入口 ───────────────────────────────
  Widget _buildBottomLinks(HoldingsState state) {
    final isInTrading = HoldingsBloc.isInTradingTime();
    final page = AppTheme.surfacePage(context);
    final muted = AppTheme.textMutedOf(context);
    const success = AppTheme.statusSuccess;
    final disabled = AppTheme.textDisabledOf(context);

    Widget link({
      required Widget leading,
      required String label,
      required VoidCallback? onTap,
      Color? color,
    }) {
      return GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              leading,
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(fontSize: 12, color: color ?? muted),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      color: page,
      padding: EdgeInsets.only(
        top: 12,
        bottom: 16 + MediaQuery.of(context).padding.bottom,
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          link(
            onTap:
                state.isRefreshing ? null : () => _bloc.add(HoldingsRefresh()),
            leading: state.isRefreshing
                ? SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 1.5,
                      color: muted,
                    ),
                  )
                : isInTrading
                    ? Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: success,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: success.withValues(alpha: 0.5),
                              blurRadius: 4,
                              spreadRadius: 1,
                            ),
                          ],
                        ),
                      )
                    : Icon(Icons.access_time, size: 12, color: disabled),
            label: state.isRefreshing
                ? '刷新中'
                : (isInTrading ? '自动刷新中' : '刷新数据'),
            color: isInTrading && !state.isRefreshing ? success : muted,
          ),
          const SizedBox(width: 8),
          link(
            onTap: () => context.push('/analysis'),
            leading: Icon(Icons.pie_chart_outline, size: 14, color: muted),
            label: '收益分析',
          ),
          const SizedBox(width: 8),
          link(
            onTap: () => context.push('/trades'),
            leading: Icon(Icons.receipt_long_outlined, size: 14, color: muted),
            label: '交易记录',
          ),
        ],
      ),
    );
  }

  void _showActionMenu(HoldingWithProfit h) {
    final elevated = AppTheme.surfaceElevated(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final muted = AppTheme.textMutedOf(context);
    final brand = AppTheme.brandOf(context);
    final border = AppTheme.borderOf(context);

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
            Container(
              margin: const EdgeInsets.only(top: 12),
              width: 36,
              height: 4,
              decoration: BoxDecoration(
                color: border,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 16),
            Text(
              h.name.isEmpty ? h.code : h.name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: primaryText,
              ),
            ),
            Text(h.code, style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 16),
            Divider(height: 1, color: border),
            ListTile(
              leading: Icon(Icons.edit_outlined, color: brand),
              title: const Text('修改持仓'),
              onTap: () {
                Navigator.pop(ctx);
                context.push('/search');
              },
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline,
                  color: AppTheme.statusError),
              title: const Text(
                '删除持仓',
                style: TextStyle(color: AppTheme.statusError),
              ),
              onTap: () {
                Navigator.pop(ctx);
                _confirmDelete(h);
              },
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }

  void _confirmDelete(HoldingWithProfit h) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认删除'),
        content: Text('删除 ${h.name.isEmpty ? h.code : h.name} 的持仓？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: () {
              Navigator.pop(ctx);
              _bloc.add(HoldingsDelete(h.code));
            },
            child: const Text(
              '删除',
              style: TextStyle(color: AppTheme.statusError),
            ),
          ),
        ],
      ),
    );
  }
}
