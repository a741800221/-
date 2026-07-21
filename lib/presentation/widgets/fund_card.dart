import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import 'state_views.dart';

/// 可复用的基金卡片（按 fintech 设计规范）
///
/// 设计原则：
/// - 数据密度优先：紧凑布局，一屏多放
/// - 色彩即信号：涨跌色只用在净值数字与涨跌 pill 上
/// - 中性基底 + 高对比数据 + 精确强调色
/// - 等宽数字对齐；颜色全部走 AppTheme token（含暗色）
class FundCard extends StatelessWidget {
  const FundCard({
    super.key,
    required this.name,
    required this.code,
    required this.value,
    required this.changePercent,
    this.subtitle,
    this.sourceLabel,
    this.isNavSource = false,
    this.onTap,
    this.onLongPress,
  });

  /// 基金名称（为空时回退显示代码）
  final String name;

  /// 基金代码
  final String code;

  /// 主数值（估算净值 / 净值），已格式化的字符串
  final String? value;

  /// 涨跌幅百分比数值（用于颜色与符号），单位 %
  final double? changePercent;

  /// 副标题（如估值时间），可空
  final String? subtitle;

  /// 数据源标签文字（如「净值」「估值」），为空则不显示
  final String? sourceLabel;

  /// 数据源是否为净值（影响 chip 配色：净值 brand / 估值 warning）
  final bool isNavSource;

  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final changeColor = AppTheme.changeColorOf(context, changePercent);
    final card = AppTheme.surfaceCard(context);
    final primaryText = AppTheme.textPrimaryOf(context);
    final muted = AppTheme.textMutedOf(context);
    final brightness = Theme.of(context).brightness;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: card,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        boxShadow: AppTheme.cardShadow(brightness),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              name.isEmpty ? code : name,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: primaryText,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (sourceLabel != null) ...[
                            const SizedBox(width: 8),
                            _SourceChip(
                              label: sourceLabel!,
                              isNav: isNavSource,
                            ),
                          ],
                        ],
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          Text(
                            code,
                            style: TextStyle(
                              fontSize: 12,
                              color: muted,
                            ),
                          ),
                          if (subtitle != null && subtitle!.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              subtitle!,
                              style: TextStyle(
                                fontSize: 11,
                                color: muted,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      value ?? '--',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: changeColor,
                        fontFeatures: AppTheme.tabularFigures,
                      ),
                    ),
                    const SizedBox(height: 5),
                    ChangePill(value: changePercent, fontSize: 12.5),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 数据源 chip：净值（brand）/ 估值（warning）
class _SourceChip extends StatelessWidget {
  const _SourceChip({required this.label, required this.isNav});

  final String label;
  final bool isNav;

  @override
  Widget build(BuildContext context) {
    final color =
        isNav ? AppTheme.brandOf(context) : AppTheme.statusWarning;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w600,
          color: color,
        ),
      ),
    );
  }
}
