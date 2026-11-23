// 日期格式化与证件号码打码工具。

import '../services/ocr/validators.dart';

String formatDate(DateTime? date) {
  if (date == null) return '未填写';
  return '${date.year}年${date.month}月${date.day}日';
}

String formatDateShort(DateTime? date) {
  if (date == null) return '';
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return '${date.year}-$m-$d';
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
