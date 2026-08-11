# 设计系统交付索引

落地日期：2026-07-13  
产品：基金宝 / FundRadar（Flutter）

| 文档 | 说明 |
|------|------|
| [MASTER.md](./MASTER.md) | Source of Truth：原则、Token、字号、组件契约、用词、暗色、反模式、三刀顺序 |
| [pages/holdings.md](./pages/holdings.md) | 持仓页线框、汇总条、列宽、底栏、硬编码清理清单 |
| [pages/fund-detail.md](./pages/fund-detail.md) | 详情首屏、Tab 顺序、假按钮、滚动结构 |
| [pages/ia-routing.md](./pages/ia-routing.md) | 路由/Tab 对照、入口矩阵、开发改动清单 |

## 实现三刀（约定顺序）

1. Token 贯通持仓 + 禁硬编码色（含暗色）
2. IA 收口：空壳入口下线 / 路由命名 / 设置稳定入口
3. 详情首屏重排：净值+涨跌前置；默认业绩 Tab；去掉假按钮

## 不在本次范围

- OCR 稳定化
- 技术债全量清单