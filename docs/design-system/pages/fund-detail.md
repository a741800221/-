# 详情页改版标注 — FundDetailPage

> 对应代码：`lib/presentation/pages/fund_detail/fund_detail_page.dart`  
> 规范源：`docs/design-system/MASTER.md`  
> 日期：2026-07-13

---

## 1. 页面目标

分场景首问：

| 来源 | 用户第一问 |
|------|------------|
| 从持仓进 | 这只对我账户怎样？估算/净值？ |
| 从自选/行情进 | 涨怎样？业绩怎样？持仓穿透？ |

---

## 2. 线框（目标首屏）

```
┌──────────────────────────────────────┐
│ ← 005827                    ★  ⋯     │  星标真接自选；⋯ 为真实菜单
│   易方达蓝筹精选                      │  名+代码只在 AppBar，不重复铺右侧
├──────────────────────────────────────┤
│ 1.2345          +1.23%               │  Nav display + ChangeText display
│ 估算 14:55                           │
│ 净值 1.2200  昨日 +0.45%             │  次级 caption
├──────────────────────────────────────┤
│ [概览]  业绩  持仓穿透  我的收益        │  默认 Tab 见下
├──────────────────────────────────────┤
│  Section cards...                    │  单滚动体系
└──────────────────────────────────────┘
```

---

## 3. AppBar

| 项 | 现状 | 目标 |
|----|------|------|
| 标题 | 名+代码 | 保持；`text.primary` |
| 搜索 Icon | **空回调** | **删除** |
| 星标 | **空回调** | **接入自选** toggle；实心/空心反馈 |
| more | **空回调** | 菜单：添加/编辑持仓、交易、（可选）系统浏览器打开行情源；无则 **删除** |

禁止保留 onPressed 为空的 IconButton。

---

## 4. 顶区 Header Summary（重排）

### 现状问题

- 只有大涨跌%，净值在下方卡片才出现 → 首屏决策晚  
- 右侧重复基金全名  
- 「今日预估」用词不统一  

### 目标结构

```
Row/Column:
  主行:  [估算净值 1.2345]   [+1.23%]
  辅行:  估算 · 时间
  次行:  净值 1.2200 · 昨日 +0.45% · （可选净值日期）
```

| 元素 | 样式 |
|------|------|
| 容器 | padding 16,12；bg `surface.elevated` 或 `surface.card`；底 border |
| 估算净值 | 24 Bold / text.primary / tabular / NavText |
| 估算涨跌 | 20–22 Bold / ChangeText percent |
| 标签时间 | 11 / text.muted；用词 **估算** |
| 净值行 | 12–13 / text.secondary + ChangeText |

无数据：显示 `--`，色 flat，不假装 0 为涨。

---

## 5. Tab 信息架构

### 现状

1. 关联板块（默认）  
2. 业绩走势  
3. 我的收益（未接真持仓，按钮还是空）

### 目标

**方案 A（推荐，改动中等）**

| Index | Tab | 内容 |
|-------|-----|------|
| 0 默认 | **业绩** | 净值图 + 周期 + 阶段涨幅 |
| 1 | **穿透** | 当日/近期走势卡 + 行业 + 重仓股（原关联板块） |
| 2 | **我的** | 真持仓收益；无持仓强空态 |

**方案 B（来源感知，更优体验）**

- 从持仓进：默认 **我的**  
- 从自选/行情进：默认 **业绩**  
- 实现：`FundDetailPage(code, {DetailEntrySource source})` 或 query

**默认落地先做方案 A**；方案 B 作增强。

### 滚动结构

- **禁止**：外层 SingleChildScrollView + TabBarView 固定 `height: 0.75 * screen`  
- **目标**：`NestedScrollView` 或 `Column( header + Expanded(TabBarView) )`，各 Tab 自己滚  

---

## 6. Tab 内容规格

### 6.1 业绩

- SectionCard「净值走势」+ 期限 chip（选中 brand.primary）  
- 图表主色 brand.primary；轴文字 caption muted；字号 ≥10（现状 9 需升到 10）  
- 空态：居中「暂无净值数据」  
- SectionCard「业绩表现」阶段涨幅：ChangeText；**平盘用 flat**（修 `rate >= 0`）

### 6.2 穿透（原关联板块）

顺序保持：走势卡 → 行业 → 重仓  

| 块 | 注意 |
|----|------|
| 走势卡 | 若数据是历史 nav：**改名「近期走势」**；有盘中点才叫「当日走势」 |
| 行业 | 进度条色走 qualitative palette；无效 hex fallback primary |
| 重仓 | 涨跌 `changeColor`；0=flat；表头 muted |

### 6.3 我的收益

| 状态 | UI |
|------|-----|
| 有持仓 | 市值、持有收益、今日收益、成本、份额等（接 Holdings） |
| 无持仓 | 插画/图标 + 文案 + **主按钮「添加持仓」** → search 或 add sheet；**次按钮「加自选」** |
| 现状「去买入」空 onPressed | **删除或接真实行程** |

---

## 7. 组件复用

- ChangeText / NavText / MoneyText  
- SectionCard  
- Status 与持仓同一 signal  
- 期限选择器可抽 `PeriodChipBar`

---

## 8. 硬编码 / 逻辑清理

- 所有 `isUp = x >= 0` → `changeColor`  
- 图表 axis 9sp → ≥10  
- 空 IconButton 删除或接通  
- 嵌套滚动重构  
- 用词「今日预估」→「估算」

---

## 9. 验收

- [ ] 首屏可见：净值 + 估算涨跌 + 时间  
- [ ] 无假按钮  
- [ ] 默认 Tab 为业绩（或按来源）  
- [ ] 无嵌套滚动毛刺  
- [ ] 平盘色正确  
- [ ] 星标与自选同步  
- [ ] 浅色/暗色正常  
- [ ] 「走势」命名与数据一致  