import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 保险解析：保单名称、保险方（保险公司）、被保险方、保险期、
/// 保险费，以及仅车辆相关保险时的车牌。
///
/// 保单行文特点：
/// - 保单名称常没有“保单名称”标签，只有一行居中标题，如
///   “机动车商业保险保险单（电子保单）”，取标题行作保单名称；
/// - “保险人”指保险公司，取保单下方“保险人”栏的“公司名称”字段
///   （公司名可能跨行断开，如第一行以“……股份有限公司平”结尾、
///   下一行是“湖市支公司”，要拼成完整名称）；
/// - “被保险人”栏取“姓名/名称”字段；表格行常被拆成独占行，
///   “被保险人”一行、“姓名/名称 张三”一行；
/// - 条款正文（“鉴于投保人已向保险人提出投保申请……”、
///   “重要提示”里的“被保险人义务、赔偿处理和通用条款”等）
///   含“保险人/被保险人”字样但不是字段栏，抽取保险方与被保险方
///   时一律排除；
/// - 保险期间常写作“保险期间 自 2026年01月30日00时00分 起
///   至 2027年01月29日24时00分 止”，起止日期后带“HH时MM分”，
///   旧的跨行正则 filler 匹配不过其中的数字，这里按“日期（+时分）
///   起 至 日期（+时分）止”匹配，时分不进日期分组；
/// - “保险金额”是保额、不是保费：保费只认“保险费 / 保费”标签。
class InsuranceParser extends DocumentParser {
  @override
  ParsedDocument parse(List<OcrLine> lines) {
    const typeKey = 'insurance';
    final joined = joinLines(lines);

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'policy_name'), _findPolicyName(lines)),
      buildField(
        typeKey,
        defOf(typeKey, 'policy_number'),
        _findPolicyNumber(lines),
      ),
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

  /// 保单名称：先按“保单名称 / 产品名称 / 险种名称”标签取；
  /// 无标签时取标题行，如“机动车商业保险保险单（电子保单）”——
  /// 标题是独立一行、以“保险单”结尾（可带“（电子保单）”后缀），
  /// 不含条款/合同字样；条款句“本保险合同由……保险单……组成。”
  /// 不以保险单结尾，不会误取；“保险单号：……”同理。
  ({String value, double confidence})? _findPolicyName(List<OcrLine> lines) {
    final labeled = valueAfterLabel(
      lines,
      ['保单名称', '保险单名称', '产品名称', '险种名称', '保险名称'],
    );
    if (labeled != null) return labeled;
    for (final line in lines) {
      final text = normalizeLine(line.text);
      if (text.length > 40) continue;
      if (!text.contains('保险单')) continue;
      if (text.contains('条款') ||
          text.contains('合同') ||
          text.contains('组成')) {
        continue;
      }
      if (RegExp(r'保险单\s*(?:（电子保单）|\(电子保单\))?\s*$')
          .hasMatch(text)) {
        // 标题是整行原文照搬：把归一化压成半角的括号还原为全角，
        // 显示与保单一致。
        final title = text.replaceAll('(', '（').replaceAll(')', '）');
        return (value: title, confidence: line.confidence);
      }
    }
    return null;
  }

  /// 保险单号：按“保险单号 / 保单号”标签取其后数字串（去空格，
  /// 只认纯数字长串，至少 10 位，短数字不收）。
  /// 不认旁边的号——“投保确认码 / 业务流水号 / 参考号”都不含
  /// 这两个标签，不会误取。
  ({String value, double confidence})? _findPolicyNumber(
    List<OcrLine> lines,
  ) {
    final hit = valueAfterLabel(lines, ['保险单号', '保单号']);
    if (hit == null) return null;
    final compact = hit.value.replaceAll(RegExp(r'\s+'), '');
    final m = RegExp(r'\d{10,}').firstMatch(compact);
    if (m == null) return null;
    return (value: m.group(0)!, confidence: hit.confidence);
  }

  /// 保险方（保险公司）：
  /// 1. “保险公司 / 承保公司 / 保险方”标签；
  /// 2. 保单下方“保险人”栏的“公司名称”字段（公司名可能跨行断开，
  ///    续行拼成完整名称）；
  /// 3. “保险人”行（排除“被保险人”行与条款句），只接受看起来
  ///    像公司名的其后文本；
  /// 4. 公司名正则：中文 + 保险 + （股份）有限公司/分公司等
  ///    （保单上公司名常写作“××财产保险股份有限公司”，不含
  ///    “保险公司”四字连写，标签匹配不到）。
  ({String value, double confidence})? _findInsurer(List<OcrLine> lines) {
    final labeled = valueAfterLabel(lines, ['保险公司', '承保公司', '保险方']);
    if (labeled != null && !_isClauseLine(labeled.value)) return labeled;
    final company = _findCompanyName(lines);
    if (company != null) return company;
    for (final line in lines) {
      final text = normalizeLine(line.text);
      if (text.contains('被保险人')) continue;
      if (_isClauseLine(text)) continue;
      final idx = text.indexOf('保险人');
      if (idx < 0) continue;
      final rest = text
          .substring(idx + '保险人'.length)
          .replaceAll(RegExp(r'^[:：\s·•\-]+'), '')
          .trim();
      if (rest.isEmpty) continue;
      if (!_looksLikeCompanyName(rest)) continue;
      return (value: rest, confidence: line.confidence);
    }
    // 兜底：公司名正则（去空白后匹配，Vision 常在汉字间插空格；
    // 行首的“保险人/被保险人”前缀剥掉，不当成公司名的一部分）。
    for (final line in lines) {
      final compact =
          normalizeLine(line.text).replaceAll(RegExp(r'\s+'), '');
      final m = RegExp(
        r'[\u4e00-\u9fa5]{2,}保险[\u4e00-\u9fa5]{0,12}(?:股份有限公司|有限公司|分公司|支公司)',
      ).firstMatch(compact);
      if (m == null) continue;
      var name = m.group(0)!;
      for (final prefix in ['被保险人', '保险人']) {
        if (name.startsWith(prefix)) {
          name = name.substring(prefix.length);
          break;
        }
      }
      if (name.length < 4) continue;
      return (value: name, confidence: line.confidence);
    }
    return null;
  }

  /// “公司名称”字段：保单下方“保险人”栏的公司名。
  /// 公司名可能跨行断开（如第一行以“……股份有限公司平”结尾、
  /// 下一行是“湖市支公司”），续行是纯汉字名称后半段时拼进来，
  /// 直到拼出完整公司名（以公司后缀结尾）为止，最多续 2 行；
  /// 同行还有下一字段（如“公司地址”）时只取它之前的部分。
  ({String value, double confidence})? _findCompanyName(List<OcrLine> lines) {
    for (var i = 0; i < lines.length; i++) {
      final text = normalizeLine(lines[i].text);
      final idx = text.indexOf('公司名称');
      if (idx < 0) continue;
      var rest = text.substring(idx + '公司名称'.length);
      rest = rest.replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
      rest = _truncateAtNextField(rest);
      var value = cleanFieldValue(rest);
      // 续行：最多往后看 4 行、最多拼 2 次；纯其他字段的行
      // （截断后为空，如“公司地址：……”）跳过不计，不直接断开——
      // 公司名常断在地址行之后（如“……股份有限公”/“司……支公司”）。
      var j = i + 1;
      var appended = 0;
      while (j < lines.length && j <= i + 4 && appended < 2) {
        final next = _truncateAtNextField(normalizeLine(lines[j].text))
            .replaceAll(RegExp(r'\s+'), '');
        if (next.isEmpty) {
          j++;
          continue;
        }
        if (value.isEmpty) {
          // 标签独占一行：下一行是公司名（或其中途断开的前半段）。
          if (!_isCompanyNameOrPrefix(next)) break;
          value = next;
          appended++;
          j++;
          continue;
        }
        // 已是完整公司名、且续行不是分支机构后缀时不再拼。
        if (_endsWithCompanySuffix(value) && !_endsWithBranchSuffix(next)) {
          break;
        }
        if (!_isCompanyContinuation(next)) break;
        value = '$value$next';
        appended++;
        j++;
      }
      if (value.isEmpty) continue;
      if (!_looksLikeCompanyName(value)) continue;
      return (value: value, confidence: lines[i].confidence);
    }
    return null;
  }

  /// 被保险方：取“被保险人”栏的“姓名/名称”字段。
  ///
  /// 表格行常被拆成独占行（“被保险人”一行、“姓名/名称 张三”一行），
  /// 直接按标签取同行值会落空、进而误取条款正文；
  /// 条款行（含“义务、赔偿处理、通用条款、责任免除、投保人、
  /// 被保险人义务”等字样）一律不作候选。
  /// 顺序：
  /// 1. “被保险人”标签行：同行值（剥掉“姓名/名称”子标签、
  ///    截断到下一字段之前，取首段）；
  /// 2. 标签行之后 3 行内“姓名/名称”子标签行的值；
  /// 3. 标签行之后 3 行内独占一行的姓名（2~4 字，字段标签除外）；
  /// 4. 标签行之上 2 行内“姓名/名称”子标签行的值（第 6 条 v1.0.21：
  ///    表格首行在上、“被保险人”标签垂直居中时，Vision 先出
  ///    姓名行、后出标签行；只认带子标签的行，不取裸名、不跨栏）。
  /// 找不到就返回 null（留空、不猜）。
  ({String value, double confidence})? _findInsured(List<OcrLine> lines) {
    const labels = ['被保险人', '被保险方'];
    for (var i = 0; i < lines.length; i++) {
      final text = normalizeLine(lines[i].text);
      if (_isClauseLine(text)) continue;
      final labelIdx = _indexOfAny(text, labels);
      if (labelIdx < 0) continue;
      final label =
          labels.firstWhere((l) => text.substring(labelIdx).startsWith(l));
      var rest = text.substring(labelIdx + label.length);
      rest = rest.replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
      final sameLine = _insuredNameFromRest(rest);
      if (sameLine != null) {
        return (value: sameLine, confidence: lines[i].confidence);
      }
      for (var j = i + 1; j < lines.length && j <= i + 3; j++) {
        final next = normalizeLine(lines[j].text);
        if (next.isEmpty) continue;
        if (_isClauseLine(next)) continue;
        // 遇到下一栏（保险人/保险期间/保险车辆情况等）即停，
        // 不跨栏找名字。
        if (_startsNextSection(next)) break;
        final subIdx = next.indexOf('姓名/名称');
        if (subIdx >= 0) {
          final subRest = next
              .substring(subIdx + '姓名/名称'.length)
              .replaceAll(RegExp(r'^[:：\s·•\-]+'), '')
              .trim();
          final name = _insuredNameFromRest(subRest);
          if (name != null) {
            return (value: name, confidence: lines[j].confidence);
          }
          continue;
        }
        final bare = _bareName(next);
        if (bare != null) {
          return (value: bare, confidence: lines[j].confidence);
        }
      }
      for (var j = i - 1; j >= 0 && j >= i - 2; j--) {
        final prev = normalizeLine(lines[j].text);
        if (prev.isEmpty) continue;
        if (_isClauseLine(prev)) continue;
        if (_startsNextSection(prev)) break;
        final subIdx = prev.indexOf('姓名/名称');
        if (subIdx < 0) continue;
        final subRest = prev
            .substring(subIdx + '姓名/名称'.length)
            .replaceAll(RegExp(r'^[:：\s·•\-]+'), '')
            .trim();
        final name = _insuredNameFromRest(subRest);
        if (name != null) {
          return (value: name, confidence: lines[j].confidence);
        }
      }
    }
    return null;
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
  ///    等 filler，以及“2026年01月30日00时00分”这种日期后带
  ///    “HH时MM分”的格式：时分只匹配、不进日期分组，
  ///    否则 parseDateText 认不出、校验会标错）；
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

    // 跨行兜底：全文去空白后匹配“自起始日（零时/00时00分）起
    // 至 截止日（二十四时/24时00分）止”。旧 filler [^0-9]{0,16}?
    // 匹配不过“00时00分”里的数字，带时分的格式会落空；
    // 这里日期后先接可选的“HH时MM分”（只匹配、不进分组），
    // filler 再接“起”等非数字字。
    final compact =
        lines.map((l) => normalizeLine(l.text)).join('').replaceAll(RegExp(r'\s+'), '');
    const datePart = r'\d{4}年\d{1,2}月\d{1,2}日';
    const timePart = r'(?:\d{1,2}时\d{1,2}分)?';
    final m = RegExp(
      '($datePart)$timePart[^0-9]{0,16}?至[^0-9]{0,10}?($datePart|长期)$timePart',
    ).firstMatch(compact);
    if (m != null) {
      final end = m.group(2)!;
      if (end == '长期') return (toHit(m.group(1)!, 0.8), null);
      return (toHit(m.group(1)!, 0.8), toHit(end, 0.8));
    }
    if (singleDateHit != null) return (null, singleDateHit);
    return null;
  }

  /// 保险费：遍历全部“保险费 / 保费”标签命中，跳过条款句，
  /// 优先取总额标签（总保险费 / 保险费合计 / 实收保费）的金额。
  /// 表格格子常被 Vision 拆行（“总保险费”独占一行、金额在下一行），
  /// 标签行本身无金额时往下看 1~2 行；金额只认带“元 / ¥ / 小数点”
  /// 的数字，“2 %”这类百分比不算；合计类文本先截到“其中”之前
  /// （“其中救助基金 ¥: 13.30 元”不是保费）。
  /// “保险金额”是保额，不取；实在没有合规金额留空、不猜。
  ({String value, double confidence})? _findPremium(List<OcrLine> lines) {
    const totalLabels = ['总保险费', '保险费合计', '保费合计', '实收保费'];
    const labels = [
      '总保险费',
      '保险费合计',
      '保费合计',
      '实收保费',
      '保险费',
      '保费',
    ];
    final candidates =
        <({int index, String label, String rest, double confidence})>[];
    for (var i = 0; i < lines.length; i++) {
      final text = normalizeLine(lines[i].text);
      if (_isClauseLine(text)) continue;
      // “交付保险费”是条款动作句，不是金额栏。
      if (text.contains('交付保险费')) continue;
      var bestIdx = -1;
      var bestLabel = '';
      for (final label in labels) {
        final idx = text.indexOf(label);
        if (idx >= 0 && (bestIdx < 0 || idx < bestIdx)) {
          bestIdx = idx;
          bestLabel = label;
        }
      }
      if (bestIdx < 0) continue;
      var rest = text.substring(bestIdx + bestLabel.length);
      rest = rest.replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
      candidates.add((
        index: i,
        label: bestLabel,
        rest: rest,
        confidence: lines[i].confidence,
      ));
    }
    // 先看总额标签的候选，再看其余候选（各按文档顺序）。
    final ordered = [
      ...candidates.where((c) => totalLabels.contains(c.label)),
      ...candidates.where((c) => !totalLabels.contains(c.label)),
    ];
    for (final c in ordered) {
      final amount = _moneyAmount(c.rest);
      if (amount != null) {
        return (value: amount, confidence: c.confidence);
      }
      // 余文无金额：往下 1~2 行找（跳过空行；遇到新字段/新段落、
      // 或另一个保费标签行即停，不跨栏取数）。
      for (var j = c.index + 1; j < lines.length && j <= c.index + 2; j++) {
        final next = normalizeLine(lines[j].text);
        if (next.isEmpty) continue;
        if (_startsNextSection(next)) break;
        if (labels.any(next.contains)) break;
        final nextAmount = _moneyAmount(next);
        if (nextAmount != null) {
          return (value: nextAmount, confidence: lines[j].confidence);
        }
      }
    }
    return null;
  }

  /// 从一段文本里取第一个金额数字：数字须带金额上下文
  /// （后跟“元”、或前面有 ¥、或带小数点），“2 %”这类百分比不算；
  /// 文本先截到“其中”之前（“其中救助基金”不是保费）。
  /// 返回去千分位逗号后的数字，原文带“元”时保留“元”。
  String? _moneyAmount(String text) {
    var t = text;
    final qi = t.indexOf('其中');
    if (qi >= 0) t = t.substring(0, qi);
    final pattern = RegExp(r'([¥￥])?\s*([\d,]+(?:\.\d{1,2})?)\s*(元)?');
    for (final m in pattern.allMatches(t)) {
      final hasYen = m.group(1) != null;
      final num = m.group(2)!;
      final hasYuan = m.group(3) != null;
      final after = t.substring(m.end);
      // 百分比（如“2 %”）不是金额。
      if (RegExp(r'^\s*%').hasMatch(after)) continue;
      if (!hasYen && !hasYuan && !num.contains('.')) continue;
      final amount = num.replaceAll(',', '');
      final suffix = t.contains('元') ? '元' : '';
      return '$amount$suffix';
    }
    return null;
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

/// 条款/提示正文的标志词：含任一词的行是条款正文，不是字段栏，
/// 保险方与被保险方抽取时一律不作候选。
bool _isClauseLine(String text) {
  const markers = [
    '鉴于',
    '提出投保申请',
    '承担赔偿责任',
    '责任免除',
    '投保人',
    '被保险人义务',
    '义务',
    '赔偿处理',
    '通用条款',
  ];
  return markers.any(text.contains);
}

/// 公司名后缀（股份有限公司本身也以“有限公司”结尾，endsWith 通吃）。
const List<String> _companySuffixes = [
  '股份有限公司',
  '有限责任公司',
  '有限公司',
  '分公司',
  '支公司',
  '营业部',
  '保险公司',
];

bool _endsWithCompanySuffix(String value) =>
    _companySuffixes.any(value.endsWith);

/// 分支机构后缀：公司名以总公司后缀结尾、续行是分支后缀时还要再拼。
const List<String> _branchSuffixes = ['分公司', '支公司', '营业部'];

bool _endsWithBranchSuffix(String value) =>
    _branchSuffixes.any(value.endsWith);

/// 一段文字是否像公司名：含“保险”且以公司后缀结尾。
bool _looksLikeCompanyName(String value) {
  final v = value.replaceAll(RegExp(r'\s+'), '');
  if (v.length < 4) return false;
  if (_isClauseLine(v)) return false;
  if (!v.contains('保险')) return false;
  return _endsWithCompanySuffix(v);
}

/// 公司名续行：纯汉字名称后半段（2~12 字），不含“章”
/// （“承保业务专用章”等印章字不是名称）。
bool _isCompanyContinuation(String compact) {
  if (compact.contains('章')) return false;
  return RegExp(r'^[\u4e00-\u9fa5]{2,12}$').hasMatch(compact);
}

/// 公司名或其中途断开的前半段：含“保险”、长度足够，
/// 不含印章字（“承保业务专用章”等不是名称）。
bool _isCompanyNameOrPrefix(String compact) {
  if (compact.length < 4) return false;
  if (!compact.contains('保险')) return false;
  if (compact.contains('章') || compact.contains('签')) return false;
  if (_isClauseLine(compact)) return false;
  return true;
}

/// 同行下一字段的标签：字段值取到这些词之前为止
/// （表格行里多个栏位被识别成一行时截断）。
const List<String> _nextFieldLabels = [
  '证件号码',
  '证件类型',
  '联系方式',
  '住所',
  '公司地址',
  '客服',
  '投诉热线',
  '邮政编码',
  '签单日期',
  '电话',
  '传真',
  '网址',
  '保险期间',
  '保险车辆',
  '号牌号码',
  '保险费',
  '保险金额',
];

String _truncateAtNextField(String value) {
  var cut = value.length;
  for (final label in _nextFieldLabels) {
    final idx = value.indexOf(label);
    if (idx >= 0 && idx < cut) cut = idx;
  }
  return value.substring(0, cut).trim();
}

/// 绝不能当成被保险方返回的字段标签（第 6 条 v1.0.21）：
/// Vision 常把表格字段拆成独占行，标签单独成行时 _bareName
/// 会把它当成 2~4 字的姓名误取——实测保单上“住所”就这样
/// 进了被保险方。姓名/名称行的值等于这些标签时同样丢弃。
const Set<String> _insuredNameLabelGuard = {
  '住所',
  '电话',
  '传真',
  '邮编',
  '邮政编码',
  '联系方式',
  '证件类型',
  '证件号码',
  '姓名',
  '名称',
  '姓名/名称',
  '性别',
  '民族',
  '出生日期',
  '车主',
  '行驶证车主',
  '被保险人',
  '被保险方',
  '投保人',
  '保险人',
  '号牌号码',
  '车牌号',
  '车牌',
  '发动机号',
  '保险费',
  '保险金额',
  '公司名称',
  '公司地址',
  // 承保险种表头：2~4 字纯汉字，_bareName 会误当成姓名取走
  // （实测“条款名称”进了被保险方）。
  '条款名称',
  '条款',
  '保险条款',
  '保障内容',
  '保险责任',
  '保障责任',
  '险种名称',
  '产品名称',
  '合同名称',
  '保单名称',
  '保险名称',
  '责任名称',
  '保险项目',
  '承保险种',
  '保险种类',
  '条款内容',
  '保障项目',
};

/// 栏目标签词：出现在 2~4 字的人名候选里时，它不可能是人名
/// （如“条款名称”“保险责任”这类表头），一律拒绝。
/// 公司名分支（带公司/单位等后缀的长名）不受此限。
const List<String> _insuredNameLabelWords = [
  '条款',
  '名称',
  '保险',
  '保单',
  '合同',
  '责任',
  '保障',
  '险种',
  '产品',
];

bool _containsInsuredLabelWord(String value) =>
    _insuredNameLabelWords.any(value.contains);

/// 文本里任一标签最早出现的位置；都没有返回 -1。
int _indexOfAny(String text, List<String> labels) {
  var best = -1;
  for (final label in labels) {
    final idx = text.indexOf(label);
    if (idx >= 0 && (best < 0 || idx < best)) best = idx;
  }
  return best;
}

/// 从“被保险人”标签后的同行余文里取名字：先截断到下一字段之前，
/// 再剥掉“姓名/名称”子标签，取首段；不像名字的（如条款句）返回 null。
String? _insuredNameFromRest(String rest) {
  var v = _truncateAtNextField(rest);
  for (final sub in ['姓名/名称', '姓名', '名称']) {
    if (v.startsWith(sub)) {
      v = v
          .substring(sub.length)
          .replaceAll(RegExp(r'^[:：\s·•\-]+'), '')
          .trim();
      break;
    }
  }
  if (v.isEmpty) return null;
  v = v.split(RegExp(r'\s+')).first.trim();
  if (v.isEmpty) return null;
  if (!_looksLikeInsuredName(v)) return null;
  return v;
}

/// 一段文字是否像被保险方：个人（2~4 字）或单位
/// （含“公司/单位”等组织后缀的纯汉字名称）；条款句
/// （带标点、超长、无组织后缀）一律不算。
bool _looksLikeInsuredName(String value) {
  final v = value.replaceAll(RegExp(r'\s+'), '');
  if (v.length < 2) return false;
  // 第 6 条 v1.0.21：字段标签本身不是名字（“住所”两个字也像姓名）。
  if (_insuredNameLabelGuard.contains(v)) return false;
  if (_isClauseLine(v)) return false;
  if (RegExp(r'^[\u4e00-\u9fa5·•]{2,4}$').hasMatch(v)) {
    // 2~4 字的人名里含栏目标签词时不是人名（如“条款名称”）。
    if (_containsInsuredLabelWord(v)) return false;
    return true;
  }
  if (v.length > 30) return false;
  if (!RegExp(r'^[\u4e00-\u9fa5A-Za-z·•\s]+$').hasMatch(v)) return false;
  return v.contains('公司') ||
      v.contains('单位') ||
      v.endsWith('局') ||
      v.endsWith('中心') ||
      v.endsWith('学校') ||
      v.endsWith('医院') ||
      v.endsWith('银行') ||
      v.endsWith('厂') ||
      v.endsWith('店');
}

/// 一行恰好就是一个 2~4 字的中文姓名（去空白后整行匹配）。
/// 第 6 条 v1.0.21：字段标签单独成行时不是姓名，直接丢弃。
String? _bareName(String text) {
  final compact = text.replaceAll(RegExp(r'\s+'), '');
  if (!RegExp(r'^[\u4e00-\u9fa5·•]{2,4}$').hasMatch(compact)) return null;
  if (_insuredNameLabelGuard.contains(compact)) return null;
  if (_containsInsuredLabelWord(compact)) return null;
  if (_isClauseLine(compact)) return null;
  return compact;
}

/// 被保险人栏之后的下一栏/段落开头：找名字时遇到即停，不跨栏。
bool _startsNextSection(String text) {
  const headers = [
    '保险人',
    '保险期间',
    '保险车辆',
    '保险费',
    '特别约定',
    '重要提示',
    '投保人',
    '保险金额',
    '承保险种',
    '保险合同',
    '保险单号',
    '保单号',
  ];
  return headers.any(text.startsWith);
}
