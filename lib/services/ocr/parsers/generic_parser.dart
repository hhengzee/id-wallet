import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 自定义类型通用解析：全文识别，自动提取通用字段
/// （姓名、号码、日期类）；结构化字段识别不到时至少保留全文，
/// 供用户在编辑页手动复制或点选填入。
class GenericParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'custom';

    // 号码：优先身份证号，其次银行卡号，其次任意 6 位以上数字串。
    ({String value, double confidence})? numberHit;
    numberHit = findIdNumber(lines);
    numberHit ??= findBankCardNumber(lines);
    if (numberHit == null) {
      final found = firstMatchInLines(lines, RegExp(r'\b\d{6,}\b'));
      if (found != null) numberHit = found;
    }

    // 日期：全文第一个合法日期。
    ({String value, double confidence})? dateHit;
    final firstDate = findFirstDateAsIso(lines);
    if (firstDate != null) dateHit = firstDate;

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'name'), findName(lines)),
      if (numberHit != null)
        ParsedField(
          key: 'number',
          label: '号码',
          value: cleanFieldValue(numberHit.value),
          confidence: numberHit.confidence,
        ),
      if (dateHit != null)
        ParsedField(
          key: 'date',
          label: '日期',
          value: cleanFieldValue(dateHit.value),
          confidence: dateHit.confidence,
          issue: validateDateText(dateHit.value),
        ),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
