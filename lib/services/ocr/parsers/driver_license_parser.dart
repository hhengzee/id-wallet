import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 驾驶证解析：主页（姓名/证号/性别/出生日期/住址/准驾车型/
/// 初次领证日期/有效期限/签发机关）与副页。
/// 证号即身份证号，同样做 GB11643 校验与交叉核对。
class DriverLicenseParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'driver_license';
    final idHit = findIdNumber(lines);
    final birthHit = findDate(lines, afterLabels: ['出生日期', '出生']);
    final genderHit = findGender(lines);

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

    var birthField = dateField('birth_date', birthHit);
    var genderField = buildField(
      typeKey,
      defOf(typeKey, 'gender'),
      genderHit,
    );

    // 交叉核对（仅当证号本身通过校验时做）。
    if (idHit != null && validateIdNumber(idHit.value) == null) {
      final idBirth = birthDateFromIdNumber(idHit.value);
      final idGender = genderFromIdNumber(idHit.value);
      if (birthField != null && idBirth != null) {
        final parsed = parseDateText(birthField.value);
        if (parsed != null &&
            (parsed.year != idBirth.year ||
                parsed.month != idBirth.month ||
                parsed.day != idBirth.day)) {
          birthField = birthField.copyWith(
            issue: '与证号内嵌日期不一致',
          );
        }
      }
      if (genderField != null && idGender != null) {
        if (genderField.value != idGender) {
          genderField = genderField.copyWith(
            issue: '与证号第 17 位奇偶不一致',
          );
        }
      }
    }

    // 准驾车型：标签后的一串大写字母数字，如 C1、A2。
    ({String value, double confidence})? classHit;
    final classLabel = valueAfterLabel(lines, ['准驾车型']);
    if (classLabel != null) {
      final m = RegExp(r'[A-Z][0-9]?').firstMatch(classLabel.value);
      if (m != null) {
        classHit = (value: m.group(0)!, confidence: classLabel.confidence);
      }
    }

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'name'), findName(lines)),
      buildField(typeKey, defOf(typeKey, 'license_number'), idHit),
      genderField,
      birthField,
      buildField(typeKey, defOf(typeKey, 'address'), findAddress(lines)),
      buildField(typeKey, defOf(typeKey, 'vehicle_class'), classHit),
      dateField(
        'first_issue_date',
        findDate(lines, afterLabels: ['初次领证日期', '初次领证']),
      ),
      buildField(typeKey, defOf(typeKey, 'valid_period'), findPeriod(lines)),
      buildField(
        typeKey,
        defOf(typeKey, 'authority'),
        findAuthority(lines, labels: ['签发机关', '发证机关']),
      ),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
