import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 身份证解析：正面（姓名/性别/民族/出生/住址/身份证号）与
/// 背面（签发机关/有效期限），正反面分开识别后合并。
///
/// 交叉核对：
/// - 出生日期与号码第 7~14 位；
/// - 性别与号码第 17 位奇偶；
/// - 18 位号码做 GB11643 校验码校验。
class IdCardParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'id_card';
    final idHit = findIdNumber(lines);
    final birthHit = findDate(lines, afterLabels: ['出生']);
    final genderHit = findGender(lines);

    ParsedField? birthField;
    if (birthHit != null) {
      final parsed = parseDateText(birthHit.value);
      if (parsed != null) {
        birthField = buildField(
          typeKey,
          defOf(typeKey, 'birth_date'),
          (value: formatIso(parsed), confidence: birthHit.confidence),
        );
      } else {
        // 日期非法（如 2 月 30 日）：保留原文并标注错误，不编造日期。
        birthField = ParsedField(
          key: 'birth_date',
          label: '出生',
          value: cleanFieldValue(birthHit.value),
          confidence: birthHit.confidence,
          issue: validateDateText(birthHit.value),
        );
      }
    }

    var genderField = buildField(
      typeKey,
      defOf(typeKey, 'gender'),
      genderHit,
    );

    // 交叉核对（仅当身份证号本身通过校验时做，避免误报）。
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
            issue: '与身份证号内嵌日期不一致',
          );
        }
      }
      if (genderField != null && idGender != null) {
        if (genderField.value != idGender) {
          genderField = genderField.copyWith(
            issue: '与身份证号第 17 位奇偶不一致',
          );
        }
      }
    }

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'name'), findName(lines)),
      buildField(typeKey, defOf(typeKey, 'id_number'), idHit),
      genderField,
      buildField(typeKey, defOf(typeKey, 'ethnicity'), findEthnicity(lines)),
      birthField,
      buildField(typeKey, defOf(typeKey, 'address'), findAddress(lines)),
      buildField(
        typeKey,
        defOf(typeKey, 'authority'),
        findAuthority(lines, labels: ['签发机关']),
      ),
      buildField(typeKey, defOf(typeKey, 'valid_period'), findPeriod(lines)),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
