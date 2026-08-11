# 截图导入 OCR 稳定化方案

## 目标

把截图识别导入从“单图特调规则”升级为“样本驱动、可回归、可观测、可扩展”的导入系统。

核心标准：

- 换截图不应整模块失效。
- 任意修复必须有样本测试兜底。
- 识别失败要能定位是 OCR、布局、文本解析、基金匹配还是导入逻辑问题。
- 不再在一个 2600+ 行文件里继续堆特例。

## 当前诊断

### 已确认问题

1. `lib/utils/ocr_service.dart` 过大，职责混杂：
   - OCR 文本格式检测
   - 支付宝 V8 文本锚点解析
   - V9 坐标列/行解析
   - 基金名清洗
   - 字形纠错
   - 结果去重
   - 结果评分

2. `screenshot_import_page.dart` 同时承担：
   - 图片选择
   - ML Kit 调用
   - OCR debug dump
   - 解析调度
   - 基金 API 匹配
   - 预览 UI
   - 导入交易行为

3. 原 V9 逻辑最大风险：
   - 只在 V9 返回空结果时回退 V8。
   - 如果 V9 返回少量错误结果，会被当成成功，导致“当前图完美，换图失灵”。

### 已完成第一步修复

- V9/V8 双路解析。
- `chooseBestParseResult()` 按质量评分择优。
- V9 收益率列支持 `%`、`/`、`占` 等 OCR 模糊符号。
- 加入回归测试。

验证：

- `flutter test` 全部通过。
- `flutter analyze` 无问题。

## 总体架构

目标目录：

```text
lib/utils/ocr/
  ocr_import_service.dart          # 对外统一入口
  ocr_debug_dump.dart              # 调试输出
  ocr_parse_result_scorer.dart     # V8/V9/后续模型结果评分
  fund_name_normalizer.dart        # 基金名清洗、OCR 字形纠错
  parsers/
    ocr_parser.dart                # parser interface
    alipay_text_parser.dart        # 支付宝 V8 文本锚点解析
    alipay_layout_parser.dart      # 支付宝 V9 坐标布局解析
    tiantian_parser.dart           # 天天基金解析
    generic_parser.dart            # 通用解析
```

保留兼容层：

```text
lib/utils/ocr_service.dart
```

短期内不删除，改为 facade，避免页面和测试一次性大改。

## 分阶段执行

### Phase 0：建立安全网

目标：先锁住当前行为，不带安全网不重构。

任务：

- [x] 建立 `test/fixtures/ocr/`。
- [x] 把现有 `test_ocr_alipay_raw.txt` 移入 fixtures 或复制一份。
- [x] 增加 JSON golden：每个样本对应期望识别结果。
- [x] 新增测试工具：读取 OCR raw text / block json，输出 `RecognizedHolding`。
- [x] 当前支付宝样本至少断言：条数、关键基金名、金额、无 `%` 噪声。

验收：

- [x] `flutter test test/ocr_service_test.dart` 通过。
- [x] 修改解析规则时，失败点能指出具体样本和字段。

### Phase 1：拆清洗与评分

目标：先拆最稳定的纯函数，风险最低。

任务：

- [x] 新建 `fund_name_normalizer.dart`。
- [x] 迁移 `_v8Clean`、`_applyOcrCorrections`、基础 noise cleanup。
- [x] 新增 normalizer 单元测试，覆盖收益率粘连、QDII/LOF、常见 OCR 字形误识。
- [x] 新建 `ocr_parse_result_scorer.dart`。
- [x] 迁移 `chooseBestParseResult()` 和评分逻辑。
- [x] `ocr_service.dart` 继续调用新模块，外部 API 不变。

验收：

- [x] `flutter test test/ocr_service_test.dart` 通过。
- [x] `flutter analyze` 无问题。
- [x] git diff 只体现搬迁和 import，不改变输出。

### Phase 2：拆支付宝文本解析 V8

目标：把最长、最复杂的文本锚点解析从 service 中抽出来。

任务：

- [x] 新建 `parsers/ocr_parser.dart`。
- [x] 新建 `parsers/alipay_text_parser.dart`。
- [x] 迁移 `_parseAlipay` 主体，`ocr_service.dart` 保留兼容转发入口。
- [x] 用 parser result 返回中间诊断：anchors、fallback anchors、skipped lines。

当前策略：

- `alipay_text_parser.dart` 暂以 `part of '../../ocr_service.dart'` 接入同一 library。
- 原因：V8 当前依赖大量私有 helper 和历史修复分支，直接一次性彻底解耦风险过高。
- 本阶段先完成“主体搬迁 + 行为不变”，后续再把 helper 和诊断模型下沉到 parser。

验收：

- [x] 当前样本输出完全一致。
- [x] 测试仍然 100% 通过。
- [x] `ocr_service.dart` 行数明显下降。

### Phase 3：拆支付宝坐标解析 V9

目标：让坐标解析成为可替换 parser，不影响文本 parser。

任务：

- [x] 新建 `parsers/alipay_layout_parser.dart`。
- [x] 迁移 `_v9DetectColumns`、`_v9DetectRows`、`_v9BuildMatrix`、`_v9ExtractHoldings`。
- [x] 输出 layout debug 雏形：列边界、行矩阵、失败原因。
- [x] 坐标 parser 失败必须返回空 + 失败原因，不允许静默误判成功。
- [ ] 继续补充结构化 `rateCol`、`amountCol` 到 `AlipayLayoutParseResult`。

验收：

- [x] V9 可独立测试失败路径。
- [x] V8/V9 评分择优测试通过。
- [x] 换图时可从 debug dump 定位列错、行错、rateCol 错。
  （2026-07-10 真机验证：Row dump 直接暴露 "1.603.48" 原文，定位金额截断根因）

### Phase 4：瘦身页面

目标：`screenshot_import_page.dart` 只负责 UI，不负责业务算法。

任务：

- [x] 新建 `ocr_import_service.dart`。
- [x] 页面只调用：`recognizeImage(imagePath)`。
- [x] OCR raw dump / blocks dump 移入 service。
- [x] 基金代码匹配可保留页面，后续再拆。

验收：

- [x] 页面文件行数下降。
- [x] UI 行为不变。
- [x] 识别失败仍进入 preview debug，而不是直接弹错退出。

### Phase 5：样本扩充与质量门槛

目标：以后每张坏图都成为永久测试样本。

已接入真实截图源：`C:\Users\Administrator\Documents\MuMu共享文件夹\ce`，项目镜像位置：`test/fixtures/ocr/source_images/`。

当前样本：

- `3bb9de3ae13f15e4255b8325a7eefd7f.jpg`：旧持仓 high，当前 raw OCR 样本对应图。
- `08_163_25.jpg`：旧持仓 high，字段完整、噪声丰富。
- `7-06-2.jpg`：新持仓 medium-high，后续主力回归样本。
- `7-06.jpg`：新持仓 medium，含截断/省略号/资讯卡片。
- `wechat_20260521103815_195_25.jpg`：中间样本 medium-high，结构规整。

任务：

- [x] 收集 5 张支付宝真实长截图：旧持仓、新持仓、资讯插卡、截断/省略号、标签噪声均已覆盖。
- [ ] 后续补充非支付宝样本：天天基金、深色模式、不同字号。
- [x] 保存原图样本到 `test/fixtures/ocr/source_images/`。
- [x] 建立样本 manifest：`test/fixtures/ocr/source_images/README.md`。
- [x] 每个样本保存：
  - ~~raw text~~（几何架构下已由 line blocks json 取代）
  - line blocks json（`test/fixtures/ocr/blocks/*.json`，2026-07-11 真机抓取）
  - expected holdings json（`expected_key_holdings_by_image.json`）
- [x] 建立最低质量门槛（`geometry_parser_test.dart`）：
  - 每图识别 ≥15 条、关键持仓 ≥4/5 命中
  - 基金名不得含 %、不得为空
  - 金额字段必须为正数
  - 低置信度项（份额推断）进入人工确认，不自动静默导入

验收：

- [ ] `flutter test` 覆盖所有样本。
- [ ] 新 bug 修复必须新增或更新 fixture。

## 开发规则

1. 不再直接为单张图加散落 if。
2. 所有新规则必须进入 normalizer/parser/scorer 中对应位置。
3. 每次修复必须有测试样本。
4. 页面层不写解析算法。
5. parser 失败必须有 debug reason。
6. 低置信度结果不自动导入，只进入预览确认。

## 推荐下一步

先执行 Phase 0 + Phase 1。

原因：

- 风险最低。
- 能快速建立回归保护。
- 后续拆 V8/V9 不会把现有可用能力拆坏。

## 2026-07-10 真机五样本 E2E 验证记录

MuMu 真机全量跑通 5 张样本（持仓页 → 截图导入 → 相册 → OCR → 预览）：

| 样本 | 择优 | 关键持仓命中 | 发现问题 |
|---|---|---|---|
| 7-06-2.jpg | V9 | 修复后 5/5 | ~~1603.48→1.6~~ 已修 |
| 7-06.jpg | V9 | 5/5 | 名字瑕疵若干 |
| 08_163_25.jpg | V9 | 5/5 全精确 | — |
| 3bb9de…jpg | V8 | 5/5 | 择优回退正常 |
| wechat…jpg | V9 | 修复后 5/5 | ~~1336.90→1.33~~ 已修 |

已修（commit c38508a）：

- **P0 金额千分位截断**：OCR 把 "1,603.48" 读成 "1.603.48"，旧正则截断成 1.6。
  统一 `_kAmountCore` 模式 + `_parseAmount` 归一（保留最后一个点作小数点），
  V8/V9 全部提取、分类、清洗正则替换。测试：`金额千分位解析` group。
- 字形误识入册 normalizer：智进/坂/联技/联按/设票/温合/混含/指數/装装备/易方这/利技，
  QDII 括号变形（(QDII)-LOF) / 0Dll / QDl / LOFPC）正则归一。
- V8 胜出路径不过纠错的缺口：`applyFinalNameCorrections` 在择优判定后统一应用
  （注意：必须在 `identical()` 判定之后调用，否则 chosenParser 标签失真）。

遗留待修（按优先级）：

1. 尾缀 C 丢失（「广发远见智选混合[C]」，3/5 样本）——折行/列切分吃掉尾缀，
   目前落入需匹配人工流程，不致错数据。
2. V8 Phase 2.6 折行补全会把**下一只基金名**当作折行尾巴拼进来
   （"易方这标普…A" + "天弘全球高端制造"）——V8 落选时无害，但拉低 V8 分数。
3. 已知折行截断/标签噪声（东方代四法产业先、银华海外…省略号）。
4. Phase 5 剩余：per-样本 blocks json + expected json 全量落盘、质量门槛断言、
   非支付宝样本（天天基金/深色模式）。


## 2026-07-11~12 架构重写记录（几何解析器时代）

**用户拍板全删重写。旧 V8(1349行,108处补丁)/V9(612行)/scorer(90行) 全部删除，
净删约 2900 行，替换为 `alipay_geometry_parser.dart`(211行)。**

### 新架构
1. 先抓真机数据：5 图 ML Kit block 原始坐标存 `test/fixtures/ocr/blocks/*.json`
   （既是测试网也是设计输入——三个几何假设先在真实数据上验证成立才动笔）。
2. 纯几何流程：X 间隙聚类自适应求名字列右界(不硬编码百分比) →
   `±X.XX%` 收益率块为行锚 → 名字取"金额行上方~1.8行高到锚"之间名字列
   block 按 Y 拼接（折行天然拼回）→ normalizer 清洗 + `_parseAmount`。
3. 验收：`geometry_parser_test.dart` 每图断言 ≥15条 + 关键持仓 ≥4/5 命中。

### 实测识别率（5图×5只人工核对基准=25只）
- 金额：25/25 = **100%**
- 名字完整：20/25 = 80%（漏的 5 只全是广发远见缺尾缀 C，同一 OCR 源缺陷）
- 匹配层修复后（commit d676c86）：无后缀名不再盲取搜索第一条（东财默认
  先返 A 类→曾对错份额），改为优先 C 类(散户默认)+压置信度 0.4 标人工确认。
  真机验证广发远见 3 图均对到 016874(C) ✅。**代码层面 25/25 对到正确基金。**

### 已证伪的路（别再试）
- **图像预处理**（灰度+对比度1.6+放大1.5x）：真机 A/B 实测没救回丢的 C
  （那是几何位置问题非清晰度），识别数反降(21→18)。已回滚，`image` 包已移除。
- **匹配层盲选 C**：C 类只占 68%（25只中 A 类 8 只），盲选会错 32%。
  正确做法是"带后缀精确匹配、无后缀才推断+标人工确认"分流。
- **换 OCR 引擎**：丢字在 raw block 里都在，是拼接问题非认字问题；
  云 OCR 还要上传持仓截图（隐私红线）。

### 已知限制
- **天天基金支持随 V8 删除**：旧 `_parseTiantian` 从未有样本验证过，属
  未测试代码。几何解析器只对支付宝版式验证。需要支持时先收集天天基金
  真实截图样本，再按同样"fixture 先行"流程做。
- 广发远见名字字面仍缺 C（OCR 源缺失），但匹配层已兜到正确 C 类代码。
- 页面重复纠错映射已废除（2026-07-12）：其 '技指数'→'指数' 条目曾把
  "科技指数"腐蚀成"科指数"，规则现统一在 FundNameNormalizer 一处维护。
