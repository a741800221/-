import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fund_app/utils/ocr/fund_directory.dart';

/// 本地基金全目录匹配器回归。
///
/// 考题来自真机 5 图人工核对基准(expected_key_holdings_by_image.json)
/// 与匹配层历史事故:016873(A) vs 016874(C) 份额错配、
/// QDII 简称改写(易方达标普生物科技指数→人民币)、「ETF联接」省写。
void main() {
  late FundDirectory dir;

  setUpAll(() {
    dir = FundDirectory.instance;
    final json =
        File('assets/data/fund_directory.json').readAsStringSync();
    dir.installFromJsonString(json);
  });

  group('FundDirectory.match 份额分流', () {
    test('OCR 带 C 后缀 → 精确 C 类(广发远见 016874)', () {
      final r = dir.match('广发远见智选混合C');
      expect(r, isNotEmpty);
      expect(r.first.code, '016874');
      expect(r.first.score, greaterThanOrEqualTo(0.93));
    });

    test('OCR 带 A 后缀 → 精确 A 类(广发远见 016873),不得混入 C', () {
      final r = dir.match('广发远见智选混合A');
      expect(r, isNotEmpty);
      expect(r.first.code, '016873');
    });

    test('OCR 无后缀 → C 类优先(散户默认份额)', () {
      final r = dir.match('广发远见智选混合');
      expect(r, isNotEmpty);
      expect(r.first.code, '016874');
    });

    test('A/C 双胞胎同为满分时 C 加分不得被封顶抹掉(金信/财通回归)', () {
      // score 曾 clamp(0,1):完美匹配+C加分 与 完美匹配A 同为 1.00,
      // 目录顺序(A 代码小在前)决定胜负 → 推断成 A 类。
      expect(dir.match('金信精选成长混合').first.code, '018777');
      expect(dir.match('财通科技创新混合').first.code, '008984');
    });
  });

  group('FundDirectory.match OCR 变形容错', () {
    test('QDII 官方简称改写:标普生物科技指数A → 人民币A(161127)', () {
      final r = dir.match('易方达标普生物科技指数A');
      expect(r, isNotEmpty);
      expect(r.first.code, '161127');
    });

    test('「ETF联接」在 OCR 里省写成「联接」仍命中', () {
      final r = dir.match('天弘中证工业有色金属主题联接C');
      expect(r, isNotEmpty);
      expect(r.first.name, contains('有色金属'));
      expect(r.first.name, endsWith('C'));
      expect(r.first.score, greaterThanOrEqualTo(0.86));
    });

    test('华夏中证电网设备主题联接C', () {
      final r = dir.match('华夏中证电网设备主题联接C');
      expect(r, isNotEmpty);
      expect(r.first.name, contains('电网设备'));
      expect(r.first.name, endsWith('C'));
    });

    test('博道上证科创板综合指数增强C', () {
      final r = dir.match('博道上证科创板综合指数增强C');
      expect(r, isNotEmpty);
      expect(r.first.name, contains('科创'));
      expect(r.first.name, endsWith('C'));
      expect(r.first.score, greaterThanOrEqualTo(0.86));
    });

    test('东方阿尔法瑞享混合C', () {
      final r = dir.match('东方阿尔法瑞享混合C');
      expect(r, isNotEmpty);
      expect(r.first.name, contains('阿尔法瑞享'));
      expect(r.first.name, endsWith('C'));
    });
  });

  group('FundDirectory.match 拒判', () {
    test('无关文本不得高分命中', () {
      final r = dir.match('这不是一只基金的名字啊朋友');
      if (r.isNotEmpty) {
        expect(r.first.score, lessThan(0.7));
      }
    });

    test('过短输入返回空', () {
      expect(dir.match('华夏'), isEmpty);
    });
  });
}
