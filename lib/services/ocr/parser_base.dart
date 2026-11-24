import 'ocr_models.dart';
import 'schemas.dart';
import 'text_utils.dart';
import 'validators.dart';

/// 各证件 parser 的共用逻辑。

/// 按字段定义与证件类型选择校验函数。
String? validateParsedValue(String typeKey, FieldDef def, String value) {
  switch (def.kind) {
    case FieldKind.date:
      return validateDateText(value);
    case FieldKind.monthYear:
      return validateMonthYearText(value);
    case FieldKind.period:
      return validatePeriodText(value);
    case FieldKind.number:
      switch (def.key) {
        case 'id_number':
        case 'license_number':
        case 'social_number':
          return validateIdNumber(value);
        case 'card_number':
          return validateBankCardNumber(value);
        case 'security_code':
          return validateSecurityCode(value);
        case 'passport_number':
          return validatePassportNumber(value);
        case 'household_number':
          return validateHouseholdNumber(value);
        default:
          return null;
      }
    case FieldKind.text:
      if (value.contains('�')) return '含有乱码，请核对';
      switch (def.key) {
        case 'gender':
          return validateGender(value);
        case 'ethnicity':
          return validateEthnicity(value);
        case 'card_scheme':
          return validateCardScheme(value);
        case 'card_type':
          return validateCardType(value);
        case 'plate_number':
          return validatePlateNumber(value);
        case 'name':
        case 'holder_name':
        case 'member_name':
        case 'name_pinyin':
          return validateName(value);
        default:
          return null;
      }
  }
}

/// 由提取结果构造字段；未提取到返回 null（留空，不编造）。
ParsedField? buildField(
  String typeKey,
  FieldDef def,
  ({String value, double confidence})? hit,
) {
  if (hit == null) return null;
  final value = cleanFieldValue(hit.value);
  if (value.isEmpty) return null;
  return ParsedField(
    key: def.key,
    label: def.label,
    value: value,
    confidence: hit.confidence,
    issue: validateParsedValue(typeKey, def, value),
  );
}

/// 由起止两个日期命中结果构造一个期限字段（默认 'valid_period'，
/// 保险传 periodKey: 'insurance_period'）：
/// 两边都有为“起始 — 截止”；只有起始为“起始 — ”；只有截止为单个日期；
/// 两边都没有返回 null（留空，不编造）。日期命中但解析失败时保留
/// 原文、由校验标出，不编造、不静默丢掉。
ParsedField? buildPeriodField(
  String typeKey,
  ({String value, double confidence})? startHit,
  ({String value, double confidence})? endHit, {
  String periodKey = 'valid_period',
}) {
  if (startHit == null && endHit == null) return null;
  String? startText;
  String? endText;
  var confidence = 1.0;
  if (startHit != null) {
    startText = parseDateText(startHit.value) == null
        ? cleanFieldValue(startHit.value)
        : normalizeDateText(startHit.value);
    confidence = startHit.confidence;
  }
  if (endHit != null) {
    endText = parseDateText(endHit.value) == null
        ? cleanFieldValue(endHit.value)
        : normalizeDateText(endHit.value);
    if (startHit == null) {
      confidence = endHit.confidence;
    } else if (endHit.confidence < confidence) {
      confidence = endHit.confidence;
    }
  }
  final text = startText != null && endText != null
      ? '$startText — $endText'
      : startText != null
          ? '$startText — '
          : endText!;
  return buildField(
    typeKey,
    defOf(typeKey, periodKey),
    (value: text, confidence: confidence),
  );
}

/// 从字段定义列表中取某个字段的定义。
FieldDef defOf(String typeKey, String key) {
  final schema = documentFieldSchemas[typeKey] ?? genericFieldSchema;
  return schema.firstWhere(
    (d) => d.key == key,
    orElse: () => FieldDef(key: key, label: key),
  );
}

/// 解析器基类：子 parser 只需实现 [parse]，用 [buildField] 组装字段。
abstract class DocumentParser {
  ParsedDocument parse(List<OcrLine> lines);
}

/// 构造解析结果：按 schema 顺序排列已提取字段，并附上识别原文与行片段。
ParsedDocument buildResult(
  String typeKey,
  List<OcrLine> lines,
  List<ParsedField?> fields,
) {
  final schema = documentFieldSchemas[typeKey] ?? genericFieldSchema;
  final order = {for (var i = 0; i < schema.length; i++) schema[i].key: i};
  final present = fields.whereType<ParsedField>().toList()
    ..sort((a, b) =>
        (order[a.key] ?? 999).compareTo(order[b.key] ?? 999));
  final segments = lines
      .map((l) => normalizeLine(l.text))
      .where((t) => t.isNotEmpty)
      .toList();
  return ParsedDocument(
    typeKey: typeKey,
    fields: present,
    rawText: joinLines(lines),
    segments: segments,
  );
}
