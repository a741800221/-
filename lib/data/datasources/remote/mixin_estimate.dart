import 'dart:convert';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../../utils/cache_manager.dart';
import 'internal_models.dart';
import 'remote_dio_accessor.dart';

/// 净值与估值数据源 mixin
/// 职责：GZ 估值 API、批量估值、三级降级获取准确数据
mixin FundEstimateDataSource on RemoteDioAccessor {
  // ── 缓存 ──
  final CacheManager<Map<String, dynamic>> _gzCacheMgr =
      CacheManager(60 * 1000);

  /// 获取基金估值数据（GBK 编码 JSONP）
  /// 缓存策略：60秒TTL，每次请求前主动清理过期缓存
  Future<Map<String, dynamic>> fetchFundGZ(String code) async {
    _gzCacheMgr.cleanExpired();

    final cached = _gzCacheMgr.get(code);
    if (cached != null) {
      debugPrint('[API] GZ缓存命中: $code');
      return cached;
    }

    debugPrint('[API] GZ缓存未命中，请求: $code');
    try {
      final response = await dio.get(
        'https://fundgz.1234567.com.cn/js/$code.js',
        options: Options(responseType: ResponseType.bytes),
      );
      final bytes = response.data as Uint8List;
      // 天天基金估值接口实际返回 UTF-8（接口实测：name 字段为标准 UTF-8 字节）。
      // 此前误用 gbk.decode 解码 UTF-8 字节导致基金名乱码，且 GBK 解 UTF-8 不抛异常，
      // 永远进不去下方降级分支。改为 UTF-8 解码。
      final text = utf8.decode(bytes, allowMalformed: true);
      final jsonStr = text.replaceFirst('jsonpgz(', '').replaceAll(');', '');
      final result = jsonDecode(jsonStr) as Map<String, dynamic>;

      _gzCacheMgr.set(code, result);
      return result;
    } catch (e) {
      final errStr = e.toString();
      if (errStr.contains('404') ||
          errStr.contains('403') ||
          errStr.contains('500') ||
          errStr.contains('502') ||
          errStr.contains('503')) {
        debugPrint('[API] GZ HTTP错误($code): $e, 跳过UTF-8降级');
        rethrow;
      }
      // 编码类错误降级 UTF-8
      try {
        final response = await dio.get(
          'https://fundgz.1234567.com.cn/js/$code.js',
          options: Options(responseType: ResponseType.plain),
        );
        final text = response.data as String;
        final jsonStr = text.replaceFirst('jsonpgz(', '').replaceAll(');', '');
        final result = jsonDecode(jsonStr) as Map<String, dynamic>;

        _gzCacheMgr.set(code, result);
        return result;
      } catch (e2) {
        throw Exception('获取基金估值失败: $e2');
      }
    }
  }

  /// 获取基金估值（返回 FundEstimate 实体）
  Future<FundEstimate> fetchFundEstimate(String code) async {
    try {
      final gz = await fetchFundGZ(code);
      return FundEstimate(
        fundcode: code,
        name: gz['name'] ?? '',
        jzrq: gz['jzrq'] ?? '',
        dwjz: double.tryParse(gz['dwjz']?.toString() ?? '0') ?? 0.0,
        gsz: double.tryParse(gz['gsz']?.toString() ?? '0') ?? 0.0,
        gszzl: double.tryParse(gz['gszzl']?.toString() ?? '0') ?? 0.0,
        gztime: gz['gztime'] ?? '',
      );
    } catch (e) {
      debugPrint('[API] fetchFundEstimate error ($code): $e');
      return FundEstimate(
        fundcode: code,
        name: '',
        jzrq: '',
        dwjz: 0.0,
        gsz: 0.0,
        gszzl: 0.0,
        gztime: '',
      );
    }
  }

  /// 批量获取基金估值（并发请求，限制并发数为 5）
  Future<Map<String, FundEstimate>> fetchFundEstimates(
      List<String> codes) async {
    final result = <String, FundEstimate>{};
    const maxConcurrency = 5;

    for (var i = 0; i < codes.length; i += maxConcurrency) {
      final batch = codes.skip(i).take(maxConcurrency).toList();
      final futures = batch.map((code) async {
        final estimate = await fetchFundEstimate(code);
        return MapEntry(code, estimate);
      });
      final entries = await Future.wait(futures);
      for (final entry in entries) {
        result[entry.key] = entry.value;
      }
    }
    return result;
  }

  /// GZ 缓存清理（供 facade 调用）
  void clearGzCache() => _gzCacheMgr.clear();

  /// 批量获取基金确认净值信息(FundMNFInfo,一次请求带全部代码)。
  /// 返回 code → 条目;网络失败抛异常由调用方决定降级。
  /// 单条 ~330B,30 只持仓一趟 ~10KB——对比旧热路径逐基金全量
  /// pingzhongdata(几百 KB × N)是数量级差距。
  Future<Map<String, EmFundBatchInfo>> fetchFundInfoBatch(
      List<String> codes) async {
    final result = <String, EmFundBatchInfo>{};
    if (codes.isEmpty) return result;

    // 单请求代码数上限 60,超出分块(接口 pageSize 语义即每页条数)
    for (var i = 0; i < codes.length; i += 60) {
      final chunk = codes.skip(i).take(60).toList();
      final response = await dio.get(
        'https://fundmobapi.eastmoney.com/FundMNewApi/FundMNFInfo',
        queryParameters: {
          'pageIndex': 1,
          'pageSize': chunk.length,
          'plat': 'Android',
          'appType': 'ttjj',
          'product': 'EFund',
          'Version': 1,
          'deviceid': '00000000-0000-0000-0000-000000000000',
          'Fcodes': chunk.join(','),
        },
        options: Options(
          responseType: ResponseType.plain,
          headers: {
            // fundmobapi 风控:桌面 Windows UA + plat=Android 组合会被软拒
            // (ErrCode 61136403 "网络繁忙",宿主机 curl A/B 实测确认)。
            // 只覆写本请求,不动全局 dio 的桌面 UA(其他站点依赖它)。
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 12; M2012K11AC) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
          },
        ),
      );
      final body = jsonDecode(response.data as String);
      final datas = body['Datas'];
      if (datas is! List) {
        // 诊断留痕:接口活着但没给数据(反爬/参数变更)时能从日志直接看到原因
        final raw = response.data as String;
        debugPrint(
            '[API] 批量净值响应无Datas: ${raw.substring(0, raw.length > 200 ? 200 : raw.length)}');
        continue;
      }
      for (final item in datas) {
        if (item is! Map) continue;
        final code = (item['FCODE'] ?? '').toString();
        if (code.isEmpty) continue;
        result[code] = EmFundBatchInfo(
          code: code,
          name: (item['SHORTNAME'] ?? '').toString(),
          nav: double.tryParse((item['NAV'] ?? '').toString()) ?? 0.0,
          accNav: double.tryParse((item['ACCNAV'] ?? '').toString()) ?? 0.0,
          navDate: (item['PDATE'] ?? '').toString(),
          dayChange: double.tryParse((item['NAVCHGRT'] ?? '').toString()),
        );
      }
    }
    return result;
  }
}
