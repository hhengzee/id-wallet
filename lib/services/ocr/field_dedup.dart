import 'ocr_models.dart';
import 'schemas.dart';

/// 字段去重（第 6 条反馈：避免“证件号码”和“身份证号码”同时出现）。
///
/// 规则：
/// 1. 某证件类型的号码字段（如身份证的 id_number）与核心记录号码
///    （详情页“证件号码”行已展示）值相同时，只保留核心号码行；
/// 2. 两个号码类字段值相同（忽略空格与大小写）时，只保留标签更具体的
///    一个（如“身份证号”优先于通用“号码”）；
/// 3. 其余字段不去重（同名不同人等情况不做猜测）。
/// 比较时忽略全部空白与大小写差异。

/// 号码类字段键。
const Set<String> numberFieldKeys = {
  'number',
  'id_number',
  'passport_number',
  'license_number',
  'card_number',
  'social_number',
  'household_number',
};

/// 用于比较的归一化值：去掉全部空白、转大写。
String normalizeFieldValue(String value) =>
    value.replaceAll(RegExp(r'\s+'), '').toUpperCase();

/// 展示用的一行（key/label/value 三元组）。
typedef DisplayFieldRow = ({
  String key,
  String label,
  String value,
});

/// 对展示行去重。按 schema 顺序传入，返回去重后的行（保持原顺序）。
List<DisplayFieldRow> dedupeDisplayFields(
  List<DisplayFieldRow> rows, {
  required String typeKey,
  String coreNumber = '',
}) {
  final coreNorm = normalizeFieldValue(coreNumber);
  final numberKey = numberFieldByType[typeKey];
  final kept = <DisplayFieldRow>[];
  for (final row in rows) {
    if (row.value.trim().isEmpty) continue;
    final norm = normalizeFieldValue(row.value);
    // 规则 1：类型号码字段与核心号码重复 -> 去掉（核心行已展示）。
    if (numberKey != null &&
        row.key == numberKey &&
        coreNorm.isNotEmpty &&
        norm == coreNorm) {
      continue;
    }
    kept.add(row);
  }
  // 规则 2：号码类字段值相同 -> 只留标签更具体的一个（标签更长者胜，
  // 长度相同时保留先出现的，即 schema 顺序靠前的）。
  final drop = <int>{};
  for (var i = 0; i < kept.length; i++) {
    if (!numberFieldKeys.contains(kept[i].key)) continue;
    for (var j = 0; j < kept.length; j++) {
      if (i == j || drop.contains(j)) continue;
      if (!numberFieldKeys.contains(kept[j].key)) continue;
      if (normalizeFieldValue(kept[i].value) !=
          normalizeFieldValue(kept[j].value)) {
        continue;
      }
      if (kept[j].label.length > kept[i].label.length ||
          (kept[j].label.length == kept[i].label.length && j < i)) {
        drop.add(i);
        break;
      }
    }
  }
  return [
    for (var i = 0; i < kept.length; i++)
      if (!drop.contains(i)) kept[i],
  ];
}

/// 解析层去重：合并正反面识别结果时，通用“号码”字段与另一号码类字段
/// 值相同时去掉通用的，只留具体的（如 id_number）。
List<ParsedField> dedupeParsedFields(List<ParsedField> fields) {
  final rows = dedupeDisplayFields(
    [
      for (final f in fields)
        (key: f.key, label: f.label, value: f.value),
    ],
    typeKey: '',
  );
  final keepKeys = rows.map((r) => r.key).toSet();
  return fields.where((f) => keepKeys.contains(f.key)).toList();
}
