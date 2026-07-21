import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../../../core/theme/app_theme.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  // 0=跟随系统, 1=浅色, 2=深色
  late int _themeIndex;

  static const _themeOptions = ['跟随系统', '浅色', '深色'];
  static const _themeModes = [
    ThemeMode.system,
    ThemeMode.light,
    ThemeMode.dark
  ];

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ThemeModeNotifier.of(context).value;
    _themeIndex = _themeModes.indexOf(current);
    if (_themeIndex < 0) _themeIndex = 0;
  }

  void _setTheme(int index) {
    setState(() => _themeIndex = index);
    ThemeModeNotifier.of(context).value = _themeModes[index];
  }

  @override
  Widget build(BuildContext context) {
    final page = AppTheme.surfacePage(context);
    final muted = AppTheme.textMutedOf(context);
    final secondary = AppTheme.textSecondaryOf(context);

    return Scaffold(
      backgroundColor: page,
      appBar: AppBar(title: const Text('设置')),
      body: ListView(
        children: [
          const SizedBox(height: 12),
          _buildSection('通用', [
            _buildThemeTile(),
          ]),
          _buildSection('账户与数据', [
            _buildTile(
              Icons.receipt_long_outlined,
              '交易记录',
              () => context.push('/trades'),
              trailing: const Icon(Icons.chevron_right, size: 18),
            ),
            _buildTile(
              Icons.pie_chart_outline,
              '收益分析',
              () => context.push('/analysis'),
              trailing: const Icon(Icons.chevron_right, size: 18),
            ),
          ]),
          _buildSection('其他', [
            _buildTile(
              Icons.info_outline,
              '关于基金宝',
              null,
              trailing: Text(
                'v1.0.0',
                style: TextStyle(fontSize: 13, color: muted),
              ),
            ),
            // 未实现能力：禁用展示，不提供假可点
            _buildComingSoonTile(Icons.notifications_outlined, '通知提醒'),
            _buildComingSoonTile(Icons.sync, '同步数据'),
            _buildComingSoonTile(Icons.delete_outline, '清除缓存'),
            _buildComingSoonTile(Icons.backup_outlined, '备份与恢复'),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 40),
            child: Text(
              '空壳功能入口已下线。主题切换与交易/分析为当前可用能力。',
              style: TextStyle(fontSize: 12, color: secondary, height: 1.5),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThemeTile() {
    final brand = AppTheme.brandOf(context);
    final border = AppTheme.borderOf(context);
    final primary = AppTheme.textPrimaryOf(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Divider(height: 1, color: border),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(Icons.palette_outlined, color: brand, size: 22),
              const SizedBox(width: 12),
              Text(
                '主题模式',
                style: TextStyle(fontSize: 16, color: primary),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // 窄屏（如 540 宽模拟器）横排会溢出：标签与分段器改为上下布局
          LayoutBuilder(
            builder: (context, constraints) {
              return SizedBox(
                width: constraints.maxWidth,
                child: SegmentedButton<int>(
                  segments: List.generate(
                    3,
                    (i) => ButtonSegment<int>(
                      value: i,
                      label: Text(
                        _themeOptions[i],
                        style: const TextStyle(fontSize: 12),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  selected: {_themeIndex},
                  onSelectionChanged: (v) => _setTheme(v.first),
                  showSelectedIcon: false,
                  style: ButtonStyle(
                    visualDensity: VisualDensity.compact,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: WidgetStateProperty.all(
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 12),
          Divider(height: 1, color: border),
        ],
      ),
    );
  }

  Widget _buildSection(String title, List<Widget> tiles) {
    final secondary = AppTheme.textSecondaryOf(context);
    final card = AppTheme.surfaceCard(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Text(
            title,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: secondary,
            ),
          ),
        ),
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: card,
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          ),
          child: Column(children: tiles),
        ),
      ],
    );
  }

  Widget _buildTile(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    required Widget trailing,
  }) {
    final brand = AppTheme.brandOf(context);
    return ListTile(
      leading: Icon(icon, color: brand, size: 22),
      title: Text(label),
      trailing: trailing,
      onTap: onTap,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      ),
    );
  }

  Widget _buildComingSoonTile(IconData icon, String label) {
    final disabled = AppTheme.textDisabledOf(context);
    final muted = AppTheme.textMutedOf(context);
    return ListTile(
      leading: Icon(icon, color: disabled, size: 22),
      title: Text(label, style: TextStyle(color: muted)),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: AppTheme.borderLightOf(context),
          borderRadius: BorderRadius.circular(AppTheme.radiusSm),
        ),
        child: Text(
          '即将推出',
          style: TextStyle(fontSize: 11, color: muted),
        ),
      ),
      enabled: false,
    );
  }
}

/// 全局主题模式通知器（方便任意页面切换）
class ThemeModeNotifier extends InheritedNotifier<ValueNotifier<ThemeMode>> {
  const ThemeModeNotifier({
    super.key,
    required ValueNotifier<ThemeMode> notifier,
    required super.child,
  }) : super(notifier: notifier);

  static ValueNotifier<ThemeMode> of(BuildContext context) {
    final widget =
        context.dependOnInheritedWidgetOfExactType<ThemeModeNotifier>();
    assert(widget != null, 'No ThemeModeNotifier found in context');
    return widget!.notifier!;
  }
}
