import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 护照解析：个人信息页。
/// 姓名（中文 + 拼音）、护照号码、性别、出生日期、出生地点、
/// 签发地点、签发日期、有效期至。
class PassportParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'passport';

    // 姓名拼音：护照上为全大写拉丁字母行，如“ZHANG SAN”。
    ({String value, double confidence})? pinyinHit;
    final nameHit = findName(lines, labels: ['姓名', 'Name']);
    for (final line in lines) {
      final text = normalizeLine(line.text);
      if (RegExp(r'^[A-Z][A-Z\s]{3,}$').hasMatch(text) &&
          !text.contains('CHINA') &&
          !text.contains('PASSPORT')) {
        pinyinHit = (value: text, confidence: line.confidence);
        break;
      }
    }

    // 出生日期：标签“出生日期”后的日期；没有标签时取第一个日期。
    var birthHit = findDate(lines, afterLabels: ['出生日期', '出生']);
    birthHit ??= findDate(lines);

    ParsedField? dateField(String key, ({String value, double confidence})? hit) {
      if (hit == null) return null;
      final parsed = parseDateText(hit.value);
      if (parsed != null) {
        return buildField(
          typeKey,
          defOf(typeKey, key),
          (value: formatIso(parsed), confidence: hit.confidence),
        );
      }
      return ParsedField(
        key: key,
        label: defOf(typeKey, key).label,
        value: cleanFieldValue(hit.value),
        confidence: hit.confidence,
        issue: validateDateText(hit.value),
      );
    }

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'name'), nameHit),
      buildField(
        typeKey,
        defOf(typeKey, 'name_pinyin'),
        pinyinHit == null
            ? null
            : (value: pinyinHit.value, confidence: pinyinHit.confidence),
      ),
      buildField(
        typeKey,
        defOf(typeKey, 'passport_number'),
        findPassportNumber(lines),
      ),
      buildField(typeKey, defOf(typeKey, 'gender'), findGender(lines)),
      dateField('birth_date', birthHit),
      buildField(
        typeKey,
        defOf(typeKey, 'birth_place'),
        findPlace(lines, ['出生地点', '出生地']),
      ),
      buildField(
        typeKey,
        defOf(typeKey, 'issue_place'),
        findPlace(lines, ['签发地点', '签发地']),
      ),
      // 有效期限是一个字段：签发日期 — 有效期至。
      buildPeriodField(
        typeKey,
        findDate(lines, afterLabels: ['签发日期']),
        findDate(lines, afterLabels: ['有效期至', '有效期']),
      ),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
