# 信息架构与路由对照表

> 规范源：`docs/design-system/MASTER.md`  
> 日期：2026-07-13  
> 代码：`lib/core/router/`（以实际 router 文件为准）

---

## 1. 目标 Sitemap

```
基金宝
├── Tab 持仓      /holdings          ★ initialLocation
├── Tab 自选      /watchlist         (原 / + WatchlistPage)
├── Tab 市场      /market
│     └── 可选：资讯模块内嵌，不占一级
├── Tab 我的      /me                设置/交易/关于（推荐）
│     或过渡：无 Tab，AppBar 齿轮 → /settings
│
├── 基金详情      /detail/:code
├── 板块详情      /sector/:code
├── 搜索          /search
├── 截图导入      /import
├── 收益分析      /analysis
├── 交易记录      /trades
├── 设置          /settings
│
└── 隐藏空壳      /compare /backtest /filter /reminder
```

---

## 2. 路由对照（现状 → 目标）

| 现状 path | 现状 name | 现状页面 | 目标 path | 目标 name | 动作 |
|-----------|-----------|----------|-----------|-----------|------|
| `/holdings` | holdings | HoldingsPage | 同 | holdings | **保持默认首页** |
| `/` | home | WatchlistPage | `/watchlist` | watchlist | 改 path+name；Tab 仍「自选」 |
| `/market` | market | MarketPage | 同 | market | 保持；文案可改「市场」 |
| `/news` | news | NewsPage | 同或并入 market | news | 过渡保留；目标并入市场 |
| `/detail/:code` | detail | FundDetailPage | 同 | detail | 首屏+Tab 改版 |
| `/sector/:code` | sector | SectorPage | 同 | sector | 保持 |
| `/search` | search | SearchPage | 同 | search | 保持 |
| `/import` | import | ScreenshotImportPage | 同 | import | 保持 |
| `/analysis` | analysis | AnalysisPage | 同 | analysis | 持仓底栏露出 |
| `/trades` | trades | TradesPage | 同 | trades | 持仓/我的露出 |
| `/settings` | settings | SettingsPage | 同 | settings | 稳定入口 |
| `/compare` | compare | 占位 | 同 | compare | **UI 入口移除** |
| `/backtest` | backtest | 占位 | 同 | backtest | **UI 入口移除** |
| `/filter` | filter | 占位 | 同 | filter | **UI 入口移除** |
| `/reminder` | reminder | 占位 | 同 | reminder | **UI 入口移除** |

`HomePage`（聚合）：无 Tab 入口；标记 deprecated，避免再链入。

---

## 3. Tab 配置对照

### 现状（Shell）

| Index | 文案 | location |
|-------|------|----------|
| 0 | 持仓 | /holdings |
| 1 | 自选 | / |
| 2 | 行情 | /market |
| 3 | 资讯 | /news |

### 目标推荐

| Index | 文案 | location |
|-------|------|----------|
| 0 | 持仓 | /holdings |
| 1 | 自选 | /watchlist |
| 2 | 市场 | /market |
| 3 | 我的 | /me → 内嵌设置能力 |

### 最小改动过渡

| Index | 文案 | location | 额外 |
|-------|------|----------|------|
| 0 | 持仓 | /holdings | AppBar + 设置 |
| 1 | 自选 | /watchlist | AppBar + 设置 |
| 2 | 行情 | /market | — |
| 3 | 资讯 | /news | — |

---

## 4. 关键用户任务路径

| 任务 | 现状 | 目标 |
|------|------|------|
| 看亏赚 | 开 App → 持仓 | 同；汇总增强持有 |
| 加持仓 | 持仓 + → 搜索 | 同；空态双 CTA |
| 截图导入 | 持仓扫码 | 同；空态露出 |
| 看详情 | 行 tap | 同；首屏信息前置 |
| 加自选 | 自选 FAB / 详情星标空 | 详情星标接通 |
| 收益分析 | 入口弱 | 持仓底栏 |
| 交易记录 | 入口弱 | 持仓底栏或我的 |
| 改主题 | 设置难找 | 我的 Tab 或齿轮 |
| 回测/对比 | 可能进空页 | **不可进** |

---

## 5. 设置页 IA

| 项 | 目标 |
|----|------|
| 主题模式 | 保留可用 |
| 通知/同步/缓存/备份/语言等空回调 | **隐藏** 或 「即将推出」禁用 |
| 关于 | 产品名「基金宝」+ 版本 |
| 交易记录 | 可从设置进入（双入口 OK） |

---

## 6. 入口显隐矩阵

| 功能 | 持仓 AppBar | 持仓底栏 | 自选 | 我的/设置 | 详情 |
|------|-------------|----------|------|-----------|------|
| 导入 | ✓ | 空态可 | — | — | — |
| 添加持仓 | ✓ | 空态可 | — | — | 无持仓 CTA |
| 搜索 | ✓（添加） | — | FAB | — | 不放假搜索 |
| 分析 | — | ✓ | — | ✓ | — |
| 交易 | — | ✓ | — | ✓ | more 菜单可选 |
| 设置 | ✓ 过渡 | — | ✓ 过渡 | ✓ | — |
| 自选星标 | — | — | — | — | ✓ 真 |
| 回测对比筛选提醒 | ✗ | ✗ | ✗ | ✗ | ✗ |

---

## 7. 开发改动清单（路由/IA）

1. `initialLocation` 保持 `/holdings`  
2. 自选 path `/` → `/watchlist`，redirect `/` → `/holdings` 或 `/watchlist` 二选一（推荐 `/` redirect → `/holdings`）  
3. Shell routes 同步  
4. 全局搜索 `context.push('/compare'|backtest|filter|reminder)` 与 UI 入口删除  
5. HomePage 引用清除  
6. 设置空开关隐藏  
7. 详情路由可选 `?from=holdings|watchlist|market` 供默认 Tab  

---

## 8. 验收

- [ ] 新用户找不到空壳页  
- [ ] 设置 2 步内可达  
- [ ] 自选路由名与产品一致  
- [ ] 持仓仍是默认首页  
- [ ] 详情/分析/导入/搜索主路径无死链

---

## 9. 2026-07-13 安全收口记录

**选择：删除无引用占位页文件，路由深链保留「即将推出」兜底。**

| 项 | 处理 |
|----|------|
| ComparePage / BacktestPage / FilterPage / ReminderPage | 已迁出 lib/ → docs/design-system/archived-placeholder-pages/ |
| /compare /backtest /filter /reminder | **保留**，_comingSoonPage 统一文案 |
| UI 入口 | 已无 push/go 引用 |
| 不做 | 全站暗色硬编码扫尾（风险面大，另开刀） |

验收：主路径无死链；误开空壳 path 只见「即将推出」；无未使用假页源码干扰实现。

### 补充：HomePage 归档（2026-07-13）

- lib/presentation/pages/home/home_page.dart 已迁至 docs/design-system/archived-placeholder-pages/home_page.dart
- 原因：Shell 已用 WatchlistPage + /watchlist，HomePage 无路由引用，保留易误改
- 行为：无用户可见变化；搜索 sheet 仍独立可用