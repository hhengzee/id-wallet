// 日期格式化与证件号码打码工具。

import '../services/ocr/ocr_models.dart';
import '../services/ocr/validators.dart';

String formatDate(DateTime? date) {
  if (date == null) return '未填写';
  return '${date.year}年${date.month}月${date.day}日';
}

/// 把各种写法的日期文本统一转成中文年月日（无补零，如 1999年8月24日），
/// 只改显示、不改存储；解析不出原样返回。
/// 接受：ISO（1999-08-24）、yyyy/MM/dd、yyyy.MM.dd、中文年月日
/// （补零与否都接受）、月/年（09/28 → 2028年9月）、有效期限
/// “A — B”（两侧各转）、月年区间“2020.09-2023.06”（只有年月精度，
/// 转“2020年9月—2023年6月”）。“长期”原样保留。
String formatDateText(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return value;
  // 有效期限：中文破折号 / 至 / ~ 分隔的两边。
  final periodParts = value.split(RegExp(r'\s*[—–至~]\s*'));
  if (periodParts.length == 2) {
    final left = _formatPeriodSide(periodParts[0].trim());
    final right = _formatPeriodSide(periodParts[1].trim());
    if (left != periodParts[0].trim() || right != periodParts[1].trim()) {
      return '$left — $right';
    }
    return value;
  }
  // 有效期限：连字符分隔（两侧带空格，如 2025-02-17 - 2035-02-17）。
  final hyphenParts = value.split(RegExp(r'\s+-\s+'));
  if (hyphenParts.length == 2) {
    final left = _formatPeriodSide(hyphenParts[0].trim());
    final right = _formatPeriodSide(hyphenParts[1].trim());
    if (left != hyphenParts[0].trim() || right != hyphenParts[1].trim()) {
      return '$left — $right';
    }
    return value;
  }
  // 月年区间，如 2020.09-2023.06。
  final rangeParts = value.split('-');
  if (rangeParts.length == 2) {
    final left = _formatMonthYearText(rangeParts[0].trim());
    final right = _formatMonthYearText(rangeParts[1].trim());
    if (left != null && right != null) return '$left—$right';
  }
  // 单个日期或月/年。
  return _formatSingleDateText(value) ?? _formatMonthYearText(value) ?? value;
}

/// 有效期限的一边：‘长期’原样保留；能解析的日期转中文年月日；
/// 解析不出原样返回。
String _formatPeriodSide(String side) {
  if (side.isEmpty || side == '长期') return side;
  return _formatSingleDateText(side) ?? side;
}

/// 单个日期文本 → 中文年月日（无补零）；解析不出返回 null。
String? _formatSingleDateText(String value) {
  if (value.isEmpty || value == '长期') return null;
  final parsed = parseDateText(value);
  if (parsed == null) return null;
  return formatDate(parsed);
}

/// 月/年文本 → 中文年月（无补零，如 2028年9月）；解析不出返回 null。
/// 接受 yyyy.MM、yyyy-MM、yyyy年MM月、MM/YY 四种写法。
String? _formatMonthYearText(String value) {
  final m1 = RegExp(r'^(\d{4})[./-](\d{1,2})$').firstMatch(value);
  if (m1 != null) {
    final year = int.parse(m1.group(1)!);
    final month = int.parse(m1.group(2)!);
    if (month < 1 || month > 12) return null;
    return '$year年$month月';
  }
  final m2 = RegExp(r'^(\d{4})年(\d{1,2})月$').firstMatch(value);
  if (m2 != null) {
    final year = int.parse(m2.group(1)!);
    final month = int.parse(m2.group(2)!);
    if (month < 1 || month > 12) return null;
    return '$year年$month月';
  }
  final m3 = RegExp(r'^(\d{2})[/\-](\d{2})$').firstMatch(value);
  if (m3 != null) {
    final month = int.parse(m3.group(1)!);
    final year = 2000 + int.parse(m3.group(2)!);
    if (month < 1 || month > 12) return null;
    return '$year年$month月';
  }
  return null;
}

/// 证件号码打码：保留前 3 位与后 4 位，中间用 • 代替。
/// 过短的号码只保留首尾各 1 位；空号码返回“未填写”。
String maskNumber(String number) {
  final n = number.trim();
  if (n.isEmpty) return '未填写';
  if (n.length <= 4) return n;
  if (n.length <= 7) {
    return '${n[0]}${'•' * (n.length - 2)}${n[n.length - 1]}';
  }
  final head = n.substring(0, 3);
  final tail = n.substring(n.length - 4);
  return '$head${'•' * (n.length - 7)}$tail';
}

/// 到期状态文案，如“还有 12 天”“已过期 3 天”“今天到期”。
String expiryText(DateTime? expiryDate) {
  if (expiryDate == null) return '无有效期';
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final exp = DateTime(expiryDate.year, expiryDate.month, expiryDate.day);
  final days = exp.difference(today).inDays;
  if (days < 0) return '已过期 ${-days} 天';
  if (days == 0) return '今天到期';
  if (days == 1) return '明天到期';
  return '还有 $days 天到期';
}

/// 按字段类型把存储的字段值转成展示格式：日期 / 有效期限 / 月年类
/// 统一转中文年月日，其余原样返回。只改显示、不改存储。
/// 详情页与首页展开面板的识别字段行共用（复制文本也同步一致）。
String displayFieldValue(FieldKind kind, String value) {
  switch (kind) {
    case FieldKind.date:
    case FieldKind.period:
    case FieldKind.monthYear:
      return formatDateText(value);
    case FieldKind.text:
    case FieldKind.number:
      return value;
  }
}

/// 有效期限展示文案：[起始] — [截止]，缺的一边留空；
/// 两边都没有返回“未填写”。
String formatPeriodRange(DateTime? start, DateTime? end) {
  if (start != null && end != null) {
    return '${formatDate(start)} — ${formatDate(end)}';
  }
  if (start != null) return '${formatDate(start)} — ';
  if (end != null) return '— ${formatDate(end)}';
  return '未填写';
}

/// 有效期限的起始日：优先用记录的签发日期；老记录的签发日期为空时，
/// 从 valid_period 字段文本里取起始日期兜底。
DateTime? validityStartOf({
  required DateTime? issueDate,
  String? periodText,
}) {
  if (issueDate != null) return issueDate;
  if (periodText == null || periodText.isEmpty) return null;
  return periodStartFromText(periodText);
}
