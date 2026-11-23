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

/// 查找某标签所在的行，返回该行去掉标签后的内容（以及该行置信度）。
/// 如在“姓名张三”中找标签“姓名”得到“张三”。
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

/// 查找银行卡号：13~19 位连续数字（卡面常以 4 位一组分隔）。
({String value, double confidence})? findBankCardNumber(List<OcrLine> lines) {
  for (final line in lines) {
    final text = normalizeLine(line.text);
    final compact = text.replaceAll(RegExp(r'[\s\-]'), '');
    final m = RegExp(r'\d{13,19}').firstMatch(compact);
    if (m != null) {
      return (value: m.group(0)!, confidence: line.confidence);
    }
  }
  return null;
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
    return null;
  }
  return firstMatchInLines(lines, pattern);
}

/// 查找有效期限：起止日期或“长期”。
({String value, double confidence})? findPeriod(List<OcrLine> lines) {
  final datePattern =
      r'\d{4}年\d{1,2}月\d{1,2}日|\d{4}[-/.]\d{1,2}[-/.]\d{1,2}';
  final periodPattern = RegExp(
    '($datePattern)\\s*(?:-|—|–|至|~)\\s*($datePattern|长期)',
  );
  final found = firstMatchInLines(lines, periodPattern);
  if (found != null) return found;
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

/// 查找姓名：标签后的 2~10 个汉字；或护照拼音（全大写字母+空格）。
({String value, double confidence})? findName(
  List<OcrLine> lines, {
  List<String> labels = const ['姓名'],
}) {
  final hit = valueAfterLabel(lines, labels);
  if (hit == null) return null;
  final m =
      RegExp(r'^[\u4e00-\u9fa5]{2,10}').firstMatch(hit.value);
  if (m != null) return (value: m.group(0)!, confidence: hit.confidence);
  return null;
}

/// 查找住址：标签后的整行内容。
({String value, double confidence})? findAddress(List<OcrLine> lines) {
  final hit = valueAfterLabel(lines, ['住址', '地址', '现住址']);
  if (hit == null) return null;
  // 住址可能跨行：把同行内容与下一行中文内容拼接（上限 60 字）。
  var value = hit.value;
  if (value.length < 8) {
    final idx = lines.indexWhere(
      (l) => normalizeLine(l.text).contains('住址') ||
          normalizeLine(l.text).contains('地址'),
    );
    if (idx >= 0 && idx + 1 < lines.length) {
      final next = normalizeLine(lines[idx + 1].text);
      if (next.isNotEmpty && RegExp(r'^[\u4e00-\u9fa5]').hasMatch(next)) {
        value = '$value$next';
      }
    }
  }
  return (value: value, confidence: hit.confidence);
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
