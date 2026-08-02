import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/data/datasources/local/fund_local_datasource.dart';
import 'package:fund_app/domain/entities/fund_entity.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

HoldingRecord _h(String code,
        {double amount = 1000, double nav = 1.0, double shares = 0}) =>
    HoldingRecord(
      code: code,
      name: '基金$code',
      shareClass: 'C',
      amount: amount,
      buyNetValue: nav,
      shares: shares > 0 ? shares : amount / nav,
      buyDate: '2026-07-01',
      holdingDays: 0,
      createdAt: 1,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  FundLocalDataSource fresh() =>
      FundLocalDataSource(dbPathOverride: inMemoryDatabasePath);

  setUp(() async {
    // sqflite 按路径缓存打开的库,:memory: 也是同一实例——逐测清库隔离
    await databaseFactory.deleteDatabase(inMemoryDatabasePath);
    SharedPreferences.setMockInitialValues({});
  });

  group('prefs → sqlite 一次性迁移', () {
    test('旧整包持仓/自选/交易迁入表,旗标置位', () async {
      SharedPreferences.setMockInitialValues({
        'fund_holdings_v2':
            '[{"code":"161725","name":"招商白酒","amount":5000.0,"buyNetValue":1.0,"shares":5000.0,"buyDate":"2026-06-01"}]',
        'fund_watchlist_v1': '["161725","016874"]',
        'fund_name_161725': '招商中证白酒A',
        'fund_trade_records':
            '[{"id":"t1","code":"161725","name":"招商白酒","type":"buy","date":"2026-06-01","amount":5000.0,"netValue":1.0,"shares":5000.0,"fee":5.0,"createdAt":1}]',
      });
      final ds = fresh();
      final holdings = await ds.getHoldings();
      expect(holdings, hasLength(1));
      expect(holdings[0].code, '161725');

      final watch = await ds.getWatchlist();
      expect(watch.map((f) => f.code), ['161725', '016874']);
      expect(watch[0].name, '招商中证白酒A'); // 迁移携带 fund_name_ 前缀名
      expect(watch[1].name, '广发远见智选混合C'); // demo 名兜底

      final trades = await ds.getTradeRecords();
      expect(trades, hasLength(1));
      expect(trades[0].fee, 5.0);

      final p = await SharedPreferences.getInstance();
      expect(p.getBool('fund_sqlite_migrated_v1'), isTrue);
      // 旧数据保留作回滚保险
      expect(p.getString('fund_holdings_v2'), isNotNull);
    });

    test('全新安装(prefs 空):自选落成默认 6 只,持仓为空', () async {
      final ds = fresh();
      expect(await ds.getHoldings(), isEmpty);
      final watch = await ds.getWatchlist();
      expect(watch, hasLength(6));
      expect(watch.first.code, '005827');
    });

    test('旧自选是空数组字符串(用户删过默认):不种默认', () async {
      SharedPreferences.setMockInitialValues({'fund_watchlist_v1': '[]'});
      final ds = fresh();
      expect(await ds.getWatchlist(), isEmpty);
    });

    test('旧交易记录 id 为空串:合成 id,不在主键上互相覆盖', () async {
      SharedPreferences.setMockInitialValues({
        'fund_trade_records':
            '[{"id":"","code":"a","type":"buy","amount":1.0,"createdAt":1},'
                '{"id":"","code":"b","type":"sell","amount":2.0,"createdAt":2}]',
      });
      final ds = fresh();
      expect(await ds.getTradeRecords(), hasLength(2));
    });

    test('迁移旗标已置位:不重复迁移', () async {
      SharedPreferences.setMockInitialValues({
        'fund_sqlite_migrated_v1': true,
        'fund_holdings_v2': '[{"code":"161725","amount":5000.0}]',
      });
      final ds = fresh();
      expect(await ds.getHoldings(), isEmpty); // 旧包不再读取
      expect(await ds.getWatchlist(), isEmpty); // 也不种默认
    });
  });

  group('行级操作', () {
    test('addOrUpdate upsert 保持行位(不挤到末尾)', () async {
      SharedPreferences.setMockInitialValues({'fund_sqlite_migrated_v1': true});
      final ds = fresh();
      await ds.addOrUpdateHolding(_h('000001'));
      await ds.addOrUpdateHolding(_h('000002'));
      await ds.addOrUpdateHolding(_h('000003'));
      await ds.addOrUpdateHolding(_h('000001', amount: 9999)); // 更新首行
      final list = await ds.getHoldings();
      expect(list.map((h) => h.code), ['000001', '000002', '000003']);
      expect(list[0].amount, 9999);
    });

    test('applyHoldingsBatch:删除+upsert 单事务', () async {
      SharedPreferences.setMockInitialValues({'fund_sqlite_migrated_v1': true});
      final ds = fresh();
      await ds.addOrUpdateHolding(_h('000001'));
      await ds.addOrUpdateHolding(_h('000002'));
      await ds.applyHoldingsBatch(
          [_h('000002', amount: 8888), _h('000003')], ['000001']);
      final list = await ds.getHoldings();
      expect(list.map((h) => h.code), ['000002', '000003']);
      expect(list[0].amount, 8888);
    });

    test('演示幽灵持仓签名命中即删行(幂等)', () async {
      SharedPreferences.setMockInitialValues({'fund_sqlite_migrated_v1': true});
      final ds = fresh();
      await ds.addOrUpdateHolding(
          _h('012348', amount: 5000, nav: 0.5432));
      await ds.addOrUpdateHolding(_h('000001'));
      final list = await ds.getHoldings();
      expect(list.map((h) => h.code), ['000001']);
      expect((await ds.getHoldings()).length, 1); // 再读稳定
    });

    test('自选:重复 add 只更新非空名,顺序稳定;remove 删行', () async {
      SharedPreferences.setMockInitialValues({'fund_sqlite_migrated_v1': true});
      final ds = fresh();
      await ds.addToWatchlist('a', name: '甲');
      await ds.addToWatchlist('b', name: '乙');
      await ds.addToWatchlist('a'); // 空名不覆盖
      var watch = await ds.getWatchlist();
      expect(watch.map((f) => f.code), ['a', 'b']);
      expect(watch[0].name, '甲');
      await ds.addToWatchlist('a', name: '甲改'); // 非空名覆盖
      watch = await ds.getWatchlist();
      expect(watch[0].name, '甲改');
      await ds.removeFromWatchlist('a');
      watch = await ds.getWatchlist();
      expect(watch.map((f) => f.code), ['b']);
    });

    test('交易记录:按 code 过滤与删除', () async {
      SharedPreferences.setMockInitialValues({'fund_sqlite_migrated_v1': true});
      final ds = fresh();
      await ds.addTradeRecord(TradeRecord(
          id: 't1',
          code: 'a',
          name: '',
          type: TradeType.buy,
          date: '2026-07-01',
          amount: 1,
          netValue: 1,
          shares: 1,
          fee: 0,
          createdAt: 1));
      await ds.addTradeRecord(TradeRecord(
          id: 't2',
          code: 'b',
          name: '',
          type: TradeType.sell,
          date: '2026-07-02',
          amount: 2,
          netValue: 1,
          shares: 2,
          fee: 0,
          createdAt: 2));
      expect(await ds.getTradeRecords(), hasLength(2));
      expect((await ds.getTradeRecords(code: 'a')).single.id, 't1');
      await ds.removeTradeRecord('t1');
      expect(await ds.getTradeRecords(), hasLength(1));
    });
  });
}
