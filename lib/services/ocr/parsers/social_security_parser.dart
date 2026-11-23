import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 社保卡解析：姓名、社会保障号码（即身份证号，GB11643 校验）、
/// 发卡日期、有效期、发卡机构。
class SocialSecurityParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'social_security';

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

    // 有效期：社保卡上常写作“有效期 2025-01 至 2035-01”或“有效期限”。
    // 年月区间取截止月（换算为该月最后一天）；完整日期直接解析。
    ({String value, double confidence})? expiryHit;
    final expiryLabel = valueAfterLabel(lines, ['有效期', '有效期限']);
    if (expiryLabel != null) {
      final periodYm = RegExp(
        r'(\d{4})年(\d{1,2})月\s*(?:至|-|—|~)\s*(\d{4})年(\d{1,2})月',
      ).firstMatch(expiryLabel.value);
      if (periodYm != null) {
        final year = int.parse(periodYm.group(3)!);
        final month = int.parse(periodYm.group(4)!);
        if (month >= 1 && month <= 12) {
          expiryHit = (
            value: formatIso(DateTime(year, month + 1, 0)),
            confidence: expiryLabel.confidence,
          );
        }
      } else {
        final singleYm = RegExp(r'(\d{4})年(\d{1,2})月')
            .firstMatch(expiryLabel.value);
        if (singleYm != null) {
          final year = int.parse(singleYm.group(1)!);
          final month = int.parse(singleYm.group(2)!);
          if (month >= 1 && month <= 12) {
            expiryHit = (
              value: formatIso(DateTime(year, month + 1, 0)),
              confidence: expiryLabel.confidence,
            );
          }
        } else {
          final m = RegExp(
            r'\d{4}[-/.年]\d{1,2}(?:[-/.月]\d{1,2}日?)?',
          ).firstMatch(expiryLabel.value);
          if (m != null) {
            expiryHit =
                (value: m.group(0)!, confidence: expiryLabel.confidence);
          }
        }
      }
    }
    expiryHit ??= findDate(lines, afterLabels: ['有效期', '有效期限']);

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'name'), findName(lines)),
      buildField(
        typeKey,
        defOf(typeKey, 'social_number'),
        findIdNumber(lines),
      ),
      dateField('issue_date', findDate(lines, afterLabels: ['发卡日期', '发卡'])),
      dateField('expiry_date', expiryHit),
      buildField(
        typeKey,
        defOf(typeKey, 'authority'),
        findAuthority(lines, labels: ['发卡机构', '发卡单位', '签发机关']),
      ),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
