# 持仓页改版标注 — HoldingsPage

> 对应代码：`lib/presentation/pages/holdings/holdings_page.dart`  
> 规范源：`docs/design-system/MASTER.md`  
> 日期：2026-07-13

---

## 1. 页面目标

用户 3 秒内回答：

1. 我总共多少钱？  
2. 今天亏赚多少？  
3. 持有以来怎样？  
4. 哪只拖后腿/贡献最多？

---

## 2. 线框（目标）

```
┌──────────────────────────────────────┐
│ 我的持仓              [导入] [添加]   │  AppBar title.lg / elevated
│                         可选 [设置]   │
├──────────────────────────────────────┤
│ 总资产                               │  label caption muted
│ ¥128,430.12                          │  display 22–24 bold primary text
│ 今日 +326.50    持有 +12,040 (+9.8%) │  body + ChangeText
│ 估算=今日估算 · 净值=昨日净值 · 刚刚更新 │  micro/caption muted
├──────────────────────────────────────┤
│ 基金名称 │ 市值 │ 估算 │ 净值 │今日│持有│  tableHeader sticky
├──────────────────────────────────────┤
│ 易方达蓝筹精选     12,300  +1.2% …   │  card row radius.lg
│ 005827  [失败?]                      │
│ …                                    │
├──────────────────────────────────────┤
│ (● 自动刷新中)  收益分析  交易记录     │  底栏真实入口 only
└──────────────────────────────────────┘
```

---

## 3. 结构分区

| 区 | 现状 | 目标 |
|----|------|------|
| AppBar | 白底硬编码、标题 17 | `surface.elevated` + `text.primary`；保留导入/添加；**增加设置齿轮**（若无「我的」Tab） |
| 汇总条 | 仅资产+今日；白底 | 资产主数字 + 今日/持有副行；`surface.elevated` |
| 表头 | `#FAFAFA` 硬编码 | `surface.tableHeader`；排序色 `brand.primary` |
| 行 | 名列 90、硬编码色、无 tabular | 名列 128；token；tabular；ChangeText |
| 空/错/骨架 | 有，色硬编码 | 共用 Empty/Error/Skeleton + token |
| 底栏 | 刷新+导入+添加（与 AppBar 重复） | **刷新状态 + 收益分析 + 交易记录**；导入/添加只留 AppBar（空状态可双 CTA） |

---

## 4. 汇总条规格

### 布局

```
Column
  Row(center or spaceEvenly):  可改为左对齐主资产更「账户」
    主列：总资产
  Row: 今日收益 | 持有收益（可选第三：日收益率）
  时间语义一行
```

**推荐（决策向）：**

```
左对齐：
  总资产          ¥128,430.12     ← 主
  今日 +326.50    持有 +12,040.00 (+9.82%)  ← 次
  今日估算 · 14:55 · 刚刚更新              ← 辅
```

### Token

| 元素 | 样式 |
|------|------|
| 容器 | bg `surface.elevated`，padding `20,16`，底 border `border.light` |
| 标签 | 11–12 / `text.muted` |
| 总资产数字 | 22–24 Bold / `text.primary` / tabular |
| 今日/持有数字 | 15–17 SemiBold / ChangeText |
| 时间行 | 10–11 / `text.muted` |

### 数据

- `totalValue` → MoneyText  
- `todayProfit` → ChangeText money  
- `totalProfit` + `totalProfitRate` → 持有  
- 时间：复用现有 `_estimateColumnLabel` / `_navColumnLabel` / `_formatRefreshTime`，文案走用词表

---

## 5. 表头 / 列

| 列 | 宽（目标） | 对齐 | 排序字段 | 说明 |
|----|------------|------|----------|------|
| 基金名称 | **128** | 左 | name | 现状 90 → 128 |
| 持仓市值 | 80 | 右 | marketValue | Money 2 位 |
| 估算 | 76 | 右 | estimateChange | 动态列名；% |
| 净值 | 76 | 右 | netValueChange | 动态列名；% |
| 今日收益 | 80 | 右 | todayProfit | money |
| 持有收益 | 80 | 右 | totalProfit | money |

- 表头字号 11–12，`text.muted`；激活：`brand.primary` + 排序箭头  
- 热区高度 ≥ 44  
- 横向滚动：边缘可选 fade hint  

### 动态列名（保持逻辑，统一用词）

- 估算：今日估算 / 昨日估算 / 上日估算  
- 净值：今日净值 / 昨日净值  

---

## 6. 行规格

| 元素 | 规格 |
|------|------|
| 容器 | margin H12 V4；padding V11 H4；bg `surface.card`；radius 12；shadow.card（暗色无阴影） |
| 名称 | 13–14 w500–600 / `text.primary`；maxLines 1 ellipsis（宽 128 后可读） |
| 代码 | 11 / `text.muted` |
| 状态 | 最多 1 个 StatusChip；失败=warning；「已更新」优先不每行打，靠列头 |
| 数字 | 12–13 w600 / tabular；涨跌列 ChangeText；市值 text.primary |
| 交互 | tap → detail；longPress → sheet（sheet 用 elevated/token，删除色 status.error） |

**去掉：** 行内 8pt chip、Material 绿橙硬编码。

---

## 7. 空状态

```
图标 wallet muted
暂无持仓
[添加持仓] 主按钮 primary pill
[截图导入] 次按钮 text/outline
```

若存在 Demo 数据：汇总条或列表顶 **「示例数据」** banner，避免误认真仓。

---

## 8. 错误 / 骨架 / 刷新

- Error：cloud_off + 文案 + 主色重试  
- Skeleton：与真表同构；骨架块 `border.light` 填充  
- RefreshIndicator：color `brand.primary`  
- 底栏「自动刷新中」：status.success 圆点（非 Material 绿）

---

## 9. 底栏链接（目标）

| 项 | 行为 |
|----|------|
| 刷新状态 | 点按手动刷新；交易中显示自动刷新 |
| 收益分析 | `context.push('/analysis')` |
| 交易记录 | `context.push('/trades')` |

移除与 AppBar 重复的「截图导入/添加持仓」（非空列表时）。

---

## 10. 硬编码清理清单（本页）

替换为 token：

- `#F5F6FA` scaffold → `surface.page`  
- `Colors.white` AppBar/汇总/骨架 → `surface.elevated` / card  
- `#1A1A1A` → `text.primary`  
- `#999999` / `#BBBBBB` / `#CCCCCC` → muted/disabled  
- `#EEEEEE` / `#FAFAFA` / `#F0F0F0` → border / tableHeader  
- `#4CAF50` / `#E65100` / `#FF9800` → status.*  
- `#EE0A24` 删除 → `status.error`  
- BottomSheet `Colors.white` → `surface.elevated`

---

## 11. 验收

- [ ] 浅色/暗色切换无亮块、无看不清字  
- [ ] 基金名大部分可读（非全 `…`）  
- [ ] 数字列纵向对齐（tabular）  
- [ ] 汇总含持有盈亏  
- [ ] 无假入口  
- [ ] 无 Color(0x 硬编码  
- [ ] 排序热区可点  
- [ ] 与 FundCard 涨跌色一致  