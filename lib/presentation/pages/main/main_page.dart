import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import '../../../core/di/injection.dart';
import '../../../core/theme/app_theme.dart';
import '../../bloc/home/home_bloc.dart';
import '../../bloc/holdings/holdings_bloc.dart';
import '../../bloc/market/market_bloc.dart';

class MainPage extends StatefulWidget {
  final Widget child;

  const MainPage({super.key, required this.child});

  @override
  State<MainPage> createState() => _MainPageState();
}

class _MainPageState extends State<MainPage> {
  late final HomeBloc _homeBloc;
  late final HoldingsBloc _holdingsBloc;
  late final MarketBloc _marketBloc;

  // 导航：持仓 → 自选 → 行情 → 资讯（自选正式 path=/watchlist）
  static const _routes = ['/holdings', '/watchlist', '/market', '/news'];

  @override
  void initState() {
    super.initState();
    _homeBloc = getIt<HomeBloc>();
    _holdingsBloc = getIt<HoldingsBloc>();
    _marketBloc = getIt<MarketBloc>();
  }

  @override
  void dispose() {
    super.dispose();
  }

  int _currentIndex(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    final idx = _routes.indexWhere((r) => location.startsWith(r));
    return idx < 0 ? 0 : idx;
  }

  void _onTabSelected(int idx) {
    final currentIdx = _currentIndex(context);
    if (currentIdx == 0 && idx != 0) {
      _holdingsBloc.stopAutoRefresh();
    }
    if (currentIdx != 0 && idx == 0) {
      _holdingsBloc.startAutoRefresh();
    }
    context.go(_routes[idx]);
  }

  @override
  Widget build(BuildContext context) {
    final elevated = AppTheme.surfaceElevated(context);
    final brand = AppTheme.brandOf(context);

    return MultiBlocProvider(
      providers: [
        BlocProvider<HomeBloc>.value(value: _homeBloc),
        BlocProvider<HoldingsBloc>.value(value: _holdingsBloc),
        BlocProvider<MarketBloc>.value(value: _marketBloc),
      ],
      child: Scaffold(
        body: widget.child,
        bottomNavigationBar: NavigationBar(
          selectedIndex: _currentIndex(context),
          onDestinationSelected: _onTabSelected,
          backgroundColor: elevated,
          indicatorColor: brand.withValues(alpha: 0.12),
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.account_balance_wallet_outlined),
              selectedIcon: Icon(Icons.account_balance_wallet),
              label: '持仓',
            ),
            NavigationDestination(
              icon: Icon(Icons.star_border),
              selectedIcon: Icon(Icons.star),
              label: '自选',
            ),
            NavigationDestination(
              icon: Icon(Icons.trending_up_outlined),
              selectedIcon: Icon(Icons.trending_up),
              label: '行情',
            ),
            NavigationDestination(
              icon: Icon(Icons.article_outlined),
              selectedIcon: Icon(Icons.article),
              label: '资讯',
            ),
          ],
        ),
      ),
    );
  }
}
