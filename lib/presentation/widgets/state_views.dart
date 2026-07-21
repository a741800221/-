import 'package:flutter/material.dart';
import '../../core/theme/app_theme.dart';

/// 全 App 统一的空态 / 错误态 / 涨跌信号组件。
///
/// 设计基准来自持仓页 P0：图标 + 文案 + 药丸主按钮，克制、留白、走 token。
/// 各 Tab（自选 / 行情 / 资讯）统一引用这里，不再各写各的 96px 大圆圈 + Material 按钮。

/// 药丸主操作按钮（brand 底、反色字）
class PillButton extends StatelessWidget {
  const PillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
  });

  final String label;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final brand = AppTheme.brandOf(context);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
        decoration: BoxDecoration(
          color: brand,
          borderRadius: BorderRadius.circular(AppTheme.radiusPill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 16, color: AppTheme.textInverse),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: const TextStyle(
                fontSize: 13,
                color: AppTheme.textInverse,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 次级文字操作（如「截图导入」），brand 色纯文字
class TextAction extends StatelessWidget {
  const TextAction({super.key, required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 13,
          color: AppTheme.brandOf(context),
          fontWeight: FontWeight.w500,
        ),
      ),
    );
  }
}

/// 统一空态：图标 + 标题 +（可选副文案）+（可选主/次操作）
class EmptyStateView extends StatelessWidget {
  const EmptyStateView({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.primaryLabel,
    this.onPrimary,
    this.primaryIcon,
    this.secondaryLabel,
    this.onSecondary,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final IconData? primaryIcon;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.textMutedOf(context);
    final disabled = AppTheme.textDisabledOf(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: disabled),
          const SizedBox(height: 12),
          Text(title, style: TextStyle(fontSize: 14, color: muted)),
          if (subtitle != null) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Text(
                subtitle!,
                style: TextStyle(fontSize: 12, color: disabled),
                textAlign: TextAlign.center,
              ),
            ),
          ],
          if (primaryLabel != null && onPrimary != null) ...[
            const SizedBox(height: 16),
            PillButton(
              label: primaryLabel!,
              onTap: onPrimary!,
              icon: primaryIcon,
            ),
          ],
          if (secondaryLabel != null && onSecondary != null) ...[
            const SizedBox(height: 12),
            TextAction(label: secondaryLabel!, onTap: onSecondary!),
          ],
        ],
      ),
    );
  }
}

/// 统一错误态：cloud_off + 「加载失败」+ 具体信息 + 重试药丸
class ErrorStateView extends StatelessWidget {
  const ErrorStateView({
    super.key,
    required this.message,
    required this.onRetry,
    this.title = '加载失败',
  });

  final String message;
  final VoidCallback onRetry;
  final String title;

  @override
  Widget build(BuildContext context) {
    final muted = AppTheme.textMutedOf(context);
    final disabled = AppTheme.textDisabledOf(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.cloud_off, size: 48, color: disabled),
          const SizedBox(height: 12),
          Text(title, style: TextStyle(fontSize: 14, color: muted)),
          const SizedBox(height: 4),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 40),
            child: Text(
              message,
              style: TextStyle(fontSize: 11, color: disabled),
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(height: 16),
          PillButton(label: '重试', onTap: onRetry),
        ],
      ),
    );
  }
}

/// 统一涨跌 pill：▲/▼/– + 百分比，颜色走 changeColorOf（暗色安全）。
/// value 单位为 %。
class ChangePill extends StatelessWidget {
  const ChangePill({
    super.key,
    required this.value,
    this.prefix,
    this.fontSize = 12,
  });

  final double? value;
  final String? prefix;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final fg = AppTheme.changeColorOf(context, value);
    final bg = AppTheme.changeBgColorOf(context, value);
    final v = value ?? 0;
    final arrow = v > 0
        ? '▲'
        : v < 0
            ? '▼'
            : '–';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(AppTheme.radiusPill),
      ),
      child: Text(
        '${prefix ?? ''}$arrow ${AppTheme.formatPercent(value)}',
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          color: fg,
          fontFeatures: AppTheme.tabularFigures,
          height: 1.2,
        ),
      ),
    );
  }
}

/// 中性分段选择器：涨跌红绿只留给数据，控件本身用中性底。
/// 选中项 = 卡片底 + 主文字加粗；未选中 = 透明底次级文字。
/// 用于行情页涨幅/跌幅榜切换、导入页操作类型等。
class NeutralSegmented extends StatelessWidget {
  const NeutralSegmented({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    this.compact = false,
  });

  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final track = AppTheme.isDark(context)
        ? AppTheme.darkTableHeader
        : AppTheme.bgPrimary;
    final thumb = AppTheme.surfaceCard(context);
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: track,
        borderRadius: BorderRadius.circular(AppTheme.radiusMd + 3),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding:
                      EdgeInsets.symmetric(vertical: compact ? 5 : 7),
                  decoration: BoxDecoration(
                    color: i == selectedIndex ? thumb : Colors.transparent,
                    borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                    boxShadow: i == selectedIndex
                        ? AppTheme.cardShadow(Theme.of(context).brightness)
                        : null,
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    labels[i],
                    style: TextStyle(
                      fontSize: compact ? 12 : 13,
                      fontWeight: i == selectedIndex
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: i == selectedIndex
                          ? AppTheme.textPrimaryOf(context)
                          : AppTheme.textSecondaryOf(context),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 左对齐小节标题（页内分区），可带尾部动作。
class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w700,
              color: AppTheme.textPrimaryOf(context),
            ),
          ),
          const Spacer(),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}
