import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';
import '../../domain/entities/fund_entity.dart';
import 'state_views.dart';

/// 基金排行列表组件（复用自旧项目 FundCard）
class FundRankList extends StatelessWidget {
  final List<FundRankItem> items;
  final Function(String code)? onTap;

  const FundRankList({super.key, required this.items, this.onTap});

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: items.length,
      itemBuilder: (context, idx) {
        final item = items[idx];
        return InkWell(
          onTap: () => onTap?.call(item.code),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: AppTheme.surfaceElevated(context),
              border: Border(
                  bottom: BorderSide(color: AppTheme.borderLightOf(context))),
            ),
            child: Row(
              children: [
                SizedBox(
                  width: 30,
                  child: Text(
                    '${idx + 1}',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: idx < 3
                          ? AppTheme.brandOf(context)
                          : AppTheme.textMutedOf(context),
                      fontFeatures: AppTheme.tabularFigures,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${item.code} · ${item.type}',
                        style: TextStyle(
                            fontSize: 11, color: AppTheme.textMutedOf(context)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      item.netValue.toStringAsFixed(4),
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        fontFeatures: AppTheme.tabularFigures,
                      ),
                    ),
                    const SizedBox(height: 2),
                    ChangePill(value: item.dayChange),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
