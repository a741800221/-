import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as path_pkg;
import '../../../domain/entities/fund_entity.dart';

/// 本地存储数据源。
///
/// 结构化数据(持仓/交易记录/自选)存 sqlite,行级 upsert + 事务 +
/// schema 版本迁移;shared_preferences 只留标量旗标。
/// 2026-07-28 之前是 prefs JSON 整包存储:每次变更全量重写、无版本
/// 无迁移、并发读改写丢单,而 sqlite 表建了没人用(双轨死表)。
/// 现一次性迁移(prefs 旧数据保留不删,作回滚保险),迁移旗标
/// [_migratedKey] 幂等防重跑。
class FundLocalDataSource {
  // 旧 prefs 整包 key —— 只在一次性迁移时读取
  static const String _legacyHoldingsKey = 'fund_holdings_v2';
  static const String _legacyWatchlistKey = 'fund_watchlist_v1';
  static const String _legacyTradeRecordsKey = 'fund_trade_records';
  static const String _initializedKey = 'fund_app_initialized';
  static const String _migratedKey = 'fund_sqlite_migrated_v1';

  /// 测试可注入独立路径(配合 sqflite_common_ffi);生产走默认库目录。
  final String? dbPathOverride;
  FundLocalDataSource({this.dbPathOverride});

  SharedPreferences? _prefs;
  Future<Database>? _dbFuture;

  Future<SharedPreferences> get prefs async {
    _prefs ??= await SharedPreferences.getInstance();
    return _prefs!;
  }

  Future<Database> get db => _dbFuture ??= _openAndMigrate();

  Future<Database> _openAndMigrate() async {
    final path = dbPathOverride ??
        path_pkg.join(await getDatabasesPath(), 'fund_app.db');
    final d = await openDatabase(
      path,
      version: 2,
      onCreate: (db, version) async {
        await _createV1Tables(db);
        await _createWatchlistTable(db);
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        // v1(2026-07 前建的死表期)→ v2:补 watchlist 表
        if (oldVersion < 2) {
          await _createWatchlistTable(db);
        }
      },
    );
    await _migrateFromPrefs(d);
    return d;
  }

  static Future<void> _createV1Tables(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS holdings (
        code TEXT PRIMARY KEY,
        data TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS trade_records (
        id TEXT PRIMARY KEY,
        code TEXT NOT NULL,
        data TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _createWatchlistTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS watchlist (
        code TEXT PRIMARY KEY,
        name TEXT NOT NULL DEFAULT '',
        sort INTEGER NOT NULL DEFAULT 0
      )
    ''');
  }

  /// 一次性把 prefs 整包数据搬进 sqlite。幂等:旗标命中直接返回。
  Future<void> _migrateFromPrefs(Database d) async {
    final p = await prefs;
    if (p.getBool(_migratedKey) ?? false) return;
    await d.transaction((txn) async {
      // 持仓
      final rawH = p.getString(_legacyHoldingsKey);
      if (rawH != null && rawH.isNotEmpty) {
        try {
          for (final item in jsonDecode(rawH) as List) {
            final m = item as Map<String, dynamic>;
            await txn.insert(
              'holdings',
              {'code': (m['code'] ?? '').toString(), 'data': jsonEncode(m)},
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
          }
        } catch (e) {
          debugPrint('[LocalDS] 持仓迁移失败(保留prefs原文): $e');
        }
      }
      // 交易记录(旧 id 可能为空串,空 id 会在 PK 上互相覆盖 → 合成 id)
      final rawT = p.getString(_legacyTradeRecordsKey);
      if (rawT != null && rawT.isNotEmpty) {
        try {
          var i = 0;
          for (final item in jsonDecode(rawT) as List) {
            final m = item as Map<String, dynamic>;
            var id = (m['id'] ?? '').toString();
            if (id.isEmpty) id = 'legacy_${i}_${m['createdAt'] ?? ''}';
            await txn.insert(
              'trade_records',
              {
                'id': id,
                'code': (m['code'] ?? '').toString(),
                'data': jsonEncode(m),
              },
              conflictAlgorithm: ConflictAlgorithm.replace,
            );
            i++;
          }
        } catch (e) {
          debugPrint('[LocalDS] 交易记录迁移失败(保留prefs原文): $e');
        }
      }
      // 自选:旧逻辑「prefs 无记录时显示演示默认列表」——迁移时把默认
      // 落成真实行,此后语义统一为纯表读,不再有隐形默认。
      final rawW = p.getString(_legacyWatchlistKey);
      var codes = const <String>[];
      if (rawW == null || rawW.isEmpty) {
        codes = _defaultWatchlist;
      } else {
        try {
          codes = List<String>.from(jsonDecode(rawW));
        } catch (_) {
          codes = _defaultWatchlist;
        }
      }
      for (var i = 0; i < codes.length; i++) {
        final code = codes[i];
        await txn.insert(
          'watchlist',
          {
            'code': code,
            'name': p.getString('fund_name_$code') ??
                _demoFundNames[code] ??
                '',
            'sort': i,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
    await p.setBool(_migratedKey, true);
    debugPrint('[LocalDS] prefs → sqlite 迁移完成');
  }

  // ── 持仓 ──────────────────────────────────────────────

  Future<List<HoldingRecord>> getHoldings() async {
    try {
      final d = await db;
      final rows = await d.query('holdings', orderBy: 'rowid');
      final holdings = rows
          .map((r) => HoldingRecord.fromJson(
              jsonDecode(r['data'] as String) as Map<String, dynamic>))
          .toList();
      return await _purgeDemoPhantoms(holdings);
    } catch (e) {
      debugPrint('[LocalDS] getHoldings error: $e');
      return [];
    }
  }

  /// 一次性清除历史版本泄漏进真实数据的演示持仓。
  /// 特征签名 = 演示代码 + 演示合成净值(0.5432/2.1540 为拍脑袋值,
  /// 真实导入换算出的成本净值不会精确等于它们)。幂等,命中才删行。
  Future<List<HoldingRecord>> _purgeDemoPhantoms(
      List<HoldingRecord> holdings) async {
    bool isPhantom(HoldingRecord h) =>
        (h.code == '012348' && h.buyNetValue == 0.5432 && h.amount == 5000) ||
        (h.code == '005827' && h.buyNetValue == 2.1540 && h.amount == 10000);
    final phantoms = holdings.where(isPhantom).toList();
    if (phantoms.isEmpty) return holdings;
    debugPrint('[LocalDS] 清除演示幽灵持仓 ${phantoms.length} 条');
    final d = await db;
    for (final h in phantoms) {
      await d.delete('holdings', where: 'code = ?', whereArgs: [h.code]);
    }
    return holdings.where((h) => !isPhantom(h)).toList();
  }

  /// upsert 用 ON CONFLICT DO UPDATE 而非 ConflictAlgorithm.replace:
  /// replace 是删行重插,rowid 变化会把更新过的持仓挤到列表末尾。
  static Future<void> _upsertHolding(
      DatabaseExecutor e, HoldingRecord h) async {
    await e.rawInsert(
      'INSERT INTO holdings(code, data) VALUES(?, ?) '
      'ON CONFLICT(code) DO UPDATE SET data = excluded.data',
      [h.code, jsonEncode(h.toJson())],
    );
  }

  /// 全量替换(设置恢复等场景)。
  Future<void> saveHoldings(List<HoldingRecord> holdings) async {
    try {
      final d = await db;
      await d.transaction((txn) async {
        await txn.delete('holdings');
        for (final h in holdings) {
          await _upsertHolding(txn, h);
        }
      });
    } catch (e) {
      debugPrint('[LocalDS] saveHoldings error: $e');
    }
  }

  Future<void> addOrUpdateHolding(HoldingRecord holding) async {
    final d = await db;
    await _upsertHolding(d, holding);
  }

  /// 批量落盘:单事务内完成全部删除与 upsert,原子且只提交一次。
  Future<void> applyHoldingsBatch(
      List<HoldingRecord> upserts, List<String> deletes) async {
    final d = await db;
    await d.transaction((txn) async {
      for (final code in deletes) {
        await txn.delete('holdings', where: 'code = ?', whereArgs: [code]);
      }
      for (final record in upserts) {
        await _upsertHolding(txn, record);
      }
    });
  }

  Future<void> removeHolding(String code) async {
    final d = await db;
    await d.delete('holdings', where: 'code = ?', whereArgs: [code]);
  }

  Future<bool> isHoldingInitialized() async {
    final p = await prefs;
    return p.getBool(_initializedKey) ?? false;
  }

  Future<void> setHoldingInitialized() async {
    final p = await prefs;
    await p.setBool(_initializedKey, true);
  }

  // ── 自选列表 ──────────────────────────────────────────────

  static const _defaultWatchlist = [
    '005827', '110022', '012348', '001548', '320007', '016874', // 演示默认
  ];

  /// 演示基金名称(迁移种子 + 名称兜底)
  static const _demoFundNames = {
    '005827': '易方达蓝筹精选混合',
    '110022': '易方达消费行业股票',
    '012348': '天弘恒生科技ETF联接C',
    '001548': '天弘上证50ETF联接A',
    '320007': '诺安成长混合A',
    '016874': '广发远见智选混合C',
    '001631': '天弘中证食品饮料ETF联接A',
    '002407': '天弘中证证券保险C',
    '008592': '天弘中证电子ETF联接A',
  };

  Future<List<FundInfo>> getWatchlist() async {
    final d = await db;
    final rows = await d.query('watchlist', orderBy: 'sort');
    return rows.map((r) {
      final code = r['code'] as String;
      final name = (r['name'] as String?) ?? '';
      return FundInfo(
        code: code,
        name: name.isNotEmpty ? name : (_demoFundNames[code] ?? code),
        type: '',
        pinyin: '',
      );
    }).toList();
  }

  Future<void> addToWatchlist(String code, {String name = ''}) async {
    final d = await db;
    final maxSort = Sqflite.firstIntValue(
            await d.rawQuery('SELECT MAX(sort) FROM watchlist')) ??
        -1;
    // 已存在只更新名称(且仅当来名非空),不动排序;新增排到末尾
    await d.rawInsert(
      'INSERT INTO watchlist(code, name, sort) VALUES(?, ?, ?) '
      'ON CONFLICT(code) DO UPDATE SET name = CASE '
      "WHEN excluded.name = '' THEN watchlist.name ELSE excluded.name END",
      [code, name, maxSort + 1],
    );
  }

  Future<void> removeFromWatchlist(String code) async {
    final d = await db;
    await d.delete('watchlist', where: 'code = ?', whereArgs: [code]);
  }

  String? getFundName(String code) {
    return _demoFundNames[code];
  }

  // ── 交易记录 ──────────────────────────────────────────────

  Future<List<TradeRecord>> getTradeRecords({String? code}) async {
    try {
      final d = await db;
      final rows = await d.query(
        'trade_records',
        where: code != null ? 'code = ?' : null,
        whereArgs: code != null ? [code] : null,
        orderBy: 'rowid',
      );
      return rows
          .map((r) =>
              _tradeRecordFromMap(jsonDecode(r['data'] as String) as Map))
          .toList();
    } catch (e) {
      debugPrint('[LocalDS] getTradeRecords error: $e');
      return [];
    }
  }

  TradeRecord _tradeRecordFromMap(Map item) {
    return TradeRecord(
      id: item['id'] ?? '',
      code: item['code'] ?? '',
      name: item['name'] ?? '',
      type: TradeType.values.firstWhere(
        (t) => t.name == item['type'],
        orElse: () => TradeType.buy,
      ),
      date: item['date'] ?? '',
      amount: (item['amount'] ?? 0).toDouble(),
      netValue: (item['netValue'] ?? 0).toDouble(),
      shares: (item['shares'] ?? 0).toDouble(),
      fee: (item['fee'] ?? 0).toDouble(),
      remark: item['remark'],
      createdAt: item['createdAt'] ?? 0,
      status: item['status'] != null
          ? TradeStatus.values.firstWhere((s) => s.name == item['status'],
              orElse: () => TradeStatus.completed)
          : null,
    );
  }

  Map<String, dynamic> _tradeRecordToMap(TradeRecord r) {
    return {
      'id': r.id,
      'code': r.code,
      'name': r.name,
      'type': r.type.name,
      'date': r.date,
      'amount': r.amount,
      'netValue': r.netValue,
      'shares': r.shares,
      'fee': r.fee,
      'remark': r.remark,
      'createdAt': r.createdAt,
      'status': r.status?.name,
    };
  }

  Future<void> addTradeRecord(TradeRecord record) async {
    final d = await db;
    await d.rawInsert(
      'INSERT INTO trade_records(id, code, data) VALUES(?, ?, ?) '
      'ON CONFLICT(id) DO UPDATE SET code = excluded.code, data = excluded.data',
      [record.id, record.code, jsonEncode(_tradeRecordToMap(record))],
    );
  }

  Future<void> removeTradeRecord(String id) async {
    final d = await db;
    await d.delete('trade_records', where: 'id = ?', whereArgs: [id]);
  }
}
