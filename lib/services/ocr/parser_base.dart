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
