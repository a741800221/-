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
