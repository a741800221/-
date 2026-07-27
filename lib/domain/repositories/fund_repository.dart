import 'package:dio/dio.dart';
import '../entities/fund_entity.dart';

abstract class FundRepository {
  /// 获取单只基金实时估值
  Future<FundEstimate> fetchFundEstimate(String code);

  /// 批量获取基金实时估值
  Future<Map<String, FundEstimate>> fetchFundEstimates(List<String> codes);

  /// 获取基金列表（搜索用）
  Future<List<FundInfo>> fetchFundList();

  /// 搜索基金
  Future<List<FundInfo>> searchFund(String keyword,
      {int limit = 50, CancelToken? cancelToken});

  /// 获取历史净值
  Future<List<NetValueRecord>> fetchNetValueHistory(String code,
      {int days = 30});

  /// 获取大盘指数
  Future<List<MarketIndex>> fetchMarketIndices();

  /// 获取基金排行榜
  Future<List<FundRankItem>> fetchFundRanking({
    String sortType = 'r',
    String order = 'desc',
    int pageSize = 20,
    String fundType = 'all',
  });

  /// 获取基金准确数据（估值+净值综合）
  Future<FundAccurateData> fetchFundAccurateData(String code);

  /// 批量获取确认净值数据(持仓刷新主路径,单请求)。
  /// 只含可采用条目,缺失代码由调用方走单基金降级。
  Future<Map<String, FundAccurateData>> fetchFundAccurateDataBatch(
      List<String> codes);

  /// 获取阶段涨幅
  Future<List<PeriodReturn>> fetchPeriodReturns(String code);

  /// 获取基金详细信息
  Future<FundAccurateData?> fetchFundDetailInfo(String code);

  /// 获取基金经理列表
  Future<List<FundManagerInfo>> fetchFundManagerInfo(String code);

  /// 获取行业配置
  Future<List<IndustryAllocation>> fetchIndustryAllocation(String code);

  /// 获取资产配置
  Future<AssetAllocation?> fetchAssetAllocation(String code);

  /// 获取重仓股
  Future<List<StockHolding>> fetchStockHoldings(String code);

  /// 获取重仓股（含名称和涨跌幅）
  Future<List<StockHolding>> fetchStockHoldingsWithInfo(String code);

  /// 获取财经新闻
  Future<List<NewsItem>> fetchFinanceNews(
      {int pageSize = 10, String category = '102'});

  /// 获取热门板块排行
  Future<List<SectorRankItem>> fetchSectorRanking({int pageSize = 10});

  /// 获取板块成分股/基列表
  Future<List<SectorConstituentItem>> fetchSectorConstituents(String sectorCode,
      {int pageSize = 50});

  /// 获取关联板块信息（根据基金名称识别板块 + 市场行情）
  Future<SectorInfo?> fetchSectorInfo(
      String fundName, String fundType, String fundCode);

  /// 获取板块关联基金（关键词搜索 + 估值）
  Future<List<SectorFundItem>> fetchSectorFunds(String sectorName,
      {int pageSize = 20});

  /// 通过数据库持仓明细获取板块关联基金（概念→股票→基金持仓→聚合）
  /// 比关键词搜索更精准，基于实际持仓数据
  Future<List<SectorFundItem>> fetchSectorFundsByHoldings(
      String sectorCode, String sectorName,
      {int pageSize = 30});

  /// 持仓相关
  Future<List<HoldingRecord>> getHoldings();
  Future<void> saveHoldings(List<HoldingRecord> holdings);
  Future<void> addOrUpdateHolding(HoldingRecord holding);
  Future<void> removeHolding(String code);

  /// 批量导入:一次事务式读改写,upsert + 删除同批落盘。
  Future<void> applyHoldingsBatch(
      List<HoldingRecord> upserts, List<String> deletes);

  /// 自选列表
  Future<List<FundInfo>> getWatchlist();
  Future<void> addToWatchlist(String code, {String name = ''});
  Future<void> removeFromWatchlist(String code);

  /// 交易记录
  Future<List<TradeRecord>> getTradeRecords({String? code});
  Future<void> addTradeRecord(TradeRecord record);
  Future<void> removeTradeRecord(String id);
}
