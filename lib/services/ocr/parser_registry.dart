import '../../models/document.dart';
import 'field_dedup.dart';
import 'ocr_models.dart';
import 'parser_base.dart';
import 'parsers/bank_card_parser.dart';
import 'parsers/driver_license_parser.dart';
import 'parsers/generic_parser.dart';
import 'parsers/household_parser.dart';
import 'parsers/id_card_parser.dart';
import 'parsers/insurance_parser.dart';
import 'parsers/passport_parser.dart';
import 'parsers/social_security_parser.dart';
import 'schemas.dart';
import 'validators.dart';

/// 按证件类型分发解析器。
/// [extraAttempts]：同一张照片其他方向试认的识别行（银行卡多路
/// 汇总选号用；其他类型忽略）。
ParsedDocument parseOcr(
  String typeKey,
  List<OcrLine> lines, {
  List<List<OcrLine>> extraAttempts = const [],
}) {
  final parser = switch (typeKey) {
    'id_card' => IdCardParser(),
    'passport' => PassportParser(),
    'driver_license' => DriverLicenseParser(),
    'bank_card' => BankCardParser(),
    'social_security' => SocialSecurityParser(),
    'household' => HouseholdParser(),
    'insurance' => InsuranceParser(),
    _ => GenericParser(),
  };
  if (parser is BankCardParser) {
    return parser.parse(lines, extraAttempts: extraAttempts);
  }
  return parser.parse(lines);
}

/// 合并两次识别结果（正反面分开识别时用）：
/// - 字段取并集；同一字段两边都有时保留置信度高的；
/// - 通用“号码”与另一号码类字段值相同时去重，只留具体的；
/// - 原文与片段拼接去重。
/// - 合并后按最终值重算每个字段的校验问题（第 5a 条）：
///   字段的 issue 只在解析时按当时的候选值算过一次，合并可能换掉
///   值却留下了旧 issue；重算后 issue 与最终展示的值一致，
///   通过 Luhn 的号码不再被旧 issue 误标。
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
  // 合并后按最终值重算每个字段的校验问题（第 5a 条）：字段的 issue
  // 只在解析时按当时的候选值算过一次，合并可能换掉值却留下旧 issue；
  // 重算后 issue 与最终展示的值一致，通过 Luhn 的号码不再被旧 issue 误标。
  final revalidated = <ParsedField>[];
  for (final f in fields) {
    final issue =
        validateParsedValue(a.typeKey, defOf(a.typeKey, f.key), f.value);
    revalidated.add(
      issue == null ? f.copyWith(clearIssue: true) : f.copyWith(issue: issue),
    );
  }
  return ParsedDocument(
    typeKey: a.typeKey,
    fields: revalidated,
    rawText: rawText,
    segments: segments,
  );
}

/// 把解析结果映射回核心记录字段：
/// 号码 / 签发日期 / 有效期至，并把全部结构化字段存入 fields，
/// 识别全文存入 ocrText。已有的手动填写值不被覆盖（只填空）。
/// - 证件名称（label）不在这里动：第 3 条修订后证件名称字段已从界面
///   去掉，卡片标题改用类型名；label 只在新建保存时由编辑页按类型名
///   写入，存量值原样保留，识别结果不再往 label 里填姓名。
/// - 有效期限类字段的起始日期同时作为签发日期（起日）。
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

  final label = doc.label;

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
      } else if (expiryKey == periodFieldKey(doc.typeId)) {
        // 有效期限 / 保险期类字段：取截止日期接进到期提醒
        // （到期前 30/7/1 天），起始日期同时作为签发日期（起日）。
        expiryDate = periodEndFromText(raw);
        // 有效期限的起始日期就是签发日期（户口本等有单独签发日期
        // 字段的类型已在上面取过，不会被覆盖）。
        issueDate ??= periodStartFromText(raw);
      } else {
        expiryDate = parseDateText(raw);
      }
    }
  }

  return doc.copyWith(
    label: label,
    number: number,
    issueDate: issueDate,
    expiryDate: expiryDate,
    fields: fields,
    fieldConfidence: confidences,
    ocrText: parsed.rawText.isEmpty ? doc.ocrText : parsed.rawText,
    updatedAt: DateTime.now(),
  );
}
