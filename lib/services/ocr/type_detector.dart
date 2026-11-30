import 'ocr_models.dart';
import 'text_utils.dart';
import 'validators.dart';

/// 证件类型自动识别（纯函数，可单元测试）。
///
/// 对 7 种内置类型打分，分数最高者胜出；最高分低于 30 分、
/// 或最高分与第二名打平时返回 null（无法判断，留给用户手动选）。
///
/// 打分说明（以任务给出的参考分为基础，驾驶证侧做了微调）：
/// 驾驶证样本同时含合法身份证号与“住址+签发机关”“有效期限”，
/// 按参考分会被身份证（65 分）压过驾驶证（60 分），故把
/// “准驾车型”由 25 提到 30、“初次领证”由 15 提到 20，
/// 并加“证号”标签 10 分（身份证用“公民身份号码”而不用“证号”），
/// 使驾驶证样本以 80 分胜出，身份证样本仍以 95 分胜出。
///
/// 保险（第 7 条）：保单上常印被保险人的身份证号，会给身份证加 50 分，
/// 故保险关键词分须压过它——“保单”是强信号，给 45 分（单字即判），
/// 再加“保单号”10 + “保险公司”15 + “被保险人”10 + “保险期间”10
/// + “保费”10 + “保险”10，典型保单约 100 分；只含“保单”与“保费”
/// 的极简保单也有 55 分，仍高于单凭身份证号的 50 分。
String? detectDocumentType(List<String> lines) {
  final ocrLines =
      lines.map((s) => OcrLine(text: s, confidence: 1.0)).toList();
  final normalized = ocrLines.map((l) => normalizeLine(l.text)).toList();
  final joined = normalized.join('\n');
  final upperJoined = joined.toUpperCase();

  bool contains(String needle) => joined.contains(needle);

  // 全文去空白拼接：Vision 常在汉字间插空格（“中国 银行”“信用 卡”），
  // 中文关键词用去空白后的文本匹配，否则整词会被空格拆散而漏检。
  // 去空白只会拼接、不会拆散已有连续子串，所以它是 contains 的超集。
  final compactJoined = joined.replaceAll(RegExp(r'\s+'), '');
  bool containsCompact(String needle) => compactJoined.contains(needle);

  // 合法 18/15 位身份证号（各类型共用）。
  final idHit = findIdNumber(ocrLines);
  final hasValidId =
      idHit != null && validateIdNumber(idHit.value) == null;

  // 护照号码。
  final passportHit = findPassportNumber(ocrLines);
  final hasValidPassport = passportHit != null &&
      validatePassportNumber(passportHit.value) == null;

  // 银行卡号：先过 Luhn 校验再加分，且是合法身份证号的数字串不算卡号，
  // 避免把身份证号误判成卡号。
  var hasValidBankCard = false;
  final cardHit = findBankCardNumber(ocrLines);
  if (cardHit != null &&
      validateBankCardNumber(cardHit.value) == null &&
      validateIdNumber(cardHit.value) != null) {
    hasValidBankCard = true;
  }
  // 16 / 18 / 19 位数字串（即使 Luhn 没过）：浮雕数字单路识别可能读错
  // 个别数字，Luhn 不过不等于不是银行卡；有银行名 + 长数字串就足以
  // 判定是银行卡（第 2 条：以前只认 Luhn 通过的卡号，误读就 fallback
  // 回默认身份证）。同样排除合法身份证号的数字串。
  final hasCardDigitRun = cardHit != null &&
      validateIdNumber(cardHit.value) != null;

  const bankNames = [
    '工商银行',
    '农业银行',
    '建设银行',
    '中国银行',
    '招商银行',
    '邮政储蓄',
    '交通银行',
    '兴业银行',
    '华夏银行',
    '光大银行',
    '广发银行',
    '民生银行',
    '平安银行',
    '中信银行',
    '浦发银行',
    '上海银行',
    '北京银行',
  ];
  final hasBankName = bankNames.any(compactJoined.contains);

  // MM/YY 有效期：含“有效”或“VALID”的行里出现月/年（如 09/28、
  // VALID THRU 01/33）。卡面英文 VALID THRU 不含“有效”，以前漏检。
  // 标签与日期常在相邻两行（卡面小字分行印，如 VALID THRU 一行、
  // 日期在下一行）：标签行的下一行也算。
  var hasMonthYearExpiry = false;
  final monthYearPattern = RegExp(r'\b(0[1-9]|1[0-2])[/\-](\d{2})\b');
  for (var i = 0; i < normalized.length; i++) {
    final text = normalized[i];
    if (!text.contains('有效') &&
        !text.toUpperCase().contains('VALID')) {
      continue;
    }
    if (monthYearPattern.hasMatch(text) ||
        (i + 1 < normalized.length &&
            monthYearPattern.hasMatch(normalized[i + 1]))) {
      hasMonthYearExpiry = true;
      break;
    }
  }

  // 银行卡面信号：银联 / UnionPay / 借记卡 / 信用卡 / 储蓄卡 / 贷记卡
  // 字样，或卡组织标志（VISA / 万事达 / JCB / 运通等）字样。
  // 中文词用去空白文本匹配（“信用 卡”也要算）；注释里原先写的
  // “借记卡 / 信用卡”字样代码里其实没查——银色浮雕卡常只读到
  // 印字、读不到卡号时，这 10 分就是过不过 30 分门槛的关键。
  final hasCardSignal = containsCompact('银联') ||
      containsCompact('借记卡') ||
      containsCompact('信用卡') ||
      containsCompact('储蓄卡') ||
      containsCompact('贷记卡') ||
      upperJoined.contains('UNIONPAY') ||
      upperJoined.contains('DEBIT') ||
      upperJoined.contains('CREDIT') ||
      upperJoined.contains('VISA') ||
      upperJoined.contains('MASTERCARD') ||
      upperJoined.contains('JCB') ||
      upperJoined.contains('AMEX') ||
      upperJoined.contains('AMERICAN EXPRESS') ||
      upperJoined.contains('DISCOVER') ||
      upperJoined.contains('DINERS');

  // MRZ 行（以 P<CHN 开头）。
  final hasMrz = normalized.any(
    (t) => t.trim().startsWith('P<CHN'),
  );

  final scores = <String, int>{};

  // 身份证。
  var idCard = 0;
  if (hasValidId) idCard += 50;
  if (contains('公民身份号码')) idCard += 20;
  if (contains('民族')) idCard += 10;
  if (contains('住址') && contains('签发机关')) idCard += 10;
  if (contains('有效期限')) idCard += 5;
  scores['id_card'] = idCard;

  // 护照。
  var passport = 0;
  if (contains('护照') || upperJoined.contains('PASSPORT')) passport += 30;
  if (hasValidPassport) passport += 40;
  if (contains('出生地点')) passport += 10;
  if (contains('签发地点')) passport += 10;
  if (hasMrz) passport += 40;
  scores['passport'] = passport;

  // 驾驶证。
  var driverLicense = 0;
  if (contains('驾驶证') || upperJoined.contains('DRIVING')) {
    driverLicense += 30;
  }
  if (contains('准驾车型')) driverLicense += 30;
  if (contains('初次领证')) driverLicense += 20;
  if (hasValidId) driverLicense += 20;
  if (contains('证号')) driverLicense += 10;
  scores['driver_license'] = driverLicense;

  // 银行卡：Luhn 通过的卡号 50 分；Luhn 没过但有 16/18/19 位数字串
  // 时给 25 分（误读不等于不是卡）；银行名 20 分（去空白匹配，
  // “中国 银行”也算）；有效期 10 分（VALID 标签行与日期可分行）；
  // 银联/借记/信用卡/卡组织标志字样 10 分。银行名 + 数字串即 45 分，
  // 过 30 分门槛——卡号读错也不再 fallback 回身份证；只有印字、
  // 没有卡号时，银行名 + 信用卡 + VISA 也有 40 分，同样过门槛。
  var bankCard = 0;
  if (hasValidBankCard) {
    bankCard += 50;
  } else if (hasCardDigitRun) {
    bankCard += 25;
  }
  if (hasBankName) bankCard += 20;
  if (hasMonthYearExpiry) bankCard += 10;
  if (hasCardSignal) bankCard += 10;
  scores['bank_card'] = bankCard;

  // 社保卡。
  var socialSecurity = 0;
  if (contains('社会保障')) socialSecurity += 30;
  if (contains('社会保障号码')) socialSecurity += 20;
  if (hasValidId) socialSecurity += 20;
  if (contains('发卡机构') || contains('发卡单位')) {
    socialSecurity += 10;
  }
  if (contains('发卡日期')) socialSecurity += 5;
  scores['social_security'] = socialSecurity;

  // 户口本。
  var household = 0;
  if (contains('户口本') || contains('居民户口簿')) household += 30;
  if (contains('户号')) household += 25;
  if (contains('户主')) household += 15;
  if (contains('户别')) household += 15;
  if (contains('与户主关系') || contains('与户主的关系')) {
    household += 15;
  }
  scores['household'] = household;

  // 保险：保单 / 保险单 35 分；保险公司 15 分；被保险人 10 分；
  // 保险期间 / 保险期限 10 分；保险费 / 保费 10 分；交强险 / 商业险
  // 15 分；保单号 10 分；“保险”二字本身只在不含“社会保险”时加 10 分
  // （社保卡常写“社会保险”，不能因此判成保单）。
  var insurance = 0;
  if (contains('保单') || contains('保险单')) insurance += 45;
  if (contains('保险公司')) insurance += 15;
  if (contains('被保险人')) insurance += 10;
  if (contains('保险期间') || contains('保险期限')) insurance += 10;
  if (contains('保险费') || contains('保费')) insurance += 10;
  if (contains('交强险') || contains('商业险')) insurance += 15;
  if (contains('保单号')) insurance += 10;
  if (contains('保险') && !contains('社会保险')) insurance += 10;
  scores['insurance'] = insurance;

  final ranked = scores.entries.toList()
    ..sort((a, b) => b.value.compareTo(a.value));
  final best = ranked.first;
  if (best.value < 30) return null;
  if (ranked.length > 1 && ranked[1].value == best.value) return null;
  return best.key;
}
