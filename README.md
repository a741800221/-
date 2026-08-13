# 📡 FundRadar — 基金实时估值与持仓分析工具

[![Flutter](https://img.shields.io/badge/Flutter-3.x-02569B?logo=flutter)](https://flutter.dev)
[![Architecture](https://img.shields.io/badge/Architecture-Clean%20Architecture-brightgreen)]()
[![State Management](https://img.shields.io/badge/State-BLoC-00B4D8)]()
[![OCR](https://img.shields.io/badge/OCR-PP--OCRv3%20on--device-orange)]()

基于 Flutter 构建的基金实时估值工具，支持**盘中净值估算、持仓穿透分析、历史走势回溯**，并内置**端侧 OCR 截图导入**——对着任意基金 App 的持仓页截图，一键识别导入全部持仓。

## 📸 界面预览

| 持仓（浅色） | 持仓（深色） | 基金详情 |
|:---:|:---:|:---:|
| <img src="docs/design-system/screenshots/qa_holdings.png" width="230"> | <img src="docs/design-system/verify-dark-v2/01_holdings.png" width="230"> | <img src="docs/design-system/verify-dark-v2/06_detail.png" width="230"> |

## ✨ 核心功能

| 功能 | 描述 |
|------|------|
| 📷 **OCR 截图导入** | 端侧 PP-OCRv3 识别持仓截图，配合本地 2.7 万条基金目录模糊匹配，离线完成"截图 → 持仓"一键导入（真机验证 20/20 全对） |
| 📊 **实时净值估算** | 基于基金持仓穿透与底层资产行情，实时估算基金盘中净值 |
| 📦 **持仓穿透分析** | 穿透基金重仓股/债券持仓，追踪标的实时涨跌 |
| 📈 **净值历史回溯** | 多维度历史净值走势可视化，支持对比分析 |
| 🔔 **异动监控** | 持仓标的实时异动提醒，关键点位自动提示 |
| 📰 **基金资讯** | 聚合基金公告、研报、市场快讯 |
| 🌗 **深色模式** | 全组件深色/浅色自适应，交易时段低光友好 |

## 📷 端侧 OCR 导入（技术亮点）

无需任何云端接口，全流程离线：

1. **检测**：PP-OCRv3 `det.onnx`（2.4 MB）定位截图中的文本行
2. **识别**：`rec.onnx`（10.4 MB）+ 6623 字符字典做行识别，ONNX Runtime 多线程推理
3. **匹配**：识别结果对 `assets/data/fund_directory.json`（27,293 条基金目录）做本地模糊匹配，容忍 OCR 错字/截断
4. **导入**：命中基金 + 金额解析 → 预取净值 → 份额/成本换算 → 批量落盘

工程记录见 [`docs/ppocr-progress.md`](docs/ppocr-progress.md) 与 [`docs/ocr_import_stabilization_plan.md`](docs/ocr_import_stabilization_plan.md)。

## 🏗️ 技术架构

```
lib/
├── core/           # 基础设施层
│   ├── constants/    # 全局常量
│   ├── di/           # 依赖注入 (get_it)
│   ├── exceptions/   # 异常体系
│   ├── router/       # 路由管理 (GoRouter)
│   └── theme/        # 主题系统（深浅双主题 token 化）
├── data/           # 数据层
│   ├── datasources/
│   │   ├── remote/   # 远程 API 数据源 (Dio HTTP Client)
│   │   └── local/    # 本地持久化
│   ├── models/       # 数据模型 (estimate/fund/holding/nav/news/portfolio)
│   └── repositories/ # 仓储实现
├── domain/         # 领域层（纯 Dart，零框架依赖）
│   ├── entities/     # 核心实体
│   ├── repositories/ # 仓储接口
│   └── usecases/fund/ # 基金业务用例
├── presentation/   # 展示层
│   ├── bloc/         # BLoC 状态管理
│   ├── pages/        # 页面组件
│   └── widgets/      # 通用组件
└── utils/          # 工具函数
```

## 🛠️ 技术栈

| 层 | 技术 |
|---|------|
| 框架 | Flutter 3.x / Dart |
| 架构 | Clean Architecture（Core / Data / Domain / Presentation 四层分离） |
| 状态管理 | flutter_bloc |
| 依赖注入 | get_it |
| HTTP | Dio + 自定义拦截器链 |
| 路由 | GoRouter |
| 端侧推理 | flutter_onnxruntime + PP-OCRv3 (det + rec 双模型) |

## 🚀 快速开始

```bash
# 安装依赖
flutter pub get

# 运行 (Debug)
flutter run

# 构建 APK
flutter build apk --release
```

Android applicationId：`com.fundradar.app`

## 📋 数据能力

- **实时估值**：基于基金持仓数据 + 底层标的实时行情，算法测算盘中净值
- **持仓穿透**：支持股票型/混合型/指数型基金的仓位穿透查询
- **历史回溯**：多时间维度净值曲线与回撤分析
- **多数据源聚合**：远程 API + 本地缓存分层架构，确保弱网下核心数据可用
- **离线 OCR**：模型与基金目录全部内置，导入功能不依赖网络

## 📱 平台支持

- ✅ Android
- 🚧 iOS（架构已预留）
- 🚧 Web（架构已预留）

## 📚 工程文档

- [`docs/design-system/MASTER.md`](docs/design-system/MASTER.md) — 设计系统主文档（配色/密度/组件规范）
- [`docs/ocr-ppocr-migration-plan.md`](docs/ocr-ppocr-migration-plan.md) — PP-OCR 端侧引擎迁移方案
- [`docs/ppocr-progress.md`](docs/ppocr-progress.md) — OCR 迁移进度存档

---

*本项目为个人投资决策辅助工具，界面截图为演示数据，不构成投资建议。*
