# PP-OCR 端侧引擎迁移 — 进度存档（2026-07-18）

## 目标
用端侧 PP-OCRv3（flutter_onnxruntime + 自写前后处理）作为唯一 OCR 引擎，消除整行乱码并提升认字稳定性。

## 里程碑状态
- [x] M1 模型与参数：`assets/models/ppocr/`（det.onnx 2.4MB、rec.onnx 10.4MB、ppocr_keys.txt 6623 字）
- [x] M2 flutter_onnxruntime 在 MuMu x86_64 原生跑通 —— 冒烟日志 ✅ det[1,1,32,32] + rec[1,40,6625]
- [x] M3 det 检测管线 + DB 后处理（膨胀+unclip+BFS 连通域，纯 Dart，不依赖 opencv）
- [x] M4 rec 识别 + CTC 贪心解码 + 字典
- [x] M5 接入 OcrImportService（PP-OCR 单引擎）—— 已移除 ML Kit 运行时与依赖
- [ ] M6 MuMu 真机导入实拍验收（对比 PP-OCR vs ML Kit）

## 关键验证（算法层已证明）
Python 参考管线（= Dart 算法）在 5 张真图三方对比：
| 引擎 | 关键命中 | 捞取 | 真乱码 |
|---|---|---|---|
| ML Kit（现状） | 20/25 | 111 | 3 条 |
| PP-OCR（RapidOCR 参考） | 20/25 | 114 | 0 |
| PP-OCR（我的 Dart 算法） | 20/25 | 114 | 0 |
→ 我的可移植算法逐项对齐 RapidOCR，ML Kit 整行乱码清零。
固化为回归测试 `test/ppocr_pipeline_test.dart`（10 条全过）。

## Windows 构建的 4 个坑（都已解决，务必记住）
1. **Kotlin 跨盘符崩** → `android/gradle.properties` 加 `kotlin.incremental=false`
   （flutter 插件在 E盘/C盘、项目在 D盘，增量缓存 different roots 崩）
2. **C 盘磁盘满（仅 ~4.7G）** → 构建加 `GRADLE_USER_HOME='E:\gradle_fundapp'`（E 盘 7G 余量）
3. **单 ABI 省空间/时间** → `flutter build apk --debug --target-platform android-x64`
   （MuMu 是 x86_64，原生跑不用翻译；debug 默认打 4 个 ABI 太占地方）
4. **archive 包缓存损坏**（磁盘满时截断）→ 删 `C:\...\pub.flutter-io.cn\archive-4.0.9` + `flutter pub get`

## 完整构建命令（复制即用）
```bash
export PATH="/e/flutter/flutter/bin:$PATH"
cd /d/fund-app-new
GRADLE_USER_HOME='E:\gradle_fundapp' flutter build apk --debug --target-platform android-x64
```

## 新增/改动文件
- `pubspec.yaml`：+flutter_onnxruntime ^1.8.2、+image ^4.3.0、+assets/models/ppocr/
- `lib/utils/ocr/ppocr/ppocr_engine.dart`（新，引擎；有 lastImageWidth/Height/lastAvgConfidence）
- `lib/utils/ocr/ocr_config.dart`（新，OcrEngineKind 开关，默认 ppocr）
- `lib/utils/ocr/ocr_import_service.dart`（改，recognizeImage 双引擎 + _recognizeWithPpocr）
- `lib/main.dart`（已撤掉 M2 冒烟测试）
- `android/gradle.properties`（kotlin.incremental=false）
- `test/ppocr_pipeline_test.dart`（新，回归）
- `tools/ppocr_reference_pipeline.py`、`tools/ocr_engine_probe.py`（Python 参考/验证）
- `test/fixtures/ocr/blocks_ppocr/`、`blocks_myref/`（验证 fixture）

## 恢复后下一步（M6）
1. 确认 build6 成功：`grep "BUILD6 EXIT=" /tmp/ppocr_build6.log`（应为 0）
2. 装：`ADB=/e/Netease/MuMu/nx_main/adb.exe; $ADB -s 127.0.0.1:7555 install -r build/app/outputs/flutter-apk/app-debug.apk`
3. 测试图已推到 MuMu：`/sdcard/Pictures/ppocr_test.jpg`（7-06.jpg）、`ppocr_test2.jpg`（3bb9de）
4. 打开导入页 → 选相册图 → 看 logcat `[OCR] 引擎=ppocr` + 解析条数/乱码
5. 验证 PP-OCR 识别结果与几何解析结果
