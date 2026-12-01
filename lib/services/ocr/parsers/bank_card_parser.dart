import '../ocr_models.dart';
import '../parser_base.dart';
import '../text_utils.dart';
import '../validators.dart';

/// 常见发卡银行的 BIN 前缀（前 6 位）与卡面常见名称。
/// BIN 能对上就填银行名，对不上留空手填。
const Map<String, String> _bankBins = {
  '622202': '中国工商银行',
  '622203': '中国工商银行',
  '621226': '中国工商银行',
  '622848': '中国农业银行',
  '622849': '中国农业银行',
  '621336': '中国农业银行',
  '622700': '中国建设银行',
  '622701': '中国建设银行',
  '621700': '中国建设银行',
  '621661': '中国银行',
  '621666': '中国银行',
  '456351': '中国银行',
  '622588': '招商银行',
  '621483': '招商银行',
  '622622': '中国邮政储蓄银行',
  '621799': '中国邮政储蓄银行',
  '622155': '交通银行',
  '621335': '交通银行',
  '622909': '兴业银行',
  '622908': '兴业银行',
  '622630': '华夏银行',
  '622521': '华夏银行',
  '622620': '中国光大银行',
  '622663': '中国光大银行',
  '622568': '广发银行',
  '622556': '广发银行',
  '6222020': '中国工商银行',
  '623058': '中国民生银行',
  '622619': '中国民生银行',
  '622575': '平安银行',
  '622150': '中信银行',
  '621771': '中信银行',
  '622442': '浦发银行',
  '623020': '上海银行',
  '622172': '北京银行',
};

/// 卡面短名 → 完整银行名。不要用 `'中国$name'` 拼：
/// 招商银行拼出来会变成错误的“中国招商银行”，中国银行会变成
/// “中国中国银行”。卡面已含全称时直接取全称。
const Map<String, String> _bankFullNames = {
  '工商银行': '中国工商银行',
  '农业银行': '中国农业银行',
  '建设银行': '中国建设银行',
  '中国银行': '中国银行',
  '招商银行': '招商银行',
  '邮政储蓄': '中国邮政储蓄银行',
  '交通银行': '交通银行',
  '兴业银行': '兴业银行',
  '华夏银行': '华夏银行',
  '光大银行': '中国光大银行',
  '广发银行': '广发银行',
  '民生银行': '中国民生银行',
  '平安银行': '平安银行',
  '中信银行': '中信银行',
  '浦发银行': '浦发银行',
  '上海银行': '上海银行',
  '北京银行': '北京银行',
  '浙商银行': '浙商银行',
  '渤海银行': '渤海银行',
  '南京银行': '南京银行',
  // 城商行 / 农商行（与 type_detector 的银行名表保持一致）：
  // 短名即全称的直接映射；缺一家就漏掉一整家银行的卡
  // （嘉兴银行南湖卡就是这么漏掉的）。
  '嘉兴银行': '嘉兴银行',
  '杭州银行': '杭州银行',
  '宁波银行': '宁波银行',
  '江苏银行': '江苏银行',
  '徽商银行': '徽商银行',
  '盛京银行': '盛京银行',
  '哈尔滨银行': '哈尔滨银行',
  '成都银行': '成都银行',
  '重庆银行': '重庆银行',
  '广州银行': '广州银行',
  '长沙银行': '长沙银行',
  '西安银行': '西安银行',
  '青岛银行': '青岛银行',
  '天津银行': '天津银行',
  '厦门银行': '厦门银行',
  '苏州银行': '苏州银行',
  '郑州银行': '郑州银行',
  '大连银行': '大连银行',
  '吉林银行': '吉林银行',
  '江西银行': '江西银行',
  '贵州银行': '贵州银行',
  '甘肃银行': '甘肃银行',
  '宁夏银行': '宁夏银行',
  '青海银行': '青海银行',
  '内蒙古银行': '内蒙古银行',
  '河北银行': '河北银行',
  '福建海峡银行': '福建海峡银行',
  '上海农商银行': '上海农商银行',
  '北京农商银行': '北京农商银行',
  '成都农商银行': '成都农商银行',
  '深圳农村商业银行': '深圳农村商业银行',
  '广州农村商业银行': '广州农村商业银行',
  '重庆农村商业银行': '重庆农村商业银行',
};

/// 卡面常见全称（按长度降序，优先匹配最长的，避免“中国银行”被
/// “银行”之类的短词截断）。
const List<String> _bankFullNameList = [
  '深圳农村商业银行',
  '广州农村商业银行',
  '重庆农村商业银行',
  '中国邮政储蓄银行',
  '中国工商银行',
  '中国农业银行',
  '中国建设银行',
  '中国民生银行',
  '中国光大银行',
  '上海农商银行',
  '北京农商银行',
  '成都农商银行',
  '福建海峡银行',
  '中国银行',
  '招商银行',
  '交通银行',
  '兴业银行',
  '华夏银行',
  '广发银行',
  '平安银行',
  '中信银行',
  '浦发银行',
  '上海银行',
  '北京银行',
  '浙商银行',
  '渤海银行',
  '南京银行',
  '嘉兴银行',
  '杭州银行',
  '宁波银行',
  '江苏银行',
  '徽商银行',
  '盛京银行',
  '哈尔滨银行',
  '成都银行',
  '重庆银行',
  '广州银行',
  '长沙银行',
  '西安银行',
  '青岛银行',
  '天津银行',
  '厦门银行',
  '苏州银行',
  '郑州银行',
  '大连银行',
  '吉林银行',
  '江西银行',
  '贵州银行',
  '甘肃银行',
  '宁夏银行',
  '青海银行',
  '内蒙古银行',
  '河北银行',
];

/// 银行英文缩写（卡面 logo 文字，如 ICBC）：不是持卡人姓名，
/// 不能当成持卡人拼音。持卡人拼音一定是带空格的姓名（如 ZHANG SAN）。
const Set<String> _bankAbbreviations = {
  'ICBC',
  'ABC',
  'CCB',
  'BOC',
  'CMB',
  'PSBC',
  'BCM',
  'CIB',
  'HXB',
  'CEB',
  'GDB',
  'CMBC',
  'PAB',
  'SPDB',
  'CITIC',
  'BOB',
  'BOS',
  'CZB',
  'NBCB',
  'BOH',
  'UNIONPAY',
  'DEBIT',
  'CREDIT',
};

/// 持卡人姓名不可能是的卡面标签词：签名条（SIGNATURE / AUTHORIZED）、
/// 有效期标签（VALID / THRU / MONTH / YEAR / EXPIRES / EXPIRY）、
/// 会员标签（MEMBER / SINCE）。这些词永远不是拼音姓名的音节，
/// 含其中任一整词的行一律不算持卡人——反面“AUTHONIZED SIGNATURE”
/// 就是这么串改姓名的：0.50 置信度在合并时盖掉正面真名 0.30。
const Set<String> _holderNameExcludedWords = {
  'SIGNATURE',
  'AUTHORIZED',
  'VALID',
  'THRU',
  'MONTH',
  'YEAR',
  'MEMBER',
  'SINCE',
  'EXPIRES',
  'EXPIRY',
};

/// 从卡号 BIN 识别发卡银行；对不上返回 null。
String? bankNameFromBin(String cardNumber) {
  final digits = cleanNumber(cardNumber);
  if (digits.length < 6) return null;
  final bin6 = digits.substring(0, 6);
  return _bankBins[bin6];
}

/// 卡面卡组织标志文字 → 卡组织显示名（第 1 条）。
/// 按顺序匹配，先命中为准；卡面标志是图形、认不到文字时走 BIN。
const List<(String, String)> _schemeTextKeywords = [
  ('银联', '银联'),
  ('UNIONPAY', '银联'),
  ('VISA', 'Visa'),
  ('MASTERCARD', '万事达'),
  ('万事达', '万事达'),
  ('JCB', 'JCB'),
  ('AMERICAN EXPRESS', '美国运通'),
  ('AMEX', '美国运通'),
  ('美国运通', '美国运通'),
  ('DISCOVER', 'Discover'),
  ('DINERS', '大来'),
  ('大来', '大来'),
];

/// 从识别文字里找卡组织标志；找不到返回 null。
String? cardSchemeFromText(List<OcrLine> lines) {
  for (final line in lines) {
    final text = normalizeLine(line.text).toUpperCase();
    for (final (keyword, scheme) in _schemeTextKeywords) {
      if (text.contains(keyword)) return scheme;
    }
  }
  return null;
}

/// 卡面借记/贷记文字 → 卡类（第 3 条）。
/// BIN 只能分发卡组织、分不出借记贷记，不要用 BIN 猜卡类。
String? cardTypeFromText(List<OcrLine> lines) {
  for (final line in lines) {
    final text = normalizeLine(line.text).toUpperCase();
    if (text.contains('借记卡') ||
        text.contains('DEBIT') ||
        text.contains('储蓄卡')) {
      return '储蓄卡';
    }
    if (text.contains('贷记卡') ||
        text.contains('信用卡') ||
        text.contains('CREDIT')) {
      return '信用卡';
    }
  }
  return null;
}

/// 一行里最后一个独立的 3~4 位数字（CVV/CVC 的候选）。
/// \b 保证数字串恰好 3~4 位，不会把卡号、年份的一部分截出来；
/// 签名条常写成“1234 567”这种形式，安全码是最后一段 3 位数，
/// 取最后一个候选。
String? _lastStandalone3or4Digits(String text) {
  String? last;
  for (final m in RegExp(r'\b\d{3,4}\b').allMatches(text)) {
    last = m.group(0);
  }
  return last;
}

/// 找安全码（第 2 条）：卡片背面 CVV/CVC/CID 标签附近的 3~4 位数字。
/// 先在标签同行找，找不到先看下一行、再看上一行（数字一般印在标签
/// 下方；上一行常是卡号行，全是 4 位分组，不能先查）；找不到返回
/// null（留空手填）。
///
/// 无标签兜底（[allowUnlabeled] 为真时才用）：有些卡反面没有 CVV
/// 标签，只印一行单独的 3 位数字，或“4 位 + 3 位”两段数字
/// （如“1234 567”）。这时按形状直接认：先找 4+3（更具体，优先），
/// 再找单独 3 位。
/// 兜底只认“整行去空白/连字符后正好是 3 位或 7 位纯数字”——电话
/// （40066-95569、+86-10-66086569）与带字母的串
/// （TKIZH14501/26）都不是这个形状，不会被误认。
/// 兜底只应在没有卡号的那张照片上用（安全码在反面、卡号在正面）：
/// 调用方在同张照片已认出卡号时传 allowUnlabeled: false，
/// 这样正面照片即使有 3 位数字行也不会被当成安全码。
({String value, double confidence})? findSecurityCode(
  List<OcrLine> lines, {
  bool allowUnlabeled = true,
}) {
  for (var i = 0; i < lines.length; i++) {
    final text = normalizeLine(lines[i].text).toUpperCase();
    if (!text.contains('CVV') &&
        !text.contains('CVC') &&
        !text.contains('CID')) {
      continue;
    }
    final hit = _lastStandalone3or4Digits(text);
    if (hit != null) return (value: hit, confidence: lines[i].confidence);
    for (final j in [i + 1, i - 1]) {
      if (j < 0 || j >= lines.length) continue;
      final neighbor = normalizeLine(lines[j].text);
      final n = _lastStandalone3or4Digits(neighbor);
      if (n != null) return (value: n, confidence: lines[j].confidence);
    }
  }
  if (!allowUnlabeled) return null;
  // 兜底 1：4 位 + 3 位（空格/连字符分隔，或连写 7 位），取后 3 位。
  for (final line in lines) {
    final compact =
        normalizeLine(line.text).replaceAll(RegExp(r'[\s\-]'), '');
    if (RegExp(r'^\d{7}$').hasMatch(compact)) {
      return (value: compact.substring(4), confidence: line.confidence);
    }
  }
  // 兜底 2：单独 3 位数字一行。
  for (final line in lines) {
    final compact =
        normalizeLine(line.text).replaceAll(RegExp(r'[\s\-]'), '');
    if (RegExp(r'^\d{3}$').hasMatch(compact)) {
      return (value: compact, confidence: line.confidence);
    }
  }
  return null;
}

/// 银行卡解析：发卡银行（卡面文字或 BIN 识别）、卡号（Luhn 校验）、
/// 持卡人姓名、有效期（月/年）。
///
/// 卡号取多路试认汇总的最优候选（见 [pickBestBankCardNumber]）：
/// [extraAttempts] 是同一张照片其他方向试认的识别行（方向判断时
/// 已有，不额外识别）；不传时只用本次识别行。
class BankCardParser extends DocumentParser {
  @override
  ParsedDocument parse(
    List<OcrLine> lines, {
    List<List<OcrLine>> extraAttempts = const [],
  }) {
    const typeKey = 'bank_card';
    // 多路汇总选号：各角度试认的数字候选串按 BIN + Luhn 排序取最优；
    // 没有候选时退回单路查找（结果相同，都是 null）。
    final cardHit = pickBestBankCardNumber([lines, ...extraAttempts]) ??
        findBankCardNumber(lines);

    // 银行名：先找卡面全称文字，再找短名映射，最后用 BIN 识别。
    ({String value, double confidence})? bankHit;
    for (final line in lines) {
      final text = normalizeLine(line.text);
      for (final name in _bankFullNameList) {
        if (text.contains(name)) {
          bankHit = (value: name, confidence: line.confidence);
          break;
        }
      }
      if (bankHit != null) break;
      for (final entry in _bankFullNames.entries) {
        if (text.contains(entry.key)) {
          bankHit = (value: entry.value, confidence: line.confidence);
          break;
        }
      }
      if (bankHit != null) break;
    }
    bankHit ??= cardHit == null
        ? null
        : (() {
            final name = bankNameFromBin(cardHit.value);
            if (name == null) return null;
            return (value: name, confidence: cardHit.confidence);
          })();

    // 有效期：MM/YY 或 yyyy 年 MM 月。
    ({String value, double confidence})? expiryHit;
    for (final line in lines) {
      final text = normalizeLine(line.text);
      final m = RegExp(r'\b(0[1-9]|1[0-2])[/\-](\d{2})\b').firstMatch(text);
      if (m != null) {
        expiryHit = (value: m.group(0)!, confidence: line.confidence);
        break;
      }
      final m2 = RegExp(r'(\d{4})年(\d{1,2})月').firstMatch(text);
      if (m2 != null && text.contains('有效')) {
        expiryHit = (value: m2.group(0)!, confidence: line.confidence);
        break;
      }
    }

    // 持卡人姓名：卡面上全大写拼音行（如 ZHANG SAN），或“持卡人”标签后。
    // 拼音姓名一定是带空格的两个词以上；银行 logo 缩写（如 ICBC）没有
    // 空格、且在银行缩写表里，不能当成持卡人姓名（以前 ICBC 会被当成
    // 持卡人，进而成为证件名称）。
    ({String value, double confidence})? holderHit;
    final holderLabel = valueAfterLabel(lines, ['持卡人']);
    if (holderLabel != null) {
      holderHit = holderLabel;
    } else {
      for (final line in lines) {
        final text = normalizeLine(line.text);
        if (_bankAbbreviations.contains(text.replaceAll(' ', ''))) {
          continue;
        }
        // 卡面英文行不是持卡人：银行英文名（BANK OF JIAXING）与
        // 卡产品名（NAN HU CARD）都是全大写带空格，会撞上拼音姓名
        // 的正则；含 BANK / CARD 的行一律跳过（真名不会含这两个词）。
        final upper = text.toUpperCase();
        if (upper.contains('BANK') || upper.contains('CARD')) {
          continue;
        }
        // 卡面标签行不是持卡人：签名条、有效期、会员标签等全大写
        // 带空格，同样会撞上拼音姓名的正则；含任一标签词整词即
        // 跳过（真名是拼音音节，不会含这些词）。
        if (upper
            .split(RegExp(r'[^A-Z]+'))
            .any(_holderNameExcludedWords.contains)) {
          continue;
        }
        if (RegExp(r'^[A-Z]+ [A-Z\s]{2,}$').hasMatch(text)) {
          holderHit = (value: text, confidence: line.confidence);
          break;
        }
      }
    }
    // 持卡人姓名必须像个名字：倒置误读的杂项片段（如单个数字“1”）
    // 直接丢弃、留空，不让它进字段、更不让它成为证件名。
    if (holderHit != null && validateName(holderHit.value) != null) {
      holderHit = null;
    }

    // 卡组织（第 1 条）：两路一致时填入；不一致时以 BIN 为准
    // （卡面标志图形可能认不到文字）；都认不到留空手选，不猜。
    ({String value, double confidence})? schemeHit;
    final schemeFromBin =
        cardHit == null ? null : cardSchemeFromBin(cardHit.value);
    if (schemeFromBin != null) {
      schemeHit = (value: schemeFromBin, confidence: cardHit!.confidence);
    } else {
      final fromText = cardSchemeFromText(lines);
      if (fromText != null) {
        // 文本来源行的置信度：取第一个含标志的行。
        double conf = 0.9;
        for (final line in lines) {
          if (normalizeLine(line.text)
              .toUpperCase()
              .contains(RegExp(r'银联|UNIONPAY|VISA|MASTERCARD|万事达|JCB|AMEX|美国运通|DISCOVER|DINERS|大来'))) {
            conf = line.confidence;
            break;
          }
        }
        schemeHit = (value: fromText, confidence: conf);
      }
    }

    // 卡类（第 3 条）：只看卡面借记/贷记文字；认不到留空手选。
    ({String value, double confidence})? typeHit;
    final cardType = cardTypeFromText(lines);
    if (cardType != null) {
      double conf = 0.9;
      for (final line in lines) {
        final text = normalizeLine(line.text).toUpperCase();
        if (text.contains('借记卡') ||
            text.contains('DEBIT') ||
            text.contains('储蓄卡') ||
            text.contains('贷记卡') ||
            text.contains('信用卡') ||
            text.contains('CREDIT')) {
          conf = line.confidence;
          break;
        }
      }
      typeHit = (value: cardType, confidence: conf);
    }

    // 安全码（第 2 条）：背面 CVV/CVC 下面的 3~4 位数字；无标签时
    // 按形状兜底（单独 3 位 / 4+3 取后 3 位），但只在同张照片没认
    // 出卡号时才用兜底——卡号在正面，安全码在反面。
    final securityHit =
        findSecurityCode(lines, allowUnlabeled: cardHit == null);

    // 解析产出顺序与 schema 一致（第 8 条：持卡人姓名 → 卡类 →
    // 卡号 → 卡组织 → 发卡银行 → 有效期 → 安全码；开户行不做 OCR）。
    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'holder_name'), holderHit),
      buildField(typeKey, defOf(typeKey, 'card_type'), typeHit),
      buildField(typeKey, defOf(typeKey, 'card_number'), cardHit),
      buildField(typeKey, defOf(typeKey, 'card_scheme'), schemeHit),
      buildField(typeKey, defOf(typeKey, 'bank_name'), bankHit),
      buildField(typeKey, defOf(typeKey, 'expiry_date'), expiryHit),
      buildField(typeKey, defOf(typeKey, 'security_code'), securityHit),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
