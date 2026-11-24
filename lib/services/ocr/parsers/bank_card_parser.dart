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
};

/// 卡面常见全称（按长度降序，优先匹配最长的，避免“中国银行”被
/// “银行”之类的短词截断）。
const List<String> _bankFullNameList = [
  '中国邮政储蓄银行',
  '中国工商银行',
  '中国农业银行',
  '中国建设银行',
  '中国民生银行',
  '中国光大银行',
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

/// 从卡号 BIN 识别发卡银行；对不上返回 null。
String? bankNameFromBin(String cardNumber) {
  final digits = cleanNumber(cardNumber);
  if (digits.length < 6) return null;
  final bin6 = digits.substring(0, 6);
  return _bankBins[bin6];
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

    final fields = <ParsedField?>[
      buildField(typeKey, defOf(typeKey, 'bank_name'), bankHit),
      buildField(typeKey, defOf(typeKey, 'card_number'), cardHit),
      buildField(typeKey, defOf(typeKey, 'holder_name'), holderHit),
      buildField(typeKey, defOf(typeKey, 'expiry_date'), expiryHit),
    ];
    return buildResult(typeKey, lines, fields);
  }
}
