# 与养基宝差距清单（基于 D:\fund-app-new + MuMu 实机）

> 大方向：保持你现有 Design System（中性底、红涨绿跌、表格密度、token 化）  
> 目标：细节体验压过养基宝，不做成消费运营风山寨

## A. 已强于养基宝（保持）

| 点 | 你的现状 | 养基宝 |
|----|----------|--------|
| 信息密度 | 表格式多列 + 横滑 + 排序 | 卡片列表，列少 |
| 时间语义 | 估算/净值文案分离 | 常混在「估值」里 |
| 架构 | Clean + BLoC + token | Flutter AOT 业务重、UI 偏运营 |
| 暗色 | 中性灰阶一等公民 | 有 skin，体系弱于你文档 |
| 识图 | 端侧 ML Kit + 自有导入页 | 纯云端 OCR |

## B. 差距 / 可超越点（本轮要改）

### P0 持仓页（打开 App 第一眼）
1. **总资产数字层级弱**：24px 偏「表头」，应更接近账户主数字（28–32）  
2. **今日/持有收益缺「率」的独立 pill**：养基宝习惯金额+涨跌幅并列扫读  
3. **无隐藏金额**：隐私与演示场景弱于养基宝  
4. **汇总区偏平**：全 elevated 一条，缺少轻微分区（仍用 token，不搞花哨渐变运营）  
5. **列表涨跌%纯文字**：应用 `changeBg` pill，扫读更快  
6. **基金名权重偏轻**：13/w500 → 14/w600，代码行可挂迷你估值 chip  

### P1 主框架与其他 Tab
7. AppBar 三图标同权，**导入**应略强调（识图是你的差异化）  
8. 自选/行情卡片间距与持仓 token 已较好，统一「失败/空态」文案与 pill  
9. 底栏已是 M3，可保持；选中态字重已有  

### P2 以后再做（本轮不动逻辑）
10. 批量加减仓独立流程页（养基宝有，你偏导入+交易记录）— **未做，属新功能开发**  
11. ~~列表密度三档切换~~ **已完成**：持仓页表头右侧密度图标循环切换 紧凑/标准/舒适（影响行高/间距/名字号），MuMu 三档已验  
12. 持仓对比 / PK — **未做，属新功能开发**  
13. ~~图表当日走势「诚实」校验~~ **已满足**：fund_detail 重写时已诚实化——迷你图标「近期走势」（注释明示非盘中不做「当日走势」）、主图「净值走势」用真实历史净值 + 日期轴 + 空态、`NavChartWidget` 有「暂无数据」「数据不足(<2点)」兜底；顺手修 `nav_chart_widget.dart` 死代码里的裸 upColor/downColor → `changeColorOf`（暗色安全）

## C. 改动范围

### 第一轮（P0 持仓页，Codex）
- `lib/presentation/pages/holdings/holdings_page.dart` 汇总层级、涨跌 pill、隐藏金额、列表 pill、估值 chip  
- `lib/core/theme/app_theme.dart` 新增 `changeBgColorOf`  

### 第二轮（P1 全站统一，已完成）
- **新增** `lib/presentation/widgets/state_views.dart`：抽出 `EmptyStateView` / `ErrorStateView` / `ChangePill` / `PillButton` / `TextAction` 五个共享组件，全站单一来源  
- `watchlist_page.dart`：空态/错误态换共享组件（去掉 96px 大圆圈 + Material 按钮）  
- `market_page.dart`：错误态/排行空态换共享组件；排行 pill 换 `ChangePill`；**修暗色 bug**——指数/板块/排行的涨跌色从裸 `upColor/downColor` 改走 `changeColorOf`（暗色下才会切 darkUp/darkDown）  
- `news_page.dart`：空态/错误态换共享组件；情绪条颜色改 `signalUpOf/signalDownOf`（暗色安全）  
- `fund_card.dart`：pill 换 `ChangePill`（补上 ▲/▼ 箭头、暗色安全），主数值色改 `changeColorOf`  
- `holdings_page.dart`：AppBar「识图导入」加淡 brand 底 + 文字标签，作为差异化入口强调  
- 不改数据层 / BLoC 算法 / OCR 逻辑  

## D. 验收标准（P0+P1，MuMu 实机已验，浅/深色各一轮）

1. 3 秒内仍能答：总资产 / 今日 / 持有 ✅  
2. 今日收益旁可见涨跌幅 pill ✅  
3. 可一键隐藏金额 ✅  
4. 列表 % 使用 signal pill ✅  
5. **持仓/自选/行情三处 pill 同款**（▲/▼ + 药丸 + `changeColorOf`）✅  
6. **空态/错误态全站统一**（图标 + 文案 + 药丸按钮）✅  
7. **暗色下涨跌色正确**（亮红/亮绿变体，非浅色 token）✅  
8. 不引入硬编码 Colors.white 大面积底 ✅  
截图：`mumu_shot/p1/`（01–04 浅色四页、06–07 深色持仓/行情）
