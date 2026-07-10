import '../../ocr_models.dart';

/// OCR parser contract.
///
/// Parser 只负责把已归一化的 OCR line/block 转成持仓记录；调度、评分、UI 导入不放这里。
abstract interface class OcrParser {
  List<RecognizedHolding> parse(List<String> lines);
}
