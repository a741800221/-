import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemUiOverlayStyle;

/// 基金宝 Design Tokens — Source: docs/design-system/MASTER.md
///
/// 规则：
/// - 业务页禁止硬编码 Color(0x…) / Colors.white 大面积底
/// - 涨跌色只走 [changeColor] / [changeBgColor]
/// - 数字优先 [tabularFigures]
class AppTheme {
  // ── Brand ──────────────────────────────────────────────────
  static const Color primary = Color(0xFF1989FA);
  static const Color primarySoft = Color(0x1F1989FA); // ~12%

  // ── Signal（A股红涨绿跌）──────────────────────────────────
  static const Color upColor = Color(0xFFE4393C);
  static const Color downColor = Color(0xFF18A058);
  static const Color flatColor = Color(0xFF999999);
  static const Color upBg = Color(0x1AE4393C);
  static const Color downBg = Color(0x1A18A058);
  static const Color flatBg = Color(0x14999999);

  // ── Surface / Text / Border（Light 常量，兼容旧引用）────
  static const Color bgPrimary = Color(0xFFF2F3F5); // surface.page
  static const Color bgSecondary = Color(0xFFFFFFFF); // surface.elevated
  static const Color bgCard = Color(0xFFFFFFFF); // surface.card
  static const Color tableHeaderBg = Color(0xFFFAFAFA);
  static const Color textPrimary = Color(0xFF1A1A1A);
  static const Color textSecondary = Color(0xFF666666);
  static const Color textMuted = Color(0xFF999999);
  static const Color textDisabled = Color(0xFFBBBBBB);
  static const Color textInverse = Color(0xFFFFFFFF);
  static const Color borderColor = Color(0xFFEEEEEE);
  static const Color borderLight = Color(0xFFF0F0F0);

  // ── Status（非涨跌）───────────────────────────────────────
  static const Color statusSuccess = Color(0xFF18A058);
  static const Color statusWarning = Color(0xFFE6A23C);
  static const Color statusError = Color(0xFFEE0A24);
  static const Color statusInfo = primary;
  static const Color statusSuccessSoft = Color(0x1F18A058);
  static const Color statusWarningSoft = Color(0x1FE6A23C);
  static const Color statusErrorSoft = Color(0x1FEE0A24);

  // ── Dark（中性灰阶金融风，禁蓝紫科技面）──────────────
  // page < elevated < card；层次只靠灰阶，不靠色相
  static const Color darkBg = Color(0xFF0B0B0C); // surface.page
  static const Color darkSurface = Color(0xFF161618); // AppBar / 底栏 / 汇总
  static const Color darkCard = Color(0xFF1C1C1E); // 卡片 / 行
  static const Color darkTableHeader = Color(0xFF141416);
  static const Color darkBorder = Color(0xFF2C2C2E);
  static const Color darkBorderLight = Color(0xFF232326);
  static const Color darkTextPrimary = Color(0xFFF5F5F7);
  static const Color darkTextSecondary = Color(0xFFA1A1A6);
  static const Color darkTextMuted = Color(0xFF8E8E93);
  static const Color darkTextDisabled = Color(0xFF636366);
  static const Color darkPrimary = Color(0xFF0A84FF); // 系统级信任蓝，不偏紫
  static const Color darkUp = Color(0xFFFF453A);
  static const Color darkDown = Color(0xFF32D74B);

  // ── Radius / Space ───────────────────────────────────────
  static const double radiusSm = 4;
  static const double radiusMd = 8;
  static const double radiusLg = 12;
  static const double radiusPill = 999;
  static const double radiusSheet = 16;

  static const List<FontFeature> tabularFigures = [
    FontFeature.tabularFigures(),
  ];

  static List<BoxShadow> cardShadow(Brightness brightness) {
    if (brightness == Brightness.dark) return const [];
    return [
      BoxShadow(
        color: const Color(0xFF000000).withValues(alpha: 0.03),
        blurRadius: 8,
        offset: const Offset(0, 2),
      ),
    ];
  }

  // ── Theme-aware resolvers ─────────────────────────────────
  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color surfacePage(BuildContext context) =>
      isDark(context) ? darkBg : bgPrimary;

  static Color surfaceElevated(BuildContext context) =>
      isDark(context) ? darkSurface : bgSecondary;

  static Color surfaceCard(BuildContext context) =>
      isDark(context) ? darkCard : bgCard;

  static Color surfaceTableHeader(BuildContext context) =>
      isDark(context) ? darkTableHeader : tableHeaderBg;

  static Color textPrimaryOf(BuildContext context) =>
      isDark(context) ? darkTextPrimary : textPrimary;

  static Color textSecondaryOf(BuildContext context) =>
      isDark(context) ? darkTextSecondary : textSecondary;

  static Color textMutedOf(BuildContext context) =>
      isDark(context) ? darkTextMuted : textMuted;

  static Color textDisabledOf(BuildContext context) =>
      isDark(context) ? darkTextDisabled : textDisabled;

  static Color textInverseOf(BuildContext context) => textInverse;

  static Color borderOf(BuildContext context) =>
      isDark(context) ? darkBorder : borderColor;

  static Color borderLightOf(BuildContext context) =>
      isDark(context) ? darkBorderLight : borderLight;

  static Color brandOf(BuildContext context) =>
      isDark(context) ? darkPrimary : primary;

  static Color signalUpOf(BuildContext context) =>
      isDark(context) ? darkUp : upColor;

  static Color signalDownOf(BuildContext context) =>
      isDark(context) ? darkDown : downColor;

  static Color changeColorOf(BuildContext context, double? value) {
    if (value == null || value == 0) {
      return isDark(context) ? darkTextMuted : flatColor;
    }
    return value > 0 ? signalUpOf(context) : signalDownOf(context);
  }

  /// 涨跌弱底（pill / 汇总卡）
  static Color changeBgColorOf(BuildContext context, double? value) {
    if (value == null || value == 0) {
      return isDark(context) ? const Color(0x148E8E93) : flatBg;
    }
    final c = value > 0 ? signalUpOf(context) : signalDownOf(context);
    return c.withValues(alpha: isDark(context) ? 0.16 : 0.10);
  }

  // ── ThemeData ─────────────────────────────────────────────
  static ThemeData get light => _buildTheme(Brightness.light);
  static ThemeData get dark => _buildTheme(Brightness.dark);

  static ThemeData _buildTheme(Brightness brightness) {
    final isDarkMode = brightness == Brightness.dark;
    final bg = isDarkMode ? darkBg : bgPrimary;
    final surface = isDarkMode ? darkSurface : bgSecondary;
    final card = isDarkMode ? darkCard : bgCard;
    final border = isDarkMode ? darkBorder : borderColor;
    final text = isDarkMode ? darkTextPrimary : textPrimary;
    final textSec = isDarkMode ? darkTextSecondary : textSecondary;
    final brand = isDarkMode ? darkPrimary : primary;
    final cardShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(radiusLg),
      side: BorderSide(color: border, width: 0.5),
    );

    // 禁用 fromSeed：会把 surface 拉向紫/蓝色相，破坏中性金融暗色
    final scheme = ColorScheme(
      brightness: brightness,
      primary: brand,
      onPrimary: textInverse,
      secondary: brand,
      onSecondary: textInverse,
      error: statusError,
      onError: textInverse,
      surface: surface,
      onSurface: text,
      surfaceContainerHighest: card,
      outline: border,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      appBarTheme: AppBarTheme(
        backgroundColor: surface,
        foregroundColor: text,
        elevation: 0,
        scrolledUnderElevation: 0,
        centerTitle: true,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: isDarkMode
            ? SystemUiOverlayStyle.light.copyWith(
                statusBarColor: Colors.transparent)
            : SystemUiOverlayStyle.dark.copyWith(
                statusBarColor: Colors.transparent),
      ),
      cardTheme: CardThemeData(
        color: card,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        shape: cardShape,
      ),
      dividerTheme: DividerThemeData(
        color: border,
        thickness: 0.5,
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(radiusSheet),
          ),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surface,
        indicatorColor: brand.withValues(alpha: 0.12),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: brand,
            );
          }
          return TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w400,
            color: textSec,
          );
        }),
      ),
      textTheme: TextTheme(
        headlineLarge:
            TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: text),
        headlineMedium:
            TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: text),
        titleLarge:
            TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: text),
        titleMedium:
            TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: text),
        titleSmall:
            TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: text),
        bodyLarge: TextStyle(fontSize: 16, color: text),
        bodyMedium: TextStyle(fontSize: 14, color: text),
        bodySmall: TextStyle(fontSize: 12, color: textSec),
        labelLarge: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    );
  }

  /// 涨跌主色（无 context 时用 light token；有 context 请用 [changeColorOf]）
  static Color changeColor(double? value) {
    if (value == null || value == 0) return flatColor;
    return value > 0 ? upColor : downColor;
  }

  static Color changeBgColor(double? value) {
    if (value == null || value == 0) return flatBg;
    return value > 0 ? upBg : downBg;
  }

  static String formatPercent(double? value, {bool withSign = true}) {
    if (value == null) return '--';
    final sign = withSign && value > 0 ? '+' : '';
    return '$sign${value.toStringAsFixed(2)}%';
  }

  /// 金额带符号（不含 ¥），用于收益列
  static String formatSignedMoney(double? value) {
    if (value == null) return '--';
    if (value > 0) return '+${value.toStringAsFixed(2)}';
    return value.toStringAsFixed(2);
  }

  static String formatMoney(double? value, {String prefix = '¥'}) {
    if (value == null) return '--';
    return '$prefix${value.toStringAsFixed(2)}';
  }

  static String formatNetValue(double? value) {
    if (value == null || value <= 0) return '--';
    return value.toStringAsFixed(4);
  }

  static String formatTime(String? timeStr) {
    if (timeStr == null || timeStr.isEmpty) return '--';
    final parts = timeStr.split(' ');
    return parts.length > 1 ? parts[1] : timeStr;
  }

  static String formatDate(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return '--';
    final parts = dateStr.split('-');
    if (parts.length >= 3) return '${parts[1]}-${parts[2]}';
    return dateStr;
  }
}
