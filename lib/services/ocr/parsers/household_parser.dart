import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 户口本解析：首页（户主姓名/户号/住址/签发机关/签发日期/户别）
/// 与内页成员（姓名、与户主关系）。
class HouseholdParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'household';

    // 户号：标签后的 6~18 位数字。
    ({String value, double confidence})? householdNumberHit;
    final numberLabel = valueAfterLabel(lines, ['户号']);
    if (numberLabel != null) {
      final m = RegExp(r'\d{6,18}').firstMatch(numberLabel.value);
      if (m != null) {
        householdNumberHit =
            (value: m.group(0)!, confidence: numberLabel.confidence);
      }
    }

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

    // 户别：标签后的“农业家庭户 / 非农业家庭户 / 家庭户”等。
    ({String value, double confidence})? householdTypeHit;
    final typeLabel = valueAfterLabel(lines, ['户别']);
    if (typeLabel != null) {
      final m = RegExp(r'^[\u4e00-\u9fa5]{2,10}户?').firstMatch(typeLabel.value);
      if (m != null) {
        householdTypeHit =
            (value: m.group(0)!, confidence: typeLabel.confidence);
      }
    }

    // 内页成员：姓名标签后 + 与户主关系标签后。
    final memberNameHit = findName(lines, labels: ['姓名']);
    ({String value, double confidence})? relationHit;
    final relationLabel = valueAfterLabel(lines, ['与户主关系', '与户主的关系']);
    if (relationLabel != null) {
      final m = RegExp(r'^[\u4e00-\u9fa5]{1,6}').firstMatch(relationLabel.value);
      if (m != null) {
        relationHit = (value: m.group(0)!, confidence: relationLabel.confidence);
      }
    }

    // 户主姓名：优先“户主姓名”标签；没有时，若同时出现户号则把“姓名”当户主。
    ({String value, double confidence})? holderHit;
    holderHit = findName(lines, labels: ['户主姓名', '户主']);
    holderHit ??= householdNumberHit == null ? null : memberNameHit;

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'holder_name'), holderHit),
      buildField(
        typeKey,
        defOf(typeKey, 'household_number'),
        householdNumberHit,
      ),
      buildField(typeKey, defOf(typeKey, 'address'), findAddress(lines)),
      buildField(
        typeKey,
        defOf(typeKey, 'authority'),
        findAuthority(lines, labels: ['签发机关', '发证机关']),
      ),
      dateField('issue_date', findDate(lines, afterLabels: ['签发日期'])),
      buildField(typeKey, defOf(typeKey, 'household_type'), householdTypeHit),
      // 内页成员：只有拍到成员页且户主姓名不是从“姓名”取来时才填成员。
      if (householdNumberHit == null)
        buildField(typeKey, defOf(typeKey, 'member_name'), memberNameHit),
      buildField(typeKey, defOf(typeKey, 'member_relation'), relationHit),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
