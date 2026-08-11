# FundRadar / 基金宝 — Design System MASTER

> Source of Truth。页面实现只消费本文 token 与组件契约。  
> 产品：Flutter 基金实时估值 + 持仓分析  
> 日期：2026-07-13  
> 范围：Token / 组件 / 用词 / 暗色 / 反模式（不含 OCR、不含技术债实现细节）

---

## 1. 产品设计原则

1. **持仓优先**：打开 App 的第一任务是「今天亏赚多少」
2. **数据密度优先**：一屏多信息，但层级必须清楚
3. **色彩即信号**：涨跌色只用于数字与 pill，不做装饰色块
4. **中性底 + 高对比数字**：背景克制，数字醒目
5. **等宽数字**：金额/净值/百分比纵向可扫读
6. **时间语义诚实**：估算 ≠ 净值；「当日走势」必须真是当日数据
7. **不展示空壳**：没有功能的入口不出现或明确「即将推出」
8. **暗色一等公民**：禁止业务页写死 Colors.white / Color(0xFF1A1A1A)\n9. **暗色中性灰阶**：page/card/elevated 只用灰阶分层，禁止蓝紫科技面（#1A1A2E / #16213E 已废弃）

---

## 2. 品牌与主题

| 项 | 决策 |
|----|------|
| 对用户产品名 | **基金宝**（设置 About、启动标题统一） |
| 工程/文档名 | FundRadar 可保留 |
| 主色 | `#1989FA`（信任蓝，金融工具） |
| 涨跌 | A 股惯例：**红涨绿跌** |
| 字体 | 系统默认 + **强制 tabular figures** 用于数字 |
| 风格 | Clean fintech / 中性卡片 / 低阴影 |

---

## 3. Color Tokens

实现映射建议：扩展 `AppTheme`，禁止页面硬编码 hex。

### 3.1 Brand

| Token | Light | Dark | 用途 |
|-------|-------|------|------|
| `brand.primary` | `#1989FA` | `#0A84FF` | 主按钮、选中、链接 |
| `brand.primarySoft` | `#1989FA` @12% | `#3D9AFC` @16% | 选中底、弱强调 |

### 3.2 Signal（涨跌 — 唯一合法着色入口）

| Token | Light | Dark | 用途 |
|-------|-------|------|------|
| `signal.up` | `#E4393C` | `#FF453A` | 涨 |
| `signal.down` | `#18A058` | `#32D74B` | 跌 |
| `signal.flat` | `#999999` | `#8A8A8A` | 平 / 无数据中性 |
| `signal.upBg` | up @10% | up @16% | pill 底 |
| `signal.downBg` | down @10% | down @16% | pill 底 |
| `signal.flatBg` | `#999999` @10% | `#8A8A8A` @12% | pill 底 |

**规则：**

- `change == 0` 或 null → `flat`，**禁止** `>= 0` 当涨
- 业务代码只调用 `AppTheme.changeColor(v)` / `changeBgColor(v)`
- 禁止在页面手写 `isUp ? up : down`

### 3.3 Surface

| Token | Light | Dark | 用途 |
|-------|-------|------|------|
| `surface.page` | `#F2F3F5` | `#0B0B0C` | Scaffold 底（中性近黑） |
| `surface.card` | `#FFFFFF` | `#1C1C1E` | 卡片、行容器 |
| `surface.elevated` | `#FFFFFF` | `#161618` | AppBar、底栏、汇总条 |
| `surface.tableHeader` | `#FAFAFA` | `#141416` | 表头 |
| `surface.overlay` | `#000000` @40% | `#000000` @50% | 遮罩 |

**禁止并行灰底：** 删除业务里的 `#F5F6FA` 等变体，统一 `surface.page`。

### 3.4 Text

| Token | Light | Dark |
|-------|-------|------|
| `text.primary` | `#1A1A1A` | `#F5F5F7` |
| `text.secondary` | `#666666` | `#A1A1A6` |
| `text.muted` | `#999999` | `#8E8E93` |
| `text.disabled` | `#BBBBBB` | `#636366` |
| `text.inverse` | `#FFFFFF` | `#FFFFFF` |

### 3.5 Border / Divider

| Token | Light | Dark |
|-------|-------|------|
| `border.default` | `#EEEEEE` | `#2C2C2E` |
| `border.light` | `#F0F0F0` | `#232326` |
| `border.strong` | `#DDDDDD` | `#3A3A3C` |

### 3.6 Status（非涨跌）

| Token | Light | 用途 |
|-------|-------|------|
| `status.success` | `#18A058` | 成功、自动刷新中（可与 down 同色板，语义分开） |
| `status.warning` | `#E6A23C` | 获取失败、风险提示 |
| `status.error` | `#EE0A24` | 删除、错误 |
| `status.info` | `#1989FA` | 说明 |
| `status.successSoft` | success @12% | chip 底 |
| `status.warningSoft` | warning @12% | chip 底 |

**禁止** 直接用 Material `#4CAF50` / `#FF9800` 当业务色。

### 3.7 Chart qualitative palette（行业分布）

固定 8 色，外部 hex 无效时按序回退：

`#1989FA #E4393C #18A058 #E6A23C #9B59B6 #00BCD4 #FF7043 #5C6BC0`

---

## 4. Typography Scale

| Role | Size | Weight | 用途 |
|------|------|--------|------|
| `display` | 22–24 | Bold | 汇总大数、详情主涨跌/净值 |
| `title.lg` | 17 | SemiBold 600 | AppBar 标题 |
| `title.md` | 15 | Bold / 600 | 卡片标题 |
| `body.lg` | 14–15 | 500–600 | 列表主名（卡片） |
| `body.md` | 13–14 | 400–500 | 正文 |
| `body.sm` | 12 | 500–600 | 表格数字、次要名 |
| `caption` | 11–12 | Regular | 表头、时间、代码 |
| `micro` | **10** | Medium | 状态 chip 下限；**禁止 <10 可读文案** |

**数字规范：**

- 金额：2 位小数，`¥` 或纯数字全 App 统一（建议汇总带 `¥`，表内不带）
- 净值：4 位小数
- 百分比：2 位小数，涨带 `+`，跌带 `-`，平无符号或 `0.00%`
- 一律 `FontFeature.tabularFigures()`

---

## 5. Spacing / Radius / Elevation

### Spacing（4 点网格）

`4 / 8 / 12 / 16 / 20 / 24 / 32`

| 场景 | Token |
|------|-------|
| 页面水平边距 | 16 |
| 卡片内边距 | 16 |
| 表水平边距 | 12–16 |
| 列表行垂直 | 10–12 |
| 区块间距 | 16 |
| 汇总条 | 水平 20，垂直 14–16 |

### Radius

| Token | Value | 用途 |
|-------|-------|------|
| `radius.sm` | 4 | 小 chip、期限选择 |
| `radius.md` | 8 | 输入、次级块 |
| `radius.lg` | 12 | 卡片、表行 |
| `radius.pill` | 999 | 主 CTA 小按钮 |
| `radius.sheet` | 16 | BottomSheet 顶角 |

### Elevation / Shadow

| Token | 值 | 用途 |
|-------|-----|------|
| `shadow.card` | `black 0.03 / blur 8 / y 2` | 列表卡、表行 |
| 暗色 | 默认 **无阴影**，靠 surface 层级区分 | |

---

## 6. 组件契约（必须抽、必须复用）

### 6.1 `ChangeText`

- 入参：`num? value`，`pattern: percent|money|plain`，`size`
- 颜色只来自 signal token
- 0 / null → flat

### 6.2 `ChangePill`

- 百分比 pill：bg = signal.*Bg，文字 = signal.*
- 圆角 `radius.sm` 或 5→统一 `radius.sm`

### 6.3 `MoneyText` / `NavText`

- Money：2 位；Nav：4 位；tabular；默认 `text.primary`，可选跟涨跌

### 6.4 `SummaryMetric`

- 上：label `caption` + `text.muted`
- 下：value `display` 或 17 bold
- 用于持仓汇总

### 6.5 `FundCard`

- 现有组件升格为自选/搜索标准行
- 已符合原则：保持；修正任何硬编码

### 6.6 `HoldingsDataRow`（新建）

- 固定左列名称 + 横向同步滚动数据列
- 内部只用 token + ChangeText/MoneyText
- 名称列宽：**120–136**（现状 90 废弃）
- 数据列宽：统一常量（如 76–80）

### 6.7 `SourceChip` / `StatusChip`

| 类型 | 文案 | 色 |
|------|------|-----|
| 估值 | 估值 | info soft |
| 净值 | 净值 | primary soft |
| 已更新 | 可选，优先并入列头语义 | success soft |
| 获取失败 | 失败 | warning soft + 可点看原因 |

Chip 字号 ≥10；一行最多 **一个** 状态 chip。

### 6.8 `EmptyState` / `ErrorState` / `SkeletonList`

- 空持仓：主 CTA「添加持仓」+ 次 CTA「截图导入」
- 错误：说明 + 重试
- 骨架：与真布局同构

### 6.9 `SectionCard`

- `surface.card` + `radius.lg` + padding 16
- 标题 `title.md`

---

## 7. 用词表（全 App 统一）

| 概念 | 标准用词 | 禁用 |
|------|----------|------|
| 盘中估算涨跌 | **估算** | 预估/估值涨跌混用 |
| 已公布净值涨跌 | **净值** / **昨日净值** / **今日净值** | 随意「涨幅」 |
| 时间标签 | 今日估算 / 昨日估算 / 上日估算 | 自创 |
| 持仓市值 | 持仓市值 | 金额/资产 混称 |
| 今日收益 | 今日收益 | 日盈 |
| 持有收益 | 持有收益 | 累计收益（若逻辑相同可备注） |
| 产品名 | 基金宝 | 与 FundRadar 混给用户 |

时间标签必须复用同一套函数（可基于 `TradingCalendar`），持仓表头与详情顶区共用。

---

## 8. 信息架构（目标）

### 8.1 一级 Tab（4）

| 顺序 | 名称 | 路由 | 页面 |
|------|------|------|------|
| 1 | 持仓 | `/holdings` | HoldingsPage（**默认 initialLocation**） |
| 2 | 自选 | `/watchlist` | WatchlistPage |
| 3 | 市场 | `/market` | MarketPage（含指数/板块/排行；资讯可降级为本页模块） |
| 4 | 我的 | `/me` | 设置+交易入口+关于（稳定入口） |

**过渡方案（改动更小）：** 保持 `持仓|自选|行情|资讯`，但：

- 路由 name `home` → `watchlist`
- 设置在持仓/自选 AppBar 增加稳定齿轮
- 资讯暂留 Tab

### 8.2 全屏路由

| 路由 | 状态 | 动作 |
|------|------|------|
| `/detail/:code` | 保留 | 首屏重排 |
| `/sector/:code` | 保留 | — |
| `/search` | 保留 | — |
| `/import` | 保留 | — |
| `/analysis` | 保留 | 持仓底栏入口 |
| `/trades` | 保留 | 持仓或「我的」入口 |
| `/settings` | 保留 | 稳定入口 |
| `/compare` `/backtest` `/filter` `/reminder` | **空壳** | **隐藏入口**；路由可留但不可从 UI 点到，或灰置「即将推出」 |

### 8.3 删除/冻结

- `HomePage` 聚合首页：不再作为 Tab；代码可暂存但无入口
- 设置内空回调项：隐藏或标「即将推出」，禁止假可点

---

## 9. 暗色验收清单

- [ ] 4 主 Tab + 详情 + 搜索 + 设置无「亮块」
- [ ] 汇总条 / AppBar / 底栏 = `surface.elevated`
- [ ] 页面底 = `surface.page`，卡片 = `surface.card`
- [ ] 涨跌在暗色可辨
- [ ] BottomSheet / Dialog 跟暗色
- [ ] 无硬编码 `Colors.white` 作大面积底

---

## 10. 反模式（Review 直接打回）

1. 页面内 `Color(0xFF...)` / `Colors.white` 大面积使用  
2. `changePct >= 0` 当红色  
3. 可读文字 < 10sp  
4. 假 IconButton（onPressed 空）  
5. 空壳功能当正式入口  
6. 「当日走势」用历史净值冒充  
7. 同一概念多种文案（预估/估算混用）  
8. 嵌套滚动导致 Tab 高度魔法数（如 0.75 屏）硬编码且套 ScrollView  
9. 名称列过窄导致基金名不可读  
10. Demo 持仓不提示「示例数据」（若保留 demo，必须角标）

---

## 11. 落地三刀（实现顺序）

1. **Token 贯通持仓 + 禁硬编码**（暗色可开）  
2. **IA 收口**：空壳下线、路由命名、设置入口  
3. **详情首屏**：净值+涨跌前置、默认 Tab、去掉假按钮  

页面级标注见：

- `pages/holdings.md`
- `pages/fund-detail.md`
- `pages/ia-routing.md`