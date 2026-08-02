import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import '../../../core/utils/trading_calendar.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../../domain/repositories/fund_repository.dart';
import 'holdings_event.dart';
import 'holdings_state.dart';

class HoldingsBloc extends Bloc<HoldingsEvent, HoldingsState> {
  final FundRepository _repository;
  Timer? _autoRefreshTimer;

  HoldingsBloc(this._repository) : super(HoldingsState()) {
    on<HoldingsLoad>(_onLoad);
    on<HoldingsRefresh>(_onRefresh);
    on<HoldingsSilentRefresh>(_onSilentRefresh);
    on<HoldingsAdd>(_onAdd);
    on<HoldingsUpdate>(_onUpdate);
    on<HoldingsDelete>(_onDelete);
    on<HoldingsBatchImport>(_onBatchImport);
    on<HoldingsAutoRefreshTick>(_onAutoRefreshTick);
    on<HoldingsChangeSort>(_onChangeSort);
  }

  /// 启动交易时间自动刷新（每 60 秒）
  void startAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(
      const Duration(seconds: 60),
      (_) => add(HoldingsAutoRefreshTick()),
    );
    debugPrint('[Holdings] 自动刷新已启动（60s）');
  }

  /// 停止自动刷新
  void stopAutoRefresh() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = null;
  }

  /// 当前是否在交易时间（9:30-15:00 连续，含午休）
  /// 午休期间估值仍有参考价值，应触发刷新并显示"当日估算涨跌"
  static bool isInTradingTime() => TradingCalendar.isMarketOpen();

  @override
  Future<void> close() {
    _autoRefreshTimer?.cancel();
    return super.close();
  }

  Future<void> _onLoad(HoldingsLoad event, Emitter<HoldingsState> emit) async {
    emit(state.copyWith(status: HoldingsStatus.loading));
    try {
      final records = await _repository.getHoldings();
      final enriched = await _enrichAll(records);
      final summary = _calcSummary(enriched);
      emit(state.copyWith(
        status: HoldingsStatus.loaded,
        holdings: enriched,
        summary: summary,
        lastRefreshTime: DateTime.now(),
      ));
    } catch (e) {
      emit(state.copyWith(
          status: HoldingsStatus.error, errorMessage: e.toString()));
    }
  }

  Future<void> _onRefresh(
      HoldingsRefresh event, Emitter<HoldingsState> emit) async {
    emit(state.copyWith(isRefreshing: true));
    try {
      final records = await _repository.getHoldings();
      final enriched = await _enrichAll(records);
      final summary = _calcSummary(enriched);
      emit(state.copyWith(
        status: HoldingsStatus.loaded,
        holdings: enriched,
        summary: summary,
        isRefreshing: false,
        lastRefreshTime: DateTime.now(),
      ));
    } catch (e) {
      debugPrint('[Holdings] 刷新失败: $e');
      emit(state.copyWith(isRefreshing: false));
    }
  }

  /// 静默刷新：不设 isRefreshing，只有数据真的变了才 emit
  Future<void> _onSilentRefresh(
      HoldingsSilentRefresh event, Emitter<HoldingsState> emit) async {
    try {
      final records = await _repository.getHoldings();
      final enriched = await _enrichAll(records);
      // Diff：比较关键字段，无变化不 emit（避免 UI 闪烁）
      if (_holdingsChanged(state.holdings, enriched)) {
        final summary = _calcSummary(enriched);
        emit(state.copyWith(
          holdings: enriched,
          summary: summary,
          lastRefreshTime: DateTime.now(),
        ));
        debugPrint('[Holdings] 静默刷新：数据有更新');
      } else {
        debugPrint('[Holdings] 静默刷新：数据无变化');
      }
    } catch (e) {
      debugPrint('[Holdings] 静默刷新失败: $e');
      // 静默刷新失败不影响 UI
    }
  }

  /// 自动刷新 tick：仅在交易时间触发静默刷新
  Future<void> _onAutoRefreshTick(
      HoldingsAutoRefreshTick event, Emitter<HoldingsState> emit) async {
    if (!isInTradingTime()) return;
    if (state.status != HoldingsStatus.loaded) return;
    await _onSilentRefresh(HoldingsSilentRefresh(), emit);
  }

  /// 切换排序：同字段切换升降序，不同字段默认升序
  void _onChangeSort(HoldingsChangeSort event, Emitter<HoldingsState> emit) {
    final newAsc = event.field == state.sortField ? !state.sortAsc : true;
    emit(state.copyWith(sortField: event.field, sortAsc: newAsc));
  }

  /// 比较持仓数据是否有实质变化（忽略浮点精度差异）
  bool _holdingsChanged(
      List<HoldingWithProfit> old, List<HoldingWithProfit> cur) {
    if (old.length != cur.length) return true;
    for (var i = 0; i < old.length; i++) {
      final a = old[i];
      final b = cur[i];
      if (a.code != b.code ||
          a.marketValue != b.marketValue ||
          a.todayProfit != b.todayProfit ||
          a.todayChange != b.todayChange ||
          a.nav != b.nav ||
          a.navUpdated != b.navUpdated ||
          a.hasError != b.hasError ||
          a.changeLabel != b.changeLabel ||
          a.estimateChange != b.estimateChange ||
          a.estimateTime != b.estimateTime) {
        return true;
      }
    }
    return false;
  }

  Future<void> _onAdd(HoldingsAdd event, Emitter<HoldingsState> emit) async {
    await _repository.addOrUpdateHolding(event.holding);
    final records = await _repository.getHoldings();
    final enriched = await _enrichAll(records);
    emit(state.copyWith(holdings: enriched, summary: _calcSummary(enriched)));
  }

  Future<void> _onUpdate(
      HoldingsUpdate event, Emitter<HoldingsState> emit) async {
    await _repository.addOrUpdateHolding(event.holding);
    final records = await _repository.getHoldings();
    final enriched = await _enrichAll(records);
    emit(state.copyWith(holdings: enriched, summary: _calcSummary(enriched)));
  }

  Future<void> _onDelete(
      HoldingsDelete event, Emitter<HoldingsState> emit) async {
    await _repository.removeHolding(event.code);
    final records = await _repository.getHoldings();
    final enriched = await _enrichAll(records);
    emit(state.copyWith(holdings: enriched, summary: _calcSummary(enriched)));
  }

  Future<void> _onBatchImport(
      HoldingsBatchImport event, Emitter<HoldingsState> emit) async {
    await _repository.applyHoldingsBatch(event.upserts, event.deletes);
    final records = await _repository.getHoldings();
    final enriched = await _enrichAll(records);
    emit(state.copyWith(
      holdings: enriched,
      summary: _calcSummary(enriched),
      lastRefreshTime: DateTime.now(),
    ));
  }

  /// 丰富所有持仓:先一次批量请求拿全部确认净值(单请求 ~10KB),
  /// 批量里没有的(货币基金/异常条目/批量接口挂了)走单基金降级链,
  /// 5 并发一批防限流。旧版逐基金拉几百 KB pingzhongdata 已废。
  Future<List<HoldingWithProfit>> _enrichAll(
      List<HoldingRecord> records) async {
    if (records.isEmpty) return [];
    Map<String, FundAccurateData> batch = {};
    try {
      batch = await _repository
          .fetchFundAccurateDataBatch(records.map((r) => r.code).toList());
    } catch (e) {
      debugPrint('[Holdings] 批量净值失败,全部走单基金降级: $e');
    }
    final results = <HoldingWithProfit>[];
    for (var i = 0; i < records.length; i += 5) {
      final chunk =
          records.skip(i).take(5).map((h) => _enrichOne(h, batch[h.code]));
      results.addAll(await Future.wait(chunk));
    }
    return results;
  }

  Future<HoldingWithProfit> _enrichOne(
      HoldingRecord h, FundAccurateData? prefetched) async {
    double currentNav = h.buyNetValue;
    double currentValue = h.amount;
    double dayChangePct = 0;
    double estChange = 0; // 今日预估涨跌幅
    String dataSource = 'nav';
    String navDate = '';
    String estimateTime = '';
    bool hasError = false;
    // effectiveShares 只算一次，下方 todayProfit 复用
    double effectiveShares = h.shares;

    try {
      final data =
          prefetched ?? await _repository.fetchFundAccurateData(h.code);
      if (data.nav > 0) {
        currentNav = data.nav;
      }
      effectiveShares = h.shares > 0
          ? h.shares
          : (currentNav > 0 ? h.amount / currentNav : h.amount);
      currentValue = effectiveShares * currentNav;
      dayChangePct = data.dayChange;
      estChange = data.estimateChange;
      dataSource = data.dataSource;
      navDate = data.navDate;
      estimateTime = data.estimateTime;
      // 降级数据源(pz-only/danjuan)不算错误，只是精度降低
      // hasError 仅在 catch 中设置
    } catch (e) {
      hasError = true;
      debugPrint('[Holdings] 获取净值失败 ${h.code}(${h.name}): $e');
    }

    final now = DateTime.now();
    final today = _formatDate(now);
    final isTradingDay = TradingCalendar.isTradingDay(now);
    final isTradingTime = isTradingDay && TradingCalendar.isMarketOpen(now);
    final hour = now.hour;
    final minute = now.minute;
    final navUpdated = navDate == today;

    // 今日收益:净值已出用真实当日涨幅;交易日开盘后(净值未出)用盘中估算
    // ——旧逻辑全天用 dayChange(上一确认日涨幅),盘中「今日收益」显示的
    // 其实是昨天的钱,与行标签「当日估算涨跌」自相矛盾。
    // navUpdated 但 dayChange 缺数据(晚间 GZ 先于 PZ 更新的短窗)落回估算分支,
    // 不显示 0;数据源侧保证 dayChange 与 navDate 严格配对,错配给 0。
    // 脏数据 guard 用 50%:20% 会吞真实大涨日(QDII 原油类 2020 年单日
    // ±25%、全仓 20cm 板块极端日都真实存在);现实中不存在单日 ±50% 的
    // 基金净值变动,超过即数据错误。
    double todayProfit = 0;
    if (navUpdated && dayChangePct != 0 && dayChangePct.abs() < 50) {
      final prevNav = currentNav / (1 + dayChangePct / 100);
      todayProfit = effectiveShares * (currentNav - prevNav);
    } else if (isTradingDay &&
        (isTradingTime || hour >= 15) &&
        estChange != 0 &&
        estChange.abs() < 50) {
      // currentNav 此时是昨日确认净值,估算收益 = 份额 × 昨净 × 估算涨幅
      todayProfit = effectiveShares * currentNav * estChange / 100;
    }

    final profit = currentValue - h.amount;
    final profitRate = h.amount > 0 ? profit / h.amount : 0.0;

    // 根据时间动态生成标签。估值源已全行业下线(fundgz 2025-09 退役),
    // 无估值数据时禁止把昨日涨幅标成"当日估算"——曾经整个盘中都在
    // 拿上一交易日涨幅冒充今日估算,钱数看着对但语义全错。
    final hasEstimateData = estimateTime.isNotEmpty || estChange != 0;
    String changeLabel;
    String changeUpdateTime;

    if (!isTradingDay) {
      // 非交易日：显示"上一交易日涨跌"
      changeLabel = '上一交易日涨跌';
      changeUpdateTime = navDate.isNotEmpty ? '$navDate净值' : '';
    } else if (hour < 9 || (hour == 9 && minute < 30)) {
      // 交易日开盘前：显示"昨日涨跌"
      changeLabel = '昨日涨跌';
      changeUpdateTime = navDate.isNotEmpty ? '$navDate净值' : '';
    } else if (isTradingTime) {
      // 交易时间内:有估值数据才叫"估算",没有就诚实说是上一交易日的
      if (hasEstimateData) {
        changeLabel = '当日估算涨跌';
        changeUpdateTime = estimateTime.isNotEmpty ? '$estimateTime更新' : '';
      } else {
        changeLabel = '上一交易日涨跌';
        changeUpdateTime = navDate.isNotEmpty ? '$navDate净值' : '';
      }
    } else if (hour >= 15 && hour < 20 && !navUpdated) {
      // 收盘后到晚上8点，净值未更新
      if (hasEstimateData) {
        changeLabel = '当日估算涨跌';
        changeUpdateTime =
            estimateTime.isNotEmpty ? '$estimateTime（待净值更新）' : '待净值更新';
      } else {
        changeLabel = '上一交易日涨跌';
        changeUpdateTime = navDate.isNotEmpty ? '$navDate净值 · 待更新' : '待净值更新';
      }
    } else if (navUpdated) {
      // 净值已更新：显示"当日涨跌"
      changeLabel = '当日涨跌';
      changeUpdateTime = '$navDate净值';
    } else {
      // 其他情况：显示"上一交易日涨跌"
      changeLabel = '上一交易日涨跌';
      changeUpdateTime = navDate.isNotEmpty ? '$navDate净值' : '';
    }

    return HoldingWithProfit(
      code: h.code,
      name: h.name,
      fundType: h.fundType,
      shareClass: h.shareClass,
      amount: h.amount,
      buyNetValue: h.buyNetValue,
      shares: h.shares,
      buyDate: h.buyDate,
      holdingDays: h.holdingDays,
      createdAt: h.createdAt,
      buyFeeRate: h.buyFeeRate,
      buyFeeDeducted: h.buyFeeDeducted,
      buyFeeAmount: h.buyFeeAmount,
      sellFeeRate: h.sellFeeRate,
      serviceFeeRate: h.serviceFeeRate,
      serviceFeeDeducted: h.serviceFeeDeducted,
      lastFeeDate: h.lastFeeDate,
      nav: currentNav,
      navDate: navDate,
      navChange: dayChangePct,
      estimate: currentValue,
      estimateTime: estimateTime,
      estimateChange: estChange,
      marketValue: currentValue,
      todayChange: dayChangePct.toStringAsFixed(2),
      todayProfit: todayProfit,
      profit: profit,
      profitRate: profitRate.toStringAsFixed(2),
      valueSource: dataSource,
      sectors: null,
      changeLabel: changeLabel,
      changeUpdateTime: changeUpdateTime,
      navUpdated: navUpdated,
      hasError: hasError,
    );
  }

  /// 格式化日期为 yyyy-MM-dd
  String _formatDate(DateTime date) {
    return '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
  }

  HoldingSummary _calcSummary(List<HoldingWithProfit> holdings) {
    if (holdings.isEmpty) {
      return HoldingSummary(
        totalValue: 0,
        totalCost: 0,
        totalProfit: 0,
        totalProfitRate: 0,
        todayProfit: 0,
      );
    }
    double totalCost = 0, totalValue = 0, todayProfit = 0;
    for (final h in holdings) {
      totalCost += h.amount;
      totalValue += h.marketValue;
      todayProfit += h.todayProfit;
    }
    final totalProfit = totalValue - totalCost;
    final totalProfitRate = totalCost > 0 ? totalProfit / totalCost : 0.0;
    return HoldingSummary(
      totalValue: totalValue,
      totalCost: totalCost,
      totalProfit: totalProfit,
      totalProfitRate: totalProfitRate,
      todayProfit: todayProfit,
    );
  }
}
