import 'ocr_models.dart';
import 'validators.dart';

/// OCR 文本处理与字段提取的共用工具（纯函数，可单元测试）。

/// 全角转半角（数字、字母、常见符号）。
String toHalfWidth(String input) {
  final buffer = StringBuffer();
  for (final rune in input.runes) {
    if (rune >= 0xFF01 && rune <= 0xFF5E) {
      buffer.writeCharCode(rune - 0xFEE0);
    } else if (rune == 0x3000) {
      buffer.write(' ');
    } else {
      buffer.writeCharCode(rune);
    }
  }
  return buffer.toString();
}

/// 归一化一行 OCR 文字：全角转半角、合并空白。
String normalizeLine(String line) =>
    toHalfWidth(line).replaceAll(RegExp(r'\s+'), ' ').trim();

/// 把识别行拼成全文（每行归一化后保留换行）。
String joinLines(List<OcrLine> lines) =>
    lines.map((l) => normalizeLine(l.text)).where((t) => t.isNotEmpty).join('\n');

/// 字段标签前缀（按长度降序排列，保证先剥离最长的标签，
/// 如“出生日期”优先于“出生”、“有效期至”优先于“有效期”）。
const List<String> _fieldLabels = [
  // 6 字
  '公民身份号码',
  '社会保障号码',
  '初次领证日期',
  '与户主的关系',
  // 5 字
  '与户主关系',
  // 4 字
  '出生日期',
  '签发机关',
  '发证机关',
  '签发地点',
  '出生地点',
  '有效期限',
  '有效期至',
  '户主姓名',
  '准驾车型',
  '初次领证',
  '发卡日期',
  '发卡机构',
  '发卡单位',
  '证件号码',
  '身份证号',
  '护照号码',
  '签发日期',
  // 3 字
  '现住址',
  '签发地',
  '出生地',
  '有效期',
  '持卡人',
  // 2 字
  '姓名',
  '性别',
  '民族',
  '出生',
  '住址',
  '地址',
  '户号',
  '户别',
  '户主',
  '发卡',
];

/// 清洗一个字段值：去掉乱码字符（U+FFFD 等）与控制字符（含零宽字符），
/// 剥离值开头重复出现的字段标签前缀（标签后可跟冒号/空格，最多剥离 3 次），
/// 把连续空白折叠成单个空格。
///
/// 号码类字段（身份证号、卡号等）本身不含标签与乱码，清洗是 no-op。
String cleanFieldValue(String value) {
  // 去掉 U+FFFD（�）、零宽字符、控制字符。
  var v = value.replaceAll(
    RegExp(r'[\uFFFD\u200B-\u200D\uFEFF\u0000-\u001F\u007F-\u009F]'),
    '',
  );
  v = v.trim();
  for (var i = 0; i < 3; i++) {
    // 标签前可能有冒号/空格分隔符，先去掉再判断标签。
    v = v.replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
    var stripped = false;
    for (final label in _fieldLabels) {
      if (v.startsWith(label)) {
        v = v
            .substring(label.length)
            .replaceAll(RegExp(r'^[:：\s·•\-]+'), '')
            .trim();
        stripped = true;
        break;
      }
    }
    if (!stripped) break;
  }
  v = v.replaceAll(RegExp(r'\s+'), ' ').trim();
  return v;
}

/// 把日期文本归一化为零填充中文格式，如“1990年5月12日”→“1990年05月12日”。
/// 解析失败时返回原值。
String normalizeDateText(String raw) {
  final parsed = parseDateText(raw);
  if (parsed == null) return raw;
  return '${parsed.year}年${parsed.month.toString().padLeft(2, '0')}月${parsed.day.toString().padLeft(2, '0')}日';
}

/// 全文去空白拼接：各行归一化后去掉全部空白拼成一段，
/// 用于日期/有效期限被拆行或中间插空格时的跨行匹配。
String _compactText(List<OcrLine> lines) => lines
    .map((l) => normalizeLine(l.text))
    .join('')
    .replaceAll(RegExp(r'\s+'), '');

/// 跨行匹配的置信度：取包含该匹配年份数字的那一行的置信度；
/// 找不到则取全部行的最低置信度。
double _crossLineConfidence(List<OcrLine> lines, String matched) {
  final yearMatch = RegExp(r'\d{4}').firstMatch(matched);
  if (yearMatch != null) {
    final year = yearMatch.group(0)!;
    for (final line in lines) {
      if (normalizeLine(line.text).contains(year)) {
        return line.confidence;
      }
    }
  }
  if (lines.isEmpty) return 0;
  return lines.map((l) => l.confidence).reduce((a, b) => a < b ? a : b);
}

/// 查找某标签所在的行，返回该行去掉标签后的内容（以及该行置信度）。
/// 如在“姓名张三”中找标签“姓名”得到“张三”。
/// 返回值经过 [cleanFieldValue] 清洗（去乱码、剥离重复标签前缀）。
({String value, double confidence})? valueAfterLabel(
  List<OcrLine> lines,
  List<String> labels,
) {
  for (final line in lines) {
    final text = normalizeLine(line.text);
    for (final label in labels) {
      final idx = text.indexOf(label);
      if (idx < 0) continue;
      var rest = text.substring(idx + label.length);
      // 去掉标签与值之间的冒号、空格、分隔符。
      rest = rest.replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
      if (rest.isEmpty) continue;
      rest = cleanFieldValue(rest);
      if (rest.isEmpty) continue;
      // 同行可能还有下一个字段，只取第一个字段值：按常见分隔截断。
      return (value: rest, confidence: line.confidence);
    }
  }
  return null;
}

/// 在全文中用正则查找第一个匹配，返回匹配文本与所在行置信度。
({String value, double confidence})? firstMatchInLines(
  List<OcrLine> lines,
  RegExp pattern,
) {
  for (final line in lines) {
    final text = normalizeLine(line.text);
    final m = pattern.firstMatch(text);
    if (m != null) {
      return (value: m.group(0)!, confidence: line.confidence);
    }
  }
  return null;
}

/// 查找身份证号（18 位含 X，或 15 位）。
({String value, double confidence})? findIdNumber(List<OcrLine> lines) {
  final found = firstMatchInLines(
    lines,
    RegExp(r'\b\d{17}[\dXx]\b|\b\d{15}\b'),
  );
  if (found == null) return null;
  return (value: found.value.toUpperCase(), confidence: found.confidence);
}

/// 低置信度行的门槛（第 2 项）：Vision 自己的置信度低于它，说明这行
/// 它也没把握——只有这种行才允许最激进的纠错（纠 4 个、单位数字翻转）。
/// 与 [ParsedField] 的“< 0.6 视为低置信度”是同一约定。
/// Vision 只给行级置信度，没有逐字置信度（VNRecognizedTextObservation
/// 只有 observation 级别的 confidence），所以“没把握的字”只能按行
/// 判断——Swift 通道早已把行置信度传回（见 [OcrLine.confidence]），
/// 这里直接用，不用再改通道。
const double _lowConfidenceThreshold = 0.6;

/// Vision 读浮雕数字时的常见单字误读：字母与数字的易混对。
/// 纠正后必须通过 Luhn 才收（见 [_bankCardCandidates] 第 3 路），
/// 且每串的纠错个数有上限（见 [_correctConfusedDigits]）——不猜号。
/// 一对一映射：每个字母只对应一个数字；映射错时（如 6 被读成 b、
/// b 只对应 8）纠出的串过不了 Luhn，仍留空。
const Map<String, String> _digitConfusions = {
  'l': '1',
  'L': '1',
  'I': '1',
  'O': '0',
  'o': '0',
  'S': '5',
  's': '5',
  'B': '8',
  'b': '8',
  'G': '6',
  'g': '6',
  'Z': '2',
  'z': '2',
  // 浮雕银字还常把 7 读成 T、4 读成 A、3 读成 E、9 读成 q：
  // 同样是一对一映射，纠后仍须过 Luhn；16 位以上的长度门槛
  // 拦住了卡面短词（如 CREDIT、VISA），不会把英文单词当成卡号。
  'T': '7',
  't': '7',
  'A': '4',
  'a': '4',
  'E': '3',
  'e': '3',
  'Q': '9',
  'q': '9',
};

/// 数字 + 易混字母的字符集（与 [_digitConfusions] 的键保持一致）。
const String _confusableChars = '0-9lLIOoSsBbGgZzTtAaEeQq';

/// 一行去掉空格/连字符后是否只剩数字与易混字母；是则返回该串，
/// 否则 null（带符号、汉字、其他字母的行不是卡号片段，不参与拼接）。
String? _digitsAndConfusable(String text) {
  final compact = text.replaceAll(RegExp(r'[\s\-]'), '');
  if (compact.isEmpty) return null;
  if (!RegExp('^[$_confusableChars]+\$').hasMatch(compact)) return null;
  return compact;
}

/// 同张照片里有没有“这是一张银行卡”的强证据：银行名、卡组织、
/// 卡类、有效期（MM/YY）任一。浮雕卡号的纠错预算只在有强证据时
/// 才从 2 放宽到 3——3 处误读的串仍是一对一映射纠回、且必须过
/// Luhn；没有上下文时仍按 2 卡（不猜号，见 ocr_test
/// “纠错超过 2 个字符时不收”：光秃秃一行 3 处误读不收）。
bool _hasStrongBankCardContext(List<OcrLine> lines) {
  for (final line in lines) {
    final text = normalizeLine(line.text).toUpperCase();
    if (text.contains('银行')) return true;
    if (text.contains('VISA') ||
        text.contains('MASTERCARD') ||
        text.contains('UNIONPAY') ||
        text.contains('银联') ||
        text.contains('万事达') ||
        text.contains('JCB') ||
        text.contains('AMEX') ||
        text.contains('美国运通') ||
        text.contains('DISCOVER') ||
        text.contains('DINERS') ||
        text.contains('大来')) {
      return true;
    }
    if (text.contains('借记卡') ||
        text.contains('贷记卡') ||
        text.contains('信用卡') ||
        text.contains('储蓄卡') ||
        text.contains('DEBIT') ||
        text.contains('CREDIT')) {
      return true;
    }
    if (RegExp(r'\b(0[1-9]|1[0-2])[/\-]\d{2}\b').hasMatch(text)) {
      return true;
    }
  }
  return false;
}

/// 把含易混字母的数字串纠成纯数字；含其他字母、或纠错超过
/// [maxCorrections] 个、或一个字母都没纠时返回 null。只做一对一
/// 映射，不猜：调用方须再过 Luhn（见 [_bankCardCandidates]）。
/// 默认上限 2；有强银行卡上下文时调用方传 3（见
/// [_hasStrongBankCardContext]）。
String? _correctConfusedDigits(String run, {int maxCorrections = 2}) {
  var corrections = 0;
  var corrected = false;
  final buf = StringBuffer();
  for (var i = 0; i < run.length; i++) {
    final ch = run[i];
    final code = ch.codeUnitAt(0);
    if (code >= 0x30 && code <= 0x39) {
      buf.write(ch);
      continue;
    }
    final mapped = _digitConfusions[ch];
    if (mapped == null) return null;
    corrections++;
    if (corrections > maxCorrections) return null;
    corrected = true;
    buf.write(mapped);
  }
  if (!corrected) return null;
  return buf.toString();
}

/// 从一组识别行里提取银行卡号候选（值 + 置信度），按可信度排序：
/// 1. 单行连续数字串（现有行为，16/18/19 位）；
/// 2. 相邻多行卡号片段的拼接——浮雕数字对比度低时 Vision 可能把
///    16 位卡号断成多行（如 4 组各一行、或 8+8 两行），且某组里可
///    能含易混字母；只拼连续的“纯片段行”（去空白后只剩数字与易混
///    字母），非末段须为 4/8/12 位（按 4 位分组的边界），合计
///    16/18/19 位；纯数字拼接沿用旧行为直接收，含字母的拼完纠错
///    （预算同第 3 路）+ 过 Luhn 才收；带符号的行（如含有效期
///    06/31）不是纯片段行，不参与拼接；
/// 3. 含易混字母的数字串，纠正后须通过 Luhn 才收；纠错预算平时
///    2 个，同张照片有强银行卡上下文（银行名/卡组织/卡类/有效期）
///    时放宽到 3 个——浮雕银字印在风景图上时 3 处误读很常见，
///    一对一映射 + Luhn 把关，纠错预算放宽不等于猜号。
///    低置信度行（< 0.6，Vision 自己都没把握）再放宽到 4 个，
///    但须同时过 Luhn 与已知 BIN（第 2 项，置信度层）。
/// 只做候选提取，不决定取舍；调用方按需取首个或排序取最优。
Iterable<({String value, double confidence})> _bankCardCandidates(
  List<OcrLine> lines,
) sync* {
  // 有强上下文时单串纠错预算放宽到 3，否则仍为 2。
  final maxCorrections = _hasStrongBankCardContext(lines) ? 3 : 2;
  // 1. 单行连续数字串。
  for (final line in lines) {
    final text = normalizeLine(line.text);
    final compact = text.replaceAll(RegExp(r'[\s\-]'), '');
    for (final m in RegExp(r'\d{16,19}').allMatches(compact)) {
      final digits = m.group(0)!;
      if (!validBankCardLengths.contains(digits.length)) continue;
      yield (value: digits, confidence: line.confidence);
    }
  }
  // 2. 相邻多行纯片段行的拼接（2~5 行连续窗口）。
  for (var i = 0; i < lines.length; i++) {
    for (var j = i + 1; j < lines.length && j <= i + 4; j++) {
      final frags = <String>[];
      var ok = true;
      for (var k = i; k <= j; k++) {
        final frag = _digitsAndConfusable(normalizeLine(lines[k].text));
        if (frag == null) {
          ok = false;
          break;
        }
        frags.add(frag);
      }
      if (!ok) continue;
      // 非末段须为 4/8/12 位（按 4 位分组的边界）。
      for (var k = 0; k < frags.length - 1; k++) {
        if (frags[k].length != 4 &&
            frags[k].length != 8 &&
            frags[k].length != 12) {
          ok = false;
          break;
        }
      }
      if (!ok) continue;
      final joined = frags.join();
      if (!validBankCardLengths.contains(joined.length)) continue;
      var confidence = lines[i].confidence;
      for (var k = i + 1; k <= j; k++) {
        if (lines[k].confidence < confidence) {
          confidence = lines[k].confidence;
        }
      }
      if (RegExp(r'^\d+$').hasMatch(joined)) {
        // 纯数字拼接：沿用旧行为，不预检 Luhn（由调用方排序与
        // 界面校验标出）。
        yield (value: joined, confidence: confidence);
        continue;
      }
      var corrected = _correctConfusedDigits(
        joined,
        maxCorrections: maxCorrections,
      );
      var correctedConfidence = confidence;
      if (corrected == null && confidence < _lowConfidenceThreshold) {
        // 置信度层（第 2 项）：Vision 自己都没把握的片段行，才允许纠
        // 4 个；且纠后须同时过 Luhn 与已知 BIN——比 3 档更严的双重
        // 把关。可信度打九折，排在更干净的候选之后。
        corrected = _correctConfusedDigits(joined, maxCorrections: 4);
        if (corrected != null && !hasKnownCardBin(corrected)) {
          corrected = null;
        } else {
          correctedConfidence = confidence * 0.9;
        }
      }
      if (corrected == null) continue;
      if (!validBankCardLengths.contains(corrected.length)) continue;
      if (!luhnCheck(corrected)) continue;
      yield (value: corrected, confidence: correctedConfidence);
    }
  }
  // 3. 易混字母纠正（须通过 Luhn）。
  for (final line in lines) {
    final text = normalizeLine(line.text);
    final compact = text.replaceAll(RegExp(r'[\s\-]'), '');
    for (final m in RegExp('[$_confusableChars]{16,19}')
        .allMatches(compact)) {
      final run = m.group(0)!;
      if (!validBankCardLengths.contains(run.length)) continue;
      var corrected = _correctConfusedDigits(
        run,
        maxCorrections: maxCorrections,
      );
      var correctedConfidence = line.confidence;
      if (corrected == null &&
          line.confidence < _lowConfidenceThreshold) {
        // 置信度层（第 2 项）：同第 2 路的 4 档兜底——低置信度行才
        // 允许纠 4 个，且须同时过 Luhn 与已知 BIN；可信度打九折。
        corrected = _correctConfusedDigits(run, maxCorrections: 4);
        if (corrected != null && !hasKnownCardBin(corrected)) {
          corrected = null;
        } else {
          correctedConfidence = line.confidence * 0.9;
        }
      }
      if (corrected == null) continue;
      if (!validBankCardLengths.contains(corrected.length)) continue;
      if (!luhnCheck(corrected)) continue;
      yield (value: corrected, confidence: correctedConfidence);
    }
  }
}

/// 查找银行卡号：16 / 18 / 19 位连续数字（卡面常以 4 位一组分隔）。
/// 只接受用户确认的三种长度；17 位等其他长度的数字串不算卡号
/// （避免把日期、流水号等杂散数字拼进来）。
/// 容忍三种浮雕误读（见 [_bankCardCandidates]）：卡号被断成多行时
/// 拼相邻纯片段行；个别数字被读成易混字母时纠正后过 Luhn 才收，
/// 有强银行卡上下文时单串可纠 3 个、无上下文时仍只纠 2 个；
/// 低置信度行可纠 4 个（须同时过 Luhn 与已知 BIN）。
///
/// 数字读成另一位数字（如 6 读成 8）不在这里纠：单次读数无法区分
/// 哪一位读错，逐位试翻会造出多个同样过 Luhn 与 BIN 的候选、
//  无法判定真值，只能留空或靠多路试认/增强图重读（见第 1 项）。
({String value, double confidence})? findBankCardNumber(List<OcrLine> lines) {
  for (final candidate in _bankCardCandidates(lines)) {
    return candidate;
  }
  return null;
}

/// 从多路识别结果（方向试认 0°/90°/180°/270° + 旋转后重认等）
/// 里汇总银行卡号候选串，挑最好的一个：
///
/// - 只收 16 / 18 / 19 位的数字串；
/// - 候选来源见 [_bankCardCandidates]：单行数字串、相邻多行纯片段行
///   的拼接、以及纠正后过 Luhn 的易混字母串（无上下文时每串最多纠
///   2 个字符，有强银行卡上下文时最多纠 3 个，低置信度行最多纠
///   4 个且须同时过 Luhn 与已知 BIN）。
///   数字读成另一位数字（如 6 读成 8）不在这里纠：逐位试翻会造出
///   多个同样过 Luhn 与 BIN 的候选、无法判定真值，等于猜号，
///   已否决（见 [findBankCardNumber]）。
/// - 优先同时满足“已知卡组织 BIN 前缀 + Luhn 通过”的候选
///   （如银联 62 开头且 Luhn 通过）；
/// - 其次 Luhn 通过的候选；再次 BIN 已知的候选；
/// - 同档内取识别置信度最高的；都没有时返回 null（不编造）。
///
/// 背景（用户实测）：浮雕数字对比度很高，单路识别仍会读错个别数字；
/// 各路试认读出的候选串不一样，只取分数最高的一路会把错的留下。
/// 多路汇总 + BIN + Luhn 双重筛选，让正确的候选胜出。
///
/// [attempts] 按“可信程度”排序不作要求；每路是一次识别的全部行。
({String value, double confidence})? pickBestBankCardNumber(
  List<List<OcrLine>> attempts,
) {
  final seen = <String>{};
  final candidates = <({String value, double confidence})>[];
  for (final lines in attempts) {
    for (final candidate in _bankCardCandidates(lines)) {
      if (!seen.add(candidate.value)) continue;
      candidates.add(candidate);
    }
  }
  if (candidates.isEmpty) return null;
  int rank(({String value, double confidence}) c) {
    final bin = hasKnownCardBin(c.value);
    final luhn = luhnCheck(c.value);
    if (bin && luhn) return 0;
    if (luhn) return 1;
    if (bin) return 2;
    return 3;
  }

  candidates.sort((a, b) {
    final ra = rank(a);
    final rb = rank(b);
    if (ra != rb) return ra.compareTo(rb);
    return b.confidence.compareTo(a.confidence);
  });
  return candidates.first;
}

/// 查找护照号码：1~2 位字母 + 7~8 位数字。
({String value, double confidence})? findPassportNumber(List<OcrLine> lines) {
  final found = firstMatchInLines(
    lines,
    RegExp(r'\b[A-Z]{1,2}\d{7,8}\b', caseSensitive: false),
  );
  if (found == null) return null;
  return (value: found.value.toUpperCase(), confidence: found.confidence);
}

/// 查找日期：yyyy 年 M 月 d 日 / yyyy-MM-dd / yyyy/MM/dd / yyyy.MM.dd。
/// 先逐行匹配；逐行匹配不到时，对全文去空白拼接后再匹配
/// （日期被拆成多行或中间插空格时能拼回），匹配结果归一化为
/// 零填充中文格式。
({String value, double confidence})? findDate(
  List<OcrLine> lines, {
  List<String>? afterLabels,
}) {
  final pattern = RegExp(
    r'\d{4}年\d{1,2}月\d{1,2}日|\d{4}[-/.]\d{1,2}[-/.]\d{1,2}',
  );
  if (afterLabels != null) {
    for (final label in afterLabels) {
      final hit = valueAfterLabel(lines, [label]);
      if (hit == null) continue;
      final m = pattern.firstMatch(hit.value);
      if (m != null) {
        return (value: m.group(0)!, confidence: hit.confidence);
      }
    }
    // 跨行兜底：在拼接后的全文里找“标签+日期”。
    final compact = _compactText(lines);
    for (final label in afterLabels) {
      final idx = compact.indexOf(label);
      if (idx < 0) continue;
      final after = compact.substring(idx + label.length);
      final m = pattern.firstMatch(after);
      if (m != null) {
        final matched = m.group(0)!;
        return (
          value: normalizeDateText(matched),
          confidence: _crossLineConfidence(lines, matched),
        );
      }
    }
    return null;
  }
  final perLine = firstMatchInLines(lines, pattern);
  if (perLine != null) return perLine;
  // 跨行兜底：全文去空白拼接后匹配。
  final compact = _compactText(lines);
  final m = pattern.firstMatch(compact);
  if (m == null) return null;
  final matched = m.group(0)!;
  return (
    value: normalizeDateText(matched),
    confidence: _crossLineConfidence(lines, matched),
  );
}

/// 查找有效期限：起止日期或“长期”。
/// 先逐行匹配；逐行匹配不到时，对全文去空白拼接后再匹配
/// （有效期限被拆成两行时能拼回）。返回值格式保持原样。
({String value, double confidence})? findPeriod(List<OcrLine> lines) {
  final datePattern =
      r'\d{4}年\d{1,2}月\d{1,2}日|\d{4}[-/.]\d{1,2}[-/.]\d{1,2}';
  final periodPattern = RegExp(
    '($datePattern)\\s*(?:-|—|–|至|~)\\s*($datePattern|长期)',
  );
  final found = firstMatchInLines(lines, periodPattern);
  if (found != null) return found;
  // 跨行兜底：全文去空白拼接后匹配。
  final compact = _compactText(lines);
  final m = periodPattern.firstMatch(compact);
  if (m != null) {
    final matched = m.group(0)!;
    return (
      value: matched,
      confidence: _crossLineConfidence(lines, matched),
    );
  }
  // 单独出现“长期”时也算有效期限。
  for (final line in lines) {
    final text = normalizeLine(line.text);
    if (text.contains('长期')) {
      return (value: '长期', confidence: line.confidence);
    }
  }
  return null;
}

/// 查找性别：标签后的男/女，或全文中的“性别男/女”。
({String value, double confidence})? findGender(List<OcrLine> lines) {
  final hit = valueAfterLabel(lines, ['性别']);
  if (hit != null) {
    final m = RegExp(r'[男女]').firstMatch(hit.value);
    if (m != null) {
      return (value: m.group(0)!, confidence: hit.confidence);
    }
  }
  return firstMatchInLines(lines, RegExp(r'性别\s*[男女]'));
}

/// 查找民族：标签后的 1~4 个汉字。
({String value, double confidence})? findEthnicity(List<OcrLine> lines) {
  final hit = valueAfterLabel(lines, ['民族']);
  if (hit == null) return null;
  final m = RegExp(r'^[\u4e00-\u9fa5]{1,4}').firstMatch(hit.value);
  if (m == null) return null;
  return (value: m.group(0)!, confidence: hit.confidence);
}

/// 姓名里不可能出现的字段标签词：用于判断一段汉字到底是姓名，
/// 还是下一字段的标签（或标签与姓名粘在了一起）。
const List<String> _nameStopLabels = [
  '姓名',
  '性别',
  '民族',
  '出生',
  '住址',
  '地址',
  '现住址',
  '公民',
  '身份',
  '证件',
  '号码',
  '签发',
  '有效',
  '户主',
  '户号',
  '户别',
  '发卡',
  '准驾',
  '初次',
  '持卡人',
];

/// 从一段连续汉字里切出姓名（2~4 个汉字）。
/// - 开头就是字段标签词时返回 null（这段根本不是姓名）；
/// - 姓名后紧跟下一字段标签时，在标签前截断（如“张三性别男”→“张三”）；
/// - 超过 4 字时只取前 4 字（中文姓名一般 2~4 字）。
String? _nameFromRun(String run) {
  if (run.length < 2) return null;
  for (final stop in _nameStopLabels) {
    if (run.startsWith(stop)) return null;
  }
  for (var cut = 2; cut <= 4 && cut < run.length; cut++) {
    final rest = run.substring(cut);
    if (_nameStopLabels.any(rest.startsWith)) {
      return run.substring(0, cut);
    }
  }
  if (run.length > 4) return run.substring(0, 4);
  return run;
}

/// 查找姓名：标签后的 2~4 个汉字。
///
/// 真机上 Vision 常把“姓名”和名字拆成两个识别行（标签独占一行、
/// 名字独占一行，或标签与名字之间插空格），只靠“同行标签+值”会漏检，
/// 因此按顺序尝试多层兜底：
/// 1. 同行“标签+值”（如“姓名张三”）；
/// 2. 全文去空白后“标签+值”（标签与名字之间插了空格，如“姓 名 张 三”）；
/// 3. 标签独占一行，名字在下一行或同行右侧（包围盒相邻）；
/// 4. 名字独占一行、附近（±2 行）有性别/民族/出生/号码等字段。
/// 始终只取 2~4 个汉字，不编造。
({String value, double confidence})? findName(
  List<OcrLine> lines, {
  List<String> labels = const ['姓名'],
}) {
  // 1. 同行“标签+值”。
  final hit = valueAfterLabel(lines, labels);
  if (hit != null) {
    final run =
        RegExp(r'^[\u4e00-\u9fa5]+').firstMatch(
          hit.value.replaceAll(RegExp(r'\s+'), ''),
        );
    if (run != null) {
      final name = _nameFromRun(run.group(0)!);
      if (name != null) {
        return (value: name, confidence: hit.confidence);
      }
    }
  }

  // 2. 全文去空白后“标签+值”。
  final compact = _compactText(lines);
  for (final label in labels) {
    final idx = compact.indexOf(label);
    if (idx < 0) continue;
    final after = compact.substring(idx + label.length);
    final run = RegExp(r'^[\u4e00-\u9fa5]+').firstMatch(after);
    if (run == null) continue;
    final name = _nameFromRun(run.group(0)!);
    if (name == null) continue;
    return (
      value: name,
      confidence: _crossLineConfidence(lines, '$label$name'),
    );
  }

  // 3. 标签独占一行：名字在下一行，或同行右侧（包围盒相邻）。
  for (var i = 0; i < lines.length; i++) {
    final text = normalizeLine(lines[i].text);
    final isLabelAlone = labels.any((label) {
      final rest = text.replaceAll(label, '').trim();
      return text == label ||
          (text.startsWith(label) &&
              RegExp(r'^[:：\s·•\-]*$').hasMatch(rest));
    });
    if (!isLabelAlone) continue;
    // 下一行 / 下两行。
    for (var j = i + 1; j < lines.length && j <= i + 2; j++) {
      final candidate = _bareNameLine(lines[j]);
      if (candidate != null) return candidate;
    }
    // 同行右侧（包围盒）：同一行、且在标签行右边的行。
    for (var j = 0; j < lines.length; j++) {
      if (j == i) continue;
      final line = lines[j];
      if (!lines[i].hasBox || !line.hasBox) continue;
      if (!lines[i].isSameRowAs(line)) continue;
      if (line.x <= lines[i].x + lines[i].width) continue;
      final candidate = _bareNameLine(line);
      if (candidate != null) return candidate;
    }
  }

  // 4. 名字独占一行：附近有性别/民族/出生/号码等字段。
  const neighborHints = ['性别', '民族', '出生', '公民身份号码', '身份证号'];
  for (var i = 0; i < lines.length; i++) {
    final text = normalizeLine(lines[i].text);
    if (!neighborHints.any(text.contains)) continue;
    for (var j = i - 2; j <= i + 2; j++) {
      if (j < 0 || j >= lines.length || j == i) continue;
      final candidate = _bareNameLine(lines[j]);
      if (candidate != null) return candidate;
    }
  }
  return null;
}

/// 一行恰好就是一个 2~4 字的中文姓名（去空白后整行匹配），且不是字段标签词。
/// 姓名独占一行时用。
({String value, double confidence})? _bareNameLine(OcrLine line) {
  final compact = normalizeLine(line.text).replaceAll(RegExp(r'\s+'), '');
  if (!RegExp(r'^[\u4e00-\u9fa5]{2,4}$').hasMatch(compact)) return null;
  if (_nameFromRun(compact) == null) return null;
  return (value: compact, confidence: line.confidence);
}

/// 下一字段的标签开头（用于截断地址延续行）。
bool _startsWithFieldLabel(String text) {
  const labels = [
    '公民身份号码',
    '社会保障号码',
    '初次领证日期',
    '与户主的关系',
    '与户主关系',
    '出生日期',
    '签发机关',
    '发证机关',
    '签发地点',
    '出生地点',
    '有效期限',
    '有效期至',
    '户主姓名',
    '准驾车型',
    '初次领证',
    '发卡日期',
    '发卡机构',
    '发卡单位',
    '证件号码',
    '身份证号',
    '护照号码',
    '签发日期',
    '现住址',
    '签发地',
    '出生地',
    '有效期',
    '持卡人',
    '姓名',
    '性别',
    '民族',
    '出生',
    '住址',
    '地址',
    '户号',
    '户别',
    '户主',
    '发卡',
    '证号',
  ];
  return labels.any(text.startsWith);
}

/// 查找住址：标签后的整行内容，并把后面连续的地址延续行拼进来。
/// 延续行直接拼接不加空格，直到遇到下一字段标签开头的行、
/// 15 位以上纯数字行（号码行）或空行；总长度上限 80 字、最多续 3 行。
/// 标签行本身的值为空时也从下一行开始拼。
({String value, double confidence})? findAddress(List<OcrLine> lines) {
  const labels = ['现住址', '住址', '地址'];
  var labelIdx = -1;
  var value = '';
  for (var i = 0; i < lines.length; i++) {
    final text = normalizeLine(lines[i].text);
    for (final label in labels) {
      final idx = text.indexOf(label);
      if (idx < 0) continue;
      var rest = text.substring(idx + label.length);
      rest = rest.replaceAll(RegExp(r'^[:：\s·•\-]+'), '').trim();
      labelIdx = i;
      value = cleanFieldValue(rest);
      break;
    }
    if (labelIdx >= 0) break;
  }
  if (labelIdx < 0) return null;

  var appended = 0;
  for (var j = labelIdx + 1; j < lines.length && appended < 3; j++) {
    final next = normalizeLine(lines[j].text);
    if (next.isEmpty) break;
    // 下一字段标签开头的行：截断，不误拼。
    if (_startsWithFieldLabel(next)) break;
    // 15 位以上纯数字行（号码行）：截断。
    final compactNext = next.replaceAll(RegExp(r'\s+'), '');
    if (RegExp(r'^\d{15,}$').hasMatch(compactNext)) break;
    // 地址延续行应以汉字或数字开头（如“大街1号”）；其他内容不拼。
    if (!RegExp(r'^[\u4e00-\u9fa5\d]').hasMatch(next)) break;
    final combined = '$value${cleanFieldValue(next)}';
    if (combined.length > 80) {
      value = combined.substring(0, 80);
      break;
    }
    value = combined;
    appended++;
  }
  if (value.isEmpty) return null;
  // 中文地址里不应有空格：Vision 常在汉字间插空格（如“北京市 东城区”），
  // 跨行拼接时也可能带入空格，统一全部去掉。
  value = value.replaceAll(RegExp(r'\s+'), '');
  if (value.isEmpty) return null;
  return (value: value, confidence: lines[labelIdx].confidence);
}

/// 查找签发机关 / 发证机关 / 签发地点。
({String value, double confidence})? findAuthority(
  List<OcrLine> lines, {
  List<String> labels = const ['签发机关', '发证机关', '签发地点'],
}) {
  final hit = valueAfterLabel(lines, labels);
  if (hit == null) return null;
  return (value: hit.value, confidence: hit.confidence);
}

/// 查找出生地点 / 签发地点等“地点”字段。
({String value, double confidence})? findPlace(
  List<OcrLine> lines,
  List<String> labels,
) {
  final hit = valueAfterLabel(lines, labels);
  if (hit == null) return null;
  return (value: hit.value, confidence: hit.confidence);
}

/// 车辆相关保险的关键词（第 7 条）：保单文本里出现任一词即判定为车险，
/// 解析器才产出车牌字段、编辑页才显示车牌行；非车险不显示车牌。
/// 注意“商业险”也用于非车险种时极少见，保单上出现即按车险处理
/// （用户可在编辑页删掉车牌行对应的值）。
const List<String> vehicleInsuranceKeywords = [
  '交强险',
  '商业险',
  '机动车',
  '车牌',
  '车牌号',
  '号牌号码',
  '车架号',
  '发动机号',
  '车辆识别代号',
  'VIN',
];

/// 文本是否含车辆相关保险关键词（不区分大小写，VIN 全大写匹配）。
bool containsVehicleInsuranceKeyword(String text) {
  final upper = text.toUpperCase();
  return vehicleInsuranceKeywords.any((k) => upper.contains(k.toUpperCase()));
}

/// 通用日期提取：从文本中找第一个合法日期并返回标准格式 yyyy-MM-dd。
({String value, double confidence})? findFirstDateAsIso(List<OcrLine> lines) {
  final hit = findDate(lines);
  if (hit == null) return null;
  final parsed = parseDateText(hit.value);
  if (parsed == null) return null;
  return (
    value:
        '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}',
    confidence: hit.confidence,
  );
}

/// 日期转标准格式 yyyy-MM-dd。
String formatIso(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
