import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 基金全目录候选项。
class FundCandidate {
  final String code;
  final String name;
  final String type;
  final double score; // 0..1,与 OCR 名的相似度

  const FundCandidate({
    required this.code,
    required this.name,
    required this.type,
    required this.score,
  });
}

/// 本地基金全目录(约 2.7 万只,来源:天天基金 fundcode_search.js)。
///
/// 识图匹配的主数据源:OCR 名 → 全目录模糊匹配 → top-K 候选。
/// 取代「逐个关键词打搜索 API」的旧路——API 有网络延迟、限流、
/// 排序不可控(默认 A 类靠前)三宗罪,且离线不可用。
///
/// 匹配算法(两阶段):
///   1. 粗筛:汉字倒排索引,OCR 名的去重汉字命中数 ≥ 一半 → 进入精算
///   2. 精算:containment(OCR 字符被解释比例) + jaccard + LCS 顺序比,
///      再按份额后缀(A/C/...)硬规则调整——后缀冲突重罚,
///      OCR 无后缀时 C 类微加分(散户渠道默认份额,68% 实测占比)。
class FundDirectory {
  FundDirectory._();
  static final FundDirectory instance = FundDirectory._();

  static const _assetPath = 'assets/data/fund_directory.json';
  static const _cacheName = 'fund_directory.json';
  static const _refreshUrl =
      'https://fund.eastmoney.com/js/fundcode_search.js';
  static const _cacheTtl = Duration(days: 7);

  List<_Entry>? _entries;
  Map<int, List<int>>? _hanIndex; // 汉字 codeUnit → entry 下标
  Future<void>? _loading;

  bool get isLoaded => _entries != null;

  /// 加载目录(缓存文件优先,资产兜底),幂等。
  Future<void> ensureLoaded() {
    if (_entries != null) return Future.value();
    return _loading ??= _load();
  }

  Future<void> _load() async {
    String raw;
    try {
      final f = await _cacheFile();
      raw = await f.exists()
          ? await f.readAsString()
          : await rootBundle.loadString(_assetPath);
    } catch (_) {
      raw = await rootBundle.loadString(_assetPath);
    }
    try {
      _install(raw);
    } catch (_) {
      // 缓存文件损坏 → 资产兜底
      _install(await rootBundle.loadString(_assetPath));
    }
    _loading = null;
  }

  void _install(String json) {
    final list = jsonDecode(json) as List<dynamic>;
    final entries = <_Entry>[];
    for (final e in list) {
      final row = e as List<dynamic>;
      final name = row[1] as String;
      entries.add(_Entry(
        code: row[0] as String,
        name: name,
        type: row.length > 2 ? row[2] as String : '',
        norm: _normalize(name),
      ));
    }
    final index = <int, List<int>>{};
    for (var i = 0; i < entries.length; i++) {
      for (final cu in entries[i].norm.hanSet) {
        (index[cu] ??= <int>[]).add(i);
      }
    }
    _entries = entries;
    _hanIndex = index;
    debugPrint('[FundDirectory] 目录就绪: ${entries.length} 只');
  }

  /// 测试注入用。
  @visibleForTesting
  void installFromJsonString(String json) => _install(json);

  /// 后台静默刷新:缓存缺失或超过 TTL 时重新下载全目录。
  /// 失败不抛——资产快照兜底,离线可用是底线。
  Future<void> refreshIfStale() async {
    try {
      final f = await _cacheFile();
      if (await f.exists()) {
        final age = DateTime.now().difference(await f.lastModified());
        if (age < _cacheTtl) return;
      }
      final resp = await http.get(
        Uri.parse(_refreshUrl),
        headers: {'User-Agent': 'Mozilla/5.0', 'Referer': 'http://fund.eastmoney.com/'},
      ).timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200 || resp.body.length < 100000) return;
      var body = resp.body.trim();
      if (body.startsWith('﻿')) body = body.substring(1);
      body = body
          .replaceFirst(RegExp(r'^var\s+r\s*=\s*'), '')
          .replaceFirst(RegExp(r';\s*$'), '');
      final arr = jsonDecode(body) as List<dynamic>;
      final compact = <List<String>>[];
      for (final e in arr) {
        final row = e as List<dynamic>;
        if (row.isEmpty || (row[0] as String).isEmpty) continue;
        if (row.length < 3 || (row[2] as String).isEmpty) continue;
        compact.add([
          row[0] as String,
          row[2] as String,
          row.length > 3 ? row[3] as String : '',
        ]);
      }
      if (compact.length < 10000) return; // 明显残缺的响应不落盘
      final json = jsonEncode(compact);
      await f.writeAsString(json);
      _install(json);
      debugPrint('[FundDirectory] 已刷新全目录: ${compact.length} 只');
    } catch (e) {
      debugPrint('[FundDirectory] 刷新失败(忽略,用快照): $e');
    }
  }

  /// 精确代码查询。
  FundCandidate? byCode(String code) {
    final es = _entries;
    if (es == null) return null;
    for (final e in es) {
      if (e.code == code) {
        return FundCandidate(code: e.code, name: e.name, type: e.type, score: 1);
      }
    }
    return null;
  }

  /// OCR 名 → top-K 候选(降序)。目录未加载时返回空。
  List<FundCandidate> match(String ocrName, {int topK = 5}) {
    final es = _entries;
    final index = _hanIndex;
    if (es == null || index == null) return const [];
    final q = _normalize(ocrName);
    if (q.core.length < 3) return const [];

    // ── 粗筛:汉字命中计数 ──
    final hits = <int, int>{};
    for (final cu in q.hanSet) {
      final postings = index[cu];
      if (postings == null) continue;
      for (final idx in postings) {
        hits[idx] = (hits[idx] ?? 0) + 1;
      }
    }
    final minHits = (q.hanSet.length * 0.5).ceil().clamp(2, 8);
    final rough = <int>[];
    hits.forEach((idx, n) {
      if (n >= minHits) rough.add(idx);
    });
    if (rough.isEmpty) return const [];
    // 粗排取前 60 进精算(LCS 是 O(n·m),控制量)。
    rough.sort((a, b) => hits[b]!.compareTo(hits[a]!));
    final refined = rough.take(60);

    // ── 精算 ──
    final scored = <FundCandidate>[];
    for (final idx in refined) {
      final e = es[idx];
      final s = _score(q, e.norm);
      if (s <= 0.3) continue;
      scored.add(FundCandidate(code: e.code, name: e.name, type: e.type, score: s));
    }
    scored.sort((a, b) => b.score.compareTo(a.score));
    return scored.take(topK).toList();
  }

  // ── 归一化与打分 ──────────────────────────────────────────

  static _Norm _normalize(String name) {
    var s = name
        .toLowerCase()
        .replaceAll(RegExp(r'[^一-龥a-z0-9]'), '')
        .replaceAll(RegExp(r'lof|qdii?|etf|fof|发起式|发起'), '');
    String? suffix;
    if (s.length >= 2) {
      final last = s[s.length - 1];
      if (RegExp(r'[a-z]').hasMatch(last)) {
        suffix = last;
        s = s.substring(0, s.length - 1);
      }
    }
    final hanSet = <int>{};
    for (final cu in s.codeUnits) {
      if (cu >= 0x4E00 && cu <= 0x9FA5) hanSet.add(cu);
    }
    return _Norm(core: s, suffix: suffix, hanSet: hanSet);
  }

  static double _score(_Norm q, _Norm t) {
    final qs = q.core, ts = t.core;
    if (qs.isEmpty || ts.isEmpty) return 0;

    // containment:OCR 的去重字符有多大比例能在目标里找到。
    final qSet = qs.codeUnits.toSet();
    final tSet = ts.codeUnits.toSet();
    final inter = qSet.intersection(tSet).length;
    final containment = inter / qSet.length;
    final jaccard = inter / (qSet.length + tSet.length - inter);
    final lcsRatio = _lcs(qs, ts) / (qs.length > ts.length ? qs.length : ts.length);

    var s = 0.55 * containment + 0.20 * jaccard + 0.25 * lcsRatio;

    // 份额后缀规则:冲突重罚(A≠C 是不同代码不同净值),一致小奖,
    // OCR 无后缀 → C 类微加分(渠道默认份额)。
    if (q.suffix != null && t.suffix != null) {
      s += q.suffix == t.suffix ? 0.04 : -0.35;
    } else if (q.suffix == null && t.suffix == 'c') {
      s += 0.02;
    } else if (q.suffix != null && t.suffix == null) {
      s -= 0.10;
    }

    // 币种份额:OCR 未写明外币时压外币份额(支付宝/微信渠道默认人民币,
    // 美元份额名字更短反而相似度分更高,曾把 161127 人民币A 顶掉)。
    const foreign = ['美元', '港元', '港币', '澳元'];
    if (foreign.any(ts.contains) && !foreign.any(qs.contains)) {
      s -= 0.08;
    }
    // 只截负值,不封顶:封顶 1.0 会把「完美匹配+C加分」与「完美匹配的A类」
    // 压成同分,C 偏好被抹掉,谁排前谁赢(金信/财通 A/C 双胞胎踩过)。
    return s < 0 ? 0.0 : s;
  }

  /// 最长公共子序列长度(名字 ≤ ~20 字,O(n·m) 无压力)。
  static int _lcs(String a, String b) {
    final n = a.length, m = b.length;
    var prev = List<int>.filled(m + 1, 0);
    var cur = List<int>.filled(m + 1, 0);
    for (var i = 1; i <= n; i++) {
      for (var j = 1; j <= m; j++) {
        cur[j] = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1)
            ? prev[j - 1] + 1
            : (prev[j] > cur[j - 1] ? prev[j] : cur[j - 1]);
      }
      final t = prev;
      prev = cur;
      cur = t;
    }
    return prev[m];
  }

  static Future<File> _cacheFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/$_cacheName');
  }
}

class _Entry {
  final String code;
  final String name;
  final String type;
  final _Norm norm;
  const _Entry({
    required this.code,
    required this.name,
    required this.type,
    required this.norm,
  });
}

class _Norm {
  final String core; // 归一化后去掉份额后缀的主体
  final String? suffix; // 份额后缀(小写字母)或 null
  final Set<int> hanSet; // 去重汉字 codeUnit
  const _Norm({required this.core, required this.suffix, required this.hanSet});
}
