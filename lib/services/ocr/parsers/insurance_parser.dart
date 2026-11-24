import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 保险解析：保单名称、保险方（保险公司）、被保险方、保险期、
/// 保险费，以及仅车辆相关保险时的车牌。
///
/// 保单行文特点：
/// - 保险期间常写作“2026年01月01日零时起 至 2027年01月01日二十四时止”，
///   起止日期之间夹着“零时起”等 filler，标准 findPeriod 匹配不上，
///   这里先按“保险期间”标签取起止两个日期，再兜底跨行匹配；
/// - “保险人”指保险公司，“被保险人”指投保对象：取保险方时必须排除
///   “被保险人”行，不能只按子串匹配；
/// - “保险金额”是保额、不是保费：保费只认“保险费 / 保费”标签。
class InsuranceParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'insurance';
    final joined = joinLines(lines);

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'policy_name'), _findPolicyName(lines)),
      buildField(typeKey, defOf(typeKey, 'insurer'), _findInsurer(lines)),
      buildField(typeKey, defOf(typeKey, 'insured'), _findInsured(lines)),
      _buildPeriod(lines),
      buildField(typeKey, defOf(typeKey, 'premium'), _findPremium(lines)),
      // 车牌只在车辆相关保险时产出（关键词判断），非车险不显示该字段。
      if (containsVehicleInsuranceKeyword(joined))
        buildField(
          typeKey,
          defOf(typeKey, 'plate_number'),
          _findPlateNumber(lines),
        ),
    ];
    return buildResult(typeKey, lines, fields);
  }

  /// 保单名称：按“保单名称 / 产品名称 / 险种名称”标签取。
  ({String value, double confidence})? _findPolicyName(List<OcrLine> lines) {
    return valueAfterLabel(
      lines,
      ['保单名称', '保险单名称', '产品名称', '险种名称', '保险名称'],
    );
  }

  /// 保险方（保险公司）：
  /// 1. “保险公司 / 承保公司 / 保险方”标签；
  /// 2. “保险人”行（排除“被保险人”行）；
  /// 3. 公司名正则：中文 + 保险 + （股份）有限公司/分公司等
  ///    （保单上公司名常写作“××财产保险股份有限公司”，不含
  ///    “保险公司”四字连写，标签匹配不到）。
  ({String value, double confidence})? _findInsurer(List<OcrLine> lines) {
    final labeled = valueAfterLabel(lines, ['保险公司', '承保公司', '保险方']);
    if (labeled != null) return labeled;
    for (final line in lines) {
      final text = normalizeLine(line.text);
      if (text.contains('被保险人')) continue;
      final idx = text.indexOf('保险人');
      if (idx >= 0) {
        final rest =
            text.substring(idx + '保险人'.length).replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
        if (rest.isNotEmpty) {
          return (value: rest, confidence: line.confidence);
        }
      }
    }
    final companyPattern = RegExp(
      r'[\u4e00-\u9fa5]{2,}保险[\u4e00-\u9fa5]*(?:股份有限公司|有限公司|分公司|支公司)',
    );
    return firstMatchInLines(lines, companyPattern);
  }

  /// 被保险方：先按“被保险人 / 被保险方”标签取同行值（取第一个
  /// 空白分隔段，避免带上同行下一个字段）；标签独占一行时用
  /// findName 的跨行兜底。
  ({String value, double confidence})? _findInsured(List<OcrLine> lines) {
    final labeled = valueAfterLabel(lines, ['被保险人', '被保险方']);
    if (labeled != null) {
      final first = labeled.value.split(RegExp(r'\s+')).first.trim();
      if (first.isNotEmpty) {
        return (value: first, confidence: labeled.confidence);
      }
    }
    return findName(lines, labels: ['被保险人', '被保险方']);
  }

  /// 保险期：起止两个日期命中后组装成 insurance_period 字段。
  ParsedField? _buildPeriod(List<OcrLine> lines) {
    const typeKey = 'insurance';
    final found = _findPeriodDates(lines);
    if (found == null) return null;
    final (startHit, endHit) = found;
    return buildPeriodField(
      typeKey,
      startHit,
      endHit,
      periodKey: 'insurance_period',
    );
  }

  /// 取保险期的起止日期命中（ISO 格式）：
  /// 1. “保险期间 / 保险期限 / 保险期”标签后的值里找两个日期；
  /// 2. 标准 findPeriod（“起始 — 截止”“起始至截止”）；
  /// 3. 跨行匹配“自起始日起 至 截止日止”（含“零时起 / 二十四时止”
  ///    等 filler）；
  /// 4. 前面都只找到一个日期时，把它当作截止日（只有截止日也算有效）。
  /// 注意：标签行里只有一个日期时不能直接当截止日返回——它可能是
  /// 起始日、截止日在下一行（“保险期间自2026年1月1日起 / 至2027年
  /// 1月1日止”），须先走跨行匹配，跨行也找不到时才当截止日。
  (({String value, double confidence})?, ({String value, double confidence})?)?
      _findPeriodDates(List<OcrLine> lines) {
    final datePattern = RegExp(
      r'\d{4}年\d{1,2}月\d{1,2}日|\d{4}[-/.]\d{1,2}[-/.]\d{1,2}',
    );
    ({String value, double confidence}) toHit(String raw, double confidence) {
      final parsed = parseDateText(raw);
      return (
        value: parsed == null ? raw : formatIso(parsed),
        confidence: confidence,
      );
    }

    ({String value, double confidence})? singleDateHit;
    final labelHit = valueAfterLabel(
      lines,
      ['保险期间', '保险期限', '保险期', '保险有效期'],
    );
    if (labelHit != null) {
      final dates = datePattern
          .allMatches(labelHit.value)
          .map((m) => m.group(0)!)
          .toList();
      if (dates.length >= 2) {
        return (
          toHit(dates[0], labelHit.confidence),
          toHit(dates[1], labelHit.confidence),
        );
      }
      if (dates.length == 1) {
        singleDateHit = toHit(dates[0], labelHit.confidence);
      }
    }

    final periodHit = findPeriod(lines);
    if (periodHit != null) {
      final dates = datePattern
          .allMatches(periodHit.value)
          .map((m) => m.group(0)!)
          .toList();
      if (dates.length >= 2) {
        return (
          toHit(dates[0], periodHit.confidence),
          toHit(dates[1], periodHit.confidence),
        );
      }
      if (dates.length == 1) {
        singleDateHit ??= toHit(dates[0], periodHit.confidence);
      }
    }

    // 跨行兜底：全文去空白后匹配“自起始日（零时）起 至 截止日（二十四时）止”。
    final compact =
        lines.map((l) => normalizeLine(l.text)).join('').replaceAll(RegExp(r'\s+'), '');
    final m = RegExp(
      r'(\d{4}年\d{1,2}月\d{1,2}日)[^0-9]{0,16}?至[^0-9]{0,10}?(\d{4}年\d{1,2}月\d{1,2}日|长期)',
    ).firstMatch(compact);
    if (m != null) {
      final end = m.group(2)!;
      if (end == '长期') return (toHit(m.group(1)!, 0.8), null);
      return (toHit(m.group(1)!, 0.8), toHit(end, 0.8));
    }
    if (singleDateHit != null) return (null, singleDateHit);
    return null;
  }

  /// 保险费：按“保险费 / 保费”标签取其后的第一个金额数字
  /// （去千分位逗号；原文带“元”时保留“元”）。
  /// “保险金额”是保额，不取。
  ({String value, double confidence})? _findPremium(List<OcrLine> lines) {
    final hit = valueAfterLabel(
      lines,
      ['保险费', '实收保费', '保费合计', '保费'],
    );
    if (hit == null) return null;
    final m = RegExp(r'[\d,]+(?:\.\d{1,2})?').firstMatch(hit.value);
    if (m == null) return null;
    final amount = m.group(0)!.replaceAll(',', '');
    final suffix = hit.value.contains('元') ? '元' : '';
    return (value: '$amount$suffix', confidence: hit.confidence);
  }

  /// 车牌：先按“车牌号 / 车牌 / 号牌号码”标签取，再全文匹配车牌格式。
  /// 普通车牌 1 汉字 + 1 字母 + 5 位字母数字；新能源 6 位。
  ({String value, double confidence})? _findPlateNumber(List<OcrLine> lines) {
    final pattern = RegExp(r'[\u4e00-\u9fa5][A-Z][A-Z0-9]{5,6}');
    final labeled = valueAfterLabel(lines, ['车牌号', '车牌', '号牌号码']);
    if (labeled != null) {
      final compact = labeled.value.replaceAll(RegExp(r'\s+'), '');
      final m = pattern.firstMatch(compact);
      if (m != null) {
        return (value: m.group(0)!, confidence: labeled.confidence);
      }
    }
    for (final line in lines) {
      final compact =
          normalizeLine(line.text).replaceAll(RegExp(r'\s+'), '');
      final m = pattern.firstMatch(compact);
      if (m != null) {
        return (value: m.group(0)!, confidence: line.confidence);
      }
    }
    return null;
  }
}
