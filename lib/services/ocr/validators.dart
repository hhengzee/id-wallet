// 证件字段校验工具（纯函数，可单元测试）。
//
// 约定：每个校验函数返回 null 表示通过，返回字符串表示错误原因，
// 该字符串直接展示在界面上（橙色小字）。

/// 身份证 18 位校验码的加权因子与校验码表（GB11643）。
const _idWeights = [7, 9, 10, 5, 8, 4, 2, 1, 6, 3, 7, 9, 10, 5, 8, 4, 2];
const _idCheckCodes = ['1', '0', 'X', '9', '8', '7', '6', '5', '4', '3', '2'];

/// 去掉号码中的空格与连字符。
String cleanNumber(String value) =>
    value.replaceAll(RegExp(r'[\s\-]'), '');

bool _isDigits(String value) => RegExp(r'^\d+$').hasMatch(value);

/// 检查年月日是否真实存在（如 13 月、2 月 30 日均为非法）。
bool isValidDate(int year, int month, int day) {
  if (year < 1900 || year > 2100) return false;
  if (month < 1 || month > 12) return false;
  if (day < 1) return false;
  final daysInMonth = DateTime(year, month + 1, 0).day;
  return day <= daysInMonth;
}

/// 校验身份证号（15 位老证 / 18 位新证，GB11643 加权取模校验码）。
String? validateIdNumber(String raw) {
  final value = cleanNumber(raw).toUpperCase();
  if (value.isEmpty) return '身份证号为空';
  if (value.contains('�')) return '含有乱码，请核对';
  if (value.length == 15) {
    if (!_isDigits(value)) return '含有非法字符';
    final year = 1900 + int.parse(value.substring(6, 8));
    final month = int.parse(value.substring(8, 10));
    final day = int.parse(value.substring(10, 12));
    if (!isValidDate(year, month, day)) return '出生日期无效';
    return null;
  }
  if (value.length != 18) return '长度应为 15 或 18 位';
  final body = value.substring(0, 17);
  if (!_isDigits(body)) return '含有非法字符';
  final last = value[17];
  if (!_isDigits(last) && last != 'X') return '末位应为数字或 X';
  final year = int.parse(value.substring(6, 10));
  final month = int.parse(value.substring(10, 12));
  final day = int.parse(value.substring(12, 14));
  if (!isValidDate(year, month, day)) return '出生日期无效';
  var sum = 0;
  for (var i = 0; i < 17; i++) {
    sum += int.parse(body[i]) * _idWeights[i];
  }
  if (_idCheckCodes[sum % 11] != last) return '校验码不正确';
  return null;
}

/// 从 18 位身份证号取出生日期；非法时返回 null。
DateTime? birthDateFromIdNumber(String raw) {
  final value = cleanNumber(raw).toUpperCase();
  if (value.length == 18 && _isDigits(value.substring(0, 17))) {
    final year = int.tryParse(value.substring(6, 10));
    final month = int.tryParse(value.substring(10, 12));
    final day = int.tryParse(value.substring(12, 14));
    if (year != null && month != null && day != null) {
      if (isValidDate(year, month, day)) {
        return DateTime(year, month, day);
      }
    }
  }
  if (value.length == 15 && _isDigits(value)) {
    final year = 1900 + (int.tryParse(value.substring(6, 8)) ?? 0);
    final month = int.tryParse(value.substring(8, 10));
    final day = int.tryParse(value.substring(10, 12));
    if (month != null && day != null && isValidDate(year, month, day)) {
      return DateTime(year, month, day);
    }
  }
  return null;
}

/// 从 18 位身份证号取性别（第 17 位奇男偶女）；非法时返回 null。
String? genderFromIdNumber(String raw) {
  final value = cleanNumber(raw).toUpperCase();
  if (value.length != 18) return null;
  final digit = int.tryParse(value[16]);
  if (digit == null) return null;
  return digit.isOdd ? '男' : '女';
}

/// 校验性别：只能是男 / 女。
String? validateGender(String value) {
  final v = value.trim();
  if (v.isEmpty) return '性别为空';
  if (v != '男' && v != '女') return '性别应为男或女';
  return null;
}

/// 校验民族：1~4 个汉字，不含数字与符号。
String? validateEthnicity(String value) {
  final v = value.trim();
  if (v.isEmpty) return '民族为空';
  if (v.contains('�')) return '含有乱码，请核对';
  if (!RegExp(r'^[\u4e00-\u9fa5]{1,4}$').hasMatch(v)) {
    return '民族应为汉字';
  }
  return null;
}

/// 银行卡号合法长度：16 / 18 / 19 位（用户确认的三种长度）。
const Set<int> validBankCardLengths = {16, 18, 19};

/// 已知卡组织 BIN 前缀（用于多路试认候选排序：银联 62、Visa 4、
/// 万事达 5 / 2221–2720、JCB 35、运通 34/37、Discover 6011/65、
/// 大来 36/38/30）。只做“是否已知”的粗筛，不做发卡行识别。
bool hasKnownCardBin(String digits) => cardSchemeFromBin(digits) != null;

/// 卡组织可选项（第 1 条：卡组织字段，识别不到时用户手动选）。
const List<String> cardSchemeOptions = [
  '银联',
  'Visa',
  '万事达',
  'JCB',
  '美国运通',
  'Discover',
  '大来',
];

/// 卡类可选项（第 3 条：卡类字段，识别不到时用户手动选）。
const List<String> cardTypeOptions = ['储蓄卡', '信用卡'];

/// 由卡号 BIN 前缀识别卡组织；对不上返回 null。
/// 显示名：银联 / Visa / 万事达 / JCB / 美国运通 / Discover / 大来。
String? cardSchemeFromBin(String digits) {
  if (digits.isEmpty || !RegExp(r'^\d+$').hasMatch(digits)) return null;
  if (digits.startsWith('62')) return '银联';
  if (digits.startsWith('4')) return 'Visa';
  if (digits.startsWith('35')) return 'JCB';
  if (digits.startsWith('34') || digits.startsWith('37')) return '美国运通';
  if (digits.startsWith('6011') || digits.startsWith('65')) return 'Discover';
  if (digits.startsWith('36') ||
      digits.startsWith('38') ||
      digits.startsWith('30')) {
    return '大来';
  }
  if (digits.startsWith('5') && digits.length >= 2) {
    final second = digits.codeUnitAt(1) - 0x30;
    if (second >= 1 && second <= 5) return '万事达';
  }
  if (digits.startsWith('2') && digits.length >= 4) {
    final first4 = int.tryParse(digits.substring(0, 4));
    if (first4 != null && first4 >= 2221 && first4 <= 2720) return '万事达';
  }
  return null;
}

/// 校验卡组织：只能是已知可选项之一。
String? validateCardScheme(String value) {
  final v = value.trim();
  if (v.isEmpty) return '卡组织为空';
  if (!cardSchemeOptions.contains(v)) return '卡组织应为银联、Visa 等已知卡组织';
  return null;
}

/// 校验卡类：只能是储蓄卡 / 信用卡。
String? validateCardType(String value) {
  final v = value.trim();
  if (v.isEmpty) return '卡类为空';
  if (!cardTypeOptions.contains(v)) return '卡类应为储蓄卡或信用卡';
  return null;
}

/// 校验安全码：卡片背面 CVV/CVC 下面的 3~4 位数字。
String? validateSecurityCode(String value) {
  final v = value.trim();
  if (v.isEmpty) return '安全码为空';
  if (!_isDigits(v)) return '安全码应为数字';
  if (v.length != 3 && v.length != 4) return '安全码应为 3 或 4 位';
  return null;
}

/// Luhn 校验（银行卡号）。
bool luhnCheck(String digits) {
  if (digits.isEmpty || !_isDigits(digits)) return false;
  var sum = 0;
  var doubleDigit = false;
  for (var i = digits.length - 1; i >= 0; i--) {
    var d = int.parse(digits[i]);
    if (doubleDigit) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
    doubleDigit = !doubleDigit;
  }
  return sum % 10 == 0;
}

/// 校验银行卡号：16 / 18 / 19 位数字 + Luhn 校验。
/// 校验只针对最终展示的号码（调用方须在号码定稿后再调，不要拿
/// 中间候选串的结果往界面上贴——见第 5 条误报修复）。
String? validateBankCardNumber(String raw) {
  final value = cleanNumber(raw);
  if (value.isEmpty) return '卡号为空';
  if (value.contains('�')) return '含有乱码，请核对';
  if (!_isDigits(value)) return '卡号应为数字';
  if (!validBankCardLengths.contains(value.length)) {
    return '卡号应为 16、18 或 19 位';
  }
  if (!luhnCheck(value)) return '卡号校验未通过（Luhn）';
  return null;
}

/// 校验护照号码：中国护照为 8~9 位字母+数字（如 E + 8 位数字）。
String? validatePassportNumber(String raw) {
  final value = cleanNumber(raw).toUpperCase();
  if (value.isEmpty) return '护照号码为空';
  if (value.contains('�')) return '含有乱码，请核对';
  if (value.length < 8 || value.length > 9) return '护照号码应为 8~9 位';
  if (!RegExp(r'^[A-Z0-9]+$').hasMatch(value)) return '护照号码应为字母与数字';
  if (!RegExp(r'[A-Z]').hasMatch(value) ||
      !RegExp(r'[0-9]').hasMatch(value)) {
    return '护照号码应同时包含字母与数字';
  }
  return null;
}

/// 校验户号：户号通常为 6~18 位数字。
String? validateHouseholdNumber(String raw) {
  final value = cleanNumber(raw);
  if (value.isEmpty) return '户号为空';
  if (value.contains('�')) return '含有乱码，请核对';
  if (!_isDigits(value)) return '户号应为数字';
  if (value.length < 6 || value.length > 18) return '户号应为 6~18 位';
  return null;
}

/// 校验日期字符串是否真实存在。接受 yyyy-MM-dd、yyyy/MM/dd、
/// yyyy 年 M 月 d 日等常见写法。
String? validateDateText(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '日期为空';
  if (parseDateText(value) == null) return '日期不存在或格式非法';
  return null;
}

/// 校验月/年（银行卡有效期，如 09/28、2028 年 09 月）。
String? validateMonthYearText(String raw) {
  final value = raw.trim().replaceAll(' ', '');
  if (value.isEmpty) return '有效期为空';
  final m = RegExp(r'^(\d{2})[/\-](\d{2})$').firstMatch(value);
  if (m != null) {
    final month = int.parse(m.group(1)!);
    if (month < 1 || month > 12) return '月份应在 1~12 之间';
    return null;
  }
  final m2 = RegExp(r'^(\d{4})年(\d{1,2})月$').firstMatch(value);
  if (m2 != null) {
    final month = int.parse(m2.group(2)!);
    if (month < 1 || month > 12) return '月份应在 1~12 之间';
    return null;
  }
  return '有效期格式应为 月/年（如 09/28）';
}

/// 校验有效期限：接受“yyyy.MM.dd-yyyy.MM.dd”“yyyy-MM-dd 至 yyyy-MM-dd”
/// 或“长期”；起止颠倒时报错。
///
/// 有效期限是起止范围，但允许只认出一边：单个日期（只认出截止日）、
/// “起始日 — ”（只认出起始日）都算有效，不算事实性错误——缺的那边
/// 在界面上留空、用户可补。起止都有的才比较顺序。
String? validatePeriodText(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return '有效期限为空';
  if (value.contains('长期') && value.replaceAll('长期', '').trim().isEmpty) {
    return null;
  }
  final parts = value.split(RegExp(r'\s*(?:-|—|–|至|~)\s*'));
  if (parts.length == 1) {
    // 只有一边：单个日期有效；“长期”单独出现也有效。
    if (parts[0].trim() == '长期') return null;
    return parseDateText(parts[0]) == null ? '有效期限格式应为起止日期' : null;
  }
  if (parts.length != 2) return '有效期限格式应为起止日期';
  final startText = parts[0].trim();
  final endText = parts[1].trim();
  DateTime? start;
  DateTime? end;
  if (startText.isNotEmpty && startText != '长期') {
    start = parseDateText(startText);
    if (start == null) return '有效期限中的日期不存在或格式非法';
  }
  if (endText.isNotEmpty && endText != '长期') {
    end = parseDateText(endText);
    if (end == null) return '有效期限中的日期不存在或格式非法';
  }
  if (start != null && end != null && start.isAfter(end)) {
    return '有效期起止颠倒';
  }
  return null;
}

/// 由起止日期拼有效期限文本（编辑页两个日期框的序列化格式）：
/// 两边都有为“起始 — 截止”；只有起始为“起始 —”；只有截止为单个日期；
/// 两边都没有为空串。分隔用全角破折号，避免与日期内的连字符混淆。
String formatPeriodText(DateTime? start, DateTime? end) {
  String fmt(DateTime d) =>
      '${d.year}年${d.month.toString().padLeft(2, '0')}月${d.day.toString().padLeft(2, '0')}日';
  if (start != null && end != null) return '${fmt(start)} — ${fmt(end)}';
  if (start != null) return '${fmt(start)} —';
  if (end != null) return fmt(end);
  return '';
}

/// 从有效期限文本中取截止日期（“长期”返回 null）。
DateTime? periodEndFromText(String raw) {
  final value = raw.trim();
  if (value.isEmpty || value.contains('长期')) return null;
  final parts = value.split(RegExp(r'\s*(?:-|—|–|至|~)\s*'));
  if (parts.length == 2) return parseDateText(parts[1]);
  return parseDateText(value);
}

/// 从有效期限文本中取起始日期。
DateTime? periodStartFromText(String raw) {
  final parts = raw.trim().split(RegExp(r'\s*(?:-|—|–|至|~)\s*'));
  if (parts.length == 2) return parseDateText(parts[0]);
  return null;
}

/// 解析日期文本：yyyy 年 M 月 d 日 / yyyy-MM-dd / yyyy/MM/dd / yyyy.MM.dd，
/// 也兼容 yy 年（按 19xx/20xx 推断：yy >= 50 为 19xx，否则 20xx）。
/// 返回 null 表示解析失败或日期不存在。
DateTime? parseDateText(String raw) {
  var value = raw.trim();
  // 统一分隔符。
  value = value.replaceAll(RegExp(r'[年月]'), '-').replaceAll('日', '');
  value = value.replaceAll(RegExp(r'[/.]'), '-');
  value = value.replaceAll(RegExp(r'\s+'), '');
  final m = RegExp(r'^(\d{2,4})-(\d{1,2})-(\d{1,2})$').firstMatch(value);
  if (m == null) return null;
  var year = int.parse(m.group(1)!);
  if (year < 100) year += year >= 50 ? 1900 : 2000;
  final month = int.parse(m.group(2)!);
  final day = int.parse(m.group(3)!);
  if (!isValidDate(year, month, day)) return null;
  return DateTime(year, month, day);
}

/// 解析月/年文本（如 09/28、2028 年 09 月），返回该月最后一天。
DateTime? parseMonthYearText(String raw) {
  final value = raw.trim().replaceAll(' ', '');
  final m = RegExp(r'^(\d{2})[/\-](\d{2})$').firstMatch(value);
  if (m != null) {
    final month = int.parse(m.group(1)!);
    final year = 2000 + int.parse(m.group(2)!);
    if (month < 1 || month > 12) return null;
    return DateTime(year, month + 1, 0);
  }
  final m2 = RegExp(r'^(\d{4})年(\d{1,2})月$').firstMatch(value);
  if (m2 != null) {
    final year = int.parse(m2.group(1)!);
    final month = int.parse(m2.group(2)!);
    if (month < 1 || month > 12) return null;
    return DateTime(year, month + 1, 0);
  }
  return null;
}

/// 校验姓名：2~10 个汉字或字母，不含数字与符号。
String? validateName(String value) {
  final v = value.trim();
  if (v.isEmpty) return '姓名为空';
  if (v.contains('�')) return '含有乱码，请核对';
  if (!RegExp(r'^[\u4e00-\u9fa5A-Za-z·•\s]{2,20}$').hasMatch(v)) {
    return '姓名格式不正确';
  }
  return null;
}

/// 校验车牌（第 7 条：保险）：只做宽松校验，不卡保存。
/// 接受普通车牌（1 个汉字 + 1 个字母 + 5 位字母数字）与新能源车牌
/// （1 个汉字 + 1 个字母 + 6 位字母数字）；对不上只标“请核对”，
/// 保存时用户确认一次即可通过（不强制拦截）。
String? validatePlateNumber(String value) {
  final v = value.trim().replaceAll(RegExp(r'\s+'), '');
  if (v.isEmpty) return '车牌为空';
  if (RegExp(r'^[\u4e00-\u9fa5][A-Z][A-Z0-9]{5,6}$').hasMatch(v)) {
    return null;
  }
  return '车牌格式可能不正确，请核对';
}
