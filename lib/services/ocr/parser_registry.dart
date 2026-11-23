import '../../models/document.dart';
import 'field_dedup.dart';
import 'ocr_models.dart';
import 'parsers/bank_card_parser.dart';
import 'parsers/driver_license_parser.dart';
import 'parsers/generic_parser.dart';
import 'parsers/household_parser.dart';
import 'parsers/id_card_parser.dart';
import 'parsers/passport_parser.dart';
import 'parsers/social_security_parser.dart';
import 'schemas.dart';
import 'validators.dart';

/// 按证件类型分发解析器。
ParsedDocument parseOcr(String typeKey, List<OcrLine> lines) {
  final parser = switch (typeKey) {
    'id_card' => IdCardParser(),
    'passport' => PassportParser(),
    'driver_license' => DriverLicenseParser(),
    'bank_card' => BankCardParser(),
    'social_security' => SocialSecurityParser(),
    'household' => HouseholdParser(),
    _ => GenericParser(),
  };
  return parser.parse(lines);
}

/// 合并两次识别结果（正反面分开识别时用）：
/// - 字段取并集；同一字段两边都有时保留置信度高的；
/// - 通用“号码”与另一号码类字段值相同时去重，只留具体的；
/// - 原文与片段拼接去重。
ParsedDocument mergeParsed(ParsedDocument a, ParsedDocument b) {
  final merged = <String, ParsedField>{};
  for (final f in a.fields) {
    merged[f.key] = f;
  }
  for (final f in b.fields) {
    final existing = merged[f.key];
    if (existing == null || f.confidence > existing.confidence) {
      merged[f.key] = f;
    }
  }
  final schema = documentFieldSchemas[a.typeKey] ?? genericFieldSchema;
  final order = {for (var i = 0; i < schema.length; i++) schema[i].key: i};
  final fields = dedupeParsedFields(merged.values.toList())
    ..sort((x, y) => (order[x.key] ?? 999).compareTo(order[y.key] ?? 999));
  final segments = <String>[
    ...a.segments,
    for (final s in b.segments) if (!a.segments.contains(s)) s,
  ];
  final rawText = [
    a.rawText,
    b.rawText,
  ].where((t) => t.trim().isNotEmpty).join('\n');
  return ParsedDocument(
    typeKey: a.typeKey,
    fields: fields,
    rawText: rawText,
    segments: segments,
  );
}

/// 把解析结果映射回核心记录字段：
/// 号码 / 签发日期 / 有效期至，并把全部结构化字段存入 fields，
/// 识别全文存入 ocrText。已有的手动填写值不被覆盖（只填空）。
DocumentRecord applyParsedToRecord(
  DocumentRecord doc,
  ParsedDocument parsed,
) {
  final fields = Map<String, String>.from(doc.fields);
  final confidences = Map<String, double>.from(doc.fieldConfidence);
  for (final f in parsed.fields) {
    fields.putIfAbsent(f.key, () => f.value);
    confidences.putIfAbsent(f.key, () => f.confidence);
  }

  var number = doc.number;
  final numberKey = numberFieldByType[doc.typeId];
  if (number.isEmpty && numberKey != null) {
    number = parsed.valueOf(numberKey) ?? '';
  }

  DateTime? issueDate = doc.issueDate;
  final issueKey = issueDateFieldByType[doc.typeId];
  if (issueDate == null && issueKey != null) {
    final raw = parsed.valueOf(issueKey);
    if (raw != null) issueDate = parseDateText(raw);
  }

  DateTime? expiryDate = doc.expiryDate;
  final expiryKey = expiryFieldByType[doc.typeId];
  if (expiryDate == null && expiryKey != null) {
    final raw = parsed.valueOf(expiryKey);
    if (raw != null) {
      if (doc.typeId == 'bank_card') {
        expiryDate = parseMonthYearText(raw);
      } else if (expiryKey == 'valid_period') {
        expiryDate = periodEndFromText(raw);
      } else {
        expiryDate = parseDateText(raw);
      }
    }
  }

  return doc.copyWith(
    number: number,
    issueDate: issueDate,
    expiryDate: expiryDate,
    fields: fields,
    fieldConfidence: confidences,
    ocrText: parsed.rawText.isEmpty ? doc.ocrText : parsed.rawText,
    updatedAt: DateTime.now(),
  );
}
