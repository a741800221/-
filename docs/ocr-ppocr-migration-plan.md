# PP-OCRv5 端侧引擎迁移方案(替换 ML Kit)

> 目标:把截图识图的 OCR 引擎从 ML Kit 换成 PP-OCRv5 mobile(端侧、不上云),
> 把认字率从实测 ~80% 提到 ~95%、消除整行乱码,几何解析器/匹配层/UI 全不动。
> 验收:MuMu(x86 翻译层跑 arm64)真机导入实拍。

## 0. 为什么是这条路(已验证,非空谈)

- 本机用 RapidOCR(PP-OCR ONNX)跑了 5 张真机源图,对照现有几何解析器:
  - **真乱码名字 ML Kit 3 条 → PP-OCR 0 条**(`华夏电网±颗FTE於体?。`、`细分化aE指動乐接C`、`维分。` 全消失);
  - 错字(傅道/博道、0Dll/QDII、装裝重复、光伏丢续行 C)PP-OCR 基本全对;
  - 广发远见的 C 两个引擎都丢——**源图渲染缺陷,非引擎问题**,匹配层已兜(推断 C 类 + 标人工确认)。
- 端侧最优解就是 PP-OCR;PP-OCRv6 medium 是服务器模型(FP32、慢),现成 Flutter 插件也不支持,故取 **PP-OCRv5 mobile**。
- 不需要"双引擎融合",PP-OCR 单引擎已明显赢过 ML Kit。

## 1. 选型与依赖

| 项 | 取值 |
|---|---|
| 插件 | `flutter_paddle_ocr_v5: ^0.0.3`(Android arm64-v8a + iOS + web;ONNX Runtime 1.27 + OpenCV) |
| 检测模型 | `PP-OCRv5_mobile_det_onnx_infer.tar`(4.6MB)|
| 识别模型 | `PP-OCRv5_mobile_rec_onnx_infer.tar`(15.9MB)|
| 字典 | `ppocr_keys_v5_utf8.txt` |
| 模型源 | `paddle-model-ecology.bj.bcebos.com/.../paddle3.0.0/`(已测 200 可下)|
| API | `PaddleOcr.create(source: ModelSource.filePaths(det, rec, dict))` → `recognizeImage(Uint8List)` 返回 `List<OcrResult>`(框多边形 + 文本 + 置信度)|
| 打包 | 模型解压后作为 Flutter assets 打进 APK(≈20MB),首帧拷到 app 文档目录再传 filePaths |

## 2. 架构:双引擎 + 开关(可逆、可 A/B、可兜底)

**不删 ML Kit。** 引入一个 OCR 引擎抽象,PP-OCR 为主、ML Kit 兜底:

```
lib/utils/ocr/engines/
  ocr_engine.dart          // 抽象:recognize(imagePath) -> (blocks, imageWidth/height)
  mlkit_engine.dart        // 现有 _recognizeWithMlKit 抽出
  ppocr_engine.dart        // 新:调 flutter_paddle_ocr_v5,OcrResult -> OcrBlock(+confidence)
```

- `OcrImportService.recognizeImage` 按开关选引擎(默认 PP-OCR,失败/初始化异常自动回退 ML Kit)。
- 开关:`OcrConfig.engine`(枚举 ppocr/mlkit),暂放常量,后续可接设置页。
- **下游零改动**:两引擎都产出 `List<OcrBlock>`(text + 坐标),`AlipayGeometryParser` 照吃。
- **白捡的**:PP-OCR 每块带 confidence → 顺手灌进 `RecognizedHolding.confidence`,喂给现有预览置信度徽章。

## 3. 逐文件改动清单

| 文件 | 改动 |
|---|---|
| `pubspec.yaml` | 加 `flutter_paddle_ocr_v5`;声明 `assets/models/ppocr/`(det/rec/dict)|
| `assets/models/ppocr/` | 放解压后的 `det.onnx` / `rec.onnx` / `ppocr_keys_v5_utf8.txt` |
| `android/app/build.gradle` | `ndk { abiFilters 'arm64-v8a' }`(MuMu 靠 libnb 翻译层跑 arm64);确认 minSdk 满足插件 |
| `lib/utils/ocr/engines/ocr_engine.dart` | 新增引擎抽象接口 |
| `lib/utils/ocr/engines/mlkit_engine.dart` | 把 `_recognizeWithMlKit` 搬进来,实现接口 |
| `lib/utils/ocr/engines/ppocr_engine.dart` | 新:asset→本地文件、`PaddleOcr.create`、`recognizeImage`、`OcrResult`→`OcrBlock`(多边形取 minX/minY/maxX/maxY)+ 置信度 |
| `lib/utils/ocr/ocr_import_service.dart` | `recognizeImage` 走引擎抽象 + 默认 PP-OCR + 失败回退 ML Kit;保留 block dump |
| `lib/utils/ocr/ocr_config.dart` | 新:引擎开关常量 |
| `test/ppocr_pipeline_test.dart` | 新:用 `test/fixtures/ocr/blocks_ppocr/*.json` 跑几何解析器,断言 ≥20 只/图、关键命中≥4、0 真乱码——把 PP-OCR 路径锁进回归 |

## 4. 落地步骤(里程碑)

1. **M1 拉模型**:脚本下 det/rec tar + 字典,解压出 `.onnx`,放 assets。(本机 curl 可下)
2. **M2 接插件**:加依赖、写 `ppocr_engine.dart`、asset 拷贝、`PaddleOcr.create`。
3. **M3 编译**:`flutter build apk --debug --target-platform android-arm64`;过 CMake/ONNX AAR/OpenCV 下载这关(最可能翻车点)。
4. **M4 装 MuMu 实拍**:真截图走完整识图流程,对比换引擎前后——重点看广发远见那批、乱码是否清零、耗时。
5. **M5 锁回归**:`ppocr_pipeline_test.dart` 绿;记忆更新。

## 5. 风险与兜底

| 风险 | 兜底 |
|---|---|
| 插件 v0.0.3 新、可能有毛刺 | 双引擎开关,PP-OCR 出问题一键回 ML Kit;不删旧路 |
| MuMu x86 翻译层跑 arm64 ONNX 慢/偶发崩 | 先验证功能正确性(识字对不对),慢可接受;真机 arm 备选 |
| 原生编译失败(CMake/OpenCV 下载/NDK) | M3 单独设卡点;失败则评估换 `fast_paddle_ocr`(NCNN)或 onnxruntime 直连 |
| 模型预处理与插件不匹配 → 全错 | M4 用已知 5 图核对;错则查插件 det_db_box_thresh 等参数 |
| APK 体积 +~30MB(原生库 + 模型) | 你已同意打进 APK;后续可改按需下载 |

## 6. 回滚

- 全程 **不动 git**(遵你要求);
- 双引擎开关一改即回 ML Kit;
- 极端情况 `pubspec.yaml` 撤依赖 + 删 `engines/` + 还原 `ocr_import_service.dart` 即完全复原。

## 7. 工作量与验收标准

- 工作量:约 M1–M5,主要风险时间在 M3(原生编译);顺利半天内出 MuMu 实拍结果。
- 验收:
  1. MuMu 真截图导入,解析结果乱码清零、认字率肉眼优于 ML Kit;
  2. 广发远见仍缺 C 但匹配层对到 C 类代码(可接受);
  3. 单张识别耗时可接受(翻译层下 <~5s);
  4. `ppocr_pipeline_test.dart` 绿;
  5. PP-OCR 初始化失败能自动回退 ML Kit(拔模型测一次)。

## 8. 待你拍板的点

- 引擎默认值:上线即默认 PP-OCR,还是先默认 ML Kit、灰度切 PP-OCR?
- 若 M3 原生编译在本环境反复失败,是否接受改用 `fast_paddle_ocr`(NCNN)替代插件?
