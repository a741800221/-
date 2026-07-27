import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/data/datasources/remote/day_change_cache.dart';
import 'package:fund_app/data/datasources/remote/internal_models.dart';

// 2026-07-24 00:00 +08:00 的 epoch 毫秒(本地时区东八,与净值日期语义一致)
final _ms0724 = DateTime(2026, 7, 24).millisecondsSinceEpoch;
final _ms0725 = DateTime(2026, 7, 25).millisecondsSinceEpoch;

PzData _pz({List<dynamic>? trend, String? name, List<dynamic>? managers}) {
  final pz = PzData();
  pz.netWorthTrend = trend ?? [];
  pz.fSName = name;
  pz.managers = managers ?? [];
  return pz;
}

void main() {
  group('DayChangeCache 新鲜度判定', () {
    test('冷启动:无缓存不新鲜', () {
      final cache = DayChangeCache();
      expect(cache.isFresh('161725', '2026-07-24'), isFalse);
    });

    test('jzrq 未变:新鲜,不需重拉 PZ', () {
      final cache = DayChangeCache();
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.234, 'equityReturn': 1.56}
        ]),
        '2026-07-24',
      );
      expect(cache.isFresh('161725', '2026-07-24'), isTrue);
      expect(cache.get('161725')!.dayChange, closeTo(1.56, 1e-9));
    });

    test('jzrq 推进(晚间净值发布):失效触发重拉', () {
      final cache = DayChangeCache();
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.234, 'equityReturn': 1.56}
        ]),
        '2026-07-24',
      );
      expect(cache.isFresh('161725', '2026-07-25'), isFalse);
    });

    test('PZ 滞后于 GZ:存 PZ 末点日期,下次仍判失效(靠 PZ TTL 限频重试)', () {
      final cache = DayChangeCache();
      // GZ 已给出 07-25,但 PZ 末点还是 07-24
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.234, 'equityReturn': 1.56}
        ]),
        '2026-07-25',
      );
      expect(cache.get('161725')!.navDate, '2026-07-24');
      expect(cache.isFresh('161725', '2026-07-25'), isFalse);
    });

    test('jzrq 为空(GZ 缺 jzrq):一律不新鲜', () {
      final cache = DayChangeCache();
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.0, 'equityReturn': 0.5}
        ]),
        '',
      );
      expect(cache.isFresh('161725', ''), isFalse);
    });

    test('clear 后回到冷启动', () {
      final cache = DayChangeCache();
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.0, 'equityReturn': 0.5}
        ]),
        '2026-07-24',
      );
      cache.clear();
      expect(cache.get('161725'), isNull);
      expect(cache.isFresh('161725', '2026-07-24'), isFalse);
    });
  });

  group('DayChangeCache.freshDayChange 严格配对', () {
    test('日期匹配:返回缓存涨幅', () {
      final cache = DayChangeCache();
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.234, 'equityReturn': 1.56}
        ]),
        '2026-07-24',
      );
      expect(cache.freshDayChange('161725', '2026-07-24'), closeTo(1.56, 1e-9));
    });

    test('晚间 jzrq 已推进而缓存还是昨天:返回 null,禁止昨日涨幅冒充今日', () {
      final cache = DayChangeCache();
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.234, 'equityReturn': 1.56}
        ]),
        '2026-07-24',
      );
      expect(cache.freshDayChange('161725', '2026-07-25'), isNull);
    });

    test('无缓存或 jzrq 为空:返回 null', () {
      final cache = DayChangeCache();
      expect(cache.freshDayChange('161725', '2026-07-24'), isNull);
      cache.ingestPz(
        '161725',
        _pz(trend: [
          {'x': _ms0724, 'y': 1.0, 'equityReturn': 0.5}
        ]),
        '2026-07-24',
      );
      expect(cache.freshDayChange('161725', ''), isNull);
    });
  });

  group('DayChangeCache.extractFromPz 提取', () {
    test('取末点而非首点,epoch 毫秒转 yyyy-MM-dd', () {
      final entry = DayChangeCache.extractFromPz(
        _pz(trend: [
          {'x': _ms0724, 'y': 1.2, 'equityReturn': 0.11},
          {'x': _ms0725, 'y': 1.3, 'equityReturn': 2.22},
        ]),
        '2026-07-25',
      );
      expect(entry.navDate, '2026-07-25');
      expect(entry.dayChange, closeTo(2.22, 1e-9));
    });

    test('equityReturn 缺失(货币基金常见):缺省 0', () {
      final entry = DayChangeCache.extractFromPz(
        _pz(trend: [
          {'x': _ms0724, 'y': 1.0}
        ]),
        '2026-07-24',
      );
      expect(entry.dayChange, 0.0);
      expect(entry.navDate, '2026-07-24');
    });

    test('netWorthTrend 为空:用 fallback 日期占位防每 tick 重拉', () {
      final entry = DayChangeCache.extractFromPz(_pz(), '2026-07-24');
      expect(entry.navDate, '2026-07-24');
      expect(entry.dayChange, 0.0);
    });

    test('equityReturn 为 int 型也能转 double', () {
      final entry = DayChangeCache.extractFromPz(
        _pz(trend: [
          {'x': _ms0724, 'y': 1.0, 'equityReturn': 2}
        ]),
        '2026-07-24',
      );
      expect(entry.dayChange, 2.0);
    });

    test('name 与 manager 一并提取,供 GZ 路径兜底', () {
      final entry = DayChangeCache.extractFromPz(
        _pz(
          trend: [
            {'x': _ms0724, 'y': 1.0, 'equityReturn': 0.5}
          ],
          name: '招商中证白酒指数(LOF)A',
          managers: [
            {'name': '侯昊'}
          ],
        ),
        '2026-07-24',
      );
      expect(entry.name, '招商中证白酒指数(LOF)A');
      expect(entry.manager, '侯昊');
    });
  });
}
