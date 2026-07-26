import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/di/injection.dart';
import '../../../core/theme/app_theme.dart';
import '../../../domain/entities/fund_entity.dart';
import '../../../domain/repositories/fund_repository.dart';
import '../../../utils/holding_math.dart';
import '../../../utils/ocr/fund_directory.dart';
import '../../../utils/ocr/ocr_import_service.dart';
import '../../bloc/holdings/holdings_bloc.dart';
import '../../bloc/holdings/holdings_event.dart';
import '../../widgets/state_views.dart';

/// 导入操作类型
enum ImportOperationType {
  sync, // 同步持仓
  add, // 加仓
  reduce, // 减仓
  convert, // 转换
}

/// 截图导入持仓页面:选择图片 → 识别中 → 预览确认 → 导入中。
///
/// 匹配层(2026-07-21 重写):本地基金全目录([FundDirectory],2.7万只)
/// 模糊匹配取代旧「逐关键词打搜索 API」——毫秒级、离线可用、排序可控。
/// 每行携带 top-5 候选与「原图对照条」,点行弹候选面板一键改判;
/// 网络搜索只作为候选面板里的手动兜底。
class ScreenshotImportPage extends StatefulWidget {
  const ScreenshotImportPage({super.key});

  @override
  State<ScreenshotImportPage> createState() => _ScreenshotImportPageState();
}

class _ScreenshotImportPageState extends State<ScreenshotImportPage> {
  _ImportStep _step = _ImportStep.upload;
  String? _imagePath;
  double _ocrProgress = 0;
  String _ocrStatus = '';
  String _rawOcrText = '';
  List<_EnhancedHoldingItem> _holdings = [];
  bool _showStrips = true;
  final _imagePicker = ImagePicker();

  @override
  void initState() {
    super.initState();
    // 目录预热 + 后台静默刷新(7 天 TTL,失败用内置快照)。
    FundDirectory.instance.ensureLoaded().then((_) {
      FundDirectory.instance.refreshIfStale();
    });
  }

  @override
  void dispose() {
    for (final h in _holdings) {
      h.disposeControllers();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => context.pop(),
        ),
        title: const Text('识图导入'),
        actions: [
          if (_step == _ImportStep.preview) ...[
            IconButton(
              tooltip: '原图对照条',
              icon: Icon(
                _showStrips ? Icons.image : Icons.image_not_supported_outlined,
                size: 20,
              ),
              onPressed: () => setState(() => _showStrips = !_showStrips),
            ),
            IconButton(
              tooltip: 'OCR原文',
              icon: const Icon(Icons.data_object, size: 20),
              onPressed: _showRawTextSheet,
            ),
          ],
        ],
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    switch (_step) {
      case _ImportStep.upload:
        return _buildUploadStep();
      case _ImportStep.recognizing:
        return _buildRecognizingStep();
      case _ImportStep.preview:
        return _buildPreviewStep();
      case _ImportStep.importing:
        return _buildImportingStep();
    }
  }

  // ── 步骤1:选择图片 ────────────────────────────────────────
  Widget _buildUploadStep() {
    final brand = AppTheme.brandOf(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 88,
                  height: 88,
                  decoration: BoxDecoration(
                    color: brand.withValues(alpha: 0.08),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(Icons.document_scanner_outlined,
                      size: 40, color: brand),
                ),
                const SizedBox(height: 20),
                Text('导入持仓截图',
                    style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: AppTheme.textPrimaryOf(context))),
                const SizedBox(height: 8),
                Text('支持支付宝、微信、天天基金的持仓页长截图',
                    style: TextStyle(
                        fontSize: 13,
                        color: AppTheme.textSecondaryOf(context))),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(Icons.lock_outline,
                        size: 13, color: AppTheme.textMutedOf(context)),
                    const SizedBox(width: 4),
                    Text('全程本地识别,截图不离开手机',
                        style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.textMutedOf(context))),
                  ],
                ),
              ],
            ),
          ),
          _UploadButton(
            icon: Icons.photo_outlined,
            label: '从相册选择',
            primary: true,
            onTap: () => _pickImage(ImageSource.gallery),
          ),
          const SizedBox(height: 10),
          _UploadButton(
            icon: Icons.camera_alt_outlined,
            label: '拍摄屏幕',
            primary: false,
            onTap: () => _pickImage(ImageSource.camera),
          ),
          SizedBox(height: 20 + MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final image = await _imagePicker.pickImage(
        source: source,
        // 收紧尺寸上限:长截图全尺寸解码会到 ~256MB 位图,低内存设备易 OOM。
        maxWidth: 2048,
        maxHeight: 8192,
        imageQuality: 88,
      );
      if (image == null) return;
      if (!mounted) return;
      setState(() {
        _imagePath = image.path;
        _ocrProgress = 0;
        _ocrStatus = '';
        _step = _ImportStep.recognizing;
      });
      await _startOcr(image.path);
    } catch (e) {
      if (!mounted) return;
      _showError('图片选择失败: $e');
      setState(() => _step = _ImportStep.upload);
    }
  }

  // ── 步骤2:识别中 ────────────────────────────────────────
  Widget _buildRecognizingStep() {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          Expanded(
            child: _imagePath != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(AppTheme.radiusLg),
                    child: Image.file(File(_imagePath!),
                        fit: BoxFit.contain,
                        // 预览不需要原始 2048×8192 位图(~67MB 解码),限宽省内存
                        cacheWidth: 1080,
                        errorBuilder: (_, __, ___) =>
                            const Icon(Icons.broken_image, size: 64)),
                  )
                : const SizedBox(),
          ),
          const SizedBox(height: 20),
          ClipRRect(
            borderRadius: BorderRadius.circular(AppTheme.radiusPill),
            child: LinearProgressIndicator(
              value: _ocrProgress <= 0 ? null : _ocrProgress,
              minHeight: 6,
              backgroundColor: AppTheme.borderLightOf(context),
              valueColor: AlwaysStoppedAnimation(AppTheme.brandOf(context)),
            ),
          ),
          const SizedBox(height: 10),
          Text(_ocrStatus.isEmpty ? '正在识别...' : _ocrStatus,
              style: TextStyle(
                  fontSize: 13,
                  color: AppTheme.textSecondaryOf(context),
                  fontFeatures: AppTheme.tabularFigures)),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () => OcrImportService.cancel(),
            child: const Text('取消'),
          ),
          SizedBox(height: MediaQuery.of(context).padding.bottom),
        ],
      ),
    );
  }

  Future<void> _startOcr(String imagePath) async {
    try {
      final result = await OcrImportService.recognizeImage(
        imagePath,
        onProgress: (progress, status) {
          if (!mounted) return;
          setState(() {
            _ocrProgress = progress;
            _ocrStatus = status;
          });
        },
      );

      if (!mounted) return;
      _rawOcrText = result.text;

      if (result.holdings.isEmpty) {
        setState(() {
          _holdings = [];
          _step = _ImportStep.preview;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('未识别到持仓信息,可查看 OCR 原文排查'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }

      final enhanced = await _enhanceHoldings(result);

      if (!mounted) return;
      setState(() {
        _holdings = enhanced;
        _step = _ImportStep.preview;
      });
    } on PpocrCancelled {
      if (mounted) setState(() => _step = _ImportStep.upload);
    } catch (e, stack) {
      debugPrint('[OCR] 异常: $e\n$stack');
      if (mounted) {
        _showError('识别失败: $e');
        setState(() => _step = _ImportStep.upload);
      }
    }
  }

  /// ── 匹配层:本地全目录 ────────────────────────────────────
  ///
  /// 判定规则(分数来自 [FundDirectory.match]):
  ///   ≥0.93 且后缀明确        → 直接采信(置信 0.92)
  ///   ≥0.86                  → 采信;若属「无后缀推断 C 类」→ 标人工确认
  ///   0.70~0.86              → 试探采信 + 标人工确认(置信 0.55)
  ///   <0.70 / 无候选          → 不采信,保留 OCR 名,归「待确认」组
  Future<List<_EnhancedHoldingItem>> _enhanceHoldings(
      OcrImportResult result) async {
    await FundDirectory.instance.ensureLoaded();
    final dir = FundDirectory.instance;
    debugPrint('[Import] ═══ 本地目录匹配 ═══ ${result.holdings.length} 条待匹配');

    final items = <_EnhancedHoldingItem>[];
    for (var i = 0; i < result.holdings.length; i++) {
      final h = result.holdings[i];
      final item = _EnhancedHoldingItem(
        code: h.code,
        name: h.name,
        ocrName: h.name,
        amount: h.amount,
        confidence: h.confidence,
        needsCodeMatch: h.needsCodeMatch,
        selected: h.amount > 0,
        yesterdayProfit: h.yesterdayProfit,
        holdingProfit: h.holdingProfit,
        holdingProfitRate: h.holdingProfitRate,
        strip: i < result.strips.length ? result.strips[i] : null,
      );

      if (h.name.length >= 3) {
        final candidates = dir.match(h.name);
        item.candidates = candidates;
        if (candidates.isNotEmpty) {
          final top = candidates.first;
          final ocrHasSuffix =
              RegExp(r'[A-Za-z]$').hasMatch(h.name.trim());
          final inferred = !ocrHasSuffix &&
              RegExp(r'[A-Za-z]$').hasMatch(top.name.trim());
          debugPrint(
              '[Import] OCR="${h.name}" → ${top.code} ${top.name} '
              'score=${top.score.toStringAsFixed(2)} inferred=$inferred');

          if (top.score >= 0.86) {
            item.code = top.code;
            item.fundCode = top.code;
            item.name = top.name;
            item.fundName = top.name;
            item.inferredShare = inferred;
            if (inferred) {
              item.needsCodeMatch = true;
              item.confidence = 0.55;
            } else {
              item.needsCodeMatch = false;
              item.confidence = top.score >= 0.93 ? 0.92 : 0.8;
            }
          } else if (top.score >= 0.70) {
            item.code = top.code;
            item.fundCode = top.code;
            item.name = top.name;
            item.fundName = top.name;
            item.inferredShare = inferred;
            item.needsCodeMatch = true;
            item.confidence = 0.55;
          } else {
            item.needsCodeMatch = true;
            item.confidence = 0.35;
          }
        } else {
          item.needsCodeMatch = true;
          item.confidence = 0.35;
        }
      }
      items.add(item);
    }
    return items;
  }

  // ── 步骤3:预览确认 ────────────────────────────────────────
  Widget _buildPreviewStep() {
    final needConfirm =
        _holdings.where((h) => h.needsCodeMatch || h.code.isEmpty).toList();
    final matched =
        _holdings.where((h) => !h.needsCodeMatch && h.code.isNotEmpty).toList();
    final total = _holdings.fold<double>(0, (s, h) => s + h.amount);
    final allSelected = _holdings.isNotEmpty &&
        _holdings.where((h) => h.amount > 0).every((h) => h.selected);

    return Column(
      children: [
        // 汇总条
        Container(
          margin: const EdgeInsets.fromLTRB(12, 10, 12, 4),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: AppTheme.surfaceCard(context),
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            boxShadow: AppTheme.cardShadow(Theme.of(context).brightness),
          ),
          child: Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Text('识别 ${_holdings.length} 只',
                        style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textPrimaryOf(context))),
                    if (needConfirm.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Text('待确认 ${needConfirm.length}',
                          style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.statusWarning)),
                    ],
                  ]),
                  const SizedBox(height: 2),
                  Text('合计 ${AppTheme.formatMoney(total)}',
                      style: TextStyle(
                          fontSize: 12,
                          color: AppTheme.textSecondaryOf(context),
                          fontFeatures: AppTheme.tabularFigures)),
                ],
              ),
              const Spacer(),
              TextAction(
                label: allSelected ? '取消全选' : '全选',
                onTap: () {
                  setState(() {
                    for (final h in _holdings) {
                      if (h.amount > 0) h.selected = !allSelected;
                    }
                  });
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: _holdings.isEmpty
              ? const EmptyStateView(
                  icon: Icons.search_off, title: '未识别到持仓信息')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  children: [
                    if (needConfirm.isNotEmpty) ...[
                      _sectionLabel(
                          '待确认(${needConfirm.length})', AppTheme.statusWarning),
                      ...needConfirm.map(_buildHoldingCard),
                    ],
                    if (matched.isNotEmpty) ...[
                      _sectionLabel('已匹配(${matched.length})', null),
                      ...matched.map(_buildHoldingCard),
                    ],
                  ],
                ),
        ),
        // 底部操作栏
        Container(
          padding: EdgeInsets.only(
            left: 16,
            right: 16,
            top: 10,
            bottom: 10 + MediaQuery.of(context).padding.bottom,
          ),
          decoration: BoxDecoration(
            color: AppTheme.surfaceElevated(context),
            border:
                Border(top: BorderSide(color: AppTheme.borderOf(context), width: 0.5)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => setState(() => _step = _ImportStep.upload),
                  child: const Text('重新选择'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: FilledButton(
                  onPressed: _selectedCount > 0 ? _confirmImport : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: AppTheme.brandOf(context),
                    padding: const EdgeInsets.symmetric(vertical: 13),
                  ),
                  child: Text('导入 $_selectedCount 只'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionLabel(String text, Color? color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Text(text,
          style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: color ?? AppTheme.textMutedOf(context))),
    );
  }

  int get _selectedCount =>
      _holdings.where((h) => h.selected && h.amount > 0).length;

  Widget _buildHoldingCard(_EnhancedHoldingItem h) {
    final isConvert = h.operationType == ImportOperationType.convert;
    final showOcrName = h.fundName != null && h.ocrName != h.fundName;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppTheme.surfaceCard(context),
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        border: Border.all(
          color: h.selected
              ? AppTheme.brandOf(context).withValues(alpha: 0.55)
              : AppTheme.borderOf(context),
          width: h.selected ? 1.2 : 0.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
            onTap: () => _openCandidateSheet(h),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 8, 12, 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 36,
                        height: 32,
                        child: Checkbox(
                          value: h.selected,
                          visualDensity: VisualDensity.compact,
                          onChanged: h.amount > 0
                              ? (v) =>
                                  setState(() => h.selected = v ?? false)
                              : null,
                          activeColor: AppTheme.brandOf(context),
                        ),
                      ),
                      Expanded(
                        child: Text(
                          h.fundName ?? h.name,
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: AppTheme.textPrimaryOf(context)),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (h.code.isNotEmpty)
                        _chip(h.code, AppTheme.brandOf(context))
                      else
                        _chip('未匹配', AppTheme.statusWarning),
                    ],
                  ),
                  if (showOcrName)
                    Padding(
                      padding: const EdgeInsets.only(left: 36, top: 1),
                      child: Text('识别原文 ${h.ocrName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 11,
                              color: AppTheme.textMutedOf(context))),
                    ),
                  if (_showStrips && h.strip != null)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(36, 5, 0, 2),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
                        child: Image.memory(
                          h.strip!,
                          height: 32,
                          width: double.infinity,
                          fit: BoxFit.fitWidth,
                          alignment: Alignment.centerLeft,
                          gaplessPlayback: true,
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.only(left: 36, top: 4),
                    child: Row(
                      children: [
                        _confidenceDot(h.confidence),
                        if (h.inferredShare) ...[
                          const SizedBox(width: 6),
                          Text('推断C类,点击核对',
                              style: const TextStyle(
                                  fontSize: 11,
                                  color: AppTheme.statusWarning)),
                        ],
                        const Spacer(),
                        SizedBox(
                          width: 84,
                          child: TextField(
                            controller: h.amountController,
                            keyboardType:
                                const TextInputType.numberWithOptions(
                                    decimal: true),
                            textAlign: TextAlign.right,
                            style: TextStyle(
                                fontSize: 13,
                                color: AppTheme.textPrimaryOf(context),
                                fontFeatures: AppTheme.tabularFigures),
                            decoration: InputDecoration(
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 7),
                              border: OutlineInputBorder(
                                borderRadius:
                                    BorderRadius.circular(AppTheme.radiusMd),
                                borderSide: BorderSide(
                                    color: AppTheme.borderOf(context)),
                              ),
                            ),
                            onChanged: (v) {
                              final amount = double.tryParse(v) ?? 0;
                              setState(() => h.amount = amount);
                            },
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text('元',
                            style: TextStyle(
                                fontSize: 12,
                                color: AppTheme.textMutedOf(context))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(42, 2, 12, 10),
            child: Column(
              children: [
                NeutralSegmented(
                  compact: true,
                  labels: const ['同步', '加仓', '减仓', '转换'],
                  selectedIndex: h.operationType.index,
                  onChanged: (i) => setState(
                      () => h.operationType = ImportOperationType.values[i]),
                ),
                if (isConvert) _buildConvertTarget(h),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(AppTheme.radiusSm),
      ),
      child: Text(text,
          style: TextStyle(
              fontSize: 11,
              color: color,
              fontFeatures: AppTheme.tabularFigures)),
    );
  }

  Widget _confidenceDot(double confidence) {
    final Color color;
    if (confidence >= 0.8) {
      color = AppTheme.statusSuccess;
    } else if (confidence >= 0.5) {
      color = AppTheme.statusWarning;
    } else {
      color = AppTheme.statusError;
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 7,
          height: 7,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text('${(confidence * 100).toStringAsFixed(0)}%',
            style: TextStyle(
                fontSize: 11,
                color: AppTheme.textMutedOf(context),
                fontFeatures: AppTheme.tabularFigures)),
      ],
    );
  }

  // ── 候选面板:一键改判 + 手动搜索兜底 ─────────────────────
  void _openCandidateSheet(_EnhancedHoldingItem h) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (sheetCtx) {
        var searching = false;
        var searchResults = <FundInfo>[];
        final searchCtrl = TextEditingController();
        return StatefulBuilder(builder: (ctx, setSheet) {
          Future<void> doSearch(String q) async {
            if (q.trim().length < 2) return;
            setSheet(() => searching = true);
            try {
              final results =
                  await getIt<FundRepository>().searchFund(q.trim());
              setSheet(() {
                searchResults = results
                    .where((r) => RegExp(r'^\d{6}$').hasMatch(r.code))
                    .toList();
                searching = false;
              });
            } catch (_) {
              setSheet(() => searching = false);
            }
          }

          void apply(String code, String name) {
            setState(() {
              h.code = code;
              h.fundCode = code;
              h.fundName = name;
              h.name = name;
              h.needsCodeMatch = false;
              h.inferredShare = false;
              h.confidence = 0.95;
              if (h.amount > 0) h.selected = true;
            });
            Navigator.of(sheetCtx).pop();
          }

          return SafeArea(
            child: Padding(
              padding: EdgeInsets.only(
                  bottom: MediaQuery.of(ctx).viewInsets.bottom),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                    maxHeight: MediaQuery.of(ctx).size.height * 0.72),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                      child: Text('核对基金',
                          style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppTheme.textPrimaryOf(ctx))),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                      child: Text('识别原文 ${h.ocrName}',
                          style: TextStyle(
                              fontSize: 12,
                              color: AppTheme.textSecondaryOf(ctx))),
                    ),
                    if (h.strip != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                        child: ClipRRect(
                          borderRadius:
                              BorderRadius.circular(AppTheme.radiusSm),
                          child: Image.memory(h.strip!,
                              height: 44,
                              width: double.infinity,
                              fit: BoxFit.fitWidth,
                              alignment: Alignment.centerLeft),
                        ),
                      ),
                    Flexible(
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        children: [
                          for (final c in h.candidates)
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              title: Text(c.name,
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: c.code == h.code
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: AppTheme.textPrimaryOf(ctx))),
                              subtitle: Text(
                                  '${c.code} · ${c.type.isEmpty ? '基金' : c.type} · 相似 ${(c.score.clamp(0.0, 1.0) * 100).toStringAsFixed(0)}%',
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textMutedOf(ctx),
                                      fontFeatures: AppTheme.tabularFigures)),
                              trailing: c.code == h.code
                                  ? Icon(Icons.check_circle,
                                      size: 18,
                                      color: AppTheme.brandOf(ctx))
                                  : null,
                              onTap: () => apply(c.code, c.name),
                            ),
                          if (h.candidates.isEmpty)
                            Padding(
                              padding: const EdgeInsets.all(16),
                              child: Text('本地目录无候选,试试手动搜索',
                                  style: TextStyle(
                                      fontSize: 13,
                                      color: AppTheme.textMutedOf(ctx))),
                            ),
                          const Divider(height: 16),
                          Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 8),
                            child: TextField(
                              controller: searchCtrl,
                              decoration: InputDecoration(
                                hintText: '手动搜索名称或代码',
                                isDense: true,
                                prefixIcon:
                                    const Icon(Icons.search, size: 18),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(
                                      AppTheme.radiusMd),
                                ),
                                suffixIcon: searching
                                    ? const Padding(
                                        padding: EdgeInsets.all(10),
                                        child: SizedBox(
                                            width: 16,
                                            height: 16,
                                            child: CircularProgressIndicator(
                                                strokeWidth: 2)),
                                      )
                                    : null,
                              ),
                              onSubmitted: doSearch,
                              onChanged: (v) {
                                if (v.trim().length >= 3) doSearch(v);
                              },
                            ),
                          ),
                          for (final r in searchResults)
                            ListTile(
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              title: Text(r.name,
                                  style: TextStyle(
                                      fontSize: 13.5,
                                      color: AppTheme.textPrimaryOf(ctx))),
                              subtitle: Text(r.code,
                                  style: TextStyle(
                                      fontSize: 11,
                                      color: AppTheme.textMutedOf(ctx))),
                              onTap: () => apply(r.code, r.name),
                            ),
                          const SizedBox(height: 8),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        });
      },
    );
  }

  /// 转换目标基金输入
  Widget _buildConvertTarget(_EnhancedHoldingItem h) {
    const warn = AppTheme.statusWarning;
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: warn.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(AppTheme.radiusMd),
        border: Border.all(color: warn.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.swap_horiz, size: 16, color: warn),
              SizedBox(width: 4),
              Text('转换至目标基金',
                  style: TextStyle(fontSize: 12, color: warn)),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: h.targetController,
            decoration: InputDecoration(
              hintText: '输入目标基金代码或名称搜索',
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
              ),
              suffixIcon: h.targetSearching
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: Padding(
                        padding: EdgeInsets.all(2),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : (h.targetCode.isNotEmpty
                      ? const Icon(Icons.check_circle,
                          color: AppTheme.statusSuccess, size: 20)
                      : const SizedBox.shrink()),
            ),
            onChanged: (v) => _searchTargetFund(h, v),
          ),
          if (h.targetSearchResults.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(top: 6),
              constraints: const BoxConstraints(maxHeight: 120),
              decoration: BoxDecoration(
                color: AppTheme.surfaceCard(context),
                borderRadius: BorderRadius.circular(AppTheme.radiusMd),
                border: Border.all(color: AppTheme.borderOf(context)),
              ),
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: h.targetSearchResults.length,
                itemBuilder: (_, i) {
                  final r = h.targetSearchResults[i];
                  if (r.code == h.code) return const SizedBox.shrink();
                  return ListTile(
                    dense: true,
                    title: Text(r.name, style: const TextStyle(fontSize: 13)),
                    subtitle:
                        Text(r.code, style: const TextStyle(fontSize: 11)),
                    onTap: () {
                      setState(() {
                        h.targetCode = r.code;
                        h.targetName = r.name;
                        h.targetSearchResults = [];
                        h.targetController.text = '${r.name} (${r.code})';
                      });
                    },
                  );
                },
              ),
            ),
          if (h.targetCode.isNotEmpty && h.targetCode == h.code)
            const Padding(
              padding: EdgeInsets.only(top: 4),
              child: Text('目标基金不能与源基金相同',
                  style: TextStyle(fontSize: 11, color: warn)),
            ),
        ],
      ),
    );
  }

  Future<void> _searchTargetFund(_EnhancedHoldingItem h, String query) async {
    if (query.trim().isEmpty) return;
    setState(() {
      h.targetCode = '';
      h.targetName = '';
      h.targetSearching = true;
    });
    try {
      final repo = getIt<FundRepository>();
      final results = await repo.searchFund(query);
      setState(() {
        h.targetSearchResults = results;
        h.targetSearching = false;
      });
    } catch (e) {
      debugPrint('[_searchTargetFund] 搜索 "$query" 失败: $e');
      setState(() => h.targetSearching = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('搜索失败,请检查网络后重试'),
            behavior: SnackBarBehavior.floating,
            duration: Duration(seconds: 2),
          ),
        );
      }
    }
  }

  void _showRawTextSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Container(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.6),
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('OCR 原文',
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textPrimaryOf(ctx))),
              const SizedBox(height: 8),
              Expanded(
                child: SingleChildScrollView(
                  child: SelectableText(
                    _rawOcrText.isEmpty ? '(空)' : _rawOcrText,
                    style: TextStyle(
                        fontSize: 11,
                        height: 1.5,
                        color: AppTheme.textSecondaryOf(ctx),
                        fontFamily: 'monospace'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // ── 步骤4:导入中 ──────────────────────────────────────────
  Widget _buildImportingStep() {
    return const Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CircularProgressIndicator(),
          SizedBox(height: 16),
          Text('正在导入...', style: TextStyle(fontSize: 16)),
        ],
      ),
    );
  }

  Future<void> _confirmImport() async {
    for (final h in _holdings.where(
        (h) => h.selected && h.operationType == ImportOperationType.convert)) {
      if (h.targetCode.isEmpty) {
        _showError('转换项 "${h.name}" 未选择目标基金');
        return;
      }
      if (h.targetCode == h.code) {
        _showError('转换项 "${h.name}" 目标基金不能与源基金相同');
        return;
      }
    }

    final noCode = _holdings
        .where((h) => h.selected && h.amount > 0 && h.code.isEmpty)
        .toList();
    if (noCode.isNotEmpty) {
      _showError('${noCode.length} 条记录未匹配基金代码,请点击卡片核对');
      return;
    }

    final shortName = _holdings
        .where((h) =>
            h.selected &&
            h.amount > 0 &&
            h.code.isNotEmpty &&
            (h.fundName ?? h.name).length < 4)
        .toList();
    if (shortName.isNotEmpty) {
      final names = shortName.map((h) => '"${h.fundName ?? h.name}"').join('、');
      _showError('以下记录名称过短,请点击卡片核对:$names');
      return;
    }

    final toImport = _holdings
        .where((h) => h.selected && h.amount > 0 && h.code.isNotEmpty)
        .toList();
    if (toImport.isEmpty) {
      _showError('请选择要导入的持仓');
      return;
    }

    setState(() => _step = _ImportStep.importing);

    try {
      final bloc = context.read<HoldingsBloc>();
      final repo = getIt<FundRepository>();
      final existingHoldings = await repo.getHoldings();

      // ── 预取当前净值(5 并发一批)。拿不到净值的不导——
      //    绝不允许 1.0 兜底:那会把市值当份额存,持仓虚高 nav 倍(历史事故)。
      final codes = <String>{
        for (final h in toImport) h.code,
        for (final h in toImport)
          if (h.operationType == ImportOperationType.convert) h.targetCode,
      }..removeWhere((c) => c.isEmpty);
      final navs = <String, double>{};
      final codeList = codes.toList();
      for (var i = 0; i < codeList.length; i += 5) {
        await Future.wait(codeList.skip(i).take(5).map((code) async {
          try {
            final d = await repo
                .fetchFundAccurateData(code)
                .timeout(const Duration(seconds: 8));
            if (d.nav > 0) navs[code] = d.nav;
          } catch (e) {
            debugPrint('[Import] 净值预取失败 $code: $e');
          }
        }));
      }

      // working = 现有持仓的工作副本,批内多个操作按序组合。
      final working = {for (var h in existingHoldings) h.code: h};
      final deletes = <String>{};
      final skipped = <String>[];
      final today = DateTime.now().toIso8601String().split('T')[0];
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      int imported = 0, added = 0, reduced = 0, converted = 0;

      HoldingRecord buildNew({
        required String code,
        required String name,
        required double marketValue,
        required double nav,
        double? profitRate,
        HoldingRecord? keepMetaOf,
      }) {
        final m = HoldingMath.fromMarketValue(
          marketValue: marketValue,
          nav: nav,
          holdingProfitRate: profitRate,
        );
        return HoldingRecord(
          code: code,
          name: name,
          shareClass: _detectShareClass(code, name),
          amount: m.cost,
          buyNetValue: m.buyNav,
          shares: m.shares,
          buyDate: keepMetaOf?.buyDate ?? today,
          holdingDays: keepMetaOf?.holdingDays ?? 0,
          createdAt: keepMetaOf?.createdAt ?? nowMs,
        );
      }

      for (final h in toImport) {
        final nav = navs[h.code];
        if (nav == null) {
          skipped.add(h.fundName ?? h.name);
          continue;
        }
        final name = h.name.isNotEmpty ? h.name : (h.fundName ?? h.code);
        final existing = working[h.code];

        switch (h.operationType) {
          case ImportOperationType.sync:
            // 同步 = 以截图为准整条重置;保留既有 buyDate/createdAt 元信息,
            // 成本用截图收益率还原,真实收益不丢。
            final rec = buildNew(
              code: h.code,
              name: name,
              marketValue: h.amount,
              nav: nav,
              profitRate: h.holdingProfitRate,
              keepMetaOf: existing,
            );
            working[h.code] = rec;
            deletes.remove(h.code);
            imported++;
            break;

          case ImportOperationType.add:
            if (existing != null) {
              final m = HoldingMath.addPosition(
                oldShares: existing.shares,
                oldCost: existing.amount,
                addMarketValue: h.amount,
                nav: nav,
              );
              working[h.code] = HoldingRecord(
                code: existing.code,
                name: existing.name,
                shareClass: existing.shareClass,
                amount: m.cost,
                buyNetValue: m.buyNav,
                shares: m.shares,
                buyDate: existing.buyDate,
                holdingDays: existing.holdingDays,
                createdAt: existing.createdAt,
              );
            } else {
              working[h.code] = buildNew(
                code: h.code,
                name: name,
                marketValue: h.amount,
                nav: nav,
              );
            }
            added++;
            break;

          case ImportOperationType.reduce:
            if (existing == null) break;
            final m = HoldingMath.reducePosition(
              oldShares: existing.shares,
              oldCost: existing.amount,
              oldBuyNav: existing.buyNetValue,
              reduceMarketValue: h.amount,
              nav: nav,
            );
            if (m.shares <= 0) {
              working.remove(h.code);
              deletes.add(h.code);
            } else {
              working[h.code] = HoldingRecord(
                code: existing.code,
                name: existing.name,
                shareClass: existing.shareClass,
                amount: m.cost,
                buyNetValue: m.buyNav,
                shares: m.shares,
                buyDate: existing.buyDate,
                holdingDays: existing.holdingDays,
                createdAt: existing.createdAt,
              );
            }
            reduced++;
            break;

          case ImportOperationType.convert:
            final navT = navs[h.targetCode];
            if (navT == null) {
              skipped.add('${h.targetName.isEmpty ? h.targetCode : h.targetName}(转换目标)');
              break;
            }
            // 源减仓
            if (existing != null) {
              final m = HoldingMath.reducePosition(
                oldShares: existing.shares,
                oldCost: existing.amount,
                oldBuyNav: existing.buyNetValue,
                reduceMarketValue: h.amount,
                nav: nav,
              );
              if (m.shares <= 0) {
                working.remove(h.code);
                deletes.add(h.code);
              } else {
                working[h.code] = HoldingRecord(
                  code: existing.code,
                  name: existing.name,
                  shareClass: existing.shareClass,
                  amount: m.cost,
                  buyNetValue: m.buyNav,
                  shares: m.shares,
                  buyDate: existing.buyDate,
                  holdingDays: existing.holdingDays,
                  createdAt: existing.createdAt,
                );
              }
            }
            // 目标加仓
            final target = working[h.targetCode];
            if (target != null) {
              final m = HoldingMath.addPosition(
                oldShares: target.shares,
                oldCost: target.amount,
                addMarketValue: h.amount,
                nav: navT,
              );
              working[h.targetCode] = HoldingRecord(
                code: target.code,
                name: target.name,
                shareClass: target.shareClass,
                amount: m.cost,
                buyNetValue: m.buyNav,
                shares: m.shares,
                buyDate: target.buyDate,
                holdingDays: target.holdingDays,
                createdAt: target.createdAt,
              );
            } else {
              working[h.targetCode] = buildNew(
                code: h.targetCode,
                name: h.targetName.isNotEmpty ? h.targetName : h.targetCode,
                marketValue: h.amount,
                nav: navT,
              );
              deletes.remove(h.targetCode);
            }
            converted++;
            break;
        }
      }

      // 只上送真正变化的记录。
      final existingMapOrig = {for (var h in existingHoldings) h.code: h};
      final upserts = working.values
          .where((r) => !identical(existingMapOrig[r.code], r))
          .toList();

      if (upserts.isEmpty && deletes.isEmpty) {
        if (!mounted) return;
        _showError(skipped.isEmpty
            ? '没有可导入的变更'
            : '净值获取失败,未导入:${skipped.take(3).join('、')}${skipped.length > 3 ? ' 等${skipped.length}只' : ''}');
        setState(() => _step = _ImportStep.preview);
        return;
      }

      bloc.add(HoldingsBatchImport(upserts, deletes: deletes.toList()));

      if (!mounted) return;
      String msg = '';
      if (imported > 0) msg += '同步 $imported ';
      if (added > 0) msg += '加仓 $added ';
      if (reduced > 0) msg += '减仓 $reduced ';
      if (converted > 0) msg += '转换 $converted ';
      if (skipped.isNotEmpty) msg += '· ${skipped.length} 只净值获取失败已跳过';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(msg.trim()), behavior: SnackBarBehavior.floating),
      );

      context.pop();
    } catch (e) {
      if (!mounted) return;
      _showError('导入失败: $e');
      setState(() => _step = _ImportStep.preview);
    }
  }

  /// 检测份额类别:从基金名尾部或代码最后一个字符识别
  static const _shareClasses = {
    'A', 'B', 'C', 'D', 'E', 'F', 'H', 'I', 'R', 'Y',
  };
  String _detectShareClass(String code, String name) {
    if (name.isNotEmpty) {
      final nameLast = name[name.length - 1].toUpperCase();
      if (_shareClasses.contains(nameLast)) return nameLast;
    }
    if (code.isNotEmpty) {
      final codeLast = code[code.length - 1].toUpperCase();
      if (_shareClasses.contains(codeLast)) return codeLast;
    }
    return 'A';
  }

  void _showError(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(msg),
          behavior: SnackBarBehavior.floating,
          backgroundColor: AppTheme.statusError),
    );
  }
}

// ── 内部类 ──────────────────────────────────────────────────
enum _ImportStep { upload, recognizing, preview, importing }

/// 增强的持仓项(用于UI)
class _EnhancedHoldingItem {
  String code;
  String name;
  final String ocrName; // OCR 识别原文(匹配改名后仍保留展示)
  double amount;
  double confidence;
  bool needsCodeMatch;
  bool selected;
  bool inferredShare = false;
  ImportOperationType operationType = ImportOperationType.sync;
  String? fundCode;
  String? fundName;
  double? yesterdayProfit;
  double? holdingProfit;
  double? holdingProfitRate;
  List<FundCandidate> candidates = [];
  final Uint8List? strip;

  // 转换专用
  String targetCode = '';
  String targetName = '';
  bool targetSearching = false;
  List<FundInfo> targetSearchResults = [];

  final amountController = TextEditingController();
  final targetController = TextEditingController();

  _EnhancedHoldingItem({
    required this.code,
    required this.name,
    required this.ocrName,
    required this.amount,
    this.confidence = 0.5,
    this.needsCodeMatch = false,
    this.selected = false,
    this.yesterdayProfit,
    this.holdingProfit,
    this.holdingProfitRate,
    this.strip,
  }) {
    amountController.text = amount > 0 ? amount.toStringAsFixed(2) : '';
  }

  void disposeControllers() {
    amountController.dispose();
    targetController.dispose();
  }
}

class _UploadButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool primary;
  final VoidCallback onTap;

  const _UploadButton({
    required this.icon,
    required this.label,
    required this.primary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final brand = AppTheme.brandOf(context);
    return Material(
      color: primary ? brand : AppTheme.surfaceCard(context),
      borderRadius: BorderRadius.circular(AppTheme.radiusLg),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppTheme.radiusLg),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(vertical: 14),
          decoration: BoxDecoration(
            border: primary
                ? null
                : Border.all(color: AppTheme.borderOf(context)),
            borderRadius: BorderRadius.circular(AppTheme.radiusLg),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon,
                  size: 20,
                  color: primary ? AppTheme.textInverse : brand),
              const SizedBox(width: 8),
              Text(label,
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: primary
                          ? AppTheme.textInverse
                          : AppTheme.textPrimaryOf(context))),
            ],
          ),
        ),
      ),
    );
  }
}
