import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../../domain/repositories/fund_repository.dart';
import '../../../core/di/injection.dart';
import '../../widgets/state_views.dart';

class NewsPage extends StatefulWidget {
  const NewsPage({super.key});

  @override
  State<NewsPage> createState() => _NewsPageState();
}

class _NewsPageState extends State<NewsPage>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;
  final Map<String, List<NewsItem>> _cachedNews = {};
  final Map<String, String?> _cachedErrors = {};
  bool _loading = true;

  static const _categories = [
    ('102', '快讯'),
    ('103', '股票'),
    ('104', '基金'),
    ('101', '全球'),
    ('105', '商品'),
  ];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _categories.length, vsync: this);
    _tabController.addListener(_onTabChanged);
    _loadNews(_categories.first.$1);
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    super.dispose();
  }

  void _onTabChanged() {
    if (_tabController.indexIsChanging) return;
    final category = _categories[_tabController.index].$1;
    if (!_cachedNews.containsKey(category)) {
      _loadNews(category);
    }
  }

  Future<void> _loadNews(String category) async {
    if (!_cachedNews.containsKey(category)) {
      setState(() => _loading = true);
    }
    try {
      final repo = getIt<FundRepository>();
      final news =
          await repo.fetchFinanceNews(pageSize: 30, category: category);
      setState(() {
        _cachedNews[category] = news;
        _cachedErrors.remove(category);
        _loading = false;
      });
    } catch (e) {
      debugPrint('[NewsPage] load error: $e');
      setState(() {
        _cachedErrors[category] = e.toString();
        _loading = false;
      });
    }
  }

  Future<void> _onRefresh(String category) async {
    try {
      final repo = getIt<FundRepository>();
      final news =
          await repo.fetchFinanceNews(pageSize: 30, category: category);
      setState(() {
        _cachedNews[category] = news;
        _cachedErrors.remove(category);
      });
    } catch (e) {
      debugPrint('[NewsPage] refresh error: $e');
      setState(() {
        _cachedErrors[category] = e.toString();
      });
    }
  }

  Future<void> _openUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri != null && await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  /// 摘要去重：接口摘要常以 `【标题】` 或标题原文起头，重复卡片标题。
  /// 展示时剥掉这段与标题重复的前缀；剥完为空则返回 null（隐藏摘要行）。
  static String? _displaySummary(String title, String? digest) {
    final t = title.trim();
    var d = (digest ?? '').trim();
    if (d.isEmpty) return null;

    if (d.startsWith('【')) {
      final end = d.indexOf('】');
      if (end != -1 && d.substring(1, end).trim() == t) {
        d = d.substring(end + 1).trim();
      }
    } else if (t.isNotEmpty && d.startsWith(t)) {
      d = d.substring(t.length).trim();
    }

    // 去掉剥离后残留的前导分隔符。
    d = d.replaceFirst(RegExp(r'^[\s：:，,、。]+'), '').trim();
    return d.isEmpty ? null : d;
  }

  /// 绝对时间（2026-07-21 08:45:40）→ 相对展示。纯展示，不改数据。
  static String _relativeTime(String raw) {
    final dt = DateTime.tryParse(raw);
    if (dt == null) return raw;

    final now = DateTime.now();
    final diff = now.difference(dt);
    if (diff.inMinutes < 1) return '刚刚';
    if (diff.inMinutes < 60) return '${diff.inMinutes}分钟前';
    if (diff.inHours < 24) return '${diff.inHours}小时前';

    final today = DateTime(now.year, now.month, now.day);
    final that = DateTime(dt.year, dt.month, dt.day);
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    if (today.difference(that).inDays == 1) return '昨天 $hh:$mm';

    final mo = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    return '$mo-$dd';
  }

  @override
  Widget build(BuildContext context) {
    final brand = AppTheme.brandOf(context);
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: 48,
        title: Text(
          '财经资讯',
          style: TextStyle(
            fontSize: 17,
            fontWeight: FontWeight.w600,
            color: AppTheme.textPrimaryOf(context),
          ),
        ),
        bottom: TabBar(
          controller: _tabController,
          isScrollable: true,
          tabAlignment: TabAlignment.start,
          labelColor: brand,
          unselectedLabelColor: AppTheme.textMutedOf(context),
          indicatorColor: brand,
          indicatorSize: TabBarIndicatorSize.label,
          indicatorWeight: 2,
          dividerColor: AppTheme.borderOf(context),
          labelPadding: const EdgeInsets.symmetric(horizontal: 14),
          labelStyle:
              const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          unselectedLabelStyle: const TextStyle(fontSize: 14),
          tabs: _categories.map((c) => Tab(text: c.$2)).toList(),
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: _categories.map((c) => _buildNewsList(c.$1)).toList(),
      ),
    );
  }

  Widget _buildNewsList(String category) {
    final news = _cachedNews[category];

    if (_loading && news == null) {
      return const Center(child: CircularProgressIndicator());
    }

    final error = _cachedErrors[category];
    if (error != null && (news == null || news.isEmpty)) {
      return _buildErrorView(category, error);
    }

    if (news == null || news.isEmpty) {
      return const EmptyStateView(
        icon: Icons.article_outlined,
        title: '暂无资讯',
      );
    }

    return RefreshIndicator(
      onRefresh: () => _onRefresh(category),
      child: ListView.separated(
        padding: const EdgeInsets.all(12),
        itemCount: news.length,
        separatorBuilder: (_, __) => const SizedBox(height: 8),
        itemBuilder: (context, idx) {
          final item = news[idx];
          final summary = _displaySummary(item.title, item.digest);

          return InkWell(
            onTap: () => _openUrl(item.url),
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            child: Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard(context),
                borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                boxShadow: AppTheme.cardShadow(Theme.of(context).brightness),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: AppTheme.textPrimaryOf(context),
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (summary != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      summary,
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: AppTheme.textSecondaryOf(context),
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppTheme.borderLightOf(context),
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusSm),
                        ),
                        child: Text(
                          item.source,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppTheme.textSecondaryOf(context),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _relativeTime(item.time),
                        style: TextStyle(
                          fontSize: 11,
                          color: AppTheme.textMutedOf(context),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildErrorView(String category, String msg) {
    return ErrorStateView(
      message: msg,
      onRetry: () => _loadNews(category),
    );
  }
}
